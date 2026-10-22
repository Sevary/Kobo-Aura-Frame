#!/bin/sh
# Landscape viewer for the Kobo Aura (N514). Started from NickelMenu.
#   run.sh [MAX_FRAMES]   show frames from the frames folder, then stop
#   run.sh stop           ask a running viewer to stop
BASE=${BASE:-/mnt/onboard/.adds/landscape}
FBINK="$BASE/bin/fbink"
FRAMES="$BASE/frames"
LOG="$BASE/log.txt"
STOP="$BASE/stop"
INTERVAL=${INTERVAL:-20}       # seconds per frame
FLASH_EVERY=${FLASH_EVERY:-10} # full flashing refresh every N frames, against ghosting
MAX_FRAMES=${1:-120}           # 120 frames x 30 s = 1 hour

export LD_LIBRARY_PATH="$BASE/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"


if [ "$1" = "stop" ]; then
    touch "$STOP"
    exit 0
fi

rm -f "$STOP"
echo "$(date): start, up to $MAX_FRAMES frames" >> "$LOG"

count=0
while [ "$count" -lt "$MAX_FRAMES" ]; do
    shown=0
    for img in "$FRAMES"/*.png; do
        [ -f "$img" ] || continue
        [ -f "$STOP" ] && break 2
        [ "$count" -ge "$MAX_FRAMES" ] && break 2
        shown=1
        if [ $((count % FLASH_EVERY)) -eq 0 ]; then FLASH="-f"; else FLASH=""; fi
        count=$((count + 1))
        "$FBINK" $FLASH -W GC16 -a -g file="$img" >> "$LOG" 2>&1
        i=0
        while [ "$i" -lt "$INTERVAL" ]; do
            [ -f "$STOP" ] && break 3
            sleep 1
            i=$((i + 1))
        done
    done
    if [ "$shown" -eq 0 ]; then
        echo "$(date): no frames found in $FRAMES" >> "$LOG"
        break
    fi
done
echo "$(date): finished after $count frames" >> "$LOG"

