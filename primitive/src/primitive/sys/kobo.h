// Linux system calls and helpers for static Kobo binaries built with arm-none-eabi-gcc and newlib.
#ifndef KOBO_H
#define KOBO_H

// Linux ARM EABI system call numbers.
enum {
    SYS_exit = 1,
    SYS_read = 3,
    SYS_write = 4,
    SYS_open = 5,
    SYS_close = 6,
    SYS_link = 9,
    SYS_unlink = 10,
    SYS_lseek = 19,
    SYS_getpid = 20,
    SYS_kill = 37,
    SYS_rename = 38,
    SYS_mkdir = 39,
    SYS_brk = 45,
    SYS_ioctl = 54,
    SYS_gettimeofday = 78,
    SYS_uname = 122,
    SYS_nanosleep = 162,
    SYS_fstat64 = 197,
    SYS_exit_group = 248,
    SYS_clock_gettime = 263,
};

// Raw system call (sys/start.S). Returns the kernel's result: -errno on failure.
long ksys(long nr, long a, long b, long c, long d, long e, long f);

#define ksys0(n) ksys((n), 0, 0, 0, 0, 0, 0)
#define ksys1(n, a) ksys((n), (long)(a), 0, 0, 0, 0, 0)
#define ksys2(n, a, b) ksys((n), (long)(a), (long)(b), 0, 0, 0, 0)
#define ksys3(n, a, b, c) ksys((n), (long)(a), (long)(b), (long)(c), 0, 0, 0)

// Seconds on the monotonic clock, for timing.
double kobo_now(void);
// Sleeps for ms milliseconds.
void kobo_sleep_ms(int ms);
// Copies the kernel's "sysname release version machine" into buf.
int kobo_uname(char *buf, int len);

#endif
