// The picture and its error (primitive's core.go in grey): the best grey for a triangle, how the error changes if it
// is added, and adding it.
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include "model.h"

// xorshift64*, and Box-Muller for normal steps.
uint32_t rng_next(uint64_t *s)
{
    uint64_t x = *s;
    x ^= x >> 12;
    x ^= x << 25;
    x ^= x >> 27;
    *s = x;
    return (uint32_t)((x * 2685821657736338717ULL) >> 32);
}

int rng_int(uint64_t *s, int n) { return (int)(((uint64_t)rng_next(s) * (uint32_t)n) >> 32); }

double rng_normal(uint64_t *s)
{
    double u = (rng_next(s) + 1.0) / 4294967297.0, v = rng_next(s) / 4294967296.0;
    return sqrt(-2 * log(u)) * cos(2 * M_PI * v);
}

void model_init(Model *m, const Gray *target, uint64_t seed)
{
    memset(m, 0, sizeof *m);
    m->w = target->w;
    m->h = target->h;
    m->target = target->px;
    size_t n = (size_t)m->w * m->h;
    uint64_t sum = 0;
    for (size_t i = 0; i < n; i++)
        sum += target->px[i];
    m->background = (int)((sum + n / 2) / n);
    m->current = malloc(n);
    memset(m->current, m->background, n);
    for (size_t i = 0; i < n; i++) {
        int d = target->px[i] - m->background;
        m->err += d * d;
    }
    m->lines = malloc(sizeof *m->lines * m->h);
    m->rng = seed ? seed : 88172645463325252ULL;
}

void model_free(Model *m)
{
    free(m->current);
    free(m->lines);
    memset(m, 0, sizeof *m);
}

double model_rms(const Model *m) { return sqrt((double)m->err / ((double)m->w * m->h)) / 255; }

// round(x / 255) for 0 <= x <= 65025 without a division (the Cortex-A8 has no divide instruction).
static inline int div255(int x)
{
    x += 128;
    return (x + (x >> 8)) >> 8;
}

// The grey that, drawn with opacity alpha over the current picture, comes closest to the photo on these rows:
// the mean of current + (target - current) * 255 / alpha, clamped to 0..255.
static int best_grey(const Model *m, int n, int alpha)
{
    int k = 255 * 256 / alpha;
    int64_t sum = 0;
    long count = 0;
    for (int l = 0; l < n; l++) {
        const Scanline *s = &m->lines[l];
        const uint8_t *t = m->target + (size_t)s->y * m->w;
        const uint8_t *c = m->current + (size_t)s->y * m->w;
        int32_t row = 0;
        for (int x = s->x1; x <= s->x2; x++)
            row += (t[x] - c[x]) * k + c[x] * 256;
        sum += row;
        count += s->x2 - s->x1 + 1;
    }
    if (count == 0)
        return 0;
    int64_t g = (sum / count) >> 8;
    return g < 0 ? 0 : g > 255 ? 255 : (int)g;
}

int64_t model_energy(Model *m, const Triangle *t, int alpha, int *grey)
{
    m->evals++;
    int n = triangle_rasterize(m, t);
    int g = best_grey(m, n, alpha);
    *grey = g;
    int ga = g * alpha, na = 255 - alpha;
    int64_t delta = 0;
    for (int l = 0; l < n; l++) {
        const Scanline *s = &m->lines[l];
        const uint8_t *tp = m->target + (size_t)s->y * m->w;
        const uint8_t *cp = m->current + (size_t)s->y * m->w;
        int32_t row = 0;        // at most 256 pixels * 65025 per row: fits
        for (int x = s->x1; x <= s->x2; x++) {
            int c = cp[x], v = div255(c * na + ga);
            int d0 = tp[x] - c, d1 = tp[x] - v;
            row += d1 * d1 - d0 * d0;
        }
        delta += row;
    }
    return m->err + delta;
}

// Draws t in grey g into the picture and updates the error.
static void model_add(Model *m, const Triangle *t, int alpha, int g)
{
    int n = triangle_rasterize(m, t);
    int ga = g * alpha, na = 255 - alpha;
    for (int l = 0; l < n; l++) {
        const Scanline *s = &m->lines[l];
        const uint8_t *tp = m->target + (size_t)s->y * m->w;
        uint8_t *cp = m->current + (size_t)s->y * m->w;
        for (int x = s->x1; x <= s->x2; x++) {
            int c = cp[x], v = div255(c * na + ga);
            int d0 = tp[x] - c, d1 = tp[x] - v;
            m->err += d1 * d1 - d0 * d0;
            cp[x] = (uint8_t)v;
        }
    }
}

// primitive's BestRandomState: the best of n random triangles.
static int64_t best_random(Model *m, const Effort *e, Triangle *best)
{
    int64_t best_e = 0;
    int g;
    for (int i = 0; i < e->candidates; i++) {
        Triangle t;
        triangle_random(m, &t);
        int64_t en = model_energy(m, &t, e->alpha, &g);
        if (i == 0 || en < best_e) {
            best_e = en;
            *best = t;
        }
    }
    return best_e;
}

// primitive's HillClimb: mutate, keep what helps, stop after age useless mutations in a row.
static int64_t hill_climb(Model *m, const Effort *e, Triangle *t, int64_t en)
{
    int g;
    for (int age = 0; age < e->age; age++) {
        Triangle c = *t;
        triangle_mutate(m, &c);
        int64_t ec = model_energy(m, &c, e->alpha, &g);
        if (ec < en) {
            en = ec;
            *t = c;
            age = -1;
        }
    }
    return en;
}

void model_step(Model *m, const Effort *e, Triangle *t, int *grey)
{
    int64_t best_e = 0;
    int runs = e->runs > 0 ? e->runs : 1;
    for (int r = 0; r < runs; r++) {
        Triangle c;
        int64_t en = best_random(m, e, &c);
        en = hill_climb(m, e, &c, en);
        if (r == 0 || en < best_e) {
            best_e = en;
            *t = c;
        }
    }
    model_energy(m, t, e->alpha, grey);
    model_add(m, t, e->alpha, *grey);
}
