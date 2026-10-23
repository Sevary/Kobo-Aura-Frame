#!/bin/sh
# Shan Shui viewer for the Kobo Aura (N514). Started from NickelMenu. The landscape is painted on the device by
# bin/shanshui (LingDong's Shan Shui Infinite, ported to C), one frame ahead of the one on screen.
#   run.sh [log] [MAX_FRAMES]   stop Nickel, show the frames, then give the screen back to Nickel;
#                               "log" writes log.txt (off by default; probe and debug always log)
#   run.sh stop           ask a running viewer to stop
#   run.sh probe          log what this Kobo offers (busybox tools, input devices, framebuffer); changes nothing
#   run.sh debug [SECS]   log raw and mapped taps for SECS seconds (default 60) with Nickel still running
# While the viewer runs: tap the left or right quarter of the screen for the previous or next frame, tap the middle to
# show the bar at the top (gone after BAR_SECONDS): a small row with the time and battery, and the controls
# "-  47 +  FLIP  X": - and + change the light, the number toggles it on and off, FLIP switches between landscape and
# portrait, X or the power button leaves. Settings are in config.sh.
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
#   controls row (font BAR_SIZE), BAR_COLS cells: "- " (cells 0-1), the light level " 47"/"100"/"OFF" (2-4), " +" (5-6),
#   then the cells up to X shared by N (a new landscape) and F (FLIP), " X" (last 2 cells).
#   Portrait (13 cells): "- 47 + N F X".
bar_geometry() {
    INFO_H=$((glyphHeight * INFO_SIZE))
    INFO_COLS=$((FB_W / (glyphWidth * INFO_SIZE)))
    CELL_W=$((glyphWidth * BAR_SIZE))
    CELL_H=$((glyphHeight * BAR_SIZE))
    BAR_COLS=$((FB_W / CELL_W))
    if [ "$BAR_COLS" -lt 13 ] && [ "$BAR_SIZE" -gt 1 ]; then
        BAR_SIZE=$((BAR_SIZE - 1))
        bar_geometry
        return
    fi
    # Hit areas reach down one more controls row, so a thumb can hit them; the info row counts as the control below
    # it. X is checked first.
    MINUS_X1=$((VIEW_X + 2 * CELL_W))
    LEVEL_X1=$((VIEW_X + 5 * CELL_W))
    PLUS_X1=$((VIEW_X + 7 * CELL_W))
    NEW_N=$(((BAR_COLS - 9) / 2))
    NEW_X1=$((PLUS_X1 + NEW_N * CELL_W))
    HIT_X0=$((VIEW_X + (BAR_COLS - 2) * CELL_W))
    HIT_Y1=$((${viewVertOrigin:-0} + INFO_H + 2 * CELL_H))
    # Outside the bar: left quarter = previous frame, right quarter = next frame, the middle half = bar.
    NAV_X0=$((VIEW_X + FB_W / 4))
    NAV_X1=$((VIEW_X + FB_W * 3 / 4))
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
    n=$((BAR_COLS - 9 - NEW_N))     # cells for FLIP
    if [ "$NEW_N" -ge 4 ]; then label=NEW; else label=N; fi
    lpad=$(((NEW_N - ${#label} + 1) / 2))
    new_txt=$(printf "%${lpad}s%s%$((NEW_N - ${#label} - lpad))s" "" "$label" "")
    if [ "$n" -ge 5 ]; then label=FLIP; else label=F; fi
    lpad=$(((n - ${#label} + 1) / 2))
    flip_txt=$(printf "%${lpad}s%s%$((n - ${#label} - lpad))s" "" "$label" "")
    # "--": the text starts with "-", which fbink would otherwise take for options (and draw nothing).
    "$FBINK" $FBV -q -W DU -y 0 -Y "$INFO_H" -x 0 -S "$BAR_SIZE" -C WHITE -B BLACK -- "- ${lvl} +${new_txt}${flip_txt} X"
}

# After a bar cell was used: show the new level and keep the bar while it's being used.
bar_used() {
    draw_bar
    BAR_UNTIL=$(($(date +%s) + BAR_SECONDS))
}

hide_bar() {
    show_frame "$CUR" 0
    STATE=hidden
    NEXT_AT=$(($(date +%s) + INTERVAL))
}

# show_frame FILE FLASH(0|1). A frame painted for another screen size (before a FLIP) is scaled to fit, centred on
# a cleared screen. No frame yet: the drawing so far. With CLOCK_UPDATE=minute the info row stays on top.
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
    [ "$CLOCK_UPDATE" = minute ] && draw_info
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
    NEXT_AT=$(($(date +%s) + INTERVAL))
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
    return 0        # not show_frame's status: its last test fails unless CLOCK_UPDATE=minute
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
    if hist_next; then TARGET=$P
    elif [ "$TOP" -lt 0 ]; then TARGET=0
    else TARGET=$((TOP + $1))
    fi
    show_x "$TARGET" "$2"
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
        [ -n "$WAITING" ] && log "frame at x=$X ready after waiting"
        WAITING=
        COUNT=$((COUNT + 1))
        return 0
    fi
    [ -z "$WAITING" ] && log "frame at x=$TARGET not ready yet, waiting for the generator"
    WAITING=1
    return 1
}

# A tap on the left or right quarter: one kept frame back, or STEP forward; then the timer starts again from now.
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
    NEXT_AT=$(($(date +%s) + INTERVAL))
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
    write_view
    STATE=hidden
    next_frame
    NEXT_AT=$(($(date +%s) + INTERVAL))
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

log "start: up to $MAX_FRAMES frames (0 = endless), ${INTERVAL}s each, rotation $ROTATION, touch=$TOUCH_DEV keys=$KEY_DEV"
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
start_generator || { log "cannot create $GEN_DIR, not starting"; exit 1; }    # paints while Nickel shuts down
"$FBINK" -q -W DU -y 1 -m "Starting Shan Shui..."
nickel_stop || { "$FBINK" -q -W DU -y 1 -m "Shan Shui: Nickel did not exit, not starting"; exit 1; }
NICKEL_STOPPED=1
fb_setup
write_view
bar_geometry
start_watchers || exit 1

show_live force     # the drawing so far, if any; the main loop shows it growing until the first frame is done
next_frame
NEXT_AT=$(($(date +%s) + INTERVAL))
BAT_NEXT=$(($(date +%s) + BATTERY_CHECK))
NOW=$(date +%s)
CLOCK_NEXT=$((NOW - NOW % 60 + 60))

while :; do
    [ -f "$STOP" ] && break
    NOW=$(date +%s)
    # On the full minute: refresh the info row if it is on screen (always with CLOCK_UPDATE=minute, else with the bar).
    if [ "$NOW" -ge "$CLOCK_NEXT" ]; then
        CLOCK_NEXT=$((NOW - NOW % 60 + 60))
        { [ "$CLOCK_UPDATE" = minute ] || [ "$STATE" = bar ]; } && draw_info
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
        NEXT_AT=$((NOW + INTERVAL))
    fi
    if [ "$STATE" = bar ]; then
        [ "$NOW" -ge "$BAR_UNTIL" ] && hide_bar
    elif [ -n "$WAITING" ] || [ "$NOW" -ge "$NEXT_AT" ]; then
        [ "$MAX_FRAMES" -gt 0 ] && [ "$COUNT" -ge "$MAX_FRAMES" ] && break
        next_frame && NEXT_AT=$((NOW + INTERVAL))
    fi

    kind=
    read -t 1 -r kind fx fy rx ry <&4 || continue
    case "$kind" in
        P) log "power button"; break ;;
        L)
            log "light button"
            toggle_frontlight
            [ "$STATE" = bar ] && bar_used
            ;;
        D)
            # A finger down on the left or right quarter may become a hold (see hold_start).
            if [ "$STATE" = hidden ] && [ "$fx" -ge 0 ] && [ "$X" -ge 0 ]; then
                if [ "$fx" -lt "$NAV_X0" ]; then hold_start -1
                elif [ "$fx" -ge "$NAV_X1" ]; then hold_start 1
                fi
            fi
            ;;
        T)
            if [ -n "$HOLD_DIR" ]; then
                held=$HOLD_DONE
                hold_end
                if [ -n "$held" ]; then     # the lift after a hold, not a tap
                    log "hold: to x=$X"
                    NEXT_AT=$(($(date +%s) + INTERVAL))
                    continue
                fi
            fi
            if [ "$STATE" = bar ] && [ "$TAP_ON" = down ] && [ "$(date +%s)" -le "$BAR_SHOWN" ]; then
                :   # TAP_ON=down only: the same finger still resting on the screen, not a new tap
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
            elif [ "$fx" -lt "$NEW_X1" ]; then
                log "bar: new landscape"
                new_seed
            else
                log "bar: flip"
                flip
            fi
            ;;
    esac
done
