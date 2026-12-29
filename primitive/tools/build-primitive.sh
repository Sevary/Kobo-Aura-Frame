#!/bin/bash
# Builds .adds/Primitive/bin/primitive: a static Linux ARM program for the Kobo Aura (Cortex-A8, hard float).
# Uses arm-none-eabi-gcc and its newlib from STM32CubeCLT; src/primitive/sys/ supplies the Linux start-up code,
# system calls and linker script that a bare-metal toolchain doesn't have.
#     tools/build-primitive.sh [OUT]          ARM_GCC_BIN=<dir with arm-none-eabi-gcc> to use another toolchain
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/src/primitive"
OUT=${1:-"$ROOT/.adds/Primitive/bin/primitive"}
BIN=${ARM_GCC_BIN:-/c/ST/STM32CubeCLT_1.22.0/GNU-tools-for-STM32/bin}
CC="$BIN/arm-none-eabi-gcc"
[ -x "$CC" ] || [ -x "$CC.exe" ] || { echo "arm-none-eabi-gcc not found in $BIN (set ARM_GCC_BIN)" >&2; exit 1; }

# Arrays, because the checkout path may contain spaces.
ARCH=(-mthumb -march=armv7-a+fp -mfloat-abi=hard)
CFLAGS=("${ARCH[@]}" -std=gnu11 -O2 -ffunction-sections -fdata-sections
        -Wall -Wextra -Wno-unused-parameter -I "$SRC")
LDFLAGS=("${ARCH[@]}" -static -nostartfiles -T "$SRC/sys/kobo.ld"
         -Wl,--gc-sections -Wl,-z,max-page-size=0x1000 -Wl,-z,noexecstack -Wl,--build-id=none)

mkdir -p "$(dirname "$OUT")"
"$CC" "${CFLAGS[@]}" "${LDFLAGS[@]}" -o "$OUT" \
    "$SRC/sys/start.S" "$SRC/sys/syscalls.c" \
    "$SRC/main.c" "$SRC/image.c" "$SRC/exif.c" "$SRC/model.c" "$SRC/triangle.c" "$SRC/render.c" \
    -lm -lc -lgcc
[ -n "$KEEP_SYMBOLS" ] || "$BIN/arm-none-eabi-strip" "$OUT"    # KEEP_SYMBOLS=1 for profiling
echo "wrote $OUT ($(wc -c < "$OUT") bytes)"
