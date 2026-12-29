// newlib's system interface (the _read, _write, _sbrk, ... stubs) on top of Linux ARM EABI system calls.
// newlib's types and flags are not the kernel's: open flags, struct stat and struct timeval are translated here.
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include "kobo.h"

extern char **environ;
extern void __libc_init_array(void);
int main(int argc, char **argv, char **envp);

// Called from _start with the kernel's initial stack pointer.
void kobo_start(long *sp)
{
    int argc = (int)sp[0];
    char **argv = (char **)(sp + 1);
    char **envp = argv + argc + 1;
    environ = envp;
    __libc_init_array();
    exit(main(argc, argv, envp));
}

// __libc_init_array calls these; there are no crti/crtn objects with -nostartfiles.
void _init(void) {}
void _fini(void) {}

// Sets errno from a negative kernel result and returns -1, otherwise returns r.
static long ret(long r)
{
    if (r < 0 && r > -4096) {
        errno = (int)-r;
        return -1;
    }
    return r;
}

void _exit(int status)
{
    for (;;)
        ksys1(SYS_exit_group, status);
}

int _read(int fd, void *buf, size_t n) { return (int)ret(ksys3(SYS_read, fd, buf, n)); }
int _write(int fd, const void *buf, size_t n) { return (int)ret(ksys3(SYS_write, fd, buf, n)); }
int _close(int fd) { return (int)ret(ksys1(SYS_close, fd)); }
int _lseek(int fd, int off, int whence) { return (int)ret(ksys3(SYS_lseek, fd, off, whence)); }
int _unlink(const char *path) { return (int)ret(ksys1(SYS_unlink, path)); }
int _link(const char *old, const char *new) { return (int)ret(ksys2(SYS_link, old, new)); }
// newlib's own rename() is link + unlink; the kernel's rename is atomic, which the frame hand-over relies on.
int rename(const char *old, const char *new) { return (int)ret(ksys2(SYS_rename, old, new)); }
int _getpid(void) { return (int)ksys0(SYS_getpid); }
int _kill(int pid, int sig) { return (int)ret(ksys2(SYS_kill, pid, sig)); }
int mkdir(const char *path, mode_t mode) { return (int)ret(ksys2(SYS_mkdir, path, mode)); }

int _open(const char *path, int flags, int mode)
{
    int k = flags & O_ACCMODE;      // O_RDONLY, O_WRONLY, O_RDWR have the same values
    if (flags & O_CREAT)
        k |= 0100;
    if (flags & O_EXCL)
        k |= 0200;
    if (flags & O_TRUNC)
        k |= 01000;
    if (flags & O_APPEND)
        k |= 02000;
    if (flags & O_NONBLOCK)
        k |= 04000;
    return (int)ret(ksys3(SYS_open, path, k, mode));
}

// The kernel's struct stat64 on ARM EABI.
struct kstat64 {
    unsigned long long st_dev;
    unsigned char pad0[4];
    unsigned long st_ino32;
    unsigned int st_mode;
    unsigned int st_nlink;
    unsigned long st_uid;
    unsigned long st_gid;
    unsigned long long st_rdev;
    unsigned char pad3[4];
    long long st_size;
    unsigned long st_blksize;
    unsigned long long st_blocks;
    unsigned long st_atime_, st_atime_nsec, st_mtime_, st_mtime_nsec, st_ctime_, st_ctime_nsec;
    unsigned long long st_ino;
};

int _fstat(int fd, struct stat *st)
{
    struct kstat64 k;
    if (ret(ksys2(SYS_fstat64, fd, &k)) < 0)
        return -1;
    memset(st, 0, sizeof *st);
    st->st_mode = k.st_mode;        // S_IF* and permission bits have the same values
    st->st_nlink = k.st_nlink;
    st->st_size = (off_t)k.st_size;
    st->st_blksize = k.st_blksize;
    st->st_mtime = k.st_mtime_;
    return 0;
}

int _isatty(int fd)
{
    unsigned char termios[64];
    return ksys3(SYS_ioctl, fd, 0x5401, termios) == 0;     // TCGETS
}

void *_sbrk(ptrdiff_t incr)
{
    static char *cur;
    if (!cur)
        cur = (char *)ksys1(SYS_brk, 0);
    char *old = cur;
    char *want = old + incr;
    if ((char *)ksys1(SYS_brk, want) != want) {
        errno = ENOMEM;
        return (void *)-1;
    }
    cur = want;
    return old;
}

// The kernel's struct timeval and struct timespec: two longs (newlib's time_t is 64-bit).
struct kpair {
    long sec, sub;
};

int _gettimeofday(struct timeval *tv, void *tz)
{
    struct kpair k;
    (void)tz;
    if (ret(ksys2(SYS_gettimeofday, &k, 0)) < 0)
        return -1;
    if (tv) {
        tv->tv_sec = k.sec;
        tv->tv_usec = k.sub;
    }
    return 0;
}

double kobo_now(void)
{
    struct kpair k;
    ksys2(SYS_clock_gettime, 1, &k);    // CLOCK_MONOTONIC
    return k.sec + k.sub * 1e-9;
}

void kobo_sleep_ms(int ms)
{
    struct kpair k = { ms / 1000, (ms % 1000) * 1000000L };
    ksys2(SYS_nanosleep, &k, 0);
}

int kobo_uname(char *buf, int len)
{
    char u[6][65];      // struct new_utsname
    if (ret(ksys1(SYS_uname, u)) < 0)
        return -1;
    int n = 0;
    for (int i = 0; i < 5 && n < len - 1; i++) {
        if (i == 1)
            continue;   // nodename
        for (const char *s = u[i]; *s && n < len - 2; s++)
            buf[n++] = *s;
        buf[n++] = ' ';
    }
    buf[n > 0 ? n - 1 : 0] = 0;
    return 0;
}
