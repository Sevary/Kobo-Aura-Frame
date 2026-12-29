// Anti-aliased polygon rasterizer for the generator's polylines.
//   Fill: the polyline closed, nonzero winding. Coverage is exact signed area per pixel, accumulated along each row
//   (the font-rs method), and clamped to 1 where shapes overlap themselves.
//   Stroke: every segment becomes a quad of the stroke width, every inner vertex a bevel triangle, all oriented the
//   same way and accumulated together, so overlaps add up to a union. SVG's miter joins and butt caps differ only
//   in the corners, which at 1-3 px is invisible.
// Fill, then stroke, each composited with its own alpha in painter's order, in grey.
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "raster.h"

// VFPv3 has no rounding instructions: newlib's floorf, ceilf, fminf and fmaxf are library calls. Coordinates here are
// well inside the int range.
static inline int ifloor(float v)
{
    int i = (int)v;
    return i - (v < i);
}

static inline int iceil(float v)
{
    int i = (int)v;
    return i + (v > i);
}

static inline float fmin2(float a, float b) { return a < b ? a : b; }
static inline float fmax2(float a, float b) { return a > b ? a : b; }

void canvas_init(Canvas *c, int w, int h, double s)
{
    memset(c, 0, sizeof *c);
    c->w = w;
    c->h = h;
    c->s = s;
    c->px = malloc((size_t)w * h * sizeof *c->px);
    c->ink_k = 1;
    c->alpha_k = 1;
    canvas_clear_cols(c, 0, w);
}

void canvas_free(Canvas *c)
{
    free(c->px);
    free(c->acc);
    memset(c, 0, sizeof *c);
}

void canvas_set_tone(Canvas *c, int ink, double alpha)
{
    c->ink_k = (255.0f - ink) / (255.0f - 100.0f);
    c->alpha_k = (float)alpha;
}

void canvas_clear_cols(Canvas *c, int a, int b)
{
    if (a < 0)
        a = 0;
    if (b > c->w)
        b = c->w;
    for (int y = 0; y < c->h && a < b; y++) {
        uint16_t *row = c->px + (size_t)y * c->w;
        for (int x = a; x < b; x++)
            row[x] = 65535;
    }
    c->cx0 = a;
    c->cx1 = b;
}

void canvas_set_clip(Canvas *c, int a, int b)
{
    c->cx0 = a < 0 ? 0 : a;
    c->cx1 = b > c->w ? c->w : b;
}

void canvas_shift(Canvas *c, long dp)
{
    c->p0 += dp;
    if (dp >= c->w || -dp >= c->w) {
        canvas_clear_cols(c, 0, c->w);
        return;
    }
    for (int y = 0; y < c->h; y++) {
        uint16_t *row = c->px + (size_t)y * c->w;
        if (dp > 0)
            memmove(row, row + dp, (c->w - dp) * sizeof *row);
        else if (dp < 0)
            memmove(row - dp, row, (c->w + dp) * sizeof *row);
    }
    if (dp > 0)
        canvas_clear_cols(c, c->w - (int)dp, c->w);
    else if (dp < 0)
        canvas_clear_cols(c, 0, (int)-dp);
}

// ---- one shape's coverage: a bounding box [bx0, bx0 + bw) x [by0, by0 + bh) of accumulation cells ----

typedef struct {
    float *a;
    int bx0, by0, bw, bh, stride;
} Acc;

// font-rs draw_line, in bounding-box coordinates; x within [0, bw], y within [0, bh].
static void acc_line(Acc *A, float x0, float y0, float x1, float y1)
{
    if (y0 == y1)
        return;
    float dir;
    if (y0 < y1) {
        dir = 1;
    } else {
        dir = -1;
        float t = x0;
        x0 = x1;
        x1 = t;
        t = y0;
        y0 = y1;
        y1 = t;
    }
    float dxdy = (x1 - x0) / (y1 - y0);
    float x = x0;
    if (y0 < 0) {
        x -= y0 * dxdy;
        y0 = 0;
    }
    if (y1 > A->bh)
        y1 = (float)A->bh;
    for (int y = (int)y0; y < A->bh && y < y1; y++) {
        float *row = A->a + (size_t)y * A->stride;
        float dy = fmin2((float)(y + 1), y1) - fmax2((float)y, y0);
        float xnext = x + dxdy * dy;
        float d = dy * dir;
        float xa = x < xnext ? x : xnext, xb = x < xnext ? xnext : x;
        if (xa < 0)
            xa = 0;
        if (xb < 0)
            xb = 0;
        int xai = ifloor(xa);
        float xa_floor = (float)xai;
        int xbi = iceil(xb);
        float xb_ceil = (float)xbi;
        if (xbi <= xai + 1) {
            float xmf = 0.5f * (xa + xb) - xa_floor;
            row[xai] += d - d * xmf;
            row[xai + 1] += d * xmf;
        } else {
            float s = 1.0f / (xb - xa);
            float xaf = xa - xa_floor;
            float a0 = 0.5f * s * (1 - xaf) * (1 - xaf);
            float xbf = xb - xb_ceil + 1;
            float am = 0.5f * s * xbf * xbf;
            row[xai] += d * a0;
            if (xbi == xai + 2) {
                row[xai + 1] += d * (1 - a0 - am);
            } else {
                float a1 = s * (1.5f - xaf);
                row[xai + 1] += d * (a1 - a0);
                for (int xi = xai + 2; xi < xbi - 1; xi++)
                    row[xi] += d * s;
                float a2 = a1 + (xbi - xai - 3) * s;
                row[xbi - 1] += d * (1 - a2 - am);
            }
            row[xbi] += d * am;
        }
        x = xnext;
    }
}

// A segment in box coordinates, clipped in x: what lies left of the box moves onto its left edge (it still counts
// for the winding of everything to its right); what lies right of it can't affect any visible cell.
static void acc_seg(Acc *A, float x0, float y0, float x1, float y1)
{
    float w = (float)A->bw;
    if (x0 > w && x1 > w)
        return;
    if ((x0 - w) * (x1 - w) < 0) {      // crosses the right edge: keep the left part
        float t = (w - x0) / (x1 - x0);
        float ym = y0 + t * (y1 - y0);
        if (x0 > w) {
            x0 = w;
            y0 = ym;
        } else {
            x1 = w;
            y1 = ym;
        }
    }
    if (x0 < 0 && x1 < 0) {
        acc_line(A, 0, y0, 0, y1);
        return;
    }
    if (x0 * x1 < 0) {                  // crosses the left edge
        float t = (0 - x0) / (x1 - x0);
        float ym = y0 + t * (y1 - y0);
        if (x0 < 0) {
            acc_line(A, 0, y0, 0, ym);
            acc_line(A, 0, ym, x1, y1);
        } else {
            acc_line(A, x0, y0, 0, ym);
            acc_line(A, 0, ym, 0, y1);
        }
        return;
    }
    acc_line(A, x0, y0, x1, y1);
}

static int acc_begin(Canvas *c, Acc *A, float minx, float miny, float maxx, float maxy)
{
    if (!(minx > -1e6f && maxx < 1e6f && miny > -1e6f && maxy < 1e6f))
        return 0;   // NaN or absurd coordinates
    int x0 = ifloor(minx), y0 = ifloor(miny);
    int x1 = iceil(maxx) + 1, y1 = iceil(maxy) + 1;
    if (x0 < c->cx0)
        x0 = c->cx0;
    if (y0 < 0)
        y0 = 0;
    if (x1 > c->cx1)
        x1 = c->cx1;
    if (y1 > c->h)
        y1 = c->h;
    if (x0 >= x1 || y0 >= y1)
        return 0;
    A->bx0 = x0;
    A->by0 = y0;
    A->bw = x1 - x0;
    A->bh = y1 - y0;
    A->stride = A->bw + 3;
    int need = A->stride * A->bh;
    if (need > c->acc_cap) {
        free(c->acc);
        c->acc_cap = need + need / 4;
        c->acc = malloc(c->acc_cap * sizeof *c->acc);
    }
    A->a = c->acc;
    memset(A->a, 0, need * sizeof *A->a);
    return 1;
}

// Blends grey g (0..255) with opacity alpha (0..1) through the coverage in A.
static void acc_composite(Canvas *c, const Acc *A, int g, float alpha)
{
    uint32_t src = (uint32_t)g * 257;
    for (int y = 0; y < A->bh; y++) {
        const float *row = A->a + (size_t)y * A->stride;
        uint16_t *dst = c->px + (size_t)(A->by0 + y) * c->w + A->bx0;
        float sum = 0;
        for (int x = 0; x < A->bw; x++) {
            sum += row[x];
            float cv = fabsf(sum);
            if (cv < 1.0f / 512)
                continue;
            if (cv > 1)
                cv = 1;
            float a = cv * alpha;
            dst[x] = (uint16_t)(dst[x] + ((float)src - dst[x]) * a + 0.5f);
        }
    }
}

// Grey of a CSS colour, after the ink tone: the browser's greys darkened towards black, white kept white.
static int grey_of(const Canvas *c, const uint8_t rgba[4])
{
    int g = (rgba[0] * 299 + rgba[1] * 587 + rgba[2] * 114 + 500) / 1000;
    float t = 255 - (255 - g) * c->ink_k;
    return t < 0 ? 0 : t > 255 ? 255 : (int)(t + 0.5f);
}

static float alpha_of(const Canvas *c, const uint8_t rgba[4])
{
    float a = rgba[3] / 255.0f * c->alpha_k;
    return a > 1 ? 1 : a;
}

// ---- shapes ----

static float *pts_buf;
static int pts_cap;

static float *to_pixels(Canvas *c, const DShape *s)
{
    if (s->n * 2 > pts_cap) {
        free(pts_buf);
        pts_cap = s->n * 2 + 256;
        pts_buf = malloc(pts_cap * sizeof *pts_buf);
    }
    for (int i = 0; i < s->n; i++) {
        pts_buf[2 * i] = (float)(s->xy[2 * i] * 0.1 * c->s - c->p0);
        pts_buf[2 * i + 1] = (float)(s->xy[2 * i + 1] * 0.1 * c->s);
    }
    return pts_buf;
}

static void fill(Canvas *c, const float *p, int n, const uint8_t rgba[4])
{
    float minx = p[0], maxx = p[0], miny = p[1], maxy = p[1];
    for (int i = 1; i < n; i++) {
        minx = fmin2(minx, p[2 * i]);
        maxx = fmax2(maxx, p[2 * i]);
        miny = fmin2(miny, p[2 * i + 1]);
        maxy = fmax2(maxy, p[2 * i + 1]);
    }
    Acc A;
    if (!acc_begin(c, &A, minx, miny, maxx, maxy))
        return;
    float ox = (float)A.bx0, oy = (float)A.by0;
    for (int i = 0; i < n; i++) {
        int j = i + 1 < n ? i + 1 : 0;
        acc_seg(&A, p[2 * i] - ox, p[2 * i + 1] - oy, p[2 * j] - ox, p[2 * j + 1] - oy);
    }
    acc_composite(c, &A, grey_of(c, rgba), alpha_of(c, rgba));
}

// Adds a small convex polygon (quad or triangle) with positive orientation.
static void acc_poly(Acc *A, const float *q, int n, float ox, float oy)
{
    float area = 0;
    for (int i = 0; i < n; i++) {
        int j = (i + 1) % n;
        area += q[2 * i] * q[2 * j + 1] - q[2 * j] * q[2 * i + 1];
    }
    for (int i = 0; i < n; i++) {
        int a = area >= 0 ? i : n - 1 - i;
        int b = area >= 0 ? (i + 1) % n : (2 * n - 2 - i) % n;
        acc_seg(A, q[2 * a] - ox, q[2 * a + 1] - oy, q[2 * b] - ox, q[2 * b + 1] - oy);
    }
}

static void stroke_path(Canvas *c, const float *p, int n, float width, const uint8_t rgba[4])
{
    float hw = width * 0.5f;
    float minx = p[0], maxx = p[0], miny = p[1], maxy = p[1];
    for (int i = 1; i < n; i++) {
        minx = fmin2(minx, p[2 * i]);
        maxx = fmax2(maxx, p[2 * i]);
        miny = fmin2(miny, p[2 * i + 1]);
        maxy = fmax2(maxy, p[2 * i + 1]);
    }
    Acc A;
    if (!acc_begin(c, &A, minx - hw - 1, miny - hw - 1, maxx + hw + 1, maxy + hw + 1))
        return;
    float ox = (float)A.bx0, oy = (float)A.by0;
    float pnx = 0, pny = 0;
    int have_prev = 0;
    for (int i = 0; i + 1 < n; i++) {
        float x0 = p[2 * i], y0 = p[2 * i + 1], x1 = p[2 * i + 2], y1 = p[2 * i + 3];
        float dx = x1 - x0, dy = y1 - y0;
        float len = sqrtf(dx * dx + dy * dy);
        if (len < 1e-6f)
            continue;
        float nx = -dy / len * hw, ny = dx / len * hw;
        float q[8] = { x0 + nx, y0 + ny, x1 + nx, y1 + ny, x1 - nx, y1 - ny, x0 - nx, y0 - ny };
        acc_poly(&A, q, 4, ox, oy);
        if (have_prev) {    // bevel join at (x0, y0) on both sides; the inner one lies inside the quads anyway
            float t1[6] = { x0, y0, x0 + pnx, y0 + pny, x0 + nx, y0 + ny };
            float t2[6] = { x0, y0, x0 - pnx, y0 - pny, x0 - nx, y0 - ny };
            acc_poly(&A, t1, 3, ox, oy);
            acc_poly(&A, t2, 3, ox, oy);
        }
        pnx = nx;
        pny = ny;
        have_prev = 1;
    }
    acc_composite(c, &A, grey_of(c, rgba), alpha_of(c, rgba));
}

int canvas_chunk_cols(const Canvas *c, const Chunk *ch, int *a, int *b)
{
    double x0 = ch->bx0 * c->s - c->p0 - 2, x1 = ch->bx1 * c->s - c->p0 + 3;
    if (!(x1 > 0 && x0 < c->w))
        return 0;
    *a = x0 < 0 ? 0 : (int)x0;
    *b = x1 > c->w ? c->w : (int)x1;
    return *a < *b;
}

void canvas_draw_chunk(Canvas *c, const Chunk *ch)
{
    double u0 = (c->p0 + c->cx0) / c->s, u1 = (c->p0 + c->cx1) / c->s;
    if (ch->bx1 < u0 - 10 || ch->bx0 > u1 + 10)
        return;
    for (int k = 0; k < ch->nshape; k++) {
        const DShape *s = &ch->shapes[k];
        if (s->n < 2)
            continue;
        // Quick reject on the stored tenths before converting anything.
        int32_t minx = s->xy[0], maxx = s->xy[0];
        for (int i = 1; i < s->n; i++) {
            if (s->xy[2 * i] < minx)
                minx = s->xy[2 * i];
            if (s->xy[2 * i] > maxx)
                maxx = s->xy[2 * i];
        }
        double vx0 = (c->p0 + c->cx0) / c->s * 10 - 100, vx1 = (c->p0 + c->cx1) / c->s * 10 + 100;
        if (maxx < vx0 || minx > vx1)
            continue;
        float *p = to_pixels(c, s);
        if (s->fill[3] && s->n >= 3)
            fill(c, p, s->n, s->fill);
        if (s->stroke[3] && s->wid > 0)
            stroke_path(c, p, s->n, s->wid * (float)c->s, s->stroke);
    }
}

int canvas_write_pgm(const Canvas *c, const char *path, int x0, int w)
{
    FILE *f = fopen(path, "wb");
    if (!f)
        return -1;
    fprintf(f, "P5\n%d %d\n255\n", w, c->h);
    unsigned char *row = malloc(w);
    for (int y = 0; y < c->h; y++) {
        const uint16_t *src = c->px + (size_t)y * c->w + x0;
        for (int x = 0; x < w; x++)
            row[x] = (unsigned char)((src[x] + 128) / 257);
        fwrite(row, 1, w, f);
    }
    free(row);
    return fclose(f) == 0 ? 0 : -1;
}
