#!/bin/sh
# Shan Shui viewer for the Kobo Aura (N514). Started from NickelMenu. The landscape is painted on the device by
# bin/shanshui (LingDong's Shan Shui Infinite, ported to C), one frame ahead of the one on screen.
#   run.sh [log] [pwrtest] [MAX_FRAMES]   stop Nickel, show the frames, then give the screen back to Nickel;
#                               "log" writes log.txt (off by default; probe and debug always log); "pwrtest" adds a
#                               line with the battery level to pwrtest.csv at the start, on every update and at the end
#   run.sh stop           ask a running viewer to stop
#   run.sh probe          log what this Kobo offers (busybox tools, input devices, framebuffer); changes nothing
#   run.sh debug [SECS]   log raw and mapped taps for SECS seconds (default 60) with Nickel still running
# While the viewer runs: tap the left or right quarter of the screen for the previous or next frame, tap the middle to
# show the bar at the top (gone after BAR_SECONDS): a small row with the time and battery, and the controls
# "- 47+   MENU   X": - and + change the light, the number toggles it on and off, MENU opens the menu below the bar
# (New, Flip, and the settings: update interval, timeout, animation, opacity, clock, power-saving), X or holding the
# power button for POWER_HOLD_MS leaves; a short press shows the bar. Settings are in config.sh and settings.ini.
BASE=${BASE:-/mnt/onboard/.adds/ShanShui}
FBDEPTH="$BASE/bin/fbdepth"
FRONTLIGHT="$BASE/bin/frontlight"
SHANSHUI="$BASE/bin/shanshui"
GEN_DIR="/tmp/shanshui"     # the generator's files (tmpfs): XXXXXXX-WxH.pgm frames, live.pgm, frames (the list), view
LOG="$BASE/log.txt"
STOP="$BASE/stop"
FIFO="/tmp/shanshui.fifo"
PIDFILE="/tmp/shanshui.pid"
CLEANUP_MARK="/tmp/shanshui.cleanup"
DONE_MARK="/tmp/shanshui.done"

export LD_LIBRARY_PATH="$BASE/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

# Writes to log.txt only with LOG_ON (the "log" parameter); always returns 0.
log() { [ -z "$LOG_ON" ] || echo "$(date): $*" >> "$LOG"; }
LOG_ON=
if [ "$1" = log ]; then
    LOG_ON=1
    shift
fi
PWR_LOG=
if [ "$1" = pwrtest ]; then
    PWR_LOG="$BASE/pwrtest.csv"
    shift
fi

# The settings the menu changes. Their values come from config.sh, then settings.ini (written by the menu); a setting
# already in the environment wins over both (for tests).
SETTINGS="UPDATE TIMEOUT ANIMATION OPACITY CLOCK POWER_SAVE ORIENTATION"
UPDATE_VALUES="1min 2min 5min 10min 15min 30min 1h 8h 12h 24h"
TIMEOUT_VALUES="1h 2h 4h 12h 24h 7d 30d inf"
ANIMATION_VALUES="Scroll Redraw"
OPACITY_VALUES="0 10 20 30 40 50 60 70 80 90 100"
CLOCK_VALUES="Off On"
POWER_SAVE_VALUES="Off On"
ORIENTATION_VALUES="Portrait Landscape"
SETTINGS_FILE="$BASE/settings.ini"
ENV_SET=
for k in $SETTINGS; do
    eval "[ -n \"\${$k+x}\" ]" && ENV_SET="$ENV_SET $k"
done

. "$BASE/config.sh"
. "$BASE/nickel.sh"
FBINK="$BASE/bin/fbink"

CMD=run
case "$1" in
    stop) touch "$STOP"; exit 0 ;;
    probe) CMD=probe; LOG_ON=1 ;;
    debug) CMD=debug; LOG_ON=1; DEBUG_SECONDS=${2:-60} ;;
    "") ;;
    *[!0-9]*) echo "usage: run.sh [log] [MAX_FRAMES] | stop | probe | debug [SECS]" >&2; exit 2 ;;
    *) MAX_FRAMES=$1 ;;
esac

if [ -n "$LOG_ON" ]; then
    [ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 200000 ] && : > "$LOG"
    exec >> "$LOG" 2>&1 < /dev/null
else
    exec > /dev/null 2>&1 < /dev/null
fi

# ---- helpers ---------------------------------------------------------------

# Sets TOUCH_DEV and KEY_DEV (unless configured) from /proc/bus/input/devices.
find_input_devices() {
    found=$(awk '
        /^N: Name=/ { name = tolower($0) }
        /^H: Handlers=/ { sub(/^H: Handlers=/, ""); n = split($0, a, " "); for (i = 1; i <= n; i++) if (a[i] ~ /^event[0-9]+$/) ev = a[i] }
        /^B: ABS=/ { abs = 1 }
        /^B: KEY=/ { key = 1 }
        /^$/ { flush() }
        END { flush() }
        function flush() {
            if (ev != "") {
                if (abs && name ~ /touch|zforce|elan|cyttsp|goodix|hynitron|ft5|ts/) print "touch", ev
                else if (key && !abs) print "keys", ev
            }
            name = ""; ev = ""; abs = 0; key = 0
        }' /proc/bus/input/devices 2>/dev/null)
    [ -n "$TOUCH_DEV" ] || TOUCH_DEV=$(echo "$found" | awk '$1 == "touch" { print "/dev/input/" $2; exit }')
    [ -n "$KEY_DEV" ] || KEY_DEV=$(echo "$found" | awk '$1 == "keys" { print "/dev/input/" $2; exit }')
    [ -n "$TOUCH_DEV" ] || TOUCH_DEV=/dev/input/event1
    [ -n "$KEY_DEV" ] || KEY_DEV=/dev/input/event0
}

start_watchers() {
    rm -f "$FIFO"
    mkfifo "$FIFO" || return 1
    exec 4<> "$FIFO"       # keeps the FIFO open, so writers never block and read -t can time out
    export ROTATION NATIVE_W NATIVE_H TOUCH_SWAP_XY TOUCH_MIRROR_X TOUCH_MIRROR_Y TOUCH_MAX_X TOUCH_MAX_Y TAP_GAP_MS TAP_ON
    # stderr to /dev/null: when stop_watchers kills a watcher's dd | od pipeline, the watcher shell reports "Killed".
    sh "$BASE/input.sh" touch "$TOUCH_DEV" "$FIFO" 2> /dev/null &
    TOUCH_PID=$!
    sh "$BASE/input.sh" keys "$KEY_DEV" "$FIFO" 2> /dev/null &
    KEY_PID=$!
}

# busybox ash returns 1 (not >128) when read -t times out, so check that it really waits instead of looking at the exit code.
read_timeout_works() {
    rm -f "$FIFO"
    mkfifo "$FIFO" 2> /dev/null || return 1
    exec 4<> "$FIFO"
    t0=$(date +%s)
    read -t 2 -r _v <&4
    rc=$?
    t1=$(date +%s)
    exec 4<&-
    rm -f "$FIFO"
    [ "$rc" -ne 0 ] && [ $((t1 - t0)) -ge 2 ]
}

# Children first (the dd | od pipeline), then the watcher itself. Waiting for the watchers (our own children, already
# SIGKILLed, so it can't block) reaps them quietly, in case this shell would report them as "Killed" too.
stop_watchers() {
    for p in $TOUCH_PID $KEY_PID; do
        pkill -9 -P "$p" 2>/dev/null
        kill -9 "$p" 2>/dev/null
    done
    for p in $TOUCH_PID $KEY_PID; do
        wait "$p" 2>/dev/null
    done
    TOUCH_PID=
    KEY_PID=
}

# Runs detached. If the viewer dies without giving Nickel back (or its cleanup hangs for 80 s), reboot instead of leaving a dead screen.
start_watchdog() {
    rm -f "$CLEANUP_MARK" "$DONE_MARK"
    MAIN=$$
    (
        trap '' HUP INT TERM
        n=0
        while kill -0 "$MAIN" 2>/dev/null; do
            sleep 2
            [ -f "$CLEANUP_MARK" ] && n=$((n + 1))
            [ "$n" -ge 40 ] && break
        done
        [ -f "$DONE_MARK" ] && exit 0
        log "watchdog: Nickel was not restored, rebooting"
        sync
        /sbin/reboot
    ) > /dev/null 2>&1 &
}

# Which of Nickel's processes are running (to compare before the viewer and after the restart).
log_procs() {
    log "processes $1: nickel=$(pidof nickel) hindenburg=$(pidof hindenburg) fmon=$(pidof fmon) sickel=$(pidof sickel) udevd=$(pidof udevd)"
}

# ---- frontlight (Nickel's light button is gone while Nickel is stopped) ----

# Two ways to drive the light: a sysfs backlight if the kernel has one, else bin/frontlight (ioctl 241 on /dev/ntx_io,
# what Nickel does; the Aura has no sysfs backlight). The ioctl can't be read back, so the level is tracked here,
# starting from Nickel's saved settings.
KOBO_CONF=${KOBO_CONF:-/mnt/onboard/.kobo/Kobo/Kobo eReader.conf}

find_frontlight() {
    FL_DIR=$FRONTLIGHT_DIR
    if [ -z "$FL_DIR" ]; then
        for d in /sys/class/backlight/*; do
            if [ -f "$d/brightness" ] && [ -f "$d/max_brightness" ]; then FL_DIR=$d; break; fi
        done
    fi
    FL_MAX=100
    FL_SAVED=$(sed -n 's/^FrontLightLevel=//p' "$KOBO_CONF" 2>/dev/null | head -n 1 | tr -d '\r')
    FL_STATE=$(sed -n 's/^FrontLightState=//p' "$KOBO_CONF" 2>/dev/null | head -n 1 | tr -d '\r')
    if [ -n "$FL_DIR" ]; then
        FL_MODE=sysfs
        FL_MAX=$(cat "$FL_DIR/max_brightness" 2>/dev/null)
        FL_LEVEL=$(cat "$FL_DIR/brightness" 2>/dev/null)
    elif [ -x "$FRONTLIGHT" ] && [ -e "${NTX_IO:-/dev/ntx_io}" ]; then
        FL_MODE=ioctl
        FL_LEVEL=${FL_SAVED:-50}
        [ "$FL_STATE" = false ] && FL_LEVEL=0
    else
        FL_MODE=none
        FL_LEVEL=
    fi
    log "frontlight: mode=$FL_MODE level=${FL_LEVEL:-?} max=$FL_MAX (Nickel saved level=${FL_SAVED:-?} state=${FL_STATE:-?})"
}

set_frontlight() {
    case "$FL_MODE" in
        sysfs) echo "$1" > "$FL_DIR/brightness" ;;
        ioctl) "$FRONTLIGHT" "$1"; log "frontlight helper: level $1, exit status $?" ;;
    esac
    FL_LEVEL=$1
}

toggle_frontlight() {
    [ "$FL_MODE" = none ] && return 0
    if [ "${FL_LEVEL:-0}" -gt 0 ]; then
        FL_LAST=$FL_LEVEL
        set_frontlight 0
        log "frontlight off (was $FL_LAST)"
    else
        lvl=$FL_LAST
        [ -n "$lvl" ] || { [ -n "$FL_SAVED" ] && lvl=$((FL_SAVED * FL_MAX / 100)); }
        [ -n "$lvl" ] && [ "$lvl" -gt 0 ] 2>/dev/null || lvl=$((FL_MAX / 2))
        set_frontlight "$lvl"
        log "frontlight on ($lvl)"
    fi
}

# step_frontlight -1|1: one LIGHT_STEP (0-100 scale) down or up, kept within 0..FL_MAX.
step_frontlight() {
    [ "$FL_MODE" = none ] && return 0
    old=${FL_LEVEL:-0}
    lvl=$((old + $1 * LIGHT_STEP * FL_MAX / 100))
    [ "$lvl" -lt 0 ] && lvl=0
    [ "$lvl" -gt "$FL_MAX" ] && lvl=$FL_MAX
    [ "$lvl" = "$old" ] && return 0
    [ "$lvl" -eq 0 ] && FL_LAST=$old    # so a later toggle brings back the level from before
    set_frontlight "$lvl"
    log "frontlight $old -> $lvl"
}

# ---- battery ---------------------------------------------------------------

# Sets BAT_DIR: the configured one, the Aura's mc13892_bat (what KOReader uses), else the first battery with a capacity.
find_battery() {
    BAT_DIR=$BATTERY_DIR
    [ -z "$BAT_DIR" ] && [ -r /sys/class/power_supply/mc13892_bat/capacity ] && BAT_DIR=/sys/class/power_supply/mc13892_bat
    if [ -z "$BAT_DIR" ]; then
        for d in /sys/class/power_supply/*; do
            if [ -r "$d/capacity" ] && [ "$(cat "$d/type" 2>/dev/null)" = Battery ]; then BAT_DIR=$d; break; fi
        done
    fi
    battery_read
    log "battery: ${BAT_DIR:-none} ${BAT_PCT:-?}% ${BAT_STATUS:-?}, low at ${BATTERY_LOW}%"
}

# Sets BAT_PCT (empty if unknown) and BAT_STATUS (Charging, Discharging, Full, ...).
battery_read() {
    BAT_PCT=
    BAT_STATUS=
    [ -n "$BAT_DIR" ] || return 0
    BAT_PCT=$(cat "$BAT_DIR/capacity" 2>/dev/null)
    BAT_STATUS=$(cat "$BAT_DIR/status" 2>/dev/null)
    case "$BAT_PCT" in "" | *[!0-9]*) BAT_PCT= ;; esac
}

# True if the battery is known to be at or below BATTERY_LOW and not being charged.
battery_low() {
    battery_read
    [ -n "$BAT_PCT" ] && [ "$BAT_PCT" -le "$BATTERY_LOW" ] && [ "$BAT_STATUS" != Charging ]
}

# ---- settings (the menu's; see SETTINGS at the top) ---------------------------

# list_prev LIST VALUE / list_next LIST VALUE: the value before / after VALUE in LIST, in L_VAL. Returns 1 if there is
# none (VALUE is the first / last, or not in LIST). A duration that isn't in LIST (UPDATE or TIMEOUT from the
# environment, e.g. 10min) steps to the nearest shorter / longer one.
list_prev() {
    prev=
    for v in $1; do
        if [ "$v" = "$2" ]; then
            [ -n "$prev" ] || return 1
            L_VAL=$prev
            return 0
        fi
        prev=$v
    done
    is_duration "$2" || return 1
    d=$(dur_seconds "$2")
    prev=
    for v in $1; do [ "$(dur_seconds "$v")" -lt "$d" ] && prev=$v; done
    [ -n "$prev" ] || return 1
    L_VAL=$prev
}

list_next() {
    found=
    for v in $1; do
        if [ -n "$found" ]; then L_VAL=$v; return 0; fi
        [ "$v" = "$2" ] && found=1
    done
    [ -z "$found" ] && is_duration "$2" || return 1
    d=$(dur_seconds "$2")
    for v in $1; do
        if [ "$(dur_seconds "$v")" -gt "$d" ]; then L_VAL=$v; return 0; fi
    done
    return 1
}

is_duration() {
    case "$1" in [1-9]*min | [1-9]*h | [1-9]*d) return 0 ;; esac
    return 1
}

# dur_seconds 15min|1h|7d|inf: seconds, inf the longest.
dur_seconds() {
    if [ "$1" = inf ]; then echo 999999999; else to_seconds "$1"; fi
}

# setting_ok KEY VALUE: true if VALUE is one of KEY's values.
setting_ok() {
    eval "list=\$${1}_VALUES"
    case " $list " in *" $2 "*) [ -n "$2" ] ;; *) return 1 ;; esac
}

# to_seconds 15min|1h|7d|inf: seconds (inf = 0).
to_seconds() {
    case "$1" in
        *min) echo $((${1%min} * 60)) ;;
        *h) echo $((${1%h} * 3600)) ;;
        *d) echo $((${1%d} * 86400)) ;;
        *) echo 0 ;;
    esac
}

# Reads settings.ini over the values from config.sh. Lines "KEY=value"; blanks, CR, "[section]", "#" and ";" lines are
# ignored. An unknown key or a value that isn't allowed is logged and leaves config.sh's value; settings already in
# the environment are left alone. The file is never sourced.
load_settings() {
    if [ ! -f "$SETTINGS_FILE" ]; then
        log "settings: no settings.ini, using config.sh"
        return 0
    fi
    while IFS='=' read -r k v || [ -n "$k" ]; do
        k=$(echo "$k" | tr -d ' \t\r')
        v=$(echo "$v" | tr -d ' \t\r')
        case "$k" in "" | "#"* | ";"* | "["*) continue ;; esac
        case " $SETTINGS " in
            *" $k "*) ;;
            *) log "settings.ini: unknown key '$k', ignored"; continue ;;
        esac
        if ! setting_ok "$k" "$v"; then
            eval "cur=\$$k"
            log "settings.ini: $k='$v' is not one of: $list; keeping $cur"
            continue
        fi
        eval "INI_$k=\$v"
        case " $ENV_SET " in
            *" $k "*) log "settings.ini: $k=$v, but the environment's value wins" ;;
            *) eval "$k=\$v" ;;
        esac
    done < "$SETTINGS_FILE"
}

# Writes settings.ini (through a temporary file). A setting that came from the environment keeps what the file had.
save_settings() {
    {
        echo "[ShanShui]"
        for k in $SETTINGS; do
            case " $ENV_SET " in
                *" $k "*) eval "v=\$INI_$k" ;;
                *) eval "v=\$$k" ;;
            esac
            [ -n "$v" ] && echo "$k=$v"
        done
    } > "$SETTINGS_FILE.tmp" && mv -f "$SETTINGS_FILE.tmp" "$SETTINGS_FILE" || log "settings: cannot write $SETTINGS_FILE"
}

# Checks every setting (a bad value in config.sh or the environment falls back to the built-in default) and derives
# what the viewer uses from them: INTERVAL, TIMEOUT_S, INK_ALPHA, ROTATION.
check_settings() {
    for k in $SETTINGS; do
        eval "v=\$$k"
        [ "$k" = ORIENTATION ] && [ -z "$v" ] && continue      # empty: from ROTATION
        setting_ok "$k" "$v" && continue
        # For tests, UPDATE and TIMEOUT from the environment may be any number of minutes, hours or days.
        case " $ENV_SET :$k:$v" in
            *" $k "*:UPDATE:[1-9]*min | *" $k "*:UPDATE:[1-9]*h | *" $k "*:TIMEOUT:[1-9]*min | *" $k "*:TIMEOUT:[1-9]*[hd])
                case "${v%[mhd]*}" in *[!0-9]*) ;; *) log "settings: $k=$v from the environment"; continue ;; esac ;;
        esac
        case "$k" in
            UPDATE) d=1min ;;
            TIMEOUT) d=24h ;;
            ANIMATION) d=Scroll ;;
            OPACITY) d=20 ;;
            ORIENTATION) d=Portrait ;;
            *) d=Off ;;
        esac
        log "settings: $k='$v' is not one of: $list; using $d"
        eval "$k=\$d"
    done
    for k in UPDATE TIMEOUT OPACITY; do apply_setting "$k"; done
    case "$ORIENTATION" in
        Portrait) ROTATION=UR ;;
        Landscape) ROTATION=$LANDSCAPE_ROT ;;
        *) case "$ROTATION" in UR | UD) ORIENTATION=Portrait ;; *) ORIENTATION=Landscape ;; esac ;;
    esac
}

# apply_setting KEY: makes a changed setting take effect.
apply_setting() {
    case "$1" in
        UPDATE)
            INTERVAL=$(to_seconds "$UPDATE")
            [ -n "$NEXT_AT" ] && next_update_at
            ;;
        TIMEOUT) TIMEOUT_S=$(to_seconds "$TIMEOUT") ;;
        OPACITY)
            if [ "$OPACITY" -ge 100 ]; then INK_ALPHA=2; else INK_ALPHA=$(printf "1.%02d" "$OPACITY"); fi
            [ -n "$GEN_PID" ] && repaint_look
            ;;
    esac
}

# Sets NEXT_AT, the next update: the next multiple of INTERVAL counted from local midnight, so 15min gives 13:00,
# 13:15, 13:30 ... (date +%s is UTC; the hours and minutes are local).
next_update_at() {
    set -- $(date '+%s %H %M %S')
    sod=$(((1$2 - 100) * 3600 + (1$3 - 100) * 60 + 1$4 - 100))
    NEXT_AT=$(($1 - sod % INTERVAL + INTERVAL))
}

# The clock (CLOCK=On): the time in black where the bar's info row shows it, while the bar is hidden. Not with
# power-saving at update intervals it can't follow (only 1min, 5min, 10min, 15min, 30min and 1h).
clock_allowed() {
    [ "$POWER_SAVE" != On ] && return 0
    case "$UPDATE" in 1min | 5min | 10min | 15min | 30min | 1h) return 0 ;; esac
    return 1
}

# draw_clock: draws the clock if it is on: black, or CLOCK_DIM while power-saving lets the Kobo sleep (see
# clock_color). Not while a landscape is being drawn (the first frame, New, Redraw, after FLIP or an opacity change):
# it comes with the finished frame. Black is drawn with DU (fast), grey with GL16: DU only knows black and white, and
# turned the grey clock white (gone after a Redraw, white digits over the old ones when scrolling). draw_clock wait:
# returns when the screen update is done (fbink -w). Always returns 0.
draw_clock() {
    [ "$CLOCK" = On ] && clock_allowed || return 0
    [ -n "$REDRAW" ] && return 0
    [ -n "$WAITING" ] && [ "$X" -lt 0 ] && return 0
    color=$(clock_color)
    wf=DU
    [ "$color" != BLACK ] && wf=GL16
    "$FBINK" $FBV -q ${1:+-w} -W "$wf" -y 0 -x 0 -S "$INFO_SIZE" -C "$color" -B WHITE " $(date +%H:%M) "
    return 0
}

# pwrtest: pwr_record EVENT adds "time,seconds since the start,EVENT,battery %,status,light" to pwrtest.csv.
pwr_record() {
    [ -n "$PWR_LOG" ] || return 0
    battery_read
    now=$(date +%s)
    echo "$(date '+%Y-%m-%d %H:%M:%S'),$((now - ${START:-$now})),$1,${BAT_PCT},${BAT_STATUS},${FL_LEVEL:-0}" >> "$PWR_LOG"
}

fb_save() {
    ORIG_ROTA=$(cat /sys/class/graphics/fb0/rotate 2>/dev/null)
    ORIG_BPP=$(cat /sys/class/graphics/fb0/bits_per_pixel 2>/dev/null)
    log "framebuffer was rotation=$ORIG_ROTA bpp=$ORIG_BPP"
}

fb_restore() {
    [ -n "$ORIG_BPP" ] && [ -n "$ORIG_ROTA" ] || return 0
    "$FBDEPTH" -q -d "$ORIG_BPP" -r "$ORIG_ROTA"
}

# Rotates the framebuffer and reads the geometry fbink works with (viewWidth, glyphWidth, ...).
fb_setup() {
    "$FBDEPTH" -q -d "$DEPTH" -R "$ROTATION"
    eval "$("$FBINK" -q -e 2>/dev/null)"
    FB_W=${viewWidth:-$screenWidth}
    FB_H=${viewHeight:-$screenHeight}
    # Frames of the other orientation are scaled to fit (see show_frame).
    FIT=0
    if [ -n "$PNG_W" ]; then
        png_wide=0; [ "$PNG_W" -gt "$PNG_H" ] && png_wide=1
        fb_wide=0; [ "$FB_W" -gt "$FB_H" ] && fb_wide=1
        [ "$png_wide" != "$fb_wide" ] && FIT=1
    fi
    log "screen $ROTATION: ${screenWidth}x${screenHeight}, view ${FB_W}x${FB_H} at ${viewHoriOrigin:-0},${viewVertOrigin:-0}, glyph ${glyphWidth}x${glyphHeight}, fit frames $FIT"
    # FBInk (v1.25, and KOReader's 2025 build too) reports and draws at a bogus horizontal origin in CW on the Aura:
    # "view 1014x758 at 246,3", a view that sticks out of the 1024 px screen (246 is -10 in its uint8_t origin), and it
    # doesn't draw text left of that origin. Then draw without FBInk's viewport correction (-V, FBV): FBInk starts at 0,0,
    # and the layout keeps to the FB_W (1014) visible pixels itself (the 10 hidden bezel pixels are on the right in CW,
    # going by the touch mapping).
    VIEW_X=${viewHoriOrigin:-0}
    FBV=
    if [ -n "$screenWidth" ] && [ $((VIEW_X + FB_W)) -gt "$screenWidth" ]; then
        FBV=-V
        VIEW_X=0
        viewVertOrigin=0
        log "fbink's view origin x=${viewHoriOrigin} is off screen in $ROTATION, drawing with -V (no viewport correction)"
    fi
}

# The bar has two rows:
#   info row (font INFO_SIZE): " 14:05            85% " - the time on the left, the battery on the right.
#   controls row (font BAR_SIZE), BAR_COLS cells: "-" (cell 0), the light level " 47"/"100"/"OFF" (1-3), "+" (4),
#   MENU (M if narrow) centred in the cells up to X, "X" (the last cell). Portrait (11 cells): "- 47+  M  X".
bar_geometry() {
    INFO_H=$((glyphHeight * INFO_SIZE))
    INFO_COLS=$((FB_W / (glyphWidth * INFO_SIZE)))
    CELL_W=$((glyphWidth * BAR_SIZE))
    CELL_H=$((glyphHeight * BAR_SIZE))
    BAR_COLS=$((FB_W / CELL_W))
    if [ "$BAR_COLS" -lt 11 ] && [ "$BAR_SIZE" -gt 1 ]; then
        BAR_SIZE=$((BAR_SIZE - 1))
        bar_geometry
        return
    fi
    # Hit areas reach down one more controls row, so a thumb can hit them; the info row counts as the control below
    # it. While the menu is open the bar ends at its controls row (MENU_Y0). Between +, MENU and X are gaps where a
    # tap does nothing (a cell wide in portrait): +, MENU and X reach half a cell past their glyphs.
    MINUS_X1=$((VIEW_X + CELL_W))
    LEVEL_X1=$((VIEW_X + 4 * CELL_W))
    PLUS_X1=$((VIEW_X + 5 * CELL_W + CELL_W / 2))
    MENU_N=$((BAR_COLS - 6))        # cells between "-47+" and X
    if [ "$MENU_N" -ge 6 ]; then MENU_LABEL=MENU; else MENU_LABEL=M; fi
    MENU_LPAD=$(((MENU_N - ${#MENU_LABEL}) / 2))
    MENU_X0=$((VIEW_X + (5 + MENU_LPAD) * CELL_W - CELL_W / 2))
    MENU_X1=$((VIEW_X + (5 + MENU_LPAD + ${#MENU_LABEL}) * CELL_W + CELL_W / 2))
    HIT_X0=$((VIEW_X + (BAR_COLS - 1) * CELL_W - CELL_W / 2))
    HIT_Y1=$((${viewVertOrigin:-0} + INFO_H + 2 * CELL_H))
    # Outside the bar: left quarter = previous frame, right quarter = next frame, the middle half = bar.
    NAV_X0=$((VIEW_X + FB_W / 4))
    NAV_X1=$((VIEW_X + FB_W * 3 / 4))
    menu_geometry
}

# The menu: a black panel right below the controls row, font MENU_SIZE. A blank line on top, then per item its line
# and a blank line; an item's hit area is its two lines, centred on its text. A setting's line is its label on the
# left and its value on the right, "< 15min >", without "<" at the first value and ">" at the last.
MENU_ITEMS="new flip UPDATE TIMEOUT ANIMATION OPACITY CLOCK POWER_SAVE"
menu_geometry() {
    MENU_GW=$((glyphWidth * MENU_SIZE))
    MENU_GH=$((glyphHeight * MENU_SIZE))
    MENU_COLS=$((FB_W / MENU_GW))
    set -- $MENU_ITEMS
    MENU_ROWS=$#
    MENU_DY0=$((INFO_H + CELL_H))                   # for drawing (fbink adds its view origin)
    MENU_DH=$(((2 * MENU_ROWS + 1) * MENU_GH))
    MENU_Y0=$((${viewVertOrigin:-0} + MENU_DY0))    # for taps
    MENU_Y1=$((MENU_Y0 + MENU_DH))
}

draw_bar() {
    draw_info
    if ! bar_text; then
        log "bar with size $BAR_SIZE failed, trying 4"
        BAR_SIZE=4
        bar_geometry
        bar_text
    fi
}

# The info row: time and battery, read fresh each time.
draw_info() {
    battery_read
    right=
    [ -n "$BAT_PCT" ] && right="${BAT_PCT}%"
    [ "$BAT_STATUS" = Charging ] && right="charging $right"
    now=$(date +%H:%M)
    pad=$((INFO_COLS - 2 - ${#now} - ${#right}))
    [ "$pad" -lt 1 ] && pad=1
    "$FBINK" $FBV -q -W DU -y 0 -x 0 -S "$INFO_SIZE" -C WHITE -B BLACK " ${now}$(printf "%${pad}s" "")${right} "
}

# The controls row, right below the info row.
bar_text() {
    if [ "$FL_MODE" = none ]; then lvl="---"
    elif [ "${FL_LEVEL:-0}" -eq 0 ]; then lvl="OFF"
    else lvl=$(printf "%3d" $((FL_LEVEL * 100 / FL_MAX)))
    fi
    menu_txt=$(printf "%${MENU_LPAD}s%s%$((MENU_N - ${#MENU_LABEL} - MENU_LPAD))s" "" "$MENU_LABEL" "")
    # "--": the text starts with "-", which fbink would otherwise take for options (and draw nothing).
    "$FBINK" $FBV -q -W DU -y 0 -Y "$INFO_H" -x 0 -S "$BAR_SIZE" -C WHITE -B BLACK -- "-${lvl}+${menu_txt}X"
}

# After a bar cell was used: show the new level and keep the bar (and the menu) while it's being used.
bar_used() {
    draw_bar
    if [ "$STATE" = menu ]; then MENU_UNTIL=$(($(date +%s) + MENU_SECONDS))
    else BAR_UNTIL=$(($(date +%s) + BAR_SECONDS))
    fi
}

hide_bar() {
    show_frame "$CUR" 0
    STATE=hidden
}

# menu_row_text I: sets ROW_ITEM (item I, 0-based) and ROW_TXT (its line, padded to the panel's width). For a setting
# also FIELD_C0 and FIELD_C1, the columns its "< value >" field spans.
menu_row_text() {
    row=$1
    set -- $MENU_ITEMS
    shift "$row"
    ROW_ITEM=$1
    case "$1" in
        new) ROW_TXT=" New" ;;
        flip) ROW_TXT=" Flip" ;;
        *)
            case "$1" in
                UPDATE) label="Update:" ;;
                TIMEOUT) label="Timeout:" ;;
                ANIMATION) label="Animation:" ;;
                OPACITY) label="Opacity:" ;;
                CLOCK) label="Show clock:" ;;
                POWER_SAVE) label="Power-Saving:" ;;
            esac
            eval "val=\$$1; list=\$${1}_VALUES"
            w=0
            for v in $list; do [ "${#v}" -gt "$w" ] && w=${#v}; done
            lt="<"; list_prev "$list" "$val" || lt=" "
            gt=">"; list_next "$list" "$val" || gt=" "
            field=$(printf "%s %-${w}s %s" "$lt" "$val" "$gt")
            FIELD_C1=$((MENU_COLS - 1))
            FIELD_C0=$((FIELD_C1 - ${#field}))
            pad=$((FIELD_C0 - 1 - ${#label}))
            [ "$pad" -lt 1 ] && pad=1
            ROW_TXT=" $label$(printf "%${pad}s" "")$field"
            ;;
    esac
    ROW_TXT=$(printf "%-${MENU_COLS}s" "$ROW_TXT")
}

draw_menu_row() {
    menu_row_text "$1"
    color=WHITE
    [ "$ROW_ITEM" = CLOCK ] && ! clock_allowed && color=GRAY8
    "$FBINK" $FBV -q -W DU -y 0 -Y $((MENU_DY0 + (2 * $1 + 1) * MENU_GH)) -x 0 -S "$MENU_SIZE" -C "$color" -B BLACK -- "$ROW_TXT"
}

# The row of menu item NAME (for redrawing it), in MROW.
menu_row_of() {
    MROW=0
    for it in $MENU_ITEMS; do
        [ "$it" = "$1" ] && return 0
        MROW=$((MROW + 1))
    done
    return 1
}

draw_menu() {
    "$FBINK" $FBV -q -W DU -B BLACK -k "top=$MENU_DY0,left=0,width=$FB_W,height=$MENU_DH"
    i=0
    while [ "$i" -lt "$MENU_ROWS" ]; do
        draw_menu_row "$i"
        i=$((i + 1))
    done
}

open_menu() {
    draw_menu
    STATE=menu
    MENU_UNTIL=$(($(date +%s) + MENU_SECONDS))
}

# Back to the bar alone: what is under the menu (the frame, or the drawing so far), then the bar again. Right after an
# opacity change there may be no drawing yet: then the panel is just cleared, the main loop shows the drawing.
close_menu() {
    if [ -n "$REDRAW" ] || [ "$X" -lt 0 ]; then
        show_live force || "$FBINK" $FBV -q -W DU -B WHITE -k "top=$MENU_DY0,left=0,width=$FB_W,height=$MENU_DH"
    else
        show_frame "$CUR" 0
    fi
    draw_bar
    STATE=bar
    BAR_UNTIL=$(($(date +%s) + BAR_SECONDS))
}

# menu_tap X Y: the item at screen y Y (the top blank line counts as the first item). On a setting, the left half of
# its value field (and two columns before it) picks the previous value, the right half the next.
menu_tap() {
    MENU_UNTIL=$(($(date +%s) + MENU_SECONDS))
    row=$((($2 - MENU_Y0 - MENU_GH / 2) / (2 * MENU_GH)))
    [ "$2" -lt $((MENU_Y0 + MENU_GH / 2)) ] && row=0
    [ "$row" -ge "$MENU_ROWS" ] && row=$((MENU_ROWS - 1))
    menu_row_text "$row"
    case "$ROW_ITEM" in
        new)
            log "menu: new landscape"
            new_seed
            return
            ;;
        flip)
            log "menu: flip"
            flip
            return
            ;;
    esac
    key=$ROW_ITEM
    col=$((($1 - VIEW_X) / MENU_GW))
    [ "$col" -ge $((FIELD_C0 - 2)) ] || return 0
    if [ "$key" = CLOCK ] && ! clock_allowed; then
        log "menu: show clock is off with power-saving at $UPDATE"
        return 0
    fi
    eval "val=\$$key; list=\$${key}_VALUES"
    if [ "$col" -lt $(((FIELD_C0 + FIELD_C1) / 2)) ]; then list_prev "$list" "$val" || return 0
    else list_next "$list" "$val" || return 0
    fi
    eval "$key=\$L_VAL"
    log "menu: $key $val -> $L_VAL"
    save_settings
    apply_setting "$key"
    draw_menu_row "$row"
    # The clock's line is greyed out by some power-saving / update combinations.
    if [ "$key" = UPDATE ] || [ "$key" = POWER_SAVE ]; then
        menu_row_of CLOCK && draw_menu_row "$MROW"
    fi
}

# show_frame FILE FLASH(0|1). A frame painted for another screen size (before a FLIP) is scaled to fit, centred on
# a cleared screen. No frame yet: the drawing so far. The clock (CLOCK=On) is drawn on top.
show_frame() {
    if [ -z "$1" ] || [ ! -f "$1" ]; then
        show_live force
        return
    fi
    case "$1" in
        *-"${FB_W}x${FB_H}".pgm) FIT=0 ;;
        *) FIT=1 ;;
    esac
    img="file=$1"
    opts="$FBV -q -W GC16 -a"
    [ "$2" = 1 ] && opts="$opts -f"
    if [ "$FIT" = 1 ]; then
        img="$img,w=-2,h=-2,halign=CENTER,valign=CENTER"
        opts="$opts -c"
    fi
    "$FBINK" $opts -g "$img"
    draw_clock
}

# Switches between portrait (UR) and landscape (LANDSCAPE_ROT). The touch mapping depends on the rotation, so the
# input watchers are restarted. Like a fresh start: the screen is cleared, the generator throws away the frames of the
# old size and paints the current frame again for this one, and the main loop shows it as it is drawn.
flip() {
    case "$ROTATION" in
        UR | UD) to=$LANDSCAPE_ROT ;;
        *) to=UR ;;
    esac
    stop_watchers
    exec 4<&-
    ROTATION=$to
    fb_setup
    # The history starts again with the frame on screen: the others were painted for the old size.
    if [ "$X" -ge 0 ]; then
        HIST=$X
        TOP=$X
    fi
    rm -f "$GEN_DIR/live.seq"
    LIVE_SEQ=
    REDRAW=1        # until the generator has painted the current frame for this size
    write_list
    write_view
    BAR_SIZE=$BAR_SIZE_CFG
    bar_geometry
    start_watchers || { log "flip: cannot restart the input watchers"; exit 1; }
    "$FBINK" $FBV -q -c -W GC16
    STATE=hidden
    case "$ROTATION" in UR | UD) ORIENTATION=Portrait ;; *) ORIENTATION=Landscape ;; esac
    save_settings
}

# ---- frames from the generator ----

# bin/shanshui serve paints the positions listed in $GEN_DIR/frames (see write_list) as $GEN_DIR/XXXXXXX-WxH.pgm, at
# the size in $GEN_DIR/view, and deletes the ones no longer listed. A complete redraw (the first frame, a new size after
# FLIP) can be watched: $GEN_DIR/live.pgm is the drawing so far, live.seq counts its versions.
# start_generator [SEED]: SEED, else the configured one, else the time.
start_generator() {
    rm -rf "$GEN_DIR"
    mkdir -p "$GEN_DIR" || return 1
    seed=${1:-${SEED:-$(date +%s)}}
    GEN_SEED=$seed
    write_list
    write_look
    write_view      # before serve starts: without a view it would paint the default (portrait) size first
    log "generator: seed $seed, step $STEP, hold step $HOLD_STEP, keep $KEEP, ahead $AHEAD, margin $MARGIN%, ink $INK, alpha $INK_ALPHA"
    gen_out=/dev/null
    [ -n "$LOG_ON" ] && gen_out=$LOG
    gen_nice=
    command -v nice > /dev/null 2>&1 && gen_nice="nice -n $GEN_NICE"
    $gen_nice "$SHANSHUI" serve --seed "$seed" --dir "$GEN_DIR" --margin "$MARGIN" --ink "$INK" --alpha "$INK_ALPHA" \
        --pid $$ >> "$gen_out" 2>&1 < /dev/null &
    GEN_PID=$!
}

# Stops the generator and waits for it, so it doesn't keep log.txt on /mnt/onboard open.
stop_generator() {
    if [ -n "$GEN_PID" ]; then
        kill "$GEN_PID" 2>/dev/null
        wait "$GEN_PID" 2>/dev/null
        GEN_PID=
    fi
    rm -rf "$GEN_DIR"
}

# Tells the generator the screen's size (after fb_setup). It paints the current frame again if the size changed.
write_view() {
    echo "$FB_W $FB_H" > "$GEN_DIR/view.tmp" && mv -f "$GEN_DIR/view.tmp" "$GEN_DIR/view"
}

# Tells the generator the ink's opacity factor (INK_ALPHA, from OPACITY).
write_look() {
    echo "$INK_ALPHA" > "$GEN_DIR/look.tmp" && mv -f "$GEN_DIR/look.tmp" "$GEN_DIR/look"
}

# A new opacity: like after FLIP at the same size, the generator throws its frames away and paints the frame on
# screen again, and the main loop shows it as it is drawn.
repaint_look() {
    write_look
    if [ "$X" -ge 0 ]; then
        HIST=$X
        TOP=$X
    fi
    rm -f "$GEN_DIR/live.seq"
    LIVE_SEQ=
    REDRAW=1
    write_list
}

# frame_file POS: sets F to the frame at landscape x POS painted for this screen's size. Returns 1 if there is none.
frame_file() {
    F=$(printf '%s/%07d-%sx%s.pgm' "$GEN_DIR" "$1" "$FB_W" "$FB_H")
    [ -f "$F" ]
}

# show_live [force]: the generator's drawing so far, if it changed (always with force). Non-flashing, so the picture
# grows on screen without a refresh.
show_live() {
    seq=
    { read -r seq < "$GEN_DIR/live.seq"; } 2> /dev/null     # braces: a missing file is reported before 2> applies
    [ -n "$seq" ] || return 1
    [ "$1" != force ] && [ "$seq" = "$LIVE_SEQ" ] && return 1
    LIVE_SEQ=$seq
    "$FBINK" $FBV -q -W GL16 -a -g "file=$GEN_DIR/live.pgm"
}

# ---- positions ----
# X is the landscape x (whole units) of the frame on screen, -1 before the first. HIST holds the positions shown,
# oldest first, at most KEEP; TOP is the newest. Going forward from TOP paints new positions; going back only reaches
# what HIST keeps.

# Tells the generator which positions to have ready, the most urgent first: the frame on screen after a FLIP, the next
# hold step while a finger rests on the right, the next AHEAD timer steps, then HIST for going back.
write_list() {
    l=
    [ -n "$REDRAW" ] && [ "$X" -ge 0 ] && l=$X
    [ "$HOLD_DIR" = 1 ] && [ "$TOP" -ge 0 ] && l="$l $((TOP + HOLD_STEP))"
    if [ "$TOP" -lt 0 ]; then base=$((0 - STEP)); else base=$TOP; fi
    k=1
    while [ "$k" -le "$AHEAD" ]; do
        l="$l $((base + k * STEP))"
        k=$((k + 1))
    done
    echo "$l $HIST" > "$GEN_DIR/frames.tmp" && mv -f "$GEN_DIR/frames.tmp" "$GEN_DIR/frames"
}

# show_x POS FLASH(0|1): shows the frame at POS if it is painted (returns 1 if not). Beyond TOP it becomes the newest.
show_x() {
    flash=$2
    frame_file "$1" || return 1
    X=$1
    CUR=$F
    REDRAW=
    if [ "$X" -gt "$TOP" ]; then
        TOP=$X
        set -- $HIST $X
        while [ $# -gt "$KEEP" ]; do shift; done
        HIST="$*"
        write_list
    fi
    show_frame "$CUR" "$flash"
    return 0        # not show_frame's status
}

# The kept position before / after X, in P.
hist_prev() {
    P=
    for h in $HIST; do [ "$h" -lt "$X" ] && P=$h; done
    [ -n "$P" ]
}

hist_next() {
    P=
    for h in $HIST; do
        if [ "$h" -gt "$X" ]; then P=$h; break; fi
    done
    [ -n "$P" ]
}

# step_forward DIST FLASH: through HIST if we went back, else a new position DIST beyond TOP (TARGET). Returns 1 if
# that one isn't painted yet.
step_forward() {
    next_pos "$1"
    show_x "$TARGET" "$2"
}

# next_pos DIST: the position step_forward DIST goes to, in TARGET.
next_pos() {
    if hist_next; then TARGET=$P
    elif [ "$TOP" -lt 0 ]; then TARGET=0
    else TARGET=$((TOP + $1))
    fi
}

# Every FLASH_EVERY-th frame shown by timer or tap gets a flashing refresh against ghosting (holds never do).
flash_due() {
    FL=0
    [ $((FLIPS % FLASH_EVERY)) -eq 0 ] && FL=1
}

# The timer's next frame, STEP on. If the generator isn't done with it, the main loop tries again every second.
# Only these count towards MAX_FRAMES; frames chosen by tap or hold don't shorten the run.
next_frame() {
    flash_due
    if step_forward "$STEP" "$FL"; then
        FLIPS=$((FLIPS + 1))
        if [ -n "$WAITING" ]; then log "frame at x=$X ready after waiting"; else log "timer: x=$X"; fi
        WAITING=
        COUNT=$((COUNT + 1))
        return 0
    fi
    [ -z "$WAITING" ] && log "frame at x=$TARGET not ready yet, waiting for the generator"
    WAITING=1
    return 1
}

# A tap on the left or right quarter: one kept frame back, or STEP forward (the timer keeps its schedule).
tap_step() {
    if [ "$1" -lt 0 ]; then
        if hist_prev && show_x "$P" 0; then
            log "tap: back to x=$X"
        else
            log "tap: nothing kept before x=$X"
            show_frame "$CUR" 0
        fi
    else
        flash_due
        if step_forward "$STEP" "$FL"; then
            FLIPS=$((FLIPS + 1))
            log "tap: x=$X"
        else
            log "tap: x=$TARGET not painted yet"
            show_frame "$CUR" 0
        fi
    fi
    STATE=hidden
}

# A finger resting on the left or right quarter: from 1 s on, HOLD_STEP per second (right) or one kept frame per second
# (left), never with a flashing refresh. Lifting it ends the hold; a short touch is an ordinary tap.
hold_start() {
    HOLD_DIR=$1
    HOLD_AT=$(($(date +%s) + 1))
    HOLD_DONE=
    [ "$1" = 1 ] && write_list      # have the first hold step painted already
}

hold_tick() {
    if [ "$HOLD_DIR" = 1 ]; then
        step_forward "$HOLD_STEP" 0 && HOLD_DONE=1     # not painted yet: the next tick tries again
    else
        hist_prev && show_x "$P" 0 && HOLD_DONE=1
    fi
}

hold_end() {
    HOLD_DIR=
    write_list
}

# The N cell: a new landscape from a new seed, drawn as at the start; the frames kept for going back are dropped.
new_seed() {
    stop_generator
    seed=$(date +%s)
    [ "$seed" = "$GEN_SEED" ] && seed=$((seed + 1))
    X=-1
    TOP=-1
    HIST=
    CUR=
    WAITING=
    REDRAW=
    LIVE_SEQ=
    HOLD_DIR=
    FLIPS=1
    "$FBINK" $FBV -q -c -W GC16
    start_generator "$seed" || { log "new landscape: cannot create $GEN_DIR"; exit 1; }
    STATE=hidden
    next_frame
}

# ---- power-saving (POWER_SAVE=On) ----
# Between updates the Kobo sleeps (suspend to RAM) until the RTC alarm for the next update or the power button (the
# Aura's keypad driver doesn't wake on the light button, nor do taps). ACTIVE=1: woken by the user (or just started); the light is at the user's level (FL_ACTIVE) and the
# clock black; it stays awake until AWAKE_SECONDS after the last of: a tap or button, the bar or menu closing, a drawing
# finishing (busy keeps pushing AWAKE_UNTIL). ACTIVE=0: woken by the alarm; the light stays off, the clock is grey
# (CLOCK_DIM), and it sleeps again as soon as the update is on screen.

# True while something is going on that sleeping would cut short: the bar or menu, a hold, a drawing.
busy() {
    [ "$STATE" != hidden ] || [ -n "$HOLD_DIR" ] || [ -n "$REDRAW" ] || [ -n "$WAITING" ]
}

can_sleep() {
    [ "$POWER_SAVE" = On ] && [ "$NOW" -ge "$AWAKE_UNTIL" ] && [ "$NOW" -ge "$SLEEP_RETRY_AT" ] || return 1
    busy && return 1
    wake_target
    [ $((WAKE_T - NOW)) -ge 6 ] || return 1         # going to sleep takes 3-4 s; stay awake for a shorter wait
    # Scroll: the next update's frame must be painted already, so the wake-up only has to show it.
    if [ "$ANIMATION" = Scroll ]; then
        next_pos "$STEP"
        frame_file "$TARGET" || return 1
    fi
    return 0
}

# WAKE_T: when to wake up: the next update, or the timeout if it comes first (at most 65000 s ahead: the Aura's RTC
# can't take alarms more than 18 h ahead).
wake_target() {
    WAKE_T=$NEXT_AT
    [ "$TIMEOUT_S" -gt 0 ] && [ $((START + TIMEOUT_S)) -lt "$WAKE_T" ] && WAKE_T=$((START + TIMEOUT_S))
    [ $((WAKE_T - NOW)) -gt 65000 ] && WAKE_T=$((NOW + 65000))
    return 0
}

clock_color() {
    if [ "$POWER_SAVE" = On ] && [ "$ACTIVE" != 1 ]; then echo "$CLOCK_DIM"; else echo BLACK; fi
}

# wake_active [L]: the user is here (a tap or a button): light back to their level (with L, the light button: on,
# even if it was off), clock black, awake for AWAKE_SECONDS more.
wake_active() {
    WAKE_BY=
    AWAKE_UNTIL=$(($(date +%s) + AWAKE_SECONDS))
    [ "$ACTIVE" = 1 ] && return 0
    ACTIVE=1
    lvl=${FL_ACTIVE:-0}
    if [ "$1" = L ] && [ "$lvl" -eq 0 ]; then
        lvl=${FL_LAST:-$((FL_MAX / 2))}
        [ "$lvl" -gt 0 ] 2>/dev/null || lvl=$((FL_MAX / 2))
    fi
    [ "$FL_MODE" != none ] && [ "$lvl" != "${FL_LEVEL:-0}" ] && set_frontlight "$lvl"
    log "awake (light $lvl)"
    [ "$STATE" = hidden ] && draw_clock
    return 0
}

# go_sleep: light off, clock grey, Wi-Fi off (unless KEEP_WIFI=1), then suspend until the next update. Woken early,
# it was a button: the bar is shown, and the button's own event sets the light.
go_sleep() {
    if [ "$ACTIVE" = 1 ]; then
        FL_ACTIVE=${FL_LEVEL:-0}
        [ "$FL_ACTIVE" -gt 0 ] && FL_LAST=$FL_ACTIVE
    fi
    ACTIVE=0
    [ "$FL_MODE" != none ] && [ "${FL_LEVEL:-0}" -gt 0 ] && set_frontlight 0
    if [ "$KEEP_WIFI" != 1 ] && [ -z "$WIFI_OFF" ]; then
        wifi_teardown
        WIFI_OFF=1
    fi
    # Let the screen updates finish before suspend_until flags the subsystems for sleep.
    draw_clock wait
    msleep 1000
    NOW=$(date +%s)
    wake_target
    t=$WAKE_T
    # Too close now (Wi-Fi's teardown can take seconds): stay awake; the main loop does the update or the timeout.
    [ $((t - NOW)) -ge 4 ] || return
    if ! suspend_until "$t"; then
        SLEEP_RETRY_AT=$(($(date +%s) + 10))
        return
    fi
    NOW=$(date +%s)
    # The alarm comes within a second or two of t; clearly earlier, it was the power button. Slightly early, the main
    # loop just waits for the update (it never sleeps with less than 6 s to go).
    if [ "$NOW" -ge $((t - 10)) ]; then
        log "woke up by the alarm ($((NOW - t)) s)"
        return
    fi
    # Woken early: the power button. The bar comes at once; the light follows with the button's own event (a touch or
    # the light button may come first and decide instead; see the main loop), or WAKE_BY after 3 s without one.
    log "woke up early"
    WAKE_BY=$((NOW + 3))
    AWAKE_UNTIL=$((NOW + AWAKE_SECONDS))
    if [ "$STATE" = hidden ]; then
        draw_bar
        STATE=bar
        BAR_UNTIL=$(($(date +%s) + BAR_SECONDS))
    fi
}

# suspend_until T: suspend to RAM with the RTC alarm at T (seconds since the epoch), as KOReader and Nickel do. Returns
# after the wake-up, or 1 at once if the kernel refused.
# The alarm goes through bin/shanshui alarm (the /dev/rtc0 ioctl): the Aura's pmic_rtc has no sysfs wakealarm.
suspend_until() {
    # Relative to the RTC's own time: set from the system clock, the alarm went off seconds early or late (the two
    # clocks drift apart), and once early before the timeout, which then slept until a button press.
    if ! out=$("$SHANSHUI" alarm "+$(($1 - $(date +%s)))"); then
        log "suspend: cannot set the alarm: $out"
        return 1
    fi
    log "suspend: $(echo "$out" | tr '\n' ',')"
    if ! echo 1 > /sys/power/state-extended; then
        log "suspend: the kernel refused state-extended"
        return 1
    fi
    sleep 2             # KOReader: "things go awry" without a pause between the two writes
    log "suspend: sleeping $(($1 - $(date +%s))) s"
    sync
    if ! echo mem > /sys/power/state; then
        echo 0 > /sys/power/state-extended
        log "suspend: the kernel refused (mem), trying again in 10 s"
        return 1
    fi
    echo 0 > /sys/power/state-extended
    msleep 100
    "$SHANSHUI" alarm off > /dev/null
    return 0
}

cleanup() {
    [ -n "$CLEANED" ] && return
    CLEANED=1
    trap - EXIT
    trap : INT TERM    # a no-op handler, not 'ignore': ignored signals would be inherited by the Nickel we start below
    log "cleanup: start"
    touch "$CLEANUP_MARK"
    stop_watchers
    stop_generator
    exec 4<&-               # the FIFO, so Nickel doesn't inherit it
    rm -f "$FIFO"
    if [ -n "$NICKEL_STOPPED" ]; then
        pwr_record end
        # leave the light as it was when we started
        { [ "$FL_MODE" = ioctl ] || [ "$FL_MODE" = sysfs ]; } && [ -n "$FL_START" ] && [ "$FL_LEVEL" != "$FL_START" ] && set_frontlight "$FL_START"
        log "cleanup: restoring framebuffer"
        fb_restore
        "$FBINK" -q -c -m -M -W GC16 "${EXIT_MSG:-Returning to Kobo...}"
        log "cleanup: starting Nickel"
        nickel_start
        msleep 3000
        log_procs "after restarting Nickel"
    fi
    touch "$DONE_MARK"
    rm -f "$PIDFILE"
    log "finished after $COUNT frames"
}

# ---- probe / debug ---------------------------------------------------------

if [ "$CMD" = probe ]; then
    log "probe: firmware $(cut -d, -f3 /mnt/onboard/.kobo/version 2>/dev/null)"
    log "PLATFORM=$PLATFORM WIFI_MODULE=$WIFI_MODULE INTERFACE=$INTERFACE"
    for t in od dd awk sed killall pkill mkfifo usleep date wc cat; do
        if command -v "$t" > /dev/null 2>&1; then log "have $t"; else log "MISSING $t"; fi
    done
    if read_timeout_works; then log "read -t works"; else log "MISSING working read -t"; fi
    log "--- /proc/bus/input/devices"
    cat /proc/bus/input/devices
    find_input_devices
    log "touch=$TOUCH_DEV keys=$KEY_DEV"
    log "--- fbink -e"
    "$FBINK" -q -e
    log "fbdepth: bpp $("$FBDEPTH" -q -g) rotation $("$FBDEPTH" -q -o) canonical $("$FBDEPTH" -q -c)"
    find_frontlight
    find_battery
    for d in /sys/class/backlight/*; do log "backlight $d: brightness $(cat "$d/brightness" 2>/dev/null) max $(cat "$d/max_brightness" 2>/dev/null)"; done
    log "env: NICKEL_HOME=${NICKEL_HOME:-<unset>} LANG=${LANG:-<unset>} DBUS=${DBUS_SESSION_BUS_ADDRESS:-<unset>}"
    log "Nickel FrontLight settings: $(grep -i 'FrontLight' "$KOBO_CONF" 2>/dev/null | tr '\n' ' ')"
    log "/dev/ntx_io: $(ls -l /dev/ntx_io 2>&1)"
    # For power-saving: suspend states, the RTC alarm, the CPU governor, Wi-Fi.
    for f in /sys/power/state /sys/power/state-extended /sys/power/wakeup_count /sys/class/rtc/rtc0/name         /sys/class/rtc/rtc0/wakealarm /sys/class/rtc/rtc0/since_epoch         /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor /sys/devices/system/cpu/cpu0/cpufreq/scaling_available_governors         /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq /sys/devices/system/cpu/cpu0/cpufreq/scaling_available_frequencies; do
        log "$f: $(cat "$f" 2>&1 | tr '
' ' ')"
    done
    log "bin/shanshui alarm: $("$SHANSHUI" alarm 2>&1 | tr '\n' ' ')"
    log "date +%s: $(date +%s), WIFI_MODULE=${WIFI_MODULE:-<unset>} loaded: $(grep -c "^${WIFI_MODULE:-none} " /proc/modules)"
    exit 0
fi

if [ "$CMD" = debug ]; then
    find_input_devices
    log "debug: touch=$TOUCH_DEV keys=$KEY_DEV rotation=$ROTATION, $DEBUG_SECONDS s. Tap the corners."
    trap 'stop_watchers; rm -f "$FIFO"' EXIT
    start_watchers || { log "cannot create $FIFO"; exit 1; }
    end=$(($(date +%s) + DEBUG_SECONDS))
    while [ "$(date +%s)" -lt "$end" ]; do
        read -t 1 -r kind fx fy rx ry <&4 || continue
        log "debug: $kind fb=$fx,$fy raw=$rx,$ry"
    done
    exit 0
fi

# ---- the viewer ------------------------------------------------------------

if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
    log "already running"
    "$FBINK" -q -W DU -y 1 -m "Shan Shui is already starting, please wait..."
    exit 0
fi
echo $$ > "$PIDFILE"
rm -f "$STOP"

# Everything below must work before Nickel is stopped, otherwise the screen would be left without a UI.
for t in killall pkill mkfifo dd sed wc; do
    command -v "$t" > /dev/null 2>&1 || { log "missing $t, not starting"; rm -f "$PIDFILE"; exit 1; }
done
[ -x "$FBINK" ] && [ -x "$FBDEPTH" ] || { log "fbink/fbdepth not executable, not starting"; rm -f "$PIDFILE"; exit 1; }
# The generator must work on this Kobo: its libm, PRNG and memory checks, quietly.
"$SHANSHUI" selftest -q || { log "bin/shanshui selftest failed, not starting"; rm -f "$PIDFILE"; exit 1; }
read_timeout_works || { log "read -t doesn't work in this sh, not starting"; rm -f "$PIDFILE" "$FIFO"; exit 1; }
find_input_devices
[ -r "$TOUCH_DEV" ] && [ -r "$KEY_DEV" ] || { log "cannot read $TOUCH_DEV / $KEY_DEV, not starting"; rm -f "$PIDFILE" "$FIFO"; exit 1; }

# FLIP switches between UR and this landscape rotation (the configured one, if it is a landscape one).
case "$ROTATION" in CW | CCW) LANDSCAPE_ROT=$ROTATION ;; *) LANDSCAPE_ROT=CW ;; esac
BAR_SIZE_CFG=$BAR_SIZE
NEXT_AT=
GEN_PID=
load_settings
check_settings

log "start: update $UPDATE, timeout $TIMEOUT, animation $ANIMATION, opacity $OPACITY, clock $CLOCK, power-saving $POWER_SAVE, rotation $ROTATION, max frames $MAX_FRAMES (0 = no cap), touch=$TOUCH_DEV keys=$KEY_DEV"
trap cleanup EXIT
trap 'exit 1' INT TERM
trap : HUP           # no-op handler rather than 'ignore', so nothing we start inherits an ignored SIGHUP

# Nickel needs a few variables from its own environment when it is restarted. Normally we inherit them from it
# (NickelMenu spawns us); if not, take them from the running Nickel, as KOReader does.
log "env: NICKEL_HOME=${NICKEL_HOME:-<unset>} LANG=${LANG:-<unset>} WIFI_MODULE=${WIFI_MODULE:-<unset>} INTERFACE=${INTERFACE:-<unset>}"
# Started from a shell (ssh, telnet) instead of NickelMenu, PLATFORM, PRODUCT and the boot variables are missing too,
# and a Nickel restarted without them hangs after "Returning to Kobo...".
if { [ -z "$NICKEL_HOME" ] || [ -z "$PLATFORM" ]; } && pkill -0 nickel 2>/dev/null; then
    export $(tr '\0' '\n' < "/proc/$(pidof -s nickel)/environ" | grep -s -E -e '^(DBUS_SESSION_BUS_ADDRESS|NICKEL_HOME|WIFI_MODULE|LANG|INTERFACE|PLATFORM|PRODUCT|RUNLEVEL|UBOOT_MMC|UBOOT_RECOVERY|boot_port|hwcfg_p|hwcfg_sz|waveform_p|waveform_sz|prevlevel|runlevel)=')
    log "env from Nickel: NICKEL_HOME=${NICKEL_HOME:-<unset>} LANG=${LANG:-<unset>}"
fi

COUNT=0
FLIPS=1         # no flashing refresh for the first frame: it builds up on screen without one
X=-1
TOP=-1
HIST=
HOLD_DIR=
WAITING=
GEN_PID=
CUR=
STATE=hidden
FL_LAST=
ACTIVE=1            # power-saving: woken by the user (see go_sleep)
AWAKE_UNTIL=0
WAKE_BY=
SLEEP_RETRY_AT=0
WIFI_OFF=
find_frontlight
FL_START=$FL_LEVEL
find_battery
if battery_low; then
    log "battery at ${BAT_PCT}%, not starting"
    "$FBINK" -q -W DU -y 1 -m "Shan Shui: battery low (${BAT_PCT}%), please charge"
    exit 0
fi
fb_save
start_watchdog
log_procs "before stopping Nickel"
LIVE_SEQ=
REDRAW=
"$FBINK" -q -W DU -y 1 -m "Starting Shan Shui..."
nickel_stop || { "$FBINK" -q -W DU -y 1 -m "Shan Shui: Nickel did not exit, not starting"; exit 1; }
NICKEL_STOPPED=1
fb_setup
# Only now, with the screen's size known: started earlier, it painted the first frame at the default (portrait) size,
# which left the right side white in landscape until it was painted again.
start_generator || { log "cannot create $GEN_DIR"; exit 1; }
bar_geometry
start_watchers || exit 1

# Nickel's last screen to white, quickly and without a flash. The drawing covers only FB_W x FB_H: in landscape (CW,
# drawn with -V) the 10 columns past it kept Nickel's screen.
"$FBINK" $FBV -q -k -W DU -B WHITE
show_live force     # the drawing so far, if any; the main loop shows it growing until the first frame is done
next_frame
next_update_at
NOW=$(date +%s)
START=$NOW
if [ -n "$PWR_LOG" ]; then
    echo "# $(date '+%Y-%m-%d %H:%M:%S'): update $UPDATE, timeout $TIMEOUT, animation $ANIMATION, clock $CLOCK, power-saving $POWER_SAVE, light $FL_LEVEL" >> "$PWR_LOG"
    echo "time,seconds,event,battery,status,light" >> "$PWR_LOG"
    pwr_record start
fi
BAT_NEXT=$((NOW + BATTERY_CHECK))
CLOCK_NEXT=$((NOW - NOW % 60 + 60))

while :; do
    [ -f "$STOP" ] && break
    NOW=$(date +%s)
    # On the full minute: refresh the bar's info row if it is shown, else the clock (if on).
    if [ "$NOW" -ge "$CLOCK_NEXT" ]; then
        CLOCK_NEXT=$((NOW - NOW % 60 + 60))
        if [ "$STATE" != hidden ]; then draw_info; else draw_clock; fi
    fi
    if [ "$TIMEOUT_S" -gt 0 ] && [ "$NOW" -ge $((START + TIMEOUT_S)) ]; then
        log "timeout ($TIMEOUT), returning to Nickel"
        EXIT_MSG="Shan Shui ran for $TIMEOUT. Returning to Kobo..."
        break
    fi
    if [ "$NOW" -ge "$BAT_NEXT" ]; then
        BAT_NEXT=$((NOW + BATTERY_CHECK))
        if battery_low; then
            log "battery at ${BAT_PCT}% (${BAT_STATUS:-?}), returning to Nickel"
            EXIT_MSG="Battery low (${BAT_PCT}%). Returning to Kobo..."
            break
        fi
    fi
    if [ "$STATE" = hidden ] && [ -n "$REDRAW" ]; then
        if frame_file "$X"; then            # the current frame, painted for the new size
            CUR=$F
            REDRAW=
            show_frame "$CUR" 0
        else
            show_live
        fi
    elif [ "$STATE" = hidden ] && [ -n "$WAITING" ] && [ "$X" -lt 0 ]; then
        show_live                           # the first frame, growing
    fi
    if [ -n "$HOLD_DIR" ] && [ "$NOW" -ge "$HOLD_AT" ]; then
        hold_tick
        HOLD_AT=$((NOW + 1))
    fi
    if [ "$STATE" = bar ]; then
        [ "$NOW" -ge "$BAR_UNTIL" ] && hide_bar
    elif [ "$STATE" = menu ]; then
        [ "$NOW" -ge "$MENU_UNTIL" ] && hide_bar
    elif [ -n "$WAITING" ] || [ "$NOW" -ge "$NEXT_AT" ]; then
        [ -z "$WAITING" ] && pwr_record update     # once per update, not for the retries while a frame is painted
        [ "$MAX_FRAMES" -gt 0 ] && [ "$COUNT" -ge "$MAX_FRAMES" ] && break
        if [ "$ANIMATION" = Redraw ] && [ -z "$WAITING" ]; then
            log "timer: new landscape"
            new_seed            # drawn live; its first frame counts as this update
            next_update_at
        else
            next_frame && next_update_at
        fi
    fi
    if [ "$POWER_SAVE" = On ]; then
        [ -n "$WAKE_BY" ] && [ "$NOW" -ge "$WAKE_BY" ] && wake_active
        [ "$ACTIVE" = 1 ] && busy && AWAKE_UNTIL=$((NOW + AWAKE_SECONDS))
        if can_sleep; then
            go_sleep
            continue
        fi
    fi

    kind=
    read -t 1 -r kind fx fy rx ry <&4 || continue
    case "$kind" in
        P)
            # "P <ms held>": held POWER_HOLD_MS or longer leaves, a short press shows the bar.
            if [ "${fx:-0}" -ge "$POWER_HOLD_MS" ] 2>/dev/null; then
                log "power button held ${fx} ms: exit"
                break
            fi
            log "power button (${fx:-?} ms)"
            wake_active
            if [ "$STATE" = hidden ]; then
                draw_bar
                STATE=bar
                BAR_SHOWN=$(date +%s)
                BAR_UNTIL=$((BAR_SHOWN + BAR_SECONDS))
            fi
            ;;
        L)
            log "light button"
            [ "$ACTIVE" = 1 ] && toggle_frontlight      # else wake_active turns it on
            wake_active L
            [ "$STATE" != hidden ] && bar_used
            ;;
        D)
            wake_active
            # A finger down on the left or right quarter may become a hold (see hold_start).
            if [ "$STATE" = hidden ] && [ "$fx" -ge 0 ] && [ "$X" -ge 0 ]; then
                if [ "$fx" -lt "$NAV_X0" ]; then hold_start -1
                elif [ "$fx" -ge "$NAV_X1" ]; then hold_start 1
                fi
            fi
            ;;
        T)
            wake_active
            if [ -n "$HOLD_DIR" ]; then
                held=$HOLD_DONE
                hold_end
                if [ -n "$held" ]; then     # the lift after a hold, not a tap
                    log "hold: to x=$X"
                    continue
                fi
            fi
            if [ "$STATE" = bar ] && [ "$TAP_ON" = down ] && [ "$(date +%s)" -le "$BAR_SHOWN" ]; then
                :   # TAP_ON=down only: the same finger still resting on the screen, not a new tap
            elif [ "$STATE" = menu ] && [ "$fy" -ge "$MENU_Y0" ]; then
                if [ "$fy" -lt "$MENU_Y1" ] && [ "$fx" -ge 0 ]; then
                    menu_tap "$fx" "$fy"
                else
                    log "menu closed (tap below it)"
                    close_menu
                fi
            elif [ "$STATE" = hidden ] || [ "$fy" -gt "$HIT_Y1" ]; then
                # Not on the bar (the bar's own cells win while it is shown, X included).
                if [ "$fx" -ge 0 ] && [ "$fx" -lt "$NAV_X0" ]; then
                    tap_step -1
                elif [ "$fx" -ge "$NAV_X1" ]; then
                    tap_step 1
                elif [ "$STATE" = hidden ]; then
                    log "bar shown (tap at $fx,$fy)"
                    draw_bar
                    STATE=bar
                    BAR_SHOWN=$(date +%s)
                    BAR_UNTIL=$((BAR_SHOWN + BAR_SECONDS))
                else
                    hide_bar                              # tap in the middle, below the bar
                fi
            elif [ "$fx" -lt 0 ]; then
                log "exit (tap, no coordinates)"
                break
            elif [ "$fx" -ge "$HIT_X0" ]; then
                log "bar: X (exit)"
                break
            elif [ "$fx" -lt "$MINUS_X1" ]; then
                log "bar: -"
                step_frontlight -1
                bar_used
            elif [ "$fx" -lt "$LEVEL_X1" ]; then
                log "bar: light toggle"
                toggle_frontlight
                bar_used
            elif [ "$fx" -lt "$PLUS_X1" ]; then
                log "bar: +"
                step_frontlight 1
                bar_used
            elif [ "$fx" -lt "$MENU_X0" ] || [ "$fx" -ge "$MENU_X1" ]; then
                log "bar: tap between the controls at $fx, ignored"
                bar_used
            elif [ "$STATE" = menu ]; then
                log "bar: menu closed"
                close_menu
            else
                log "bar: menu"
                open_menu
            fi
            ;;
    esac
done
