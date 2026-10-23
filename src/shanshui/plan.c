// mountplanner and chunkloader from index.html (lines 3706-3972). Each chunk is generated in the arena, then copied
// into one compact block (points in tenths, colours parsed) and the arena is reset.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "gen.h"
#include "plan.h"

Mem MEM;
static unsigned long total_bytes;

unsigned long chunk_bytes(void)
{
    return total_bytes;
}

// ---- MEM.planmtx: a JS array indexed by any integer; unset entries are undefined, which acts like NaN ----

static double *pm;
static long pm_base, pm_n;

static double pm_get(long k)
{
    return k >= pm_base && k < pm_base + pm_n ? pm[k - pm_base] : NAN;
}

static void pm_set(long k, double v)
{
    if (pm_n == 0) {
        pm_base = k;
    }
    if (k < pm_base || k >= pm_base + pm_n) {
        long lo = k < pm_base ? k - 256 : pm_base;
        long hi = k >= pm_base + pm_n ? k + 256 : pm_base + pm_n;
        if (pm_n == 0) {
            lo = k - 256;
            hi = k + 256;
        }
        double *nv = malloc((hi - lo) * sizeof *nv);
        for (long i = 0; i < hi - lo; i++)
            nv[i] = NAN;
        if (pm_n)
            memcpy(nv + (pm_base - lo), pm, pm_n * sizeof *pm);
        free(pm);
        pm = nv;
        pm_base = lo;
        pm_n = hi - lo;
    }
    pm[k - pm_base] = v;
}

void mem_init(void)
{
    free(MEM.chunks);
    memset(&MEM, 0, sizeof MEM);
    MEM.cwid = 512;
    free(pm);
    pm = NULL;
    pm_base = pm_n = 0;
}

// ---- mountplanner ----

typedef struct {
    char tag[12];
    double x, y;
} Plan;

typedef struct {
    Plan *v;
    int n, cap;
} Reg;

static double samp = 0.03;

static double ns(double x, double y)
{
    return js_max(noise(x * samp, 0, 0) - 0.55, 0) * 2;
}

static double yr(double x)
{
    return noise(x * 0.01, PI, 0);
}

static int locmax(double x, double y, double r)
{
    double z0 = ns(x, y);
    if (z0 <= 0.3)
        return 0;
    for (double i = x - r; i < x + r; i++)
        for (double j = y - r; j < y + r; j++)
            if (ns(i, j) > z0)
                return 0;
    return 1;
}

static int chadd(Reg *reg, const char *tag, double x, double y, double mind)
{
    for (int k = 0; k < reg->n; k++)
        if (fabs(reg->v[k].x - x) < mind)
            return 0;
    if (reg->n == reg->cap) {
        reg->cap = reg->cap ? reg->cap * 2 : 16;
        reg->v = realloc(reg->v, reg->cap * sizeof *reg->v);
    }
    Plan *p = &reg->v[reg->n++];
    snprintf(p->tag, sizeof p->tag, "%s", tag);
    p->x = x;
    p->y = y;
    return 1;
}

static Reg mountplanner(double xmin, double xmax)
{
    Reg reg = { 0 };
    double xstep = 5;
    double mwid = 200;
    for (double i = xmin; i < xmax; i += xstep) {
        long i1 = (long)floor(i / xstep);
        double v = pm_get(i1);
        pm_set(i1, v == v && v != 0 ? v : 0);      // MEM.planmtx[i1] || 0
    }
    for (double i = xmin; i < xmax; i += xstep) {
        double j;
        for (j = 0; j < yr(i) * 480; j += 30) {
            if (locmax(i, j, 2)) {
                double xof = i + 2 * (rnd() - 0.5) * 500;
                double yof = j + 300;
                if (chadd(&reg, "mount", xof, yof, 10)) {
                    for (double k = floor((xof - mwid) / xstep); k < (xof + mwid) / xstep; k++)
                        pm_set((long)k, pm_get((long)k) + 1);
                }
            }
        }
        if (fmod(fabs(i), 1000) < js_max(1, xstep - 1)) {
            double y = 280 - rnd() * 50;
            chadd(&reg, "distmount", i, y, 10);
        }
    }
    for (double i = xmin; i < xmax; i += xstep) {
        if (pm_get((long)floor(i / xstep)) == 0) {
            if (rnd() < 0.01) {
                for (double j = 0; j < 4 * rnd(); j++) {
                    double x = i + 2 * (rnd() - 0.5) * 700;
                    chadd(&reg, "flatmount", x, 700 - j * 50, 10);
                }
            }
        }
    }
    for (double i = xmin; i < xmax; i += xstep) {
        if (rnd() < 0.2) {
            double y = 300 + rnd() * 390;
            chadd(&reg, "boat", i, y, 400);
        }
    }
    return reg;
}

// ---- chunks ----

static void parse_css(const char *s, uint8_t out[4])
{
    out[0] = out[1] = out[2] = out[3] = 0;
    if (strcmp(s, "white") == 0) {
        out[0] = out[1] = out[2] = out[3] = 255;
        return;
    }
    if (strcmp(s, "black") == 0) {
        out[3] = 255;
        return;
    }
    double v[4] = { 0, 0, 0, 1 };
    int k = 0;
    const char *p = strchr(s, '(');
    if (!p)
        return;     // "none" and anything unknown: nothing drawn
    p++;
    while (k < 4 && *p) {
        char *end;
        if (strncmp(p, "NaN", 3) == 0) {
            v[k] = -1000;
            end = (char *)p + 3;
        } else {
            v[k] = strtod(p, &end);
        }
        k++;
        p = end;
        while (*p == ',' || *p == ' ')
            p++;
        if (*p == ')')
            break;
    }
    for (int i = 0; i < 3; i++)
        out[i] = (uint8_t)(v[i] < 0 ? 0 : v[i] > 255 ? 255 : v[i] + 0.5);
    double a = v[3] < 0 ? 0 : v[3] > 1 ? 1 : v[3];
    out[3] = (uint8_t)(a * 255 + 0.5);
}

static uint32_t fnv(uint32_t h, const char *s)
{
    for (; *s; s++) {
        h ^= (unsigned char)*s;
        h *= 16777619u;
    }
    return h;
}

// Copies a generated chunk out of the arena.
static Chunk *finish(const char *tag, double x, double y, const Canv *c)
{
    int nshape = 0;
    long npts = 0;
    for (int i = 0; i < c->n; i++)
        if (c->v[i]->kind == SH_POLY) {
            nshape++;
            npts += c->v[i]->n;
        }
    size_t size = sizeof(Chunk) + nshape * sizeof(DShape) + npts * 2 * sizeof(int32_t);
    total_bytes += size;
    Chunk *ch = malloc(size);
    if (!ch) {
        fprintf(stderr, "shanshui: out of memory (chunk of %lu bytes)\n", (unsigned long)size);
        exit(3);
    }
    memset(ch, 0, sizeof *ch);
    snprintf(ch->tag, sizeof ch->tag, "%s", tag);
    ch->x = x;
    ch->y = y;
    ch->nshape = nshape;
    ch->elements = c->n;
    ch->shapes = (DShape *)(ch + 1);
    int32_t *xy = (int32_t *)(ch->shapes + nshape);
    uint32_t h = 2166136261u;
    uint32_t bytes = 0;
    int k = 0;
    double bx0 = 1e300, bx1 = -1e300;
    for (int i = 0; i < c->n; i++) {
        const Shape *s = c->v[i];
        if (js_trace && s->svg) {
            h = fnv(h, s->svg);
            bytes += strlen(s->svg);
        }
        if (s->kind != SH_POLY)
            continue;
        DShape *d = &ch->shapes[k++];
        d->n = s->n;
        d->xy = xy;
        memcpy(xy, s->xy, s->n * 2 * sizeof *xy);
        xy += s->n * 2;
        parse_css(s->fil, d->fill);
        parse_css(s->str, d->stroke);
        d->wid = (float)s->wid;
        double w = d->stroke[3] && d->wid > 0 ? d->wid / 2 : 0;
        for (int j = 0; j < s->n; j++) {
            double x = s->xy[2 * j] * 0.1;
            if (x - w < bx0)
                bx0 = x - w;
            if (x + w > bx1)
                bx1 = x + w;
        }
    }
    ch->bx0 = bx0;
    ch->bx1 = bx1;
    ch->size = size;
    ch->hash = h;
    ch->bytes = bytes;
    ch->id = MEM.created++;
    return ch;
}

static void add(Chunk *nch)
{
    if (MEM.n == MEM.cap) {
        MEM.cap = MEM.cap ? MEM.cap * 2 : 64;
        MEM.chunks = realloc(MEM.chunks, MEM.cap * sizeof *MEM.chunks);
    }
    int at = MEM.n;
    if (MEM.n == 0) {
        at = 0;
    } else if (nch->y <= MEM.chunks[0]->y) {
        at = 0;
    } else if (nch->y >= MEM.chunks[MEM.n - 1]->y) {
        at = MEM.n;
    } else {
        for (int j = 0; j < MEM.n - 1; j++) {
            if (MEM.chunks[j]->y <= nch->y && nch->y <= MEM.chunks[j + 1]->y) {
                at = j + 1;
                break;
            }
        }
    }
    memmove(MEM.chunks + at + 1, MEM.chunks + at, (MEM.n - at) * sizeof *MEM.chunks);
    MEM.chunks[at] = nch;
    MEM.n++;
}

static char *chunk_svg(const Canv *c)
{
    if (!js_trace)
        return NULL;
    size_t n = 1;
    for (int i = 0; i < c->n; i++)
        n += c->v[i]->svg ? strlen(c->v[i]->svg) : 0;
    char *s = malloc(n), *w = s;
    for (int i = 0; i < c->n; i++)
        if (c->v[i]->svg) {
            size_t l = strlen(c->v[i]->svg);
            memcpy(w, c->v[i]->svg, l);
            w += l;
        }
    *w = 0;
    return s;
}

static void emit(const char *tag, double x, double y, Canv *c, void (*on_chunk)(const Chunk *, const char *))
{
    Chunk *ch = finish(tag, x, y, c);
    add(ch);
    if (on_chunk) {     // after add(): the callback may draw MEM with the new chunk in it
        char *svg = chunk_svg(c);
        on_chunk(ch, svg);
        free(svg);
    }
    arena_reset();
}

void chunkloader(double xmin, double xmax, void (*on_chunk)(const Chunk *ch, const char *svg))
{
    while (xmax > MEM.xmax - MEM.cwid || xmin < MEM.xmin + MEM.cwid) {
        Reg plan;
        if (xmax > MEM.xmax - MEM.cwid) {
            plan = mountplanner(MEM.xmax, MEM.xmax + MEM.cwid);
            MEM.xmax = MEM.xmax + MEM.cwid;
        } else {
            plan = mountplanner(MEM.xmin - MEM.cwid, MEM.xmin);
            MEM.xmin = MEM.xmin - MEM.cwid;
        }
        for (int i = 0; i < plan.n; i++) {
            const Plan *p = &plan.v[i];
            Canv *c = canv_new();
            if (strcmp(p->tag, "mount") == 0) {
                double seed = i * 2 * rnd();
                mountain(c, p->x, p->y, seed, MOUNT_ARGS());
                emit(p->tag, p->x, p->y, c, on_chunk);
                c = canv_new();
                water(c, p->x, p->y, i * 2);
                emit(p->tag, p->x, p->y - 10000, c, on_chunk);
            } else if (strcmp(p->tag, "flatmount") == 0) {
                double seed = 2 * rnd() * PI;
                double wid = 600 + rnd() * 400;
                double cho = 0.5 + rnd() * 0.2;
                flatMount(c, p->x, p->y, seed, MOUNT_ARGS(.wid = wid, .hei = 100, .cho = cho));
                emit(p->tag, p->x, p->y, c, on_chunk);
            } else if (strcmp(p->tag, "distmount") == 0) {
                double seed = rnd() * 100;
                double len = randChoice(500, 1000, 1500);
                distMount(c, p->x, p->y, seed, MOUNT_ARGS(.hei = 150, .len = len));
                emit(p->tag, p->x, p->y, c, on_chunk);
            } else if (strcmp(p->tag, "boat") == 0) {
                double seed = rnd();
                int fli = randChoice(1, 0) != 0;
                boat01(c, p->x, p->y, seed, ARCH_ARGS(.sca = p->y / 800, .fli = fli));
                emit(p->tag, p->x, p->y, c, on_chunk);
            }
        }
        free(plan.v);
    }
}

void mem_prune(double xmin)
{
    int k = 0;
    for (int i = 0; i < MEM.n; i++) {
        if (MEM.chunks[i]->x > xmin) {
            MEM.chunks[k++] = MEM.chunks[i];
        } else {
            total_bytes -= MEM.chunks[i]->size;
            free(MEM.chunks[i]);
        }
    }
    MEM.n = k;
}

void chunkrender(double xmin, double xmax, void (*visit)(const Chunk *ch, void *ctx), void *ctx)
{
    for (int i = 0; i < MEM.n; i++)
        if (xmin - MEM.cwid < MEM.chunks[i]->x && MEM.chunks[i]->x < xmax + MEM.cwid)
            visit(MEM.chunks[i], ctx);
}
