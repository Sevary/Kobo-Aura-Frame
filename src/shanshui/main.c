// shanshui: paints LingDong's Shan Shui Infinite on the Kobo. One binary, one subcommand per job.
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <signal.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>
#include "js.h"
#include "plan.h"
#include "raster.h"
#include "sys/kobo.h"

#define SHANSHUI_VERSION "0.2"

int selftest(int argc, char **argv, const char *banner);

static const char banner[] = "shanshui " SHANSHUI_VERSION ", built " __DATE__ " " __TIME__;

// The view render.mjs uses: 700 landscape units high, as wide as the 1024x758 screen's aspect.
enum { VH = 700, VW = 946 };

static int usage(void)
{
    fprintf(stderr,
            "usage: shanshui selftest [-q] [file.pgm]   check libm, the PRNG, memory and file output\n"
            "       shanshui trace [--seed S] [--frames N] [--step S] [--dump ID]\n"
            "                      print every chunk (tag, position, size, hash of its SVG) and every frame's\n"
            "                      chunk list, to compare with tools/reference.html; --dump prints chunk ID's SVG\n"
            "       shanshui frame [--seed S] [--frames N] [--first I] [--step S] [--out DIR | --out file.pgm]\n"
            "                      render frames as render.mjs does (1024x758 PGM), with timings\n"
            "       shanshui serve [--seed S] [--step S] [--dir D] [--keep K] [--ahead A] [--pid P]\n"
            "                      the generator behind run.sh: frames as D/NNNNNN.pgm, paced by D/want\n"
            "       shanshui mathcheck [N]   hashes of N libm results, to compare with the browser's\n"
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

static void draw_chunk(const Chunk *ch, void *ctx)
{
    canvas_draw_chunk(ctx, ch);
}

// shanshui frame: renders frames as render.mjs does, frame i at x = round(i * step).
static int frame(int argc, char **argv)
{
    const char *seed = opt(argc, argv, "--seed", "1");
    int frames = atoi(opt(argc, argv, "--frames", "1"));
    int first = atoi(opt(argc, argv, "--first", "0"));
    double step = strtod(opt(argc, argv, "--step", "200"), NULL);
    const char *out = opt(argc, argv, "--out", "frame.pgm");
    size_t ol = strlen(out);
    int single = ol > 4 && strcmp(out + ol - 4, ".pgm") == 0;

    prng_seed(seed);
    mem_init();
    Canvas cv;
    canvas_init(&cv, 1024, 758);
    for (int i = 0; i < first + frames; i++) {
        double x = floor(i * step + 0.5);
        double t0 = kobo_now();
        chunkloader(x, x + VW + 700, NULL);
        double t1 = kobo_now();
        if (i < first) {
            mem_prune(x - 3000);
            continue;
        }
        canvas_begin(&cv, x, VW, VH);
        chunkrender(x - 1600, x + VW + 600, draw_chunk, &cv);
        double t2 = kobo_now();
        char path[512];
        if (single)
            snprintf(path, sizeof path, "%s", out);
        else
            snprintf(path, sizeof path, "%s/%04d.pgm", out, i + 1);
        if (canvas_write_pgm(&cv, path) != 0) {
            fprintf(stderr, "shanshui: cannot write %s\n", path);
            return 1;
        }
        printf("frame %d x %.0f: generate %.2f s, draw %.2f s, %d chunks -> %s\n", i, x, t1 - t0, t2 - t1, MEM.n, path);
        fflush(stdout);
        mem_prune(x - 3000);
    }
    return 0;
}

// The frame number run.sh last asked for (DIR/want), or -1 if it can't be read.
static long read_want(const char *dir)
{
    char path[512];
    snprintf(path, sizeof path, "%s/want", dir);
    FILE *f = fopen(path, "r");
    if (!f)
        return -1;
    long n = -1;
    if (fscanf(f, "%ld", &n) != 1)
        n = -1;
    fclose(f);
    return n;
}

// shanshui serve: the generator behind run.sh. Frame n (1, 2, ...) is the view at x = round((n - 1) * step); it is
// written as DIR/NNNNNN.pgm (via a temporary file and rename, so the viewer never sees half a frame) as soon as
// n <= want + ahead, where run.sh keeps the number of the newest frame it has shown in DIR/want. Frames older than
// keep + ahead are deleted. Exits when the viewer (--pid) is gone or DIR/stop appears.
static int serve(int argc, char **argv)
{
    const char *seed = opt(argc, argv, "--seed", "1");
    double step = strtod(opt(argc, argv, "--step", "200"), NULL);
    const char *dir = opt(argc, argv, "--dir", "/tmp/shanshui");
    long keep = atol(opt(argc, argv, "--keep", "10"));
    long ahead = atol(opt(argc, argv, "--ahead", "1"));
    int pid = atoi(opt(argc, argv, "--pid", "0"));

    printf("%s: serve seed %s step %g dir %s keep %ld ahead %ld\n", banner, seed, step, dir, keep, ahead);
    fflush(stdout);
    prng_seed(seed);
    mem_init();
    Canvas cv;
    canvas_init(&cv, 1024, 758);
    char path[512], tmp[512], stop[512];
    snprintf(stop, sizeof stop, "%s/stop", dir);
    for (long n = 1;; n++) {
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
            long want = read_want(dir);
            if (n <= (want < 1 ? 1 : want) + ahead)
                break;
            kobo_sleep_ms(500);
        }
        double x = floor((n - 1) * step + 0.5);
        double t0 = kobo_now();
        chunkloader(x, x + VW + 700, NULL);
        double t1 = kobo_now();
        canvas_begin(&cv, x, VW, VH);
        chunkrender(x - 1600, x + VW + 600, draw_chunk, &cv);
        double t2 = kobo_now();
        snprintf(tmp, sizeof tmp, "%s/.frame.tmp", dir);
        snprintf(path, sizeof path, "%s/%06ld.pgm", dir, n);
        if (canvas_write_pgm(&cv, tmp) != 0 || rename(tmp, path) != 0) {
            printf("cannot write %s, exiting\n", path);
            return 1;
        }
        if (n > keep + ahead) {
            snprintf(tmp, sizeof tmp, "%s/%06ld.pgm", dir, n - keep - ahead);
            unlink(tmp);
        }
        mem_prune(x - 3000);
        printf("frame %ld x %.0f: generate %.1f s, draw %.1f s, %d chunks, %u KB in chunks\n", n, x, t1 - t0, t2 - t1,
               MEM.n, (unsigned)(chunk_bytes() / 1024));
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
    if (strcmp(argv[1], "version") == 0) {
        puts(banner);
        return 0;
    }
    return usage();
}
