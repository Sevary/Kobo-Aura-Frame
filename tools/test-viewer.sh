#!/bin/bash
# A whole viewer session on the PC: the real run.sh and config.sh on a fake Kobo, with the real bin/primitive running in
# the emulator (tools/kobo-run.py). fbink, fbdepth, Nickel, the input watchers and missing BusyBox tools are stubbed;
# the script taps like a user by writing into run.sh's FIFO and checks log.txt at each step.
#     bash tools/test-viewer.sh [DIR]      Git Bash on Windows (mkfifo, cygpath); needs Python with unicorn and Pillow.
# It takes a few minutes. DIR (default: a new temporary folder) keeps the fake Kobo, log.txt, gen.log and fbink.log.
R="$(cd "$(dirname "$0")/.." && pwd)"
T=${1:-$(mktemp -d)}
B="$T/base"
LOG="$B/log.txt"
FIFO=/tmp/primitive.fifo
[ -f /tmp/primitive.pid ] && kill -0 "$(cat /tmp/primitive.pid)" 2>/dev/null && { echo "a viewer is running" >&2; exit 1; }

# ---- the fake Kobo
rm -rf "$B" "$T/stubs"
mkdir -p "$B/bin" "$B/images" "$T/stubs" "$T/emuroot/tmp"
cp "$R/.adds/Primitive/run.sh" "$R/.adds/Primitive/config.sh" "$B/"
# Test images: 3 portrait (one square, so landscape too), 1 landscape, one that isn't an image. Sorted, ignoring case:
# "A land.jpg", "b portrait with space.jpg", "C square.png", "d portrait.jpg".
python - "$(cygpath -m "$B/images")" <<'X'
import sys
from PIL import Image, ImageDraw
d = sys.argv[1]
def pic(name, w, h):
    im = Image.new("L", (w, h), 230)
    dr = ImageDraw.Draw(im)
    dr.ellipse([w // 4, h // 5, 3 * w // 4, h // 2], fill=40)
    dr.polygon([(0, h), (w // 2, h // 2), (w, h)], fill=120)
    dr.rectangle([w // 10, h // 10, w // 4, h // 4], fill=0)
    im.save(f"{d}/{name}")
pic("A land.jpg", 800, 500)
pic("b portrait with space.jpg", 600, 800)
pic("C square.png", 500, 500)
pic("d portrait.jpg", 400, 640)
open(f"{d}/zz broken.jpg", "w").write("not an image")
X
cat > "$B/nickel.sh" <<'X'
msleep() { sleep 0.1; }
nickel_stop() { log "STUB nickel_stop"; }
nickel_start() { log "STUB nickel_start"; }
wifi_teardown() { log "STUB wifi_teardown"; }
X
echo 'exec sleep 100000' > "$B/input.sh"
cat > "$B/bin/fbdepth" <<X
#!/bin/bash
while [ \$# -gt 0 ]; do [ "\$1" = -R ] && echo "\$2" > "$T/rot"; shift; done
X
cat > "$B/bin/fbink" <<X
#!/bin/bash
for a in "\$@"; do
    if [ "\$a" = -e ]; then
        case "\$(cat "$T/rot" 2>/dev/null)" in
            CW | CCW) echo "viewWidth=1014 viewHeight=758 screenWidth=1024 screenHeight=758 viewHoriOrigin=0 viewVertOrigin=0 glyphWidth=8 glyphHeight=8" ;;
            *) echo "viewWidth=758 viewHeight=1014 screenWidth=758 screenHeight=1024 viewHoriOrigin=0 viewVertOrigin=0 glyphWidth=8 glyphHeight=8" ;;
        esac
        exit 0
    fi
done
echo "fbink \$*" >> "$T/fbink.log"
X
cat > "$B/bin/primitive" <<X
#!/bin/bash
# bin/primitive in the emulator; absolute MSYS paths become Windows paths, which the emulator opens as they are.
a=()
for x in "\$@"; do case "\$x" in /*) a+=("\$(cygpath -m "\$x")") ;; *) a+=("\$x") ;; esac; done
# On Windows the native emulator and MSYS overwrite each other's appends to log.txt: serve logs to gen.log.
[ "\$1" = serve ] && exec >> "$T/gen.log" 2>&1
MSYS_NO_PATHCONV=1 exec python "$(cygpath -m "$R/tools/kobo-run.py")" --root "$(cygpath -m "$T/emuroot")" "$(cygpath -m "$R/.adds/Primitive/bin/primitive")" "\${a[@]}"
X
for t in killall pidof; do printf '#!/bin/bash\nexit 1\n' > "$T/stubs/$t"; done
printf '#!/bin/bash\nsleep "$(awk "BEGIN{print $1/1000000}")"\n' > "$T/stubs/usleep"
printf '#!/bin/bash\n[ "$1" = -0 ] && exit 1\n[ "$1" = -9 ] && [ "$2" = -P ] && { /usr/bin/pkill -9 -P "$3" 2>/dev/null; exit 0; }\nexit 1\n' > "$T/stubs/pkill"
chmod +x "$B"/bin/* "$T"/stubs/*
rm -f "$T/gen.log" "$T/fbink.log" "$T/rot" /tmp/primitive.cleanup /tmp/primitive.done
touch "$T/touchdev" "$T/keydev"

# ---- the session
fails=0
step() { echo "== $*"; }
wait_log() {    # wait_log PATTERN SECONDS [COUNT]: until the log has COUNT (1) lines matching PATTERN
    local end=$(($(date +%s) + $2)) n=${3:-1}
    while [ "$(date +%s)" -lt "$end" ]; do
        if [ "$(grep -a -c -E -- "$1" "$LOG" 2>/dev/null)" -ge "$n" ]; then
            echo "   ok: $(grep -a -E -- "$1" "$LOG" | sed -n "${n}p" | cut -c31- | sed 's|[^ ]*/images/||' | cut -c1-120)"
            return 0
        fi
        sleep 0.5
    done
    echo "   FAIL: no '$1' (x$n) within $2 s"
    fails=$((fails + 1))
    return 1
}
# Taps in screen pixels (run.sh's touch mapping is bypassed).
tap() { echo "T $1 $2 0 0" > "$FIFO"; sleep 1.5; }
PATH="$T/stubs:$PATH" BASE="$B" TOUCH_DEV="$T/touchdev" KEY_DEV="$T/keydev" \
    TRI_TIME=fast TRIANGLES=30 KEEP_IMAGE=15s RUNS=1 CANDIDATES=200 AGE=50 WORK_SIZE=128 \
    bash "$B/run.sh" log &
RUN=$!
step "start: images scanned, a random portrait image, its background, triangles"
wait_log "images: 5 files, 3 portrait, 2 landscape" 120
wait_log "image: .*(b portrait with space|C square|d portrait).*, 30 triangles, one every fast" 60
wait_log "background shown" 120
wait_log "triangle 5 of 30" 120
step "all 30 triangles, keep 15 s, then the next image"
wait_log "image done, keeping it for 15s" 300
wait_log "kept for 15s: next image" 30
wait_log "background shown" 120 2
step "bar, menu (portrait: M at 416-544, items from y 88, 64 px each), Next"
tap 379 600; wait_log "bar shown" 10
tap 480 60; wait_log "bar: menu" 10
tap 100 120; wait_log "menu: next image" 10
wait_log "background shown" 120 3
step "alphabetical order, wrapping: b -> C -> d -> b"
order=$(grep -a "image: " "$LOG" | sed 's|.*/images/||; s|, 30 triangles.*||' | tr '\n' '|')
case "$order" in
    "b portrait with space.jpg|C square.png|d portrait.jpg|" | "C square.png|d portrait.jpg|b portrait with space.jpg|" | \
    "d portrait.jpg|b portrait with space.jpg|C square.png|") echo "   ok: $order" ;;
    *) echo "   FAIL: order $order"; fails=$((fails + 1)) ;;
esac
step "menu: draw every fast -> 1s, triangles 30 -> 60"
tap 379 600; tap 480 60
tap 640 242; wait_log "menu: TRI_TIME fast -> 1s" 10
tap 640 306; wait_log "menu: TRIANGLES 30 -> 60" 10
tap 640 434; wait_log "menu: DITHER Off -> On" 10
[ "$(cat /tmp/primitive/dither 2>/dev/null)" = 1 ] && echo "   ok: the generator was told to dither" ||
    { echo "   FAIL: /tmp/primitive/dither is not 1"; fails=$((fails + 1)); }
step "flip to landscape: the next landscape image"
tap 100 178; wait_log "menu: flip" 10
wait_log "screen CW" 10
wait_log "image: .*(A land|C square).*, 60 triangles, one every 1s, dither On" 30
wait_log "background shown" 120 4
wait_log "triangle 3 of 60" 60
step "exit with X (landscape bar: X from x 864)"
tap 500 400; wait_log "bar shown \(tap at 500,400\)" 10
tap 990 60; wait_log "bar: X \(exit\)" 10
wait_log "STUB nickel_start" 30
wait_log "finished after [0-9]+ triangles" 30
wait $RUN
step "screen updates"
crops=$(grep -c -- '-W GL16 -a -g file=/tmp/primitive/[0-9]*-[0-9]*-[0-9]*.pgm,x=[0-9]*,y=[0-9]*$' "$T/fbink.log")
flashes=$(grep -c -- ' -f -g file=/tmp/primitive/0000.pgm$' "$T/fbink.log")
finished=$(grep -c -- ' -f -g file=/tmp/primitive/0030.pgm$' "$T/fbink.log")
others=$(grep -- ' -f ' "$T/fbink.log" | grep -v -c -- ' -f -g file=/tmp/primitive/00[03]0.pgm$')
echo "   $crops triangle boxes without a flash, $flashes backgrounds and $finished finished picture with a flash, $others other flashes"
# Every image starts with one flash (start, after the keep, Next, Flip) and the one drawn to the end finishes with one;
# its triangles never flash.
[ "$crops" -ge 30 ] && [ "$flashes" -eq 4 ] && [ "$finished" -eq 1 ] && [ "$others" -eq 0 ] ||
    { echo "   FAIL: screen updates"; fails=$((fails + 1)); }
grep -a -E "cannot|error" "$LOG" | head -3
for f in /tmp/primitive /tmp/primitive.fifo /tmp/primitive.pid /tmp/primitive.images; do
    [ -e "$f" ] && { echo "   FAIL: $f left behind"; fails=$((fails + 1)); }
done
echo "$fails failures (files in $T)"
[ "$fails" -eq 0 ]
