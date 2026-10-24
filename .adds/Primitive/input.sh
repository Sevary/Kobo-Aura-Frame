#!/bin/sh
# Input watcher for the Primitive viewer.
#   input.sh touch <device> <outfile>   writes "D fbx fby rawx rawy" when a finger touches (TAP_ON=lift), and
#                                       "T fbx fby rawx rawy" for every tap (framebuffer pixels), when the finger
#                                       is lifted (TAP_ON=lift) or when it first touches (TAP_ON=down, split by TAP_GAP_MS)
#   input.sh keys  <device> <outfile>   writes "P <ms>" when the power button is released (ms: how long it was held),
#                                       "L" when the light button is released
# Without od it can't decode events, so it writes "T -1 -1 -1 -1" / "P" for any activity, at most once per second.
# Settings come from the environment (see config.sh). INPUT_ONESHOT=1 decodes the whole device/file once and exits (for tests).

MODE=$1
DEV=$2
OUT=$3
[ -n "$MODE" ] && [ -n "$DEV" ] && [ -n "$OUT" ] || exit 2

: "${ROTATION:=CW}" "${NATIVE_W:=758}" "${NATIVE_H:=1024}"
: "${TOUCH_SWAP_XY:=0}" "${TOUCH_MIRROR_X:=0}" "${TOUCH_MIRROR_Y:=0}"
: "${TOUCH_MAX_X:=0}" "${TOUCH_MAX_Y:=0}" "${TAP_GAP_MS:=250}" "${TAP_ON:=lift}"

TMP="/tmp/primitive-input.$$.txt"
trap 'rm -f "$TMP"' EXIT
exec 3<"$DEV" || exit 1
exec 5>>"$OUT" || exit 1

if [ -z "$NO_OD" ] && command -v od >/dev/null 2>&1; then HAVE_OD=1; else HAVE_OD=; fi

# Raw touch position -> framebuffer pixels (sets FX, FY).
# Native = the panel's own portrait orientation. CW/CCW/UD are canonical fbdepth rotations.
map_touch() {
    x=$1
    y=$2
    if [ "$TOUCH_SWAP_XY" = 1 ]; then t=$x; x=$y; y=$t; fi
    [ "$TOUCH_MAX_X" -gt 0 ] && x=$((x * NATIVE_W / TOUCH_MAX_X))
    [ "$TOUCH_MAX_Y" -gt 0 ] && y=$((y * NATIVE_H / TOUCH_MAX_Y))
    [ "$TOUCH_MIRROR_X" = 1 ] && x=$((NATIVE_W - 1 - x))
    [ "$TOUCH_MIRROR_Y" = 1 ] && y=$((NATIVE_H - 1 - y))
    case "$ROTATION" in
        CW) FX=$y; FY=$((NATIVE_W - 1 - x)) ;;
        CCW) FX=$((NATIVE_H - 1 - y)); FY=$x ;;
        UD) FX=$((NATIVE_W - 1 - x)); FY=$((NATIVE_H - 1 - y)) ;;
        *) FX=$x; FY=$y ;;
    esac
}

last_ms=-100000
armed=
down=
lifted=
cx=
cy=

# Reads the events in $TMP: one input_event (32-bit ARM, 16 bytes) per line, bytes as decimals.
# A tap is emitted when the finger is lifted: the Aura's touch driver ("phoenix" protocol in KOReader) reports
# ABS_MT_TOUCH_MAJOR = 0 with the last position; BTN_TOUCH = 0 is accepted too. The position is the last one reported.
decode_touch_lift() {
    while read -r b0 b1 b2 b3 b4 b5 b6 b7 b8 b9 b10 b11 b12 b13 b14 b15; do
        [ -n "$b15" ] || continue
        type=$((b8 + b9 * 256))
        code=$((b10 + b11 * 256))
        val=$((b12 + b13 * 256))
        case "$type:$code" in
            3:53 | 3:0) cx=$val ;;   # ABS_MT_POSITION_X / ABS_X
            3:54 | 3:1) cy=$val ;;   # ABS_MT_POSITION_Y / ABS_Y
            3:48) [ "$b12$b13$b14$b15" = 0000 ] && lifted=1 ;;   # ABS_MT_TOUCH_MAJOR = 0
            1:330) [ "$b12" -eq 0 ] && lifted=1 ;;              # BTN_TOUCH released
            0:0)                                                # SYN_REPORT
                if [ -n "$lifted" ]; then
                    if [ -n "$down" ] && [ -n "$cx" ] && [ -n "$cy" ]; then
                        map_touch "$cx" "$cy"
                        echo "T $FX $FY $cx $cy" >&5
                    fi
                    down=
                    lifted=
                    cx=
                    cy=
                elif [ -n "$cx" ] && [ -n "$cy" ]; then
                    if [ -z "$down" ]; then     # the finger has just touched: run.sh tells taps from holds
                        map_touch "$cx" "$cy"
                        echo "D $FX $FY $cx $cy" >&5
                    fi
                    down=1
                fi
                ;;
        esac
    done < "$TMP"
}

# The older way: a tap starts with the first event after a pause of more than TAP_GAP_MS.
decode_touch_down() {
    while read -r b0 b1 b2 b3 b4 b5 b6 b7 b8 b9 b10 b11 b12 b13 b14 b15; do
        [ -n "$b15" ] || continue
        # Seconds are reduced so the milliseconds fit in 32 bits; a wrap just starts a new tap.
        ms=$((((b0 + b1 * 256 + b2 * 65536 + b3 * 16777216) % 100000) * 1000 + (b4 + b5 * 256 + b6 * 65536 + b7 * 16777216) / 1000))
        d=$((ms - last_ms))
        last_ms=$ms
        if [ "$d" -lt 0 ] || [ "$d" -gt "$TAP_GAP_MS" ]; then
            armed=1
            cx=
            cy=
        fi
        type=$((b8 + b9 * 256))
        code=$((b10 + b11 * 256))
        val=$((b12 + b13 * 256))
        case "$type:$code" in
            3:53 | 3:0) cx=$val ;;   # ABS_MT_POSITION_X / ABS_X
            3:54 | 3:1) cy=$val ;;   # ABS_MT_POSITION_Y / ABS_Y
            0:0)                     # SYN_REPORT
                if [ -n "$armed" ] && [ -n "$cx" ] && [ -n "$cy" ]; then
                    map_touch "$cx" "$cy"
                    echo "T $FX $FY $cx $cy" >&5
                    armed=
                fi
                ;;
        esac
    done < "$TMP"
}

power_down=
decode_keys() {
    while read -r b0 b1 b2 b3 b4 b5 b6 b7 b8 b9 b10 b11 b12 b13 b14 b15; do
        [ -n "$b15" ] || continue
        # EV_KEY (1) only
        [ "$b8" -eq 1 ] && [ "$b9" -eq 0 ] && [ "$b11" -eq 0 ] || continue
        if [ "$b10" -eq 116 ] && [ "$b12" -ne 2 ]; then
            # KEY_POWER: "P <ms held>" when released, from the events' own times (seconds reduced to fit 32 bits). A
            # release without a press (the press woke the device from suspend) counts as a short press.
            ms=$((((b0 + b1 * 256 + b2 * 65536 + b3 * 16777216) % 100000) * 1000 + (b4 + b5 * 256 + b6 * 65536 + b7 * 16777216) / 1000))
            if [ "$b12" -eq 1 ]; then
                power_down=$ms
            else
                held=0
                [ -n "$power_down" ] && held=$((ms - power_down))
                [ "$held" -lt 0 ] && held=0
                # Longer than 10 s: a press whose release was lost (the Kobo went to sleep in between), paired with
                # the release of the press that woke it. That one is a short press.
                [ "$held" -gt 10000 ] && held=0
                echo "P $held" >&5
                power_down=
            fi
        elif [ "$b10" -eq 90 ] && [ "$b12" -eq 0 ]; then
            echo "L" >&5    # the Aura's light button, released (the same key KOReader maps to "Light")
        fi
    done < "$TMP"
}

last_sec=0
empty=0
done_once=
while :; do
    if [ -n "$INPUT_ONESHOT" ]; then
        [ -n "$done_once" ] && break
        done_once=1
        od -An -v -tu1 <&3 > "$TMP"
    elif [ -n "$HAVE_OD" ]; then
        # One read returns a whole burst of events (up to 40) and od exits, flushing, per burst.
        dd bs=640 count=1 <&3 2>/dev/null | od -An -v -tu1 > "$TMP"
        if [ ! -s "$TMP" ]; then
            empty=$((empty + 1))
            [ "$empty" -ge 5 ] && exit 1
            continue
        fi
        empty=0
    else
        dd bs=640 count=1 <&3 >/dev/null 2>&1
        now=$(date +%s)
        if [ "$now" -gt "$last_sec" ]; then
            last_sec=$now
            if [ "$MODE" = keys ]; then echo "P" >&5; else echo "T -1 -1 -1 -1" >&5; fi
        fi
        continue
    fi
    if [ "$MODE" = keys ]; then decode_keys
    elif [ "$TAP_ON" = down ]; then decode_touch_down
    else decode_touch_lift
    fi
done
