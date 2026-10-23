// "shanshui selftest [-q] [file.pgm]": checks that this binary works on the Kobo before anything relies on it.
//   - the kernel, CPU and memory the device reports
//   - libm and the PRNG against values taken from the browser (V8), bit for bit
//   - malloc, timing, and writing / reading back a 1024x758 test image (PGM, which fbink can show)
// -q prints nothing and skips the image and benchmarks (for run.sh's pre-flight). Exit status 0 = all checks passed.
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "prng.h"
#include "sys/kobo.h"

static int quiet;
static int failed;

#define say(...) do { if (!quiet) printf(__VA_ARGS__); } while (0)

static uint64_t bits(double d)
{
    uint64_t u;
    memcpy(&u, &d, sizeof u);
    return u;
}

// Compares a result with the browser's, bit for bit.
static void check(const char *what, double got, uint64_t want)
{
    if (bits(got) == want) {
        say("  ok    %-26s %.17g\n", what, got);
        return;
    }
    double w;
    memcpy(&w, &want, sizeof w);
    long long ulp = (long long)(bits(got) - want);
    say("  DIFF  %-26s %.17g, browser %.17g (%lld ulp)\n", what, got, w, ulp);
    failed++;
}

// Prints the lines of a /proc file that start with one of the given keys.
static void show_proc(const char *path, const char *const *keys)
{
    FILE *f = fopen(path, "r");
    char line[256];
    if (!f) {
        say("  %s: cannot open\n", path);
        return;
    }
    while (fgets(line, sizeof line, f))
        for (const char *const *k = keys; *k; k++)
            if (strncmp(line, *k, strlen(*k)) == 0)
                say("  %s", line);
    fclose(f);
}

static int write_test_image(const char *path)
{
    enum { W = 1024, H = 758 };
    unsigned char *img = malloc(W * H);
    if (!img)
        return -1;
    for (int y = 0; y < H; y++)
        for (int x = 0; x < W; x++) {
            int v;
            if (x < 4 || y < 4 || x >= W - 4 || y >= H - 4)
                v = 0;                              // black border: shows whether the whole frame is visible
            else if (y < H / 2)
                v = (x * 16 / W) * 255 / 15;        // 16 grey bands, the e-ink's levels
            else
                v = x * 255 / (W - 1);              // smooth gradient
            img[y * W + x] = (unsigned char)v;
        }
    FILE *f = fopen(path, "wb");
    if (!f) {
        free(img);
        return -1;
    }
    int hdr = fprintf(f, "P5\n%d %d\n255\n", W, H);
    size_t n = fwrite(img, 1, W * H, f);
    int bad = fclose(f) != 0 || n != W * H;
    free(img);
    if (bad)
        return -1;

    // Read it back: the size must be the header plus one byte per pixel.
    f = fopen(path, "rb");
    if (!f)
        return -1;
    fseek(f, 0, SEEK_END);
    long size = ftell(f);
    fclose(f);
    return size == hdr + W * H ? 0 : -1;
}

int selftest(int argc, char **argv, const char *banner)
{
    const char *image = "/tmp/shanshui-test.pgm";
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "-q") == 0)
            quiet = 1;
        else
            image = argv[i];
    }

    say("%s\n", banner);
    char un[300];
    say("system\n");
    if (kobo_uname(un, sizeof un) == 0)
        say("  %s\n", un);
    static const char *const cpu_keys[] = { "Processor", "model name", "Features", "Hardware", "Revision", NULL };
    static const char *const mem_keys[] = { "MemTotal", "MemFree", "Cached", NULL };
    if (!quiet) {
        show_proc("/proc/cpuinfo", cpu_keys);
        show_proc("/proc/meminfo", mem_keys);
    }

    // Expected values: Math.* in Chrome (V8), printed as IEEE bits.
    say("libm (the generator uses sin, cos, atan2, pow, log, sqrt)\n");
    check("sin(1)", sin(1), 0x3feaed548f090ceeULL);
    check("sin(12345.678)", sin(12345.678), 0xbfe687d5890974a5ULL);
    check("sin(-0.7853981633974483)", sin(-0.7853981633974483), 0xbfe6a09e667f3bccULL);
    check("cos(1)", cos(1), 0x3fe14a280fb5068cULL);
    check("cos(-2.5)", cos(-2.5), 0xbfe9a2f7ef858b7dULL);
    check("cos(1e6)", cos(1e6), 0x3fedf9df9906d32cULL);
    check("atan2(1,2)", atan2(1, 2), 0x3fddac670561bb4fULL);
    check("atan2(-3,-0.5)", atan2(-3, -0.5), 0xbffbc66e44cbc074ULL);
    check("atan2(0.1,-7)", atan2(0.1, -7), 0x400904ba0292380fULL);
    check("pow(1.5,0.3)", pow(1.5, 0.3), 0x3ff211ce179a0012ULL);
    check("pow(0.62,7.5)", pow(0.62, 7.5), 0x3f9c650c87bbe294ULL);
    check("pow(128,19)", pow(128, 19), 0x4840000000000000ULL);
    check("log(10)", log(10), 0x40026bb1bbb55516ULL);
    check("log(0.37)", log(0.37), 0xbfefd0ea24bf89b7ULL);
    check("sqrt(2)", sqrt(2), 0x3ff6a09e667f3bcdULL);

    say("prng (Prng.seed / Prng.next)\n");
    check("hash(\"1\")", prng_hash("1"), 0x41aa62ea92000000ULL);
    prng_seed("1");
    check("seed(\"1\") state", prng_state(), 0x426479649393a000ULL);
    check("next 1", prng_next(), 0x3fe5f36467c2e10fULL);
    check("next 2", prng_next(), 0x3fd81adebc433759ULL);
    check("next 3", prng_next(), 0x3fc73a19eb3623e2ULL);
    check("next 4", prng_next(), 0x3fd3df4014a6ad37ULL);
    check("next 5", prng_next(), 0x3fd6167403d46090ULL);
    check("hash(\"1729688000000\")", prng_hash("1729688000000"), 0x48aa60c49bde0c4aULL);
    prng_seed("1729688000000");
    check("seed(time) state", prng_state(), 0x42626d43c2bd6000ULL);
    check("seed(time) next 1", prng_next(), 0x3fdb195af47e7ff1ULL);
    check("seed(time) next 5", (prng_next(), prng_next(), prng_next(), prng_next()), 0x3feb5f087360fb55ULL);

    say("memory\n");
    enum { MB = 16 };
    unsigned char *big = malloc(MB << 20);
    if (!big) {
        say("  FAIL  malloc %d MB\n", MB);
        failed++;
    } else {
        double t = kobo_now();
        memset(big, 0x5a, MB << 20);
        __asm__ volatile("" : : "r"(big) : "memory");   // or GCC drops the memset: nothing reads the buffer
        int ok = big[0] == 0x5a && big[(MB << 20) - 1] == 0x5a;
        say("  %s  malloc + fill %d MB in %.0f ms\n", ok ? "ok  " : "FAIL", MB, (kobo_now() - t) * 1000);
        failed += !ok;
        free(big);
    }

    if (!quiet) {
        say("speed\n");
        double t = kobo_now();
        double acc = 0;
        for (int i = 0; i < 200000; i++)
            acc += sin(i * 0.001) * cos(i * 0.002);
        say("  200k sin+cos: %.0f ms (sum %.6f)\n", (kobo_now() - t) * 1000, acc);
        t = kobo_now();
        for (int i = 0; i < 1000000; i++)
            prng_next();
        say("  1M prng_next: %.0f ms\n", (kobo_now() - t) * 1000);

        t = kobo_now();
        int r = write_test_image(image);
        say("image\n  %s  %s (%.0f ms)\n", r == 0 ? "ok  " : "FAIL", image, (kobo_now() - t) * 1000);
        failed += r != 0;
    }

    say("%s\n", failed ? "SOME CHECKS FAILED" : "all checks passed");
    return failed ? 1 : 0;
}
