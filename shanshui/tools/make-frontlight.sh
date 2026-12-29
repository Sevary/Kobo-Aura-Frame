#!/bin/bash
# Writes .adds/landscape/bin/frontlight: a 212-byte static ARM (EABI) program, no libc, that does what Nickel and
# KOReader do to set the frontlight on Kobos without a sysfs backlight (e.g. the Aura):
#     fd = open("/dev/ntx_io", O_RDONLY | O_NONBLOCK); ioctl(fd, 241, level)        usage: frontlight 0..100
# There is no cross compiler on the dev machine, so the machine code is assembled by hand below.
# Exit status: 0 = ok, 1 = no argument or /dev/ntx_io can't be opened, 2 = the ioctl failed.
set -e
OUT=${1:-"$(dirname "$0")/../.adds/landscape/bin/frontlight"}

w32() { local v=$(( $1 )); printf "$(printf '\\x%02x\\x%02x\\x%02x\\x%02x' $((v & 255)) $((v >> 8 & 255)) $((v >> 16 & 255)) $((v >> 24 & 255)))"; }
w16() { local v=$(( $1 )); printf "$(printf '\\x%02x\\x%02x' $((v & 255)) $((v >> 8 & 255)))"; }

{
    # ELF header (52 bytes): 32-bit little endian, ET_EXEC, EM_ARM, entry 0x10054
    printf '\x7fELF\x01\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00'
    w16 2; w16 40; w32 1; w32 0x10054; w32 52; w32 0; w32 0x05000000
    w16 52; w16 32; w16 1; w16 40; w16 0; w16 0
    # Program header (32 bytes): one PT_LOAD, R+X, the whole file at 0x10000
    w32 1; w32 0; w32 0x10000; w32 0x10000; w32 212; w32 212; w32 5; w32 0x1000

    # Code, starts at 0x10054
    w32 0xe59d4000   #  0 ldr   r4, [sp]            argc
    w32 0xe3540002   #  1 cmp   r4, #2
    w32 0xba000016   #  2 blt   exit1               no argument
    w32 0xe59d0008   #  3 ldr   r0, [sp, #8]        argv[1]
    w32 0xe3a05000   #  4 mov   r5, #0              level = 0
    w32 0xe4d01001   #  5 loop: ldrb r1, [r0], #1
    w32 0xe2411030   #  6 sub   r1, r1, #'0'
    w32 0xe3510009   #  7 cmp   r1, #9
    w32 0x8a000002   #  8 bhi   done                not a digit (unsigned compare, so NUL ends it too)
    w32 0xe0855105   #  9 add   r5, r5, r5, lsl #2
    w32 0xe0815085   # 10 add   r5, r1, r5, lsl #1  level = level * 10 + digit
    w32 0xeafffff8   # 11 b     loop
    w32 0xe28f003c   # 12 done: add r0, pc, #60     r0 = path (index 29)
    w32 0xe3a01b02   # 13 mov   r1, #0x800          O_RDONLY | O_NONBLOCK, as KOReader's kobolight opens it
    w32 0xe3a07005   # 14 mov   r7, #5              open
    w32 0xef000000   # 15 svc   0
    w32 0xe3500000   # 16 cmp   r0, #0
    w32 0xba000007   # 17 blt   exit1
    w32 0xe3a010f1   # 18 mov   r1, #241
    w32 0xe1a02005   # 19 mov   r2, r5              level
    w32 0xe3a07036   # 20 mov   r7, #54             ioctl
    w32 0xef000000   # 21 svc   0
    w32 0xe3500000   # 22 cmp   r0, #0
    w32 0x13a00002   # 23 movne r0, #2              ioctl failed -> exit status 2 (0 stays 0)
    w32 0xe3a07001   # 24 mov   r7, #1              exit
    w32 0xef000000   # 25 svc   0
    w32 0xe3a00001   # 26 exit1: mov r0, #1
    w32 0xe3a07001   # 27 mov   r7, #1
    w32 0xef000000   # 28 svc   0
    printf '/dev/ntx_io\x00'    # 29..31
} > "$OUT"

[ "$(wc -c < "$OUT")" -eq 212 ] || { echo "unexpected size: $(wc -c < "$OUT")" >&2; exit 1; }
echo "wrote $OUT"
