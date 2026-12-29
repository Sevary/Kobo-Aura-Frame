// Anti-aliased triangles: exact signed area per pixel, accumulated along each row (the font-rs method), as in
// Shan Shui's raster.c, reduced to one triangle at a time.
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include "render.h"

// VFPv3 has no rounding instructions: newlib's floorf and ceilf are library calls.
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

int screen_init(Screen *s, int w, int h, int mw, int mh, int bg)
{
    memset(s, 0, sizeof *s);
    s->img.px = malloc((size_t)w * h);
    if (!s->img.px)
        return -1;
    s->img.w = w;
    s->img.h = h;
    memset(s->img.px, bg, (size_t)w * h);
    s->sx = (float)w / mw;
    s->sy = (float)h / mh;
    return 0;
}

void screen_free(Screen *s)
{
    gray_free(&s->img);
    free(s->acc);
    memset(s, 0, sizeof *s);
}

// The accumulation cells of one triangle's bounding box [bx0, bx0 + bw) x [by0, by0 + bh).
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

void screen_triangle(Screen *s, const Triangle *t, int g, int alpha, int box[4])
{
    float px[3], py[3];
    float minx = 1e9f, miny = 1e9f, maxx = -1e9f, maxy = -1e9f;
    for (int i = 0; i < 3; i++) {
        px[i] = t->x[i] * s->sx;
        py[i] = t->y[i] * s->sy;
        minx = fmin2(minx, px[i]);
        maxx = fmax2(maxx, px[i]);
        miny = fmin2(miny, py[i]);
        maxy = fmax2(maxy, py[i]);
    }
    box[0] = box[1] = box[2] = box[3] = 0;
    int x0 = ifloor(minx), y0 = ifloor(miny), x1 = iceil(maxx) + 1, y1 = iceil(maxy) + 1;
    if (x0 < 0)
        x0 = 0;
    if (y0 < 0)
        y0 = 0;
    if (x1 > s->img.w)
        x1 = s->img.w;
    if (y1 > s->img.h)
        y1 = s->img.h;
    if (x0 >= x1 || y0 >= y1)
        return;
    Acc A = { NULL, x0, y0, x1 - x0, y1 - y0, x1 - x0 + 3 };
    int need = A.stride * A.bh;
    if (need > s->acc_cap) {
        free(s->acc);
        s->acc_cap = need + need / 4;
        s->acc = malloc(s->acc_cap * sizeof *s->acc);
        if (!s->acc) {
            s->acc_cap = 0;
            return;
        }
    }
    A.a = s->acc;
    memset(A.a, 0, need * sizeof *A.a);
    for (int i = 0; i < 3; i++) {
        int j = (i + 1) % 3;
        acc_seg(&A, px[i] - x0, py[i] - y0, px[j] - x0, py[j] - y0);
    }
    float a = alpha / 255.0f;
    for (int y = 0; y < A.bh; y++) {
        const float *row = A.a + (size_t)y * A.stride;
        uint8_t *dst = s->img.px + (size_t)(y0 + y) * s->img.w + x0;
        float sum = 0;
        for (int x = 0; x < A.bw; x++) {
            sum += row[x];
            float cv = fabsf(sum);
            if (cv < 1.0f / 512)
                continue;
            if (cv > 1)
                cv = 1;
            float v = dst[x] + (g - dst[x]) * cv * a;
            dst[x] = (uint8_t)(v + 0.5f);
        }
    }
    box[0] = x0;
    box[1] = y0;
    box[2] = x1;
    box[3] = y1;
}
