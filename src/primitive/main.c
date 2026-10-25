// primitive: redraws a photo with grey triangles on the Kobo (after fogleman/primitive). One binary, one subcommand
// per job.
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include "image.h"
#include "model.h"
#include "render.h"
#include "sys/kobo.h"

#define PRIMITIVE_VERSION "0.1"

static const char banner[] = "primitive " PRIMITIVE_VERSION ", built " __DATE__ " " __TIME__;

static int usage(void)
{
    fprintf(stderr,
            "usage: primitive selftest [-q] [file.pgm]   check memory, file output and the optimiser's speed\n"
            "       primitive info FILE...   print \"W H FILE\" for every image it can read (upright, after EXIF)\n"
            "       primitive render --image F [--count N] [--out file.pgm] [--target file.pgm] [--dither] [SCREEN] [EFFORT]\n"
            "                      the whole picture at once, with the time per triangle; --target also writes the\n"
            "                      working picture the triangles try to match; --dither: 32 grey levels (checkerboard)\n"
            "       primitive serve --image F [--dir D] [--count N] [--pid P] [--ahead A] [--fifo FIFO] [SCREEN] [EFFORT]\n"
            "                      the generator behind run.sh: writes D/0000.pgm (the background), then for each\n"
            "                      triangle k D/kkkk.pgm (the whole screen) and D/kkkk-X-Y.pgm (only the triangle, at\n"
            "                      X,Y), at most A (1) steps beyond the step in D/shown, and \"F k\" lines to FIFO;\n"
            "                      in 32 grey levels while D/dither holds 1\n"
            "       SCREEN: --width W --height H (default: D/view, else 758 1014)\n"
            "       EFFORT: --size PX (256, the working picture's longer side) --candidates N (1000) --age N (100)\n"
            "               --runs N (4) --alpha A (128) --seed S (default: the time)\n"
            "       primitive alarm [EPOCH|+SECS|off]   set (+SECS: after the RTC's own time) or clear the RTC alarm;\n"
            "                      prints the RTC time and the alarm\n"
            "       primitive clockbg FRAME X Y W H OPACITY OUT   the box of FRAME (PGM) under the clock, mixed with\n"
            "                      OPACITY %% white, to OUT; prints the box's mean grey (0-255)\n"
            "       primitive version\n");
    return 2;
}

static const char *opt(int argc, char **argv, const char *name, const char *def)
{
    for (int i = 1; i + 1 < argc; i++)
        if (strcmp(argv[i], name) == 0)
            return argv[i + 1];
    return def;
}

static int has_flag(int argc, char **argv, const char *name)
{
    for (int i = 1; i < argc; i++)
        if (strcmp(argv[i], name) == 0)
            return 1;
    return 0;
}

static int opt_int(int argc, char **argv, const char *name, int def, int lo, int hi)
{
    const char *v = opt(argc, argv, name, NULL);
    int n = v ? atoi(v) : def;
    return n < lo ? lo : n > hi ? hi : n;
}

static Effort effort_of(int argc, char **argv)
{
    Effort e;
    e.candidates = opt_int(argc, argv, "--candidates", 1000, 1, 1000000);
    e.age = opt_int(argc, argv, "--age", 100, 1, 1000000);
    e.runs = opt_int(argc, argv, "--runs", 4, 1, 1000);
    e.alpha = opt_int(argc, argv, "--alpha", 128, 32, 255);   // below 32 the grey sums could overflow
    return e;
}

static uint64_t seed_of(int argc, char **argv)
{
    const char *s = opt(argc, argv, "--seed", NULL);
    if (s)
        return strtoull(s, NULL, 10);
    return (uint64_t)time(NULL) * 1000003u ^ (uint64_t)(kobo_now() * 1e6);
}

// The picture: the photo loaded for a screen of sw x sh, the model and the screen canvas. Returns 0 on success.
typedef struct {
    Gray target;
    Model model;
    Screen screen;
    Effort effort;
} Picture;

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

// Prints why the picture can't be made and, for serve (dir), also writes it to DIR/error for run.sh.
static void fail(const char *dir, const char *msg)
{
    printf("error: %s\n", msg);
    if (dir)
        put_file(dir, "error", msg);
}

static int picture_open(Picture *p, int argc, char **argv, const char *image, int sw, int sh, const char *dir)
{
    memset(p, 0, sizeof *p);
    const char *why = "";
    char msg[600];
    int size = opt_int(argc, argv, "--size", 256, 16, 2048);
    if (image_load(image, sw, sh, size, &p->target, &why) != 0) {
        snprintf(msg, sizeof msg, "cannot load %s: %s", image, why);
        fail(dir, msg);
        return -1;
    }
    model_init(&p->model, &p->target, seed_of(argc, argv));
    if (!p->model.current || !p->model.lines ||
        screen_init(&p->screen, sw, sh, p->target.w, p->target.h, p->model.background) != 0) {
        fail(dir, "out of memory");
        return -1;
    }
    p->effort = effort_of(argc, argv);
    return 0;
}

static void picture_close(Picture *p)
{
    screen_free(&p->screen);
    model_free(&p->model);
    gray_free(&p->target);
}

// Adds the next triangle; box gets its pixels on screen. Prints a line about it.
static void picture_step(Picture *p, int k, int box[4])
{
    Triangle t;
    int grey;
    long evals = p->model.evals;
    double t0 = kobo_now();
    model_step(&p->model, &p->effort, &t, &grey);
    double t1 = kobo_now();
    screen_triangle(&p->screen, &t, grey, p->effort.alpha, box);
    printf("triangle %d: grey %d, %dx%d px at %d,%d, rms %.4f, %ld tried, %.2f s\n", k, grey, box[2] - box[0],
           box[3] - box[1], box[0], box[1], model_rms(&p->model), p->model.evals - evals, t1 - t0);
    fflush(stdout);
}

static int screen_size(int argc, char **argv, const char *dir, int *w, int *h)
{
    *w = 758;
    *h = 1014;
    if (dir) {
        char path[512];
        snprintf(path, sizeof path, "%s/view", dir);
        FILE *f = fopen(path, "r");
        if (f) {
            if (fscanf(f, "%d %d", w, h) != 2) {
                *w = 758;
                *h = 1014;
            }
            fclose(f);
        }
    }
    *w = opt_int(argc, argv, "--width", *w, 16, 4096);
    *h = opt_int(argc, argv, "--height", *h, 16, 4096);
    return 0;
}

// primitive render: the whole picture at once.
static int render(int argc, char **argv)
{
    const char *image = opt(argc, argv, "--image", NULL);
    const char *out = opt(argc, argv, "--out", "primitive.pgm");
    int count = opt_int(argc, argv, "--count", 120, 0, 100000);
    if (!image)
        return usage();
    int sw, sh;
    screen_size(argc, argv, NULL, &sw, &sh);
    Picture p;
    double t0 = kobo_now();
    if (picture_open(&p, argc, argv, image, sw, sh, NULL) != 0)
        return 1;
    printf("%s: %s, working size %dx%d, screen %dx%d, background %d, rms %.4f, loaded in %.2f s\n", banner, image,
           p.target.w, p.target.h, sw, sh, p.model.background, model_rms(&p.model), kobo_now() - t0);
    const char *target = opt(argc, argv, "--target", NULL);
    if (target && gray_write_pgm(&p.target, target, 0, 0, p.target.w, p.target.h) != 0)
        printf("cannot write %s\n", target);
    double t1 = kobo_now();
    for (int k = 1; k <= count; k++) {
        int box[4];
        picture_step(&p, k, box);
    }
    double t2 = kobo_now();
    if (count > 0)
        printf("%d triangles in %.1f s, %.2f s each\n", count, t2 - t1, (t2 - t1) / count);
    int rc = 0;
    int dither = has_flag(argc, argv, "--dither");
    if ((dither ? gray_write_pgm_dithered : gray_write_pgm)(&p.screen.img, out, 0, 0, sw, sh) != 0) {
        printf("cannot write %s\n", out);
        rc = 1;
    }
    picture_close(&p);
    return rc;
}

// Writes rows and columns of the screen through a temporary file and rename, so run.sh never sees half of it; with
// dither in 32 levels (see gray_write_pgm_dithered).
static int put_pgm(const Gray *g, const char *dir, const char *name, int x, int y, int w, int h, int dither)
{
    char tmp[512], path[512];
    snprintf(tmp, sizeof tmp, "%s/.tmp.pgm", dir);
    snprintf(path, sizeof path, "%s/%s", dir, name);
    int rc = dither ? gray_write_pgm_dithered(g, tmp, x, y, w, h) : gray_write_pgm(g, tmp, x, y, w, h);
    return rc == 0 && rename(tmp, path) == 0 ? 0 : -1;
}

// DIR/dither: 1 (32 levels) or 0; run.sh changes it from the menu. Missing: 0.
static int read_dither(const char *dir)
{
    char path[512];
    snprintf(path, sizeof path, "%s/dither", dir);
    FILE *f = fopen(path, "r");
    int d = 0;
    if (f) {
        if (fscanf(f, "%d", &d) != 1)
            d = 0;
        fclose(f);
    }
    return d != 0;
}

// "F k" into the viewer's event FIFO, if it is there and someone reads it (non-blocking, one short write: atomic).
static void notify(const char *fifo, int k)
{
    if (!fifo || !*fifo)
        return;
    int fd = open(fifo, O_WRONLY | O_NONBLOCK | O_APPEND);
    if (fd < 0)
        return;
    char line[32];
    int n = snprintf(line, sizeof line, "F %d\n", k);
    if (write(fd, line, n) != n)
        printf("cannot write to %s\n", fifo);
    close(fd);
}

static int read_shown(const char *dir)
{
    char path[512];
    snprintf(path, sizeof path, "%s/shown", dir);
    FILE *f = fopen(path, "r");
    int k = 0;
    if (f) {
        if (fscanf(f, "%d", &k) != 1)
            k = 0;
        fclose(f);
    }
    return k;
}

static int exists(const char *path)
{
    FILE *f = fopen(path, "r");
    if (!f)
        return 0;
    fclose(f);
    return 1;
}

// primitive serve: the generator behind run.sh (see usage).
static int serve(int argc, char **argv)
{
    const char *image = opt(argc, argv, "--image", NULL);
    const char *dir = opt(argc, argv, "--dir", "/tmp/primitive");
    const char *fifo = opt(argc, argv, "--fifo", "/tmp/primitive.fifo");
    int count = opt_int(argc, argv, "--count", 120, 0, 9999);
    int ahead = opt_int(argc, argv, "--ahead", 1, 1, 9999);
    int pid = opt_int(argc, argv, "--pid", 0, 0, 1 << 30);
    if (!image)
        return usage();
    int sw, sh;
    screen_size(argc, argv, dir, &sw, &sh);
    Picture p;
    double t0 = kobo_now();
    if (picture_open(&p, argc, argv, image, sw, sh, dir) != 0)
        return 1;
    printf("%s: serve %s, %d triangles, working size %dx%d, screen %dx%d, background %d, effort %d/%d/%d, "
           "alpha %d, loaded in %.2f s\n", banner, image, count, p.target.w, p.target.h, sw, sh, p.model.background,
           p.effort.candidates, p.effort.age, p.effort.runs, p.effort.alpha, kobo_now() - t0);
    fflush(stdout);
    int (*boxes)[4] = calloc((size_t)count + 1, sizeof *boxes);     // where each step's crop went, for deleting it
    char name[64], path[512], stop[512];
    snprintf(stop, sizeof stop, "%s/stop", dir);
    if (!boxes || put_pgm(&p.screen.img, dir, "0000.pgm", 0, 0, sw, sh, read_dither(dir)) != 0) {
        snprintf(path, sizeof path, "cannot write %s/0000.pgm", dir);
        fail(dir, path);
        return 1;
    }
    notify(fifo, 0);
    int k = 0, low = 0;     // steps done; the oldest step whose files may still exist
    int rc = 0;
    for (;;) {
        if (pid > 0 && kill(pid, 0) != 0) {
            printf("viewer %d gone, exiting\n", pid);
            break;
        }
        if (exists(stop)) {
            printf("stop file, exiting\n");
            break;
        }
        int shown = read_shown(dir);
        for (; low < shown && low <= k; low++) {
            snprintf(path, sizeof path, "%s/%04d.pgm", dir, low);
            unlink(path);
            snprintf(path, sizeof path, "%s/%04d-%d-%d.pgm", dir, low, boxes[low][0], boxes[low][1]);
            unlink(path);
        }
        if (k < count && k < shown + ahead) {
            k++;
            int *b = boxes[k];
            picture_step(&p, k, b);
            int dither = read_dither(dir);
            // The whole screen first: run.sh takes the crop's arrival to mean that both are there.
            snprintf(name, sizeof name, "%04d.pgm", k);
            rc = put_pgm(&p.screen.img, dir, name, 0, 0, sw, sh, dither);
            if (b[2] <= b[0]) {     // off screen: a 1-pixel crop, so run.sh still finds a file for this step
                b[0] = b[1] = 0;
                b[2] = b[3] = 1;
            }
            if (rc == 0) {
                snprintf(name, sizeof name, "%04d-%d-%d.pgm", k, b[0], b[1]);
                rc = put_pgm(&p.screen.img, dir, name, b[0], b[1], b[2] - b[0], b[3] - b[1], dither);
            }
            if (rc != 0) {
                snprintf(path, sizeof path, "cannot write %s/%s", dir, name);
                fail(dir, path);
                rc = 1;
                break;
            }
            notify(fifo, k);
            continue;
        }
        if (k >= count && shown >= count) {
            printf("all %d triangles shown, exiting\n", count);
            break;
        }
        kobo_sleep_ms(100);     // "fast" waits for this: a triangle takes about 0.3 s on the Kobo
    }
    free(boxes);
    picture_close(&p);
    return rc;
}

static int info(int argc, char **argv)
{
    int rc = 1;
    for (int i = 1; i < argc; i++) {
        int w, h;
        if (image_info(argv[i], &w, &h) == 0) {
            printf("%d %d %s\n", w, h, argv[i]);
            rc = 0;
        } else {
            fprintf(stderr, "primitive: cannot read %s\n", argv[i]);
        }
    }
    return rc;
}

// primitive clockbg FRAME X Y W H OPACITY OUT: writes the box X,Y,W,H of FRAME (a P5 PGM as the generator writes them)
// to OUT, mixed with OPACITY % white (0: unchanged), and prints the box's mean grey in FRAME (0 black - 255 white).
// run.sh draws OUT under the clock and picks the clock's colour from the mean.
static int clockbg(int argc, char **argv)
{
    if (argc != 8)
        return usage();
    int x = atoi(argv[2]), y = atoi(argv[3]), w = atoi(argv[4]), h = atoi(argv[5]), op = atoi(argv[6]);
    FILE *f = fopen(argv[1], "rb");
    int fw, fh, max;
    if (!f || fscanf(f, "P5 %d %d %d", &fw, &fh, &max) != 3 || max != 255 || fgetc(f) == EOF) {
        fprintf(stderr, "primitive: cannot read %s\n", argv[1]);
        if (f)
            fclose(f);
        return 1;
    }
    long data = ftell(f);
    if (x < 0 || y < 0 || w <= 0 || h <= 0 || x + w > fw || y + h > fh || op < 0 || op > 100) {
        fprintf(stderr, "primitive: box %d,%d %dx%d not inside %dx%d (or opacity %d)\n", x, y, w, h, fw, fh, op);
        fclose(f);
        return 1;
    }
    Gray g = { w, h, malloc((size_t)w * h) };
    long sum = 0;
    int rc = g.px ? 0 : 1;
    for (int r = 0; r < h && rc == 0; r++) {
        uint8_t *row = g.px + (size_t)r * w;
        if (fseek(f, data + (long)(y + r) * fw + x, SEEK_SET) != 0 || fread(row, 1, (size_t)w, f) != (size_t)w)
            rc = 1;
        for (int c = 0; c < w && rc == 0; c++) {
            sum += row[c];
            row[c] = (uint8_t)((row[c] * (100 - op) + 255 * op + 50) / 100);
        }
    }
    fclose(f);
    if (rc == 0 && gray_write_pgm(&g, argv[7], 0, 0, w, h) != 0)
        rc = 1;
    if (rc == 0)
        printf("%ld\n", sum / ((long)w * h));
    else
        fprintf(stderr, "primitive: clockbg failed\n");
    gray_free(&g);
    return rc;
}

// primitive selftest [-q] [file.pgm]: memory, writing and reading back a PGM, and the optimiser on a test picture.
static int selftest(int argc, char **argv)
{
    int quiet = argc > 1 && strcmp(argv[1], "-q") == 0;
    const char *path = argc > 1 + quiet ? argv[1 + quiet] : "/tmp/primitive-selftest.pgm";
    int failed = 0;
    if (!quiet) {
        char u[256];
        printf("%s\n", banner);
        if (kobo_uname(u, sizeof u) == 0)
            printf("kernel: %s\n", u);
    }
    enum { BIG = 32 << 20 };
    unsigned char *big = malloc(BIG);
    if (!big) {
        printf("FAIL  malloc of %d MB\n", BIG >> 20);
        failed++;
    } else {
        memset(big, 0x5a, BIG);
        if (!quiet)
            printf("  ok    malloc of %d MB\n", BIG >> 20);
        free(big);
    }
    // A gradient with a dark disc, as photo and as PGM file.
    Gray g = { 128, 96, malloc(128 * 96) };
    if (!g.px)
        return 1;
    for (int y = 0; y < g.h; y++)
        for (int x = 0; x < g.w; x++) {
            int dx = x - 64, dy = y - 48;
            g.px[y * g.w + x] = dx * dx + dy * dy < 900 ? 30 : (uint8_t)(x * 2);
        }
    unsigned char back[128 * 96];
    FILE *f;
    if (gray_write_pgm(&g, path, 0, 0, g.w, g.h) != 0 || !(f = fopen(path, "rb"))) {
        printf("FAIL  cannot write %s\n", path);
        failed++;
    } else {
        char want[32], head[32];
        size_t hn = (size_t)snprintf(want, sizeof want, "P5\n%d %d\n255\n", g.w, g.h);
        int ok = fread(head, 1, hn, f) == hn && memcmp(head, want, hn) == 0 &&
                 fread(back, 1, sizeof back, f) == sizeof back && memcmp(back, g.px, sizeof back) == 0;
        fclose(f);
        unlink(path);
        if (!ok) {
            printf("FAIL  %s read back differs\n", path);
            failed++;
        } else if (!quiet) {
            printf("  ok    wrote and read back %s\n", path);
        }
    }
    if (!quiet) {
        Model m;
        model_init(&m, &g, 1);
        Effort e = { 1000, 100, 4, 128 };
        double before = model_rms(&m), t0 = kobo_now();
        for (int i = 0; i < 5; i++) {
            Triangle t;
            int grey;
            model_step(&m, &e, &t, &grey);
        }
        double dt = kobo_now() - t0;
        printf("  %s  5 triangles on 128x96: rms %.4f -> %.4f, %.2f s each, %ld tried\n",
               model_rms(&m) < before ? "ok  " : "FAIL", before, model_rms(&m), dt / 5, m.evals);
        if (model_rms(&m) >= before)
            failed++;
        model_free(&m);
    }
    free(g.px);
    if (!quiet)
        printf("%s\n", failed ? "FAILED" : "all checks passed");
    return failed ? 1 : 0;
}

// primitive alarm [EPOCH|+SECS|off]: sets the RTC wake-up alarm to EPOCH (seconds since 1970, UTC) or SECS after the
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
        return selftest(argc - 1, argv + 1);
    if (strcmp(argv[1], "info") == 0)
        return info(argc - 1, argv + 1);
    if (strcmp(argv[1], "render") == 0)
        return render(argc - 1, argv + 1);
    if (strcmp(argv[1], "serve") == 0)
        return serve(argc - 1, argv + 1);
    if (strcmp(argv[1], "alarm") == 0)
        return alarm_cmd(argc - 1, argv + 1);
    if (strcmp(argv[1], "clockbg") == 0)
        return clockbg(argc - 1, argv + 1);
    if (strcmp(argv[1], "version") == 0) {
        puts(banner);
        return 0;
    }
    return usage();
}
