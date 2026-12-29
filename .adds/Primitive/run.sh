#!/bin/sh
# Primitive viewer for the Kobo Aura (N514). Started from NickelMenu. A photo from images/ is redrawn on screen one grey
# triangle at a time (after fogleman/primitive) by bin/primitive, which finds each triangle one step ahead of the screen.
#   run.sh [log]          stop Nickel, draw the images, then give the screen back to Nickel; "log" writes log.txt (off
#                         by default; probe and debug always log)
#   run.sh stop           ask a running viewer to stop
#   run.sh probe          log what this Kobo offers (busybox tools, input devices, framebuffer); changes nothing
#   run.sh debug [SECS]   log raw and mapped taps for SECS seconds (default 60) with Nickel still running
# While the viewer runs: tap the screen to show the bar at the top (gone after BAR_SECONDS): a small row with the time
# and battery, and the controls "- 47+   MENU   X": - and + change the light, the number toggles it on and off, MENU
# opens the menu below the bar (Next, Flip, and the settings: time per triangle, triangles, keep image, timeout, clock,
# power-saving), X or holding the power button for POWER_HOLD_MS leaves; a short press shows the bar. Settings are in
# config.sh and settings.ini.
BASE=${BASE:-/mnt/onboard/.adds/Primitive}
FBDEPTH="$BASE/bin/fbdepth"
FRONTLIGHT="$BASE/bin/frontlight"
PRIMITIVE="$BASE/bin/primitive"
IMAGE_DIR="$BASE/images"
GEN_DIR="/tmp/primitive"    # the generator's files (tmpfs): NNNN.pgm (whole screen), NNNN-X-Y.pgm (one triangle), view, shown
IMAGES="/tmp/primitive.images"  # the readable images: "W H path", in alphabetical order
LOG="$BASE/log.txt"
STOP="$BASE/stop"
FIFO="/tmp/primitive.fifo"
PIDFILE="/tmp/primitive.pid"
CLEANUP_MARK="/tmp/primitive.cleanup"
DONE_MARK="/tmp/primitive.done"

export LD_LIBRARY_PATH="$BASE/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

# Writes to log.txt only with LOG_ON (the "log" parameter); always returns 0.
log() { [ -z "$LOG_ON" ] || echo "$(date): $*" >> "$LOG"; }
LOG_ON=
if [ "$1" = log ]; then
    LOG_ON=1
    shift
fi

# The settings the menu changes. Their values come from config.sh, then settings.ini (written by the menu); a setting
# already in the environment wins over both (for tests).
SETTINGS="TRI_TIME TRIANGLES KEEP_IMAGE DITHER TIMEOUT CLOCK POWER_SAVE ORIENTATION IMAGE_ORDER"
TRI_TIME_VALUES="fast 1s 5s 10s 15s 30s 1min 2min 5min 10min 30min"
TRIANGLES_VALUES="30 60 120 180 240 300 360 420"
KEEP_IMAGE_VALUES="10min 30min 1h 2h 4h 12h 24h"
TIMEOUT_VALUES="1h 2h 4h 12h 24h 7d 30d inf"
CLOCK_VALUES="Off On"
POWER_SAVE_VALUES="Off On"
DITHER_VALUES="Off On"
ORIENTATION_VALUES="Portrait Landscape"
IMAGE_ORDER_VALUES="Alphabetical Random Date"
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
    *) echo "usage: run.sh [log] | stop | probe | debug [SECS]" >&2; exit 2 ;;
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
# none (VALUE is the first / last, or not in LIST). A duration that isn't in LIST (TRI_TIME, KEEP_IMAGE or TIMEOUT from
# the environment, e.g. 3min) steps to the nearest shorter / longer one.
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
    case "$1" in [1-9]*min | [1-9]*s | [1-9]*h | [1-9]*d) return 0 ;; esac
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

# to_seconds 30s|15min|1h|7d|fast|inf: seconds (fast and inf = 0).
to_seconds() {
    case "$1" in
        *min) echo $((${1%min} * 60)) ;;
        *s) echo $((${1%s})) ;;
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
        echo "[Primitive]"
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
# what the viewer uses from them: INTERVAL, KEEP_S, TIMEOUT_S, ROTATION.
check_settings() {
    for k in $SETTINGS; do
        eval "v=\$$k"
        [ "$k" = ORIENTATION ] && [ -z "$v" ] && continue      # empty: from ROTATION
        setting_ok "$k" "$v" && continue
        # For tests, durations from the environment may be any number of seconds, minutes, hours or days.
        case " $ENV_SET :$k:$v" in
            *" $k "*:TRI_TIME:[1-9]*s | *" $k "*:TRI_TIME:[1-9]*min | *" $k "*:KEEP_IMAGE:[1-9]*s | \
            *" $k "*:KEEP_IMAGE:[1-9]*min | *" $k "*:KEEP_IMAGE:[1-9]*[hd] | *" $k "*:TIMEOUT:[1-9]*min | \
            *" $k "*:TIMEOUT:[1-9]*[hd])
                case "${v%[smhd]*}" in *[!0-9]*) ;; *) log "settings: $k=$v from the environment"; continue ;; esac ;;
        esac
        case "$k" in
            TRI_TIME) d=10s ;;
            TRIANGLES) d=120 ;;
            KEEP_IMAGE) d=4h ;;
            TIMEOUT) d=inf ;;
            ORIENTATION) d=Portrait ;;
            IMAGE_ORDER) d=Alphabetical ;;
            *) d=Off ;;
        esac
        log "settings: $k='$v' is not one of: $list; using $d"
        eval "$k=\$d"
    done
    for k in TRI_TIME KEEP_IMAGE TIMEOUT; do apply_setting "$k"; done
    case "$ORIENTATION" in
        Portrait) ROTATION=UR ;;
        Landscape) ROTATION=$LANDSCAPE_ROT ;;
        *) case "$ROTATION" in UR | UD) ORIENTATION=Portrait ;; *) ORIENTATION=Landscape ;; esac ;;
    esac
}

# apply_setting KEY: makes a changed setting take effect. TRIANGLES applies to the next image (start_image).
apply_setting() {
    case "$1" in
        TRI_TIME)
            INTERVAL=$(to_seconds "$TRI_TIME")
            [ -n "$NEXT_AT" ] && next_update_at
            ;;
        KEEP_IMAGE)
            KEEP_S=$(to_seconds "$KEEP_IMAGE")
            [ "$PHASE" = keep ] && KEEP_UNTIL=$((DRAWN_AT + KEEP_S))
            ;;
        TIMEOUT) TIMEOUT_S=$(to_seconds "$TIMEOUT") ;;
        DITHER) [ -d "$GEN_DIR" ] && write_dither ;;     # from the generator's next step on
    esac
}

# Sets NEXT_AT, the time for the next triangle: the next multiple of INTERVAL counted from local midnight, so 15s gives
# 13:00:00, 13:00:15 ... (date +%s is UTC; the hours and minutes are local). fast (INTERVAL 0): now.
next_update_at() {
    set -- $(date '+%s %H %M %S')
    if [ "$INTERVAL" -le 0 ]; then
        NEXT_AT=$1
        return
    fi
    sod=$(((1$2 - 100) * 3600 + (1$3 - 100) * 60 + 1$4 - 100))
    NEXT_AT=$(($1 - sod % INTERVAL + INTERVAL))
}

# draw_clock: draws the clock if it is on: the time right on the picture, without a box. First the picture under the
# clock (cut out of CUR by bin/primitive clockbg) takes the previous time away, then the time goes on it, refreshed
# together. clockbg also gives the mean grey of that part of the picture (one of the panel's 16 greys), from which
# clock_colors picks the time's colour (CLOCK_LVL: the grey it went by). While an image is drawn that is the grey of
# its background, measured once when it is shown (DRAW_LVL), so the colour stays the same while triangles come and go;
# once it is finished, the picture's grey at every redraw. Not before an image's background is on screen: it comes
# with it. Drawn with GL16 (greys, no flash on white). draw_clock wait: returns when the screen update is done (fbink
# -w). Always returns 0.
draw_clock() {
    [ "$CLOCK" = On ] || return 0
    [ -n "$CUR" ] || return 0
    box="$GEN_DIR/clock.pgm"
    CLOCK_LVL=15
    if lum=$("$PRIMITIVE" clockbg "$CUR" 0 0 $((7 * glyphWidth * INFO_SIZE)) "$INFO_H" "$box"); then
        CLOCK_LVL=$(((lum + 8) / 17))
        "$FBINK" $FBV -q -b -a -g "file=$box"
    fi
    if [ "$PHASE" = draw ]; then
        [ -n "$DRAW_LVL" ] || DRAW_LVL=$CLOCK_LVL
        CLOCK_LVL=$DRAW_LVL
    fi
    clock_colors "$CLOCK_LVL"
    CLOCK_TXT=" $(date +%H:%M) "
    "$FBINK" $FBV -q ${1:+-w} -W GL16 -O -y 0 -x 0 -S "$INFO_SIZE" -C "$CLOCK_FG" "$CLOCK_TXT"
    return 0
}

# clock_text X Y: after a triangle whose box starts at X,Y while an image is drawn: if it reaches into the clock (at
# the top left), the time again on top of it, in the colour it had. If the minute has changed since the clock was last
# drawn (CLOCK_TXT), the whole clock instead (draw_clock: the picture under it, from CUR, which has the triangle, takes
# the old time away first).
clock_text() {
    [ "$CLOCK" = On ] && [ "$STATE" = hidden ] && [ -n "$CLOCK_TXT" ] || return 0
    [ "$1" -lt $((7 * glyphWidth * INFO_SIZE)) ] && [ "$2" -lt "$INFO_H" ] || return 0
    if [ " $(date +%H:%M) " != "$CLOCK_TXT" ]; then
        draw_clock
        return 0
    fi
    clock_colors "$CLOCK_LVL"
    "$FBINK" $FBV -q -W GL16 -O -y 0 -x 0 -S "$INFO_SIZE" -C "$CLOCK_FG" "$CLOCK_TXT"
}

# gray_name L: fbink's name of grey level L (0 black - 15 white).
gray_name() {
    case "$1" in
        0) echo BLACK ;;
        15) echo WHITE ;;
        *) printf 'GRAY%X\n' "$1" ;;
    esac
}

# clock_colors L: sets CLOCK_FG, the time's colour on a picture of grey level L (0-15). While the Kobo sleeps
# (power-saving) it is CLOCK_DIM_PCT % of the way from the picture's grey to black (a light picture, L >= 8) or to
# white (a dark one); awake it is black on a light picture, white on a dark one.
clock_colors() {
    bg=$1
    if [ "$POWER_SAVE" = On ] && [ "$ACTIVE" != 1 ]; then
        if [ "$bg" -ge 8 ]; then fg=$((bg * (100 - CLOCK_DIM_PCT) / 100))
        else fg=$((bg + (15 - bg) * CLOCK_DIM_PCT / 100))
        fi
    elif [ "$bg" -ge 8 ]; then
        fg=0
    else
        fg=15
    fi
    CLOCK_FG=$(gray_name "$fg")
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
    log "screen $ROTATION: ${screenWidth}x${screenHeight}, view ${FB_W}x${FB_H} at ${viewHoriOrigin:-0},${viewVertOrigin:-0}, glyph ${glyphWidth}x${glyphHeight}"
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
    menu_geometry
}

# The menu: a black panel right below the controls row, font MENU_SIZE. A blank line on top, then per item its line
# and a blank line; an item's hit area is its two lines, centred on its text. A setting's line is its label on the
# left and its value on the right, "< 15min >", without "<" at the first value and ">" at the last.
MENU_ITEMS="next flip TRI_TIME TRIANGLES KEEP_IMAGE DITHER TIMEOUT CLOCK POWER_SAVE"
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

show_bar() {
    draw_bar
    STATE=bar
    BAR_SHOWN=$(date +%s)
    BAR_UNTIL=$((BAR_SHOWN + BAR_SECONDS))
}

# Back to the picture (the whole screen; white if the image's background isn't there yet).
hide_bar() {
    show_frame "$CUR" 0 || "$FBINK" $FBV -q -W DU -B WHITE -k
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
        next) ROW_TXT=" Next" ;;
        flip) ROW_TXT=" Flip" ;;
        *)
            # Labels: at most 11 characters next to a 5-character value in portrait (23 columns).
            case "$1" in
                TRI_TIME) label="Draw every:" ;;
                TRIANGLES) label="Triangles:" ;;
                KEEP_IMAGE) label="Keep image:" ;;
                DITHER) label="Dither:" ;;
                TIMEOUT) label="Timeout:" ;;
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

# Flip is greyed out when there is no image for the other orientation.
draw_menu_row() {
    menu_row_text "$1"
    color=WHITE
    [ "$ROW_ITEM" = flip ] && [ "$(image_count "$(other_orientation)")" -eq 0 ] && color=GRAY8
    "$FBINK" $FBV -q -W DU -y 0 -Y $((MENU_DY0 + (2 * $1 + 1) * MENU_GH)) -x 0 -S "$MENU_SIZE" -C "$color" -B BLACK -- "$ROW_TXT"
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

# Back to the bar alone: what is under the menu (the picture, or white before the image's background is there), then
# the bar again.
close_menu() {
    show_frame "$CUR" 0 || "$FBINK" $FBV -q -W DU -B WHITE -k "top=$MENU_DY0,left=0,width=$FB_W,height=$MENU_DH"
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
        next)
            log "menu: next image"
            "$FBINK" $FBV -q -k -W DU -B WHITE     # quickly white; the background brings the full refresh
            STATE=hidden
            next_image || EXIT_NOW=1
            return
            ;;
        flip)
            if [ "$(image_count "$(other_orientation)")" -eq 0 ]; then
                log "menu: flip, but there are no $(other_orientation) images"
                return 0
            fi
            log "menu: flip"
            flip || EXIT_NOW=1
            return
            ;;
    esac
    key=$ROW_ITEM
    col=$((($1 - VIEW_X) / MENU_GW))
    [ "$col" -ge $((FIELD_C0 - 2)) ] || return 0
    eval "val=\$$key; list=\$${key}_VALUES"
    if [ "$col" -lt $(((FIELD_C0 + FIELD_C1) / 2)) ]; then list_prev "$list" "$val" || return 0
    else list_next "$list" "$val" || return 0
    fi
    eval "$key=\$L_VAL"
    log "menu: $key $val -> $L_VAL"
    save_settings
    apply_setting "$key"
    draw_menu_row "$row"
}

# show_frame FILE FLASH(0|1): the whole screen from FILE, then the clock (CLOCK=On) on top. Returns 1 if there is no
# such file.
show_frame() {
    [ -n "$1" ] && [ -f "$1" ] || return 1
    opts="$FBV -q -W GC16 -a"
    [ "$2" = 1 ] && opts="$opts -f"
    "$FBINK" $opts -g "file=$1"
    draw_clock
    return 0
}

other_orientation() {
    if [ "$ORIENTATION" = Portrait ]; then echo Landscape; else echo Portrait; fi
}

# Switches between portrait (UR) and landscape (LANDSCAPE_ROT) and starts the next image of that orientation. The
# touch mapping depends on the rotation, so the input watchers are restarted. Returns 1 if no image could be started.
flip() {
    case "$ROTATION" in
        UR | UD) to=$LANDSCAPE_ROT; ORIENTATION=Landscape ;;
        *) to=UR; ORIENTATION=Portrait ;;
    esac
    stop_watchers
    exec 4<&-
    ROTATION=$to
    fb_setup
    BAR_SIZE=$BAR_SIZE_CFG
    bar_geometry
    start_watchers || { log "flip: cannot restart the input watchers"; exit 1; }
    "$FBINK" $FBV -q -k -W DU -B WHITE         # quickly white; the background brings the full refresh
    STATE=hidden
    save_settings
    next_image
}

# ---- images ----
# bin/primitive serve redraws one image: GEN_DIR/0000.pgm is its background, then for triangle k GEN_DIR/kkkk.pgm (the
# whole screen) and GEN_DIR/kkkk-X-Y.pgm (only that triangle's box, at X,Y; written last). It stays AHEAD triangles
# ahead of GEN_DIR/shown, deletes the files of the steps before it, writes "F k" into the FIFO after each step and
# GEN_DIR/error if it can't read the image. K is the step on screen (-1 before the background), CUR its whole screen.

# Lists the images in IMAGE_DIR that bin/primitive can read, with their upright sizes, in IMAGES (sorted by name,
# ignoring case). Once at the start: the images can't change while the viewer runs (no USB without Nickel).
scan_images() {
    set --
    for f in "$IMAGE_DIR"/*; do
        case "$f" in
            *.[jJ][pP][gG] | *.[jJ][pP][eE][gG] | *.[pP][nN][gG] | *.[bB][mM][pP] | *.[gG][iI][fF] | *.[pP][gG][mM])
                set -- "$@" "$f" ;;
        esac
    done
    if [ $# -eq 0 ]; then
        : > "$IMAGES"
    else
        # The order of the list is the order of the show (pick_image goes down it). Alphabetical: by name, ignoring case.
        # Date: newest file first (the file's modification time; ls -t). Random: shuffled once, now, so nothing repeats
        # until the whole list has been shown.
        "$PRIMITIVE" info "$@" 2> /dev/null > "$IMAGES.raw"
        case "${IMAGE_ORDER:-Alphabetical}" in
            Random)
                awk -v seed="$(date +%s)" 'BEGIN { srand(seed) } { printf "%.9f\t%s\n", rand(), $0 }' "$IMAGES.raw" |
                    sort -n -k1,1 | cut -f2- > "$IMAGES"
                ;;
            Date)
                ls -1t "$@" > "$IMAGES.rank" 2> /dev/null
                awk -F'\t' 'NR == FNR { rank[$0] = NR; next }
                    { p = $0; sub(/^[0-9]+ [0-9]+ /, "", p); printf "%d\t%s\n", (p in rank) ? rank[p] : 999999, $0 }' \
                    "$IMAGES.rank" "$IMAGES.raw" | sort -n -k1,1 | cut -f2- > "$IMAGES"
                rm -f "$IMAGES.rank"
                ;;
            *) sort -f -k3 "$IMAGES.raw" > "$IMAGES" ;;
        esac
        rm -f "$IMAGES.raw"
    fi
    log "images: $# files, $(image_count Portrait) portrait, $(image_count Landscape) landscape"
}

# image_count Portrait|Landscape: how many images fit that orientation (square ones fit both).
image_count() {
    awk -v want="$1" '(want == "Portrait" && $2 >= $1) || (want == "Landscape" && $1 >= $2) { n++ } END { print n + 0 }' \
        "$IMAGES" 2> /dev/null || echo 0
}

# pick_image [random]: sets PICK to the next image for ORIENTATION: the first after CUR_IMAGE in the list (which may be
# of the other orientation, after a flip), wrapping round; with "random", a random one. Without a CUR_IMAGE (the first
# pick of a run): a random one if IMAGE_ORDER is Alphabetical, else the first of the list (the newest, or the first of
# the shuffle). Returns 1 if there is none. The current image goes through the environment: awk -v would treat
# backslashes in a file name as escapes.
pick_image() {
    rnd=$1
    [ -n "$CUR_IMAGE" ] || [ "${IMAGE_ORDER:-Alphabetical}" != Alphabetical ] || rnd=random
    PICK=$(PICK_CUR=$CUR_IMAGE awk -v want="$ORIENTATION" -v rnd="$rnd" -v seed="$(date +%s)" '
        BEGIN { cur = ENVIRON["PICK_CUR"] }
        {
            name = $0
            sub(/^[0-9]+ [0-9]+ /, "", name)
            if ((want == "Portrait" && $2 >= $1) || (want == "Landscape" && $1 >= $2)) {
                list[++n] = name
                if (seen && pick == "") pick = name
            }
            if (name == cur) seen = 1
        }
        END {
            if (n == 0) exit 1
            if (rnd != "") { srand(seed); pick = list[int(rand() * n) + 1] }
            else if (pick == "") pick = list[1]
            print pick
        }' "$IMAGES") && [ -n "$PICK" ]
}

# next_image [random]: starts the next image. Returns 1 if there is none (EXIT_MSG says why).
next_image() {
    if ! pick_image "$1"; then
        log "no $ORIENTATION image to show"
        EXIT_MSG="No $(echo "$ORIENTATION" | tr 'PL' 'pl') images in .adds/Primitive/images. Returning to Kobo..."
        return 1
    fi
    start_image "$PICK" || { log "cannot create $GEN_DIR"; return 1; }
}

# start_image FILE: (re)starts the generator on FILE with TRIANGLES triangles. The picture on screen stays until the
# new background is there.
start_image() {
    stop_generator
    mkdir -p "$GEN_DIR" || return 1
    write_view
    CUR_IMAGE=$1
    IMG_COUNT=$TRIANGLES
    K=-1
    CUR=
    PHASE=draw
    WAITING=
    write_shown
    write_dither
    log "image: $1, $IMG_COUNT triangles, one every $TRI_TIME, dither $DITHER"
    gen_out=/dev/null
    [ -n "$LOG_ON" ] && gen_out=$LOG
    gen_nice=
    command -v nice > /dev/null 2>&1 && gen_nice="nice -n $GEN_NICE"
    $gen_nice "$PRIMITIVE" serve --image "$1" --dir "$GEN_DIR" --fifo "$FIFO" --count "$IMG_COUNT" --pid $$ \
        --ahead "$AHEAD" --size "$WORK_SIZE" --candidates "$CANDIDATES" --age "$AGE" --runs "$RUNS" --alpha "$ALPHA" \
        >> "$gen_out" 2>&1 < /dev/null &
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

# Tells the generator the screen's size (after fb_setup).
# Tells the generator whether to write 31 grey levels (DITHER=On: a checkerboard between the panel's 16) or 16.
write_dither() {
    d=0
    [ "$DITHER" = On ] && d=1
    echo "$d" > "$GEN_DIR/dither.tmp" && mv -f "$GEN_DIR/dither.tmp" "$GEN_DIR/dither"
}

write_view() {
    echo "$FB_W $FB_H" > "$GEN_DIR/view.tmp" && mv -f "$GEN_DIR/view.tmp" "$GEN_DIR/view"
}

# Tells the generator which step is on screen (it works AHEAD steps beyond it and deletes the ones before).
write_shown() {
    s=$K
    [ "$s" -lt 0 ] && s=0
    echo "$s" > "$GEN_DIR/shown.tmp" && mv -f "$GEN_DIR/shown.tmp" "$GEN_DIR/shown"
}

# crop_file K: sets F to triangle K's crop, GEN_DIR/kkkk-X-Y.pgm. Returns 1 if it isn't there yet.
crop_file() {
    set -- "$GEN_DIR/$(printf %04d "$1")"-*.pgm
    F=$1
    [ -f "$F" ]
}

# The image's background (step 0), with a full flashing refresh of the whole screen (-c clears all of it first, also
# what the picture doesn't cover: the rows and columns past FB_W x FB_H), so nothing of the previous picture or of
# Nickel's screen is left.
show_background() {
    [ -f "$GEN_DIR/0000.pgm" ] || return 1
    K=0
    CUR="$GEN_DIR/0000.pgm"
    FAILS=0
    "$FBINK" $FBV -q -W GC16 -a -c -f -g "file=$CUR"
    DRAW_LVL=                   # the clock's colour while drawing goes by this background (see draw_clock)
    draw_clock
    write_shown
    next_update_at
    log "background shown"
}

# The next triangle: only its box, a partial update without a flash; the picture is never refreshed as a whole while
# it is drawn. Once the last one is in, the whole finished picture gets one full flashing refresh, and it is kept for
# KEEP_IMAGE. Returns 1 if the generator isn't done with it yet (the main loop tries again on its "F" event or the
# next second).
next_triangle() {
    k=$((K + 1))
    if ! crop_file "$k"; then
        [ -z "$WAITING" ] && log "triangle $k not found yet, waiting for the generator"
        WAITING=1
        return 1
    fi
    WAITING=
    K=$k
    CUR="$GEN_DIR/$(printf %04d "$K").pgm"
    xy=${F##*/}
    xy=${xy%.pgm}
    xy=${xy#*-}
    "$FBINK" $FBV -q -W GL16 -a -g "file=$F,x=${xy%-*},y=${xy#*-}"
    [ "$K" -lt "$IMG_COUNT" ] && clock_text "${xy%-*}" "${xy#*-}"
    rm -f "$F"
    write_shown
    TOTAL=$((TOTAL + 1))
    if [ "$K" -ge "$IMG_COUNT" ]; then
        PHASE=keep              # first, so the finished picture's clock has no box
        show_frame "$CUR" 1
        DRAWN_AT=$(date +%s)
        KEEP_UNTIL=$((DRAWN_AT + KEEP_S))
        log "triangle $K of $IMG_COUNT: image done, keeping it for $KEEP_IMAGE"
    else
        log "triangle $K of $IMG_COUNT"
    fi
    return 0
}

# True while the generator runs. It only exits on its own once the last triangle is shown, so while an image is drawn
# its end means it failed. Not kill -0: the shell doesn't reap it, and a zombie still counts as a process.
gen_alive() {
    [ -n "$GEN_PID" ] && { read -r _pid _comm st _rest < "/proc/$GEN_PID/stat"; } 2> /dev/null && [ "$st" != Z ]
}

# The generator couldn't read the image (GEN_DIR/error) or died: on to the next one, unless none of this orientation
# could be read. Returns 1 then.
image_failed() {
    reason="the generator exited"
    [ -f "$GEN_DIR/error" ] && reason=$(cat "$GEN_DIR/error")
    log "cannot draw $CUR_IMAGE: $reason"
    FAILS=$((FAILS + 1))
    if [ "$FAILS" -ge "$(image_count "$ORIENTATION")" ]; then
        EXIT_MSG="Primitive could not read any of the images. Returning to Kobo..."
        return 1
    fi
    next_image
}

# ---- power-saving (POWER_SAVE=On) ----
# The Kobo sleeps (suspend to RAM) until the RTC alarm for the next triangle (or the end of KEEP_IMAGE) or the power
# button (the Aura's keypad driver doesn't wake on the light button, nor do taps). The clock doesn't wake it: while it
# sleeps the clock shows the time of the last update. ACTIVE=1: woken by the user (or just started); the light is at
# the user's level (FL_ACTIVE) and the clock black or white; it stays awake until AWAKE_SECONDS after the last of: a
# tap or button, the bar or menu closing (busy keeps pushing AWAKE_UNTIL). ACTIVE=0: woken by the alarm; the light
# stays off, the clock is dimmed (CLOCK_DIM_PCT), and it sleeps again as soon as the triangle is on screen and the next
# one is found.

# True while something is going on that sleeping would cut short: the bar or menu, waiting for the generator.
busy() {
    [ "$STATE" != hidden ] || [ -n "$WAITING" ] || [ "$K" -lt 0 ]
}

# Sets WAKE_AT, the next thing to wake up for, and returns 0 if the Kobo may sleep until then.
can_sleep() {
    [ "$POWER_SAVE" = On ] && [ "$NOW" -ge "$AWAKE_UNTIL" ] && [ "$NOW" -ge "$SLEEP_RETRY_AT" ] || return 1
    busy && return 1
    if [ "$PHASE" = draw ]; then
        [ "$INTERVAL" -gt 0 ] || return 1
        crop_file $((K + 1)) || return 1        # the next triangle must be found already: waking only shows it
        WAKE_AT=$NEXT_AT
    else
        WAKE_AT=$KEEP_UNTIL
    fi
    # The timeout if it comes first; at most SLEEP_MAX_S ahead, so the battery is checked now and then (the loop does it
    # on waking; the Aura's RTC can't take alarms more than 18 h ahead anyway).
    [ "$TIMEOUT_S" -gt 0 ] && [ $((START + TIMEOUT_S)) -lt "$WAKE_AT" ] && WAKE_AT=$((START + TIMEOUT_S))
    [ $((WAKE_AT - NOW)) -gt "$SLEEP_MAX_S" ] && WAKE_AT=$((NOW + SLEEP_MAX_S))
    [ $((WAKE_AT - NOW)) -ge 8 ]        # going to sleep takes 3-4 s; stay awake for a shorter wait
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

# go_sleep: light off, clock grey, Wi-Fi off (unless KEEP_WIFI=1), then suspend until WAKE_AT. Woken early, it was a
# button: the bar is shown, and the button's own event sets the light.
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
    t=$WAKE_AT
    # Never go to sleep on a low battery: leave instead (the main loop checks EXIT_NOW).
    if battery_low; then
        log "battery at ${BAT_PCT}% (${BAT_STATUS:-?}), returning to Nickel instead of sleeping"
        EXIT_MSG="Battery low (${BAT_PCT}%). Returning to Kobo..."
        EXIT_NOW=1
        return
    fi
    # Too close now (Wi-Fi's teardown can take seconds): stay awake; the main loop does the update or the timeout.
    [ $((t - NOW)) -ge 6 ] || return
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
    [ "$STATE" = hidden ] && show_bar
}

# suspend_until T: suspend to RAM with the RTC alarm at T (seconds since the epoch), as KOReader and Nickel do. Returns
# after the wake-up, or 1 at once if the kernel refused.
# The alarm goes through bin/primitive alarm (the /dev/rtc0 ioctl): the Aura's pmic_rtc has no sysfs wakealarm.
suspend_until() {
    # Relative to the RTC's own time: set from the system clock, the alarm went off seconds early or late (the two
    # clocks drift apart), and once early before the timeout, which then slept until a button press.
    if ! out=$("$PRIMITIVE" alarm "+$(($1 - $(date +%s)))"); then
        log "suspend: cannot set the alarm: $out"
        return 1
    fi
    log "suspend: $(echo "$out" | tr '\n' ',')"
    if ! echo 1 > /sys/power/state-extended; then
        log "suspend: the kernel refused state-extended"
        return 1
    fi
    sleep 2             # KOReader: "things go awry" without a pause between the two writes
    sync
    # Sync can take seconds while the generator writes its files. If the alarm has gone off (or nearly) by now, suspending
    # would sleep with no wake-up source until the battery is flat: don't.
    left=$(($1 - $(date +%s)))
    if [ "$left" -lt 3 ]; then
        echo 0 > /sys/power/state-extended
        "$PRIMITIVE" alarm off > /dev/null
        log "suspend: alarm too close ($left s) after sync, not sleeping"
        return 1
    fi
    log "suspend: sleeping $left s"
    if ! echo mem > /sys/power/state; then
        echo 0 > /sys/power/state-extended
        log "suspend: the kernel refused (mem), trying again in 10 s"
        return 1
    fi
    echo 0 > /sys/power/state-extended
    msleep 100
    "$PRIMITIVE" alarm off > /dev/null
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
    rm -f "$IMAGES"
    exec 4<&-               # the FIFO, so Nickel doesn't inherit it
    rm -f "$FIFO"
    if [ -n "$NICKEL_STOPPED" ]; then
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
    log "finished after $TOTAL triangles"
}

# ---- probe / debug ---------------------------------------------------------

if [ "$CMD" = probe ]; then
    log "probe: firmware $(cut -d, -f3 /mnt/onboard/.kobo/version 2>/dev/null)"
    log "PLATFORM=$PLATFORM WIFI_MODULE=$WIFI_MODULE INTERFACE=$INTERFACE"
    for t in od dd awk sed sort killall pkill mkfifo usleep date wc cat; do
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
    for f in /sys/power/state /sys/power/state-extended /sys/power/wakeup_count /sys/class/rtc/rtc0/name \
        /sys/class/rtc/rtc0/wakealarm /sys/class/rtc/rtc0/since_epoch \
        /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor /sys/devices/system/cpu/cpu0/cpufreq/scaling_available_governors \
        /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq /sys/devices/system/cpu/cpu0/cpufreq/scaling_available_frequencies; do
        log "$f: $(cat "$f" 2>&1 | tr '\n' ' ')"
    done
    log "bin/primitive alarm: $("$PRIMITIVE" alarm 2>&1 | tr '\n' ' ')"
    log "date +%s: $(date +%s), WIFI_MODULE=${WIFI_MODULE:-<unset>} loaded: $(grep -c "^${WIFI_MODULE:-none} " /proc/modules)"
    scan_images
    log "--- images"
    cat "$IMAGES"
    rm -f "$IMAGES"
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
    "$FBINK" -q -W DU -y 1 -m "Primitive is already starting, please wait..."
    exit 0
fi
echo $$ > "$PIDFILE"
rm -f "$STOP"

# Everything below must work before Nickel is stopped, otherwise the screen would be left without a UI.
for t in killall pkill mkfifo dd sed sort wc; do
    command -v "$t" > /dev/null 2>&1 || { log "missing $t, not starting"; rm -f "$PIDFILE"; exit 1; }
done
[ -x "$FBINK" ] && [ -x "$FBDEPTH" ] || { log "fbink/fbdepth not executable, not starting"; rm -f "$PIDFILE"; exit 1; }
# The generator must work on this Kobo: its memory and file checks, quietly.
"$PRIMITIVE" selftest -q || { log "bin/primitive selftest failed, not starting"; rm -f "$PIDFILE"; exit 1; }
read_timeout_works || { log "read -t doesn't work in this sh, not starting"; rm -f "$PIDFILE" "$FIFO"; exit 1; }
find_input_devices
[ -r "$TOUCH_DEV" ] && [ -r "$KEY_DEV" ] || { log "cannot read $TOUCH_DEV / $KEY_DEV, not starting"; rm -f "$PIDFILE" "$FIFO"; exit 1; }

# FLIP switches between UR and this landscape rotation (the configured one, if it is a landscape one).
case "$ROTATION" in CW | CCW) LANDSCAPE_ROT=$ROTATION ;; *) LANDSCAPE_ROT=CW ;; esac
BAR_SIZE_CFG=$BAR_SIZE
NEXT_AT=
GEN_PID=
PHASE=draw
load_settings
check_settings

scan_images
if [ "$(image_count "$ORIENTATION")" -eq 0 ]; then
    o=$(echo "$ORIENTATION" | tr 'PL' 'pl')
    log "no $o images, not starting"
    "$FBINK" -q -W DU -y 1 -m "Primitive: no $o images in .adds/Primitive/images"
    rm -f "$PIDFILE" "$IMAGES"
    exit 0
fi

log "start: image order $IMAGE_ORDER, time per triangle $TRI_TIME, $TRIANGLES triangles, keep $KEEP_IMAGE, timeout $TIMEOUT, clock $CLOCK, power-saving $POWER_SAVE, rotation $ROTATION, touch=$TOUCH_DEV keys=$KEY_DEV"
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

TOTAL=0
K=-1
CUR=
CUR_IMAGE=
WAITING=
FAILS=0
STATE=hidden
EXIT_NOW=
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
    "$FBINK" -q -W DU -y 1 -m "Primitive: battery low (${BAT_PCT}%), please charge"
    exit 0
fi
fb_save
start_watchdog
log_procs "before stopping Nickel"
"$FBINK" -q -W DU -y 1 -m "Starting Primitive..."
nickel_stop || { "$FBINK" -q -W DU -y 1 -m "Primitive: Nickel did not exit, not starting"; exit 1; }
NICKEL_STOPPED=1
fb_setup
bar_geometry
start_watchers || exit 1

# Nickel's last screen to white, quickly and without a flash, until the background brings the full refresh.
"$FBINK" $FBV -q -k -W DU -B WHITE
next_image || exit 1
NOW=$(date +%s)
START=$NOW
BAT_NEXT=$((NOW + BATTERY_CHECK))
CLOCK_NEXT=$((NOW - NOW % 60 + 60))

while :; do
    [ -f "$STOP" ] && break
    [ -n "$EXIT_NOW" ] && break
    NOW=$(date +%s)
    # On the full minute: refresh the bar's info row if it is shown, else the clock (if on). Not after an alarm wake-up
    # (power-saving): then the clock comes only with the update.
    if [ "$NOW" -ge "$CLOCK_NEXT" ]; then
        CLOCK_NEXT=$((NOW - NOW % 60 + 60))
        if [ "$STATE" != hidden ]; then draw_info
        elif [ "$POWER_SAVE" != On ] || [ "$ACTIVE" = 1 ]; then draw_clock
        fi
    fi
    if [ "$TIMEOUT_S" -gt 0 ] && [ "$NOW" -ge $((START + TIMEOUT_S)) ]; then
        log "timeout ($TIMEOUT), returning to Nickel"
        EXIT_MSG="Primitive ran for $TIMEOUT. Returning to Kobo..."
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
    if [ "$STATE" = bar ]; then
        [ "$NOW" -ge "$BAR_UNTIL" ] && hide_bar
    elif [ "$STATE" = menu ]; then
        [ "$NOW" -ge "$MENU_UNTIL" ] && hide_bar
    elif [ -f "$GEN_DIR/error" ] || { [ "$PHASE" = draw ] && ! gen_alive; }; then
        image_failed || break
    elif [ "$PHASE" = draw ]; then
        # The background as soon as it is there; then a triangle every INTERVAL (fast: each one as soon as it is found).
        if [ "$K" -lt 0 ]; then
            show_background
        elif [ "$INTERVAL" -le 0 ] || [ -n "$WAITING" ] || [ "$NOW" -ge "$NEXT_AT" ]; then
            next_triangle && next_update_at
        fi
    elif [ "$NOW" -ge "$KEEP_UNTIL" ]; then
        log "kept for $KEEP_IMAGE: next image"
        next_image || break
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
        F) ;;   # the generator found a triangle: the loop above shows it when it is due
        P)
            # "P <ms held>": held POWER_HOLD_MS or longer leaves, a short press shows the bar.
            if [ "${fx:-0}" -ge "$POWER_HOLD_MS" ] 2>/dev/null; then
                log "power button held ${fx} ms: exit"
                break
            fi
            log "power button (${fx:-?} ms)"
            wake_active
            [ "$STATE" = hidden ] && show_bar
            ;;
        L)
            log "light button"
            [ "$ACTIVE" = 1 ] && toggle_frontlight      # else wake_active turns it on
            wake_active L
            [ "$STATE" != hidden ] && bar_used
            ;;
        D)
            wake_active
            ;;
        T)
            wake_active
            if [ "$STATE" = bar ] && [ "$TAP_ON" = down ] && [ "$(date +%s)" -le "$BAR_SHOWN" ]; then
                :   # TAP_ON=down only: the same finger still resting on the screen, not a new tap
            elif [ "$STATE" = menu ] && [ "$fy" -ge "$MENU_Y0" ]; then
                if [ "$fy" -lt "$MENU_Y1" ] && [ "$fx" -ge 0 ]; then
                    menu_tap "$fx" "$fy"
                else
                    log "menu closed (tap below it)"
                    close_menu
                fi
            elif [ "$STATE" = hidden ]; then
                log "bar shown (tap at $fx,$fy)"
                show_bar
            elif [ "$fy" -gt "$HIT_Y1" ]; then
                hide_bar                                  # a tap below the bar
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
