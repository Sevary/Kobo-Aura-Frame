// shanshui: paints LingDong's Shan Shui Infinite on the Kobo. One binary, one subcommand per job.
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <signal.h>
#include <stdint.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include "js.h"
#include "plan.h"
#include "painter.h"
#include "sys/kobo.h"

#define SHANSHUI_VERSION "0.5"

int selftest(int argc, char **argv, const char *banner);

static const char banner[] = "shanshui " SHANSHUI_VERSION ", built " __DATE__ " " __TIME__;

// The view render.mjs uses: 700 landscape units high, as wide as the 1024x758 screen's aspect (for trace).
enum { VW = 946 };

static int usage(void)
{
    fprintf(stderr,
            "usage: shanshui selftest [-q] [file.pgm]   check libm, the PRNG, memory and file output\n"
            "       shanshui trace [--seed S] [--frames N] [--step S] [--dump ID]\n"
            "                      print every chunk (tag, position, size, hash of its SVG) and every frame's\n"
            "                      chunk list, to compare with tools/reference.html; --dump prints chunk ID's SVG\n"
            "       shanshui frame [--seed S] [--frames N] [--first I] [--step S] [--full] [--live] [LOOK] [--out DIR|file.pgm]\n"
            "                      paint frames as serve does, with timings; --full: no incremental redraw\n"
            "       shanshui serve [--seed S] [--dir D] [--pid P] [LOOK]\n"
            "                      the generator behind run.sh: paints the positions listed in D/frames as\n"
            "                      D/XXXXXXX-WxH.pgm, at the size in D/view and the opacity factor in D/look\n"
            "       LOOK: --width W --height H (default 758 1014, portrait) --margin PCT (20) --ink GREY (0 = black\n"
            "             ink, 100 = the browser's grey) --alpha F (1.5, opacity factor)\n"
            "       shanshui mathcheck [N]   hashes of N libm results, to compare with the browser's\n"
            "       shanshui alarm [EPOCH|+SECS|off]   set (+SECS: after the RTC's own time) or clear the RTC alarm;\n"
            "                      prints the RTC time and the alarm\n"
            "       shanshui version\n");
    return 2;
}

static const char *opt(int argc, char **argv, const char *name, const char *def)
{
    for (int i = 1; i + 1 < argc; i++)
        if (strcmp(argv[i], name) == 0)
            return argv[i + 1];
    return def;
}

static int dump_id = -1;

static void print_chunk(const Chunk *ch, const char *svg)
{
    char x[32], y[32];
    printf("chunk %d %s %s %s %d %u %08x\n", ch->id, ch->tag, js_numstr(ch->x, x), js_numstr(ch->y, y), ch->elements,
           (unsigned)ch->bytes, (unsigned)ch->hash);
    if (ch->id == dump_id && svg)
        printf("svg %s\n", svg);
}

static void list_chunk(const Chunk *ch, void *ctx)
{
    printf(" %d", ch->id);
}

static int trace(int argc, char **argv)
{
    const char *seed = opt(argc, argv, "--seed", "1");
    int frames = atoi(opt(argc, argv, "--frames", "3"));
    double step = strtod(opt(argc, argv, "--step", "200"), NULL);
    dump_id = atoi(opt(argc, argv, "--dump", "-1"));

    js_trace = 1;
    prng_seed(seed);
    mem_init();
    for (int i = 0; i < frames; i++) {
        double x = floor(i * step + 0.5);
        chunkloader(x, x + VW + 700, print_chunk);
        char xs[32], st[32];
        printf("frame %d %s state %s chunks", i, js_numstr(x, xs), js_numstr(prng_state(), st));
        chunkrender(x - 1600, x + VW + 600, list_chunk, NULL);
        printf("\n");
        mem_prune(x - 3000);
    }
    return 0;
}

// Picture options shared by frame and serve.
typedef struct {
    int width, height, margin, ink;
    double alpha;
} Look;

static Look look_of(int argc, char **argv)
{
    Look l;
    l.width = atoi(opt(argc, argv, "--width", "758"));
    l.height = atoi(opt(argc, argv, "--height", "1014"));
    l.margin = atoi(opt(argc, argv, "--margin", "20"));
    l.ink = atoi(opt(argc, argv, "--ink", "0"));
    l.alpha = strtod(opt(argc, argv, "--alpha", "1.5"), NULL);
    return l;
}

// shanshui frame: paints frames as serve does, frame i at x = round(i * step); --full redraws every frame completely.
static int frame(int argc, char **argv)
{
    const char *seed = opt(argc, argv, "--seed", "1");
    int frames = atoi(opt(argc, argv, "--frames", "1"));
    int first = atoi(opt(argc, argv, "--first", "0"));
    double step = strtod(opt(argc, argv, "--step", "25"), NULL);
    const char *out = opt(argc, argv, "--out", "frame.pgm");
    int full = opt(argc, argv, "--full", NULL) != NULL;
    int live = opt(argc, argv, "--live", NULL) != NULL;     // draw full frames as serve draws them live
    Look l = look_of(argc, argv);
    size_t ol = strlen(out);
    int single = ol > 4 && strcmp(out + ol - 4, ".pgm") == 0;

    prng_seed(seed);
    mem_init();
    Painter p;
    painter_init(&p, l.width, l.height, l.margin, l.ink, l.alpha);
    for (int i = 0; i < first + frames; i++) {
        double x = floor(i * step + 0.5);
        double t0 = kobo_now();
        painter_frame(&p, x, live && (full || i == 0), full);
        double t1 = kobo_now();
        if (i >= first) {
            char path[512];
            if (single)
                snprintf(path, sizeof path, "%s", out);
            else
                snprintf(path, sizeof path, "%s/%04d.pgm", out, i + 1);
            if (painter_write(&p, path) != 0) {
                fprintf(stderr, "shanshui: cannot write %s\n", path);
                return 1;
            }
            printf("frame %d x %.0f: %.2f s, %d chunks -> %s\n", i, x, t1 - t0, MEM.n, path);
            fflush(stdout);
        }
        mem_prune(x - 3000);
    }
    return 0;
}

// A whole number from DIR/name, or def if it can't be read. Two numbers for "view".
static int read_nums(const char *dir, const char *name, long *a, long *b)
{
    char path[512];
    snprintf(path, sizeof path, "%s/%s", dir, name);
    FILE *f = fopen(path, "r");
    if (!f)
        return 0;
    int n = b ? fscanf(f, "%ld %ld", a, b) : fscanf(f, "%ld", a);
    fclose(f);
    return n;
}

// A positive number from DIR/name into *v; *v stays as it is if the file is missing or doesn't hold one.
static void read_double(const char *dir, const char *name, double *v)
{
    char path[512];
    snprintf(path, sizeof path, "%s/%s", dir, name);
    FILE *f = fopen(path, "r");
    if (!f)
        return;
    double d;
    if (fscanf(f, "%lf", &d) == 1 && d > 0)
        *v = d;
    fclose(f);
}

// Writes text to DIR/name through a temporary file and rename, so readers never see half of it.
static void put_file(const char *dir, const char *name, const char *text)
{
    char tmp[512], path[512];
    snprintf(tmp, sizeof tmp, "%s/.%s.tmp", dir, name);
    snprintf(path, sizeof path, "%s/%s", dir, name);
    FILE *f = fopen(tmp, "w");
    if (!f)
        return;
    fputs(text, f);
    fclose(f);
    rename(tmp, path);
}

typedef struct {
    const char *dir;
    long seq;
} LiveCtx;

// While a full frame is drawn: DIR/live.pgm is the view so far, DIR/live.seq counts the versions.
static void live_snapshot(Painter *p, void *ctx)
{
    LiveCtx *l = ctx;
    char tmp[512], path[512], seq[32];
    snprintf(tmp, sizeof tmp, "%s/.live.tmp", l->dir);
    snprintf(path, sizeof path, "%s/live.pgm", l->dir);
    if (painter_write(p, tmp) == 0 && rename(tmp, path) == 0) {
        snprintf(seq, sizeof seq, "%ld\n", ++l->seq);
        put_file(l->dir, "live.seq", seq);
    }
}

// shanshui serve: the generator behind run.sh.
//   run.sh keeps the positions it wants on hand in DIR/frames: landscape x values (whole units), most urgent first
//   (the next frames, then the ones kept for going back). The generator paints each missing one as
//   DIR/XXXXXXX-WxH.pgm (through a temporary file and rename), at the screen size in DIR/view ("W H"), and deletes its
//   frames that are no longer listed. A new size (FLIP) or a new opacity factor in DIR/look throws all frames away. A full redraw (the first frame, a new
//   size) is shown as it happens through DIR/live.pgm and DIR/live.seq. Exits when the viewer (--pid) is gone or
//   DIR/stop appears.
enum { MAX_LIST = 64 };

// Reads up to MAX_LIST whole numbers from DIR/frames; returns how many.
static int read_list(const char *dir, long *v)
{
    char path[512];
    snprintf(path, sizeof path, "%s/frames", dir);
    FILE *f = fopen(path, "r");
    if (!f)
        return -1;
    int n = 0;
    while (n < MAX_LIST && fscanf(f, "%ld", &v[n]) == 1)
        n++;
    fclose(f);
    return n;
}

static void frame_name(char *buf, size_t len, const char *dir, long x, int w, int h)
{
    snprintf(buf, len, "%s/%07ld-%dx%d.pgm", dir, x, w, h);
}

static int serve(int argc, char **argv)
{
    const char *seed = opt(argc, argv, "--seed", "1");
    const char *dir = opt(argc, argv, "--dir", "/tmp/shanshui");
    int pid = atoi(opt(argc, argv, "--pid", "0"));
    Look l = look_of(argc, argv);

    printf("%s: serve seed %s dir %s margin %d%% ink %d alpha %g\n", banner, seed, dir, l.margin, l.ink, l.alpha);
    fflush(stdout);
    prng_seed(seed);
    mem_init();
    Painter p;
    memset(&p, 0, sizeof p);
    LiveCtx lc = { dir, 0 };
    double alpha = l.alpha, painted_alpha = 0;
    long have[MAX_LIST * 2];            // positions painted at the current size, files on disk
    int nhave = 0;
    char path[512], tmp[512], stop[512];
    snprintf(stop, sizeof stop, "%s/stop", dir);
    for (;;) {
        if (pid > 0 && kill(pid, 0) != 0) {
            printf("viewer %d gone, exiting\n", pid);
            return 0;
        }
        FILE *s = fopen(stop, "r");
        if (s) {
            fclose(s);
            printf("stop file, exiting\n");
            return 0;
        }
        long vw, vh;
        if (read_nums(dir, "view", &vw, &vh) != 2) {
            vw = l.width;
            vh = l.height;
        }
        read_double(dir, "look", &alpha);
        long list[MAX_LIST];
        int nlist = read_list(dir, list);
        if (nlist < 0) {        // nothing asked for yet: the first frame
            list[0] = 0;
            nlist = 1;
        }
        int full = 0;
        if (vw != p.vw || vh != p.vh || alpha != painted_alpha) {
            if (p.vw && (vw != p.vw || vh != p.vh))
                printf("view %ldx%ld (was %dx%d): painting again\n", vw, vh, p.vw, p.vh);
            else if (p.vw)
                printf("alpha %g (was %g): painting again\n", alpha, painted_alpha);
            for (int i = 0; i < nhave; i++) {
                frame_name(path, sizeof path, dir, have[i], p.vw, p.vh);
                unlink(path);
            }
            nhave = 0;
            painter_free(&p);
            painter_init(&p, (int)vw, (int)vh, l.margin, l.ink, alpha);
            painted_alpha = alpha;
            p.live_cb = live_snapshot;
            p.live_ctx = &lc;
            full = 1;
        }
        // Forget what isn't listed any more.
        for (int i = 0; i < nhave;) {
            int listed = 0;
            for (int j = 0; j < nlist && !listed; j++)
                listed = list[j] == have[i];
            if (listed) {
                i++;
                continue;
            }
            frame_name(path, sizeof path, dir, have[i], p.vw, p.vh);
            unlink(path);
            have[i] = have[--nhave];
        }
        // The most urgent missing one.
        long x = -1;
        for (int j = 0; j < nlist && x < 0; j++) {
            int got = list[j] < 0;
            for (int i = 0; i < nhave && !got; i++)
                got = have[i] == list[j];
            if (!got)
                x = list[j];
        }
        if (x < 0 || nhave >= MAX_LIST * 2) {
            kobo_sleep_ms(200);
            continue;
        }
        double t0 = kobo_now();
        int live = full || !p.valid;
        painter_frame(&p, (double)x, live, full);
        double t1 = kobo_now();
        snprintf(tmp, sizeof tmp, "%s/.frame.tmp", dir);
        frame_name(path, sizeof path, dir, x, p.vw, p.vh);
        if (painter_write(&p, tmp) != 0 || rename(tmp, path) != 0) {
            printf("cannot write %s, exiting\n", path);
            return 1;
        }
        have[nhave++] = x;
        mem_prune(x - 3000);
        printf("x %ld %dx%d: %.1f s%s, %d chunks, %u KB\n", x, p.vw, p.vh, t1 - t0, live ? " (full)" : "", MEM.n,
               (unsigned)(chunk_bytes() / 1024));
        fflush(stdout);
    }
}

// shanshui mathcheck N: FNV-1a of the IEEE bits of N results per libm function, for inputs drawn from Prng("1"), to
// compare with the same loop in the browser (one hash per function).
static int mathcheck(int argc, char **argv)
{
    long n = argc > 1 ? atol(argv[1]) : 100000;
    const char *names[] = { "sin", "cos", "atan2", "pow", "log", "sqrt" };
    for (int f = 0; f < 6; f++) {
        prng_seed("1");
        uint64_t h = 1469598103934665603ULL;
        for (long i = 0; i < n; i++) {
            double a = (prng_next() - 0.5) * 2000, b = (prng_next() - 0.5) * 20;
            double r;
            switch (f) {
                case 0: r = sin(a); break;
                case 1: r = cos(a); break;
                case 2: r = atan2(a, b); break;
                case 3: r = pow(fabs(b), a / 500); break;
                case 4: r = log(fabs(a)); break;
                default: r = sqrt(fabs(a)); break;
            }
            uint64_t u;
            memcpy(&u, &r, 8);
            for (int k = 0; k < 8; k++) {
                h ^= (u >> (8 * k)) & 255;
                h *= 1099511628211ULL;
            }
        }
        printf("%s %016llx\n", names[f], (unsigned long long)h);
    }
    return 0;
}

// shanshui alarm [EPOCH|+SECS|off]: sets the RTC wake-up alarm to EPOCH (seconds since 1970, UTC) or SECS after the
// RTC's own time, or clears it, through the /dev/rtc0 ioctl as KOReader does (the Aura's pmic_rtc has no sysfs
// wakealarm), then prints the RTC's time and alarm. The RTC keeps UTC.
struct kobo_rtc_time {
    int tm_sec, tm_min, tm_hour, tm_mday, tm_mon, tm_year, tm_wday, tm_yday, tm_isdst;
};
struct kobo_rtc_wkalrm {
    unsigned char enabled, pending;
    struct kobo_rtc_time time;
};
enum {
    KOBO_O_NONBLOCK = 04000,
    KOBO_RTC_AIE_OFF = 0x7002,
    KOBO_RTC_RD_TIME = 0x80247009,
    KOBO_RTC_WKALM_SET = 0x4028700f,
    KOBO_RTC_WKALM_RD = 0x80287010,
};

// Seconds since 1970 of an RTC time (UTC), by days from the civil date (newlib has no timegm).
static time_t rtc_epoch(const struct kobo_rtc_time *t)
{
    long y = t->tm_year + 1900, m = t->tm_mon + 1;
    if (m <= 2)
        y--;
    long era = (y >= 0 ? y : y - 399) / 400;
    long yoe = y - era * 400;
    long doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + t->tm_mday - 1;
    long doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    long days = era * 146097 + doe - 719468;
    return (time_t)days * 86400 + t->tm_hour * 3600 + t->tm_min * 60 + t->tm_sec;
}

static int alarm_cmd(int argc, char **argv)
{
    long fd = ksys3(SYS_open, "/dev/rtc0", KOBO_O_NONBLOCK, 0);       // O_RDONLY is 0
    if (fd < 0) {
        printf("cannot open /dev/rtc0: error %ld\n", -fd);
        return 1;
    }
    struct kobo_rtc_time now;
    struct kobo_rtc_wkalrm w;
    memset(&now, 0, sizeof now);
    memset(&w, 0, sizeof w);
    long r = ksys3(SYS_ioctl, fd, KOBO_RTC_RD_TIME, &now);
    int rc = 0;
    if (argc > 1) {
        if (strcmp(argv[1], "off") == 0) {
            w.time = now;           // a valid time, with the alarm disabled
        } else {
            // "+N": N seconds after the RTC's own time. The system clock and the RTC drift apart by seconds over
            // hours, and an alarm set from the system clock went off early or late by that much.
            time_t t = argv[1][0] == '+' ? rtc_epoch(&now) + atoll(argv[1] + 1) : (time_t)atoll(argv[1]);
            struct tm tm;
            gmtime_r(&t, &tm);
            w.enabled = 1;
            w.time = (struct kobo_rtc_time){ tm.tm_sec, tm.tm_min, tm.tm_hour, tm.tm_mday, tm.tm_mon, tm.tm_year,
                                             tm.tm_wday, tm.tm_yday, 0 };
        }
        long s = ksys3(SYS_ioctl, fd, KOBO_RTC_WKALM_SET, &w);
        if (s != 0) {
            printf("RTC_WKALM_SET failed: error %ld\n", -s);
            rc = 1;
        }
        if (!w.enabled)             // pmic_rtc ignores enabled = 0 in RTC_WKALM_SET
            ksys3(SYS_ioctl, fd, KOBO_RTC_AIE_OFF, 0);
    }
    if (r == 0)
        printf("rtc %04d-%02d-%02d %02d:%02d:%02d UTC\n", now.tm_year + 1900, now.tm_mon + 1, now.tm_mday, now.tm_hour,
               now.tm_min, now.tm_sec);
    else
        printf("RTC_RD_TIME failed: error %ld\n", -r);
    memset(&w, 0, sizeof w);
    r = ksys3(SYS_ioctl, fd, KOBO_RTC_WKALM_RD, &w);
    if (r == 0)
        printf("alarm %s%s %04d-%02d-%02d %02d:%02d:%02d UTC\n", w.enabled ? "on" : "off", w.pending ? " (pending)" : "",
               w.time.tm_year + 1900, w.time.tm_mon + 1, w.time.tm_mday, w.time.tm_hour, w.time.tm_min, w.time.tm_sec);
    else
        printf("RTC_WKALM_RD failed: error %ld\n", -r);
    ksys1(SYS_close, fd);
    return rc;
}

int main(int argc, char **argv)
{
    if (argc < 2)
        return usage();
    if (strcmp(argv[1], "selftest") == 0)
        return selftest(argc - 1, argv + 1, banner);
    if (strcmp(argv[1], "trace") == 0)
        return trace(argc - 1, argv + 1);
    if (strcmp(argv[1], "frame") == 0)
        return frame(argc - 1, argv + 1);
    if (strcmp(argv[1], "serve") == 0)
        return serve(argc - 1, argv + 1);
    if (strcmp(argv[1], "mathcheck") == 0)
        return mathcheck(argc - 1, argv + 1);
    if (strcmp(argv[1], "alarm") == 0)
        return alarm_cmd(argc - 1, argv + 1);
    if (strcmp(argv[1], "version") == 0) {
        puts(banner);
        return 0;
    }
    return usage();
}
