#!/bin/bash
# Builds .adds/ShanShui/bin/shanshui: a static Linux ARM program for the Kobo Aura (Cortex-A8, hard float).
# Uses arm-none-eabi-gcc and its newlib from STM32CubeCLT; src/shanshui/sys/ supplies the Linux start-up code,
# system calls and linker script that a bare-metal toolchain doesn't have.
#     tools/build-shanshui.sh [OUT]          ARM_GCC_BIN=<dir with arm-none-eabi-gcc> to use another toolchain
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/src/shanshui"
OUT=${1:-"$ROOT/.adds/ShanShui/bin/shanshui"}
BIN=${ARM_GCC_BIN:-/c/ST/STM32CubeCLT_1.22.0/GNU-tools-for-STM32/bin}
CC="$BIN/arm-none-eabi-gcc"
[ -x "$CC" ] || [ -x "$CC.exe" ] || { echo "arm-none-eabi-gcc not found in $BIN (set ARM_GCC_BIN)" >&2; exit 1; }

# -ffp-contract=off: no fused multiply-add, so double arithmetic rounds exactly like JavaScript's.
# -fno-builtin-sin etc.: GCC would otherwise compute calls with constant arguments at build time (correctly rounded),
# while V8 and newlib both use fdlibm at run time; keep every call on the run-time library.
# Arrays, because the checkout path may contain spaces.
ARCH=(-mthumb -march=armv7-a+fp -mfloat-abi=hard)
CFLAGS=("${ARCH[@]}" -std=gnu11 -O2 -ffp-contract=off
        -fno-builtin-sin -fno-builtin-cos -fno-builtin-atan2 -fno-builtin-pow -fno-builtin-log -fno-builtin-exp
        -ffunction-sections -fdata-sections
        -Wall -Wextra -Wno-unused-parameter -Wno-override-init -I "$SRC")
LDFLAGS=("${ARCH[@]}" -static -nostartfiles -T "$SRC/sys/kobo.ld"
         -Wl,--gc-sections -Wl,-z,max-page-size=0x1000 -Wl,-z,noexecstack -Wl,--build-id=none)

mkdir -p "$(dirname "$OUT")"
"$CC" "${CFLAGS[@]}" "${LDFLAGS[@]}" -o "$OUT" \
    "$SRC/sys/start.S" "$SRC/sys/syscalls.c" \
    "$SRC/main.c" "$SRC/selftest.c" "$SRC/prng.c" "$SRC/js.c" "$SRC/noise.c" "$SRC/shapes.c" \
    "$SRC/tree.c" "$SRC/mount.c" "$SRC/arch.c" "$SRC/plan.c" "$SRC/raster.c" "$SRC/painter.c" \
    -lm -lc -lgcc
[ -n "$KEEP_SYMBOLS" ] || "$BIN/arm-none-eabi-strip" "$OUT"    # KEEP_SYMBOLS=1 for profiling
echo "wrote $OUT ($(wc -c < "$OUT") bytes)"
