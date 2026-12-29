#!/bin/sh
# PC tests for the functions in .adds/Primitive/run.sh: settings, menu rows, image choice, triangle pacing and
# power-saving decisions. fbink and bin/primitive are stubbed, nothing touches a Kobo.
#     busybox ash tools/test-run.sh      (BusyBox ash is the Kobo's shell; dash or bash work too)
ROOT=$(cd "$(dirname "$0")/.." && pwd)
RUN="$ROOT/.adds/Primitive/run.sh"
T=$(mktemp -d) || exit 1
trap 'rm -rf "$T"' EXIT

PASS=0
FAILED=0
eq() {
    if [ "$2" = "$3" ]; then PASS=$((PASS + 1)); else FAILED=$((FAILED + 1)); echo "FAIL: $1: got '$2', want '$3'"; fi
}
ok() {
    if eval "$2"; then PASS=$((PASS + 1)); else FAILED=$((FAILED + 1)); echo "FAIL: $1 ($2)"; fi
}

# run.sh's settings lists and its functions, without its main part.
BASE="$T/base"
mkdir -p "$BASE/images"
eval "$(sed -n '/^SETTINGS=/,/^SETTINGS_FILE=/p' "$RUN")"
. "$ROOT/.adds/Primitive/config.sh"
eval "$(sed -n '/^# ---- helpers/,/^# ---- probe/p' "$RUN")"
LOG_ON=
log() { echo "$*" >> "$T/log"; }
FBINK=fbink_stub
fbink_stub() { echo "fbink $*" >> "$T/fbink"; }
PRIMITIVE=primitive_stub
# "info FILE...": the test images hold their size as text.
# "clockbg ...": logged to $T/clockbg, prints STUB_LUM (fails without it).
primitive_stub() {
    if [ "$1" = clockbg ]; then
        echo "$*" >> "$T/clockbg"
        [ -n "$STUB_LUM" ] && echo "$STUB_LUM"
        return
    fi
    [ "$1" = info ] || return 1
    shift
    for f in "$@"; do read -r w h < "$f" && echo "$w $h $f"; done
}
msleep() { :; }
# BusyBox for Windows can't rename over an existing file; Linux can (run.sh relies on it being atomic there).
mv() {
    [ "$1" = -f ] && shift
    rm -f "$2"
    command mv "$1" "$2"
}
IMAGES="$T/images.txt"
GEN_DIR="$T/gen"
mkdir -p "$GEN_DIR"

# ---- durations and value lists
eq "to_seconds fast" "$(to_seconds fast)" 0
eq "to_seconds 1s" "$(to_seconds 1s)" 1
eq "to_seconds 30s" "$(to_seconds 30s)" 30
eq "to_seconds 10min" "$(to_seconds 10min)" 600
eq "to_seconds 4h" "$(to_seconds 4h)" 14400
eq "to_seconds inf" "$(to_seconds inf)" 0
eq "dur_seconds inf" "$(dur_seconds inf)" 999999999
ok "fast has no previous value" '! list_prev "$TRI_TIME_VALUES" fast'
list_next "$TRI_TIME_VALUES" fast; eq "after fast" "$L_VAL" 1s
ok "30min has no next value" '! list_next "$TRI_TIME_VALUES" 30min'
list_prev "$TRI_TIME_VALUES" 3s; eq "before 3s (from the environment)" "$L_VAL" 1s
list_next "$TRI_TIME_VALUES" 3s; eq "after 3s" "$L_VAL" 5s
list_next "$KEEP_IMAGE_VALUES" 20min; eq "keep after 20min" "$L_VAL" 30min
list_prev "$KEEP_IMAGE_VALUES" 1h; eq "keep before 1h" "$L_VAL" 30min
list_next "$TRIANGLES_VALUES" 60; eq "triangles after 60" "$L_VAL" 120
list_next "$TRIANGLES_VALUES" 240; eq "triangles after 240" "$L_VAL" 300
list_next "$TRIANGLES_VALUES" 360; eq "triangles after 360" "$L_VAL" 420
ok "420 is the most" '! list_next "$TRIANGLES_VALUES" 420'

# ---- settings.ini: CRLF, comments, unknown keys, bad values; the environment wins
SETTINGS_FILE="$BASE/settings.ini"
printf '[Primitive]\r\nTRI_TIME = 1min\r\n# comment\r\nTRIANGLES=60\r\nKEEP_IMAGE=13h\r\nDITHER=On\r\nFOO=1\r\nTIMEOUT=7d\r\nCLOCK=On\r\nPOWER_SAVE=$(touch %s/pwned)\r\n' "$T" > "$SETTINGS_FILE"
ENV_SET=" TIMEOUT"
TIMEOUT=2h
load_settings
eq "TRI_TIME from settings.ini" "$TRI_TIME" 1min
eq "TRIANGLES from settings.ini" "$TRIANGLES" 60
eq "bad KEEP_IMAGE keeps config.sh's" "$KEEP_IMAGE" 4h
eq "environment wins over settings.ini" "$TIMEOUT" 2h
eq "CLOCK" "$CLOCK" On
eq "DITHER from settings.ini" "$DITHER" On
TRIANGLES=420
eq "a command in settings.ini is not run" "$(ls "$T" | grep -c pwned)" 0
eq "POWER_SAVE keeps config.sh's" "$POWER_SAVE" Off
save_settings
saved=$SETTINGS_FILE
[ -f "$SETTINGS_FILE.tmp" ] && saved=$SETTINGS_FILE.tmp    # BusyBox for Windows: the file was still open, no rename
eq "saved settings.ini" "$(tr '\n' ' ' < "$saved")" "[Primitive] TRI_TIME=1min TRIANGLES=420 KEEP_IMAGE=4h DITHER=On TIMEOUT=7d CLOCK=On POWER_SAVE=Off IMAGE_ORDER=Alphabetical "

# ---- check_settings: durations from the environment for tests, bad values fall back
LANDSCAPE_ROT=CW
ROTATION=UR
ORIENTATION=
ENV_SET=" TRI_TIME KEEP_IMAGE TRIANGLES"
TRI_TIME=3s KEEP_IMAGE=2min TRIANGLES=77 TIMEOUT=inf
NEXT_AT=
PHASE=draw
check_settings
eq "TRI_TIME 3s from the environment" "$TRI_TIME/$INTERVAL" 3s/3
eq "KEEP_IMAGE 2min from the environment" "$KEEP_IMAGE/$KEEP_S" 2min/120
eq "TRIANGLES 77 is not allowed" "$TRIANGLES" 120
eq "TIMEOUT inf" "$TIMEOUT_S" 0
eq "ORIENTATION from ROTATION" "$ORIENTATION" Portrait
ORIENTATION=Landscape
check_settings
eq "ROTATION from ORIENTATION" "$ROTATION" CW
TRI_TIME=fast
apply_setting TRI_TIME
eq "fast" "$INTERVAL" 0
PHASE=keep DRAWN_AT=100 KEEP_IMAGE=1h
apply_setting KEEP_IMAGE
eq "a new KEEP_IMAGE re-times the keep phase" "$KEEP_UNTIL" 3700

# ---- next_update_at
INTERVAL=0
next_update_at
now=$(date +%s)
ok "fast: now" '[ $((NEXT_AT - now)) -ge -1 ] && [ $((NEXT_AT - now)) -le 0 ]'
INTERVAL=15
next_update_at
ok "15s: within the next 15 s" '[ $((NEXT_AT - now)) -ge 1 ] && [ $((NEXT_AT - now)) -le 16 ]'
ok "15s: on the quarter minute" '[ $(((NEXT_AT - now + $(date +%S | sed "s/^0//")) % 15)) -le 1 ]'

# ---- menu rows: every value of every item fits the panel, in portrait (23 columns) and landscape (31)
for cols in 23 31; do
    MENU_COLS=$cols
    i=0
    for item in $MENU_ITEMS; do
        case "$item" in
            next | flip) vals=- ;;
            *) eval "vals=\$${item}_VALUES" ;;
        esac
        for val_ in $vals; do      # not $v: run.sh's functions use it
            [ "$val_" != - ] && eval "$item=\$val_"
            menu_row_text "$i"
            eq "menu row $item=$val_ at $cols columns: width" "${#ROW_TXT}" "$cols"
            case "$item" in next | flip) continue ;; esac
            ok "menu row $item=$val_ at $cols columns: value shown" 'case "$ROW_TXT" in *" $val_ "*) true ;; *) false ;; esac'
            ok "menu row $item=$val_ at $cols columns: a blank between label and field" \
                '[ "$(echo "$ROW_TXT" | cut -c$((FIELD_C0)))" = " " ]'
        done
        i=$((i + 1))
    done
done
TRI_TIME=10min
MENU_COLS=23
menu_row_text 2
eq "portrait row for Draw every" "$ROW_TXT" " Draw every: < 10min > "

# ---- images: scanning, orientation, random start, alphabetical order, wrapping, after a flip
IMAGE_DIR="$BASE/images"
echo "800 600" > "$IMAGE_DIR/A land.jpg"
echo "600 800" > "$IMAGE_DIR/b portrait.jpg"
echo "500 500" > "$IMAGE_DIR/c.png"
echo "300 900" > "$IMAGE_DIR/d.JPG"
echo "1000 700" > "$IMAGE_DIR/e land.jpeg"
echo "x" > "$IMAGE_DIR/notes.txt"
echo "x" > "$IMAGE_DIR/PUT_IMAGES_HERE"
scan_images
eq "image list (sorted, ignoring case)" "$(sed 's/^[0-9]* [0-9]* //; s|.*/||' "$IMAGES" | tr '\n' ',')" \
    "A land.jpg,b portrait.jpg,c.png,d.JPG,e land.jpeg,"
eq "portrait images" "$(image_count Portrait)" 3
eq "landscape images" "$(image_count Landscape)" 3
ORIENTATION=Portrait
seen=
for n in 1 2 3 4 5 6 7 8 9 10; do
    CUR_IMAGE=
    pick_image random
    ok "random start is a portrait image" 'case "${PICK##*/}" in "b portrait.jpg" | c.png | d.JPG) true ;; *) false ;; esac'
    seen="$seen|${PICK##*/}"
done
CUR_IMAGE="$IMAGE_DIR/b portrait.jpg"; pick_image; eq "after b" "${PICK##*/}" c.png
CUR_IMAGE="$IMAGE_DIR/c.png"; pick_image; eq "after c" "${PICK##*/}" d.JPG
CUR_IMAGE="$IMAGE_DIR/d.JPG"; pick_image; eq "after d, wrapping" "${PICK##*/}" "b portrait.jpg"
ORIENTATION=Landscape
CUR_IMAGE="$IMAGE_DIR/b portrait.jpg"; pick_image; eq "flip after b" "${PICK##*/}" c.png
CUR_IMAGE="$IMAGE_DIR/d.JPG"; pick_image; eq "flip after d" "${PICK##*/}" "e land.jpeg"
CUR_IMAGE="$IMAGE_DIR/e land.jpeg"; pick_image; eq "after e, wrapping" "${PICK##*/}" "A land.jpg"
CUR_IMAGE="$IMAGE_DIR/gone.jpg"; pick_image; ok "an unknown current image: a random one" '[ -n "$PICK" ]'
# IMAGE_ORDER Date: newest file first; the first pick is the first of the list
names() { sed 's/^[0-9]* [0-9]* //; s|.*/||' "$IMAGES" | tr '\n' ','; }
touch -d '2020-01-01 00:00' "$IMAGE_DIR/c.png"
touch -d '2022-01-01 00:00' "$IMAGE_DIR/A land.jpg"
touch -d '2021-01-01 00:00' "$IMAGE_DIR/e land.jpeg"
touch -d '2019-01-01 00:00' "$IMAGE_DIR/b portrait.jpg"
touch -d '2023-01-01 00:00' "$IMAGE_DIR/d.JPG"
IMAGE_ORDER=Date; scan_images
eq "Date order, newest first" "$(names)" "d.JPG,A land.jpg,e land.jpeg,c.png,b portrait.jpg,"
ORIENTATION=Portrait; CUR_IMAGE=; pick_image; eq "Date: first pick is the newest" "${PICK##*/}" d.JPG
CUR_IMAGE="$IMAGE_DIR/d.JPG"; pick_image; eq "Date: then the next older" "${PICK##*/}" c.png
# IMAGE_ORDER Random: every image once, and the same order all the way round
IMAGE_ORDER=Random; scan_images
eq "Random order has every image once" "$(names | tr ',' '\n' | sort | tr '\n' ',')" "A land.jpg,b portrait.jpg,c.png,d.JPG,e land.jpeg,"
CUR_IMAGE=; pick_image; first=$PICK
seq1=
for n in 1 2 3; do CUR_IMAGE=$PICK; pick_image; seq1="$seq1${PICK##*/},"; done
eq "Random: three portrait images, then back to the first" "$PICK" "$first"
ok "Random: no repeat within a round" '[ "$(echo "$seq1" | tr "," "\n" | sort -u | grep -c .)" -eq 3 ]'
IMAGE_ORDER=Alphabetical; scan_images
eq "Alphabetical again" "$(names)" "A land.jpg,b portrait.jpg,c.png,d.JPG,e land.jpeg,"
rm "$IMAGE_DIR/b portrait.jpg" "$IMAGE_DIR/c.png" "$IMAGE_DIR/d.JPG"
scan_images
eq "no portrait images left" "$(image_count Portrait)" 0
ORIENTATION=Portrait
ok "no portrait image to pick" '! pick_image'
ok "next_image fails without images" '! next_image'
eq "and says why" "$EXIT_MSG" "No portrait images in .adds/Primitive/images. Returning to Kobo..."
: > "$IMAGES"
eq "no images at all" "$(image_count Landscape)" 0

# ---- triangles: every one only as its box without a flash; the finished picture with a flash; then keep
FBV=
CLOCK=Off
IMG_COUNT=3
KEEP_S=600
K=0
PHASE=draw
WAITING=
TOTAL=0
: > "$T/fbink"
echo x > "$GEN_DIR/0001.pgm"
echo x > "$GEN_DIR/0001-12-345.pgm"
next_triangle
eq "triangle 1 shown" "$K" 1
eq "triangle 1: only its box, without a flash" "$(cat "$T/fbink")" "fbink -q -W GL16 -a -g file=$GEN_DIR/0001-12-345.pgm,x=12,y=345"
ok "triangle 1: crop removed" '[ ! -f "$GEN_DIR/0001-12-345.pgm" ]'
eq "triangle 1: shown written" "$(cat "$GEN_DIR/shown")" 1
eq "CUR" "$CUR" "$GEN_DIR/0001.pgm"
ok "triangle 2 not found yet" '! next_triangle'
eq "waiting for it" "$WAITING/$K" 1/1
: > "$T/fbink"
echo x > "$GEN_DIR/0002.pgm"
echo x > "$GEN_DIR/0002-0-0.pgm"
next_triangle
eq "triangle 2: only its box" "$(cat "$T/fbink")" "fbink -q -W GL16 -a -g file=$GEN_DIR/0002-0-0.pgm,x=0,y=0"
eq "triangle 2: no longer waiting" "$WAITING" ""
echo x > "$GEN_DIR/0003.pgm"
echo x > "$GEN_DIR/0003-5-6.pgm"
: > "$T/fbink"
before=$(date +%s)
next_triangle
eq "last triangle: its box, then the finished picture with one full flashing refresh" "$(tr '\n' '|' < "$T/fbink")" \
    "fbink -q -W GL16 -a -g file=$GEN_DIR/0003-5-6.pgm,x=5,y=6|fbink -q -W GC16 -a -f -g file=$GEN_DIR/0003.pgm|"
eq "then the keep phase" "$PHASE" keep
ok "kept for KEEP_S" '[ $((KEEP_UNTIL - before)) -ge 600 ] && [ $((KEEP_UNTIL - before)) -le 601 ]'
eq "triangles counted" "$TOTAL" 3
CLOCK=On
POWER_SAVE=Off      # the menu row tests left it at their last value
: > "$T/fbink"
glyphWidth=8
INFO_H=24
STUB_LUM=200
show_frame "$CUR" 0
eq "the clock measures the picture behind it and cuts it out" "$(tail -n 1 "$T/clockbg")" \
    "clockbg $CUR 0 0 168 24 $GEN_DIR/clock.pgm"
ok "the picture under the clock first, without a refresh" \
    'tail -n 2 "$T/fbink" | head -n 1 | grep -q -- " -b -a -g file=$GEN_DIR/clock.pgm"'
ok "then the time on it, no box, with GL16" 'tail -n 1 "$T/fbink" | grep -q -- "-W GL16 -O -y 0 -x 0 -S 3 -C BLACK "'
# clock_is NAME LUM FG: with the picture's mean grey LUM behind it, the clock is FG, without a box.
clock_is() {
    STUB_LUM=$2
    : > "$T/fbink"
    draw_clock
    ok "$1: $3, no box" "tail -n 1 \"\$T/fbink\" | grep -q -- ' -O .* -C $3 ' && ! grep -q -- ' -B ' \"\$T/fbink\""
}
clock_is "finished, awake, light picture" 200 BLACK
clock_is "finished, awake, dark picture" 90 WHITE
clock_is "finished, awake, black picture" 0 WHITE
POWER_SAVE=On
ACTIVE=0
clock_is "finished, sleeping, white picture" 255 GRAY6
clock_is "finished, sleeping, black picture" 0 GRAY9
clock_is "finished, sleeping, mid grey picture" 136 GRAY3
PHASE=draw
DRAW_LVL=
clock_is "drawing, sleeping, light background" 200 GRAY4
POWER_SAVE=Off
clock_is "drawing: the colour goes by the background measured first" 40 BLACK
ok "drawing: the picture under the clock first, too" 'grep -q -- " -b -a -g file=$GEN_DIR/clock.pgm" "$T/fbink"'
DRAW_LVL=
clock_is "drawing, awake, dark background" 40 WHITE
clock_is "drawing: stays white when the picture behind turns light" 200 WHITE
DRAW_LVL=
clock_is "drawing, awake, light background" 200 BLACK
DRAW_LVL=
clock_is "clockbg failed: as on white" "" BLACK
ok "clockbg failed: no picture under it" '! grep -q -- " -g file=$GEN_DIR/clock.pgm" "$T/fbink"'
# A triangle doesn't redraw the clock; one that reaches into it gets the time on top again. The last one's finished
# picture gets the clock as usual.
STUB_LUM=200
STATE=hidden
CLOCK_LVL=12
CLOCK_TXT=" $(date +%H:%M) "
K=0
IMG_COUNT=3
echo x > "$GEN_DIR/0001.pgm"
echo x > "$GEN_DIR/0001-168-8.pgm"
: > "$T/fbink"
next_triangle
eq "with the clock on, a triangle beside it is only its box" "$(cat "$T/fbink")" "fbink -q -W GL16 -a -g file=$GEN_DIR/0001-168-8.pgm,x=168,y=8"
echo x > "$GEN_DIR/0002.pgm"
echo x > "$GEN_DIR/0002-167-23.pgm"
: > "$T/fbink"
next_triangle
eq "a triangle over the clock: its box, then the time again" "$(tr '\n' '|' < "$T/fbink")" \
    "fbink -q -W GL16 -a -g file=$GEN_DIR/0002-167-23.pgm,x=167,y=23|fbink -q -W GL16 -O -y 0 -x 0 -S 3 -C BLACK $CLOCK_TXT|"
# The minute has changed since the clock was drawn: the picture under it first (from the frame with the triangle).
CLOCK_TXT=" 99:99 "
K=1
echo x > "$GEN_DIR/0002-0-0.pgm"
: > "$T/fbink"
: > "$T/clockbg"
next_triangle
eq "new minute: the picture under the clock cut out of the frame" "$(cat "$T/clockbg")" "clockbg $GEN_DIR/0002.pgm 0 0 168 24 $GEN_DIR/clock.pgm"
eq "new minute: triangle, picture under the clock (no refresh), then the new time" "$(tr '\n' '|' < "$T/fbink")" \
    "fbink -q -W GL16 -a -g file=$GEN_DIR/0002-0-0.pgm,x=0,y=0|fbink -q -b -a -g file=$GEN_DIR/clock.pgm|fbink -q -W GL16 -O -y 0 -x 0 -S 3 -C BLACK  $(date +%H:%M) |"
eq "new minute: remembered" "$CLOCK_TXT" " $(date +%H:%M) "
echo x > "$GEN_DIR/0003.pgm"
echo x > "$GEN_DIR/0003-7-8.pgm"
: > "$T/fbink"
next_triangle
ok "the last triangle: the finished picture's clock without a box" 'tail -n 1 "$T/fbink" | grep -q -- " -O .* -C BLACK "'
PHASE=keep
CLOCK=Off

# ---- power-saving decisions
POWER_SAVE=On
ACTIVE=0
NOW=$(date +%s)
AWAKE_UNTIL=0
SLEEP_RETRY_AT=0
STATE=hidden
WAITING=
PHASE=draw
K=3
INTERVAL=30
NEXT_AT=$((NOW + 20))
CLOCK_NEXT=$((NOW + 50))
ok "drawing: no sleep before the next triangle is found" '! can_sleep'
echo x > "$GEN_DIR/0004-1-2.pgm"
ok "drawing: sleep once it is found" 'can_sleep'
eq "until the next triangle" "$WAKE_AT" "$NEXT_AT"
CLOCK=On
CLOCK_NEXT=$((NOW + 10))
can_sleep
eq "with the clock: still until the next triangle (the clock doesn't wake it)" "$WAKE_AT" "$NEXT_AT"
CLOCK=Off
NEXT_AT=$((NOW + 5))
ok "not for less than 6 s" '! can_sleep'
NEXT_AT=$((NOW + 20))
INTERVAL=0
ok "fast: never while drawing" '! can_sleep'
INTERVAL=30
STATE=bar
ok "not while the bar is shown" '! can_sleep'
STATE=hidden
AWAKE_UNTIL=$((NOW + 5))
ok "not while the user is active" '! can_sleep'
AWAKE_UNTIL=0
PHASE=keep
KEEP_UNTIL=$((NOW + 1200))
ok "keep phase: sleep" 'can_sleep'
eq "until the next image" "$WAKE_AT" "$KEEP_UNTIL"
START=$NOW
TIMEOUT_S=600
can_sleep
eq "until the timeout if it comes first" "$WAKE_AT" "$((NOW + 600))"
TIMEOUT_S=0
KEEP_UNTIL=$((NOW + 90000))
can_sleep
eq "at most SLEEP_MAX_S ahead" "$WAKE_AT" "$((NOW + SLEEP_MAX_S))"
POWER_SAVE=Off
ok "power-saving off: never" '! can_sleep'
K=-1
POWER_SAVE=On
ok "not before the background is shown" '! can_sleep'

# ---- dithering: the setting reaches the generator at the start and on a change
DITHER=Off
write_dither
eq "dither off" "$(cat "$GEN_DIR/dither")" 0
DITHER=On
apply_setting DITHER
eq "dither on from the menu" "$(cat "$GEN_DIR/dither")" 1

# ---- an image the generator can't read: the next one, or the end if none of this orientation can be read
echo "600 800" > "$IMAGE_DIR/p1.jpg"
echo "600 800" > "$IMAGE_DIR/p2.jpg"
scan_images
ORIENTATION=Portrait
WORK_SIZE=64 CANDIDATES=1 AGE=1 RUNS=1 ALPHA=128 AHEAD=1 GEN_NICE=0 TRIANGLES=30
FB_W=758 FB_H=1014
CUR_IMAGE="$IMAGE_DIR/p1.jpg"
mkdir -p "$GEN_DIR"
echo "cannot load p1.jpg: no SOF" > "$GEN_DIR/error"
FAILS=0
EXIT_MSG=
ok "first failure: on to the next image" 'image_failed'
eq "the next image" "${CUR_IMAGE##*/}" p2.jpg
eq "and a fresh start" "$K/$PHASE" -1/draw
ok "the error file is gone with the old image" '[ ! -f "$GEN_DIR/error" ]'
echo "cannot load p2.jpg" > "$GEN_DIR/error"
ok "every portrait image failed: stop" '! image_failed'
eq "and say why" "$EXIT_MSG" "Primitive could not read any of the images. Returning to Kobo..."
stop_generator

# ---- the generator's state
GEN_PID=
ok "no generator" '! gen_alive'
if [ -r "/proc/$$/stat" ]; then
    sleep 5 &
    GEN_PID=$!
    ok "a running generator" 'gen_alive'
    kill "$GEN_PID"
    sleep 1
    ok "a dead (unreaped) generator" '! gen_alive'
fi

echo "$PASS passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
