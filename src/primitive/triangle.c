// Triangles as primitive makes them: a small random one, mutated one vertex at a time; never too thin (every angle
// over 15 degrees); scan-converted at pixel centres.
#include <math.h>
#include "model.h"

enum { MARGIN = 16 };       // vertices may lie this far outside the picture

static float clampf(float v, float lo, float hi) { return v < lo ? lo : v > hi ? hi : v; }

// The angle at vertex a, in degrees.
static double angle_at(const Triangle *t, int a, int b, int c)
{
    double x1 = t->x[b] - t->x[a], y1 = t->y[b] - t->y[a];
    double x2 = t->x[c] - t->x[a], y2 = t->y[c] - t->y[a];
    double d1 = sqrt(x1 * x1 + y1 * y1), d2 = sqrt(x2 * x2 + y2 * y2);
    if (d1 == 0 || d2 == 0)
        return 0;
    double cosv = (x1 * x2 + y1 * y2) / (d1 * d2);
    if (cosv > 1)
        cosv = 1;
    if (cosv < -1)
        cosv = -1;
    return acos(cosv) * (180 / M_PI);
}

static int valid(const Triangle *t)
{
    return angle_at(t, 0, 1, 2) > 15 && angle_at(t, 1, 2, 0) > 15 && angle_at(t, 2, 0, 1) > 15;
}

// One vertex moves by a normal step of 16 pixels; repeated until the triangle is valid.
void triangle_mutate(Model *m, Triangle *t)
{
    for (;;) {
        int i = rng_int(&m->rng, 3);
        t->x[i] = clampf(t->x[i] + (float)(rng_normal(&m->rng) * 16), -MARGIN, m->w - 1 + MARGIN);
        t->y[i] = clampf(t->y[i] + (float)(rng_normal(&m->rng) * 16), -MARGIN, m->h - 1 + MARGIN);
        if (valid(t))
            return;
    }
}

void triangle_random(Model *m, Triangle *t)
{
    float x = (float)rng_int(&m->rng, m->w), y = (float)rng_int(&m->rng, m->h);
    t->x[0] = x;
    t->y[0] = y;
    for (int i = 1; i < 3; i++) {
        t->x[i] = x + rng_int(&m->rng, 31) - 15;
        t->y[i] = y + rng_int(&m->rng, 31) - 15;
    }
    triangle_mutate(m, t);
}

// VFPv3 has no rounding instructions; floorf and ceilf would be library calls.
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

int triangle_rasterize(const Model *m, const Triangle *t)
{
    float miny = t->y[0], maxy = t->y[0];
    for (int i = 1; i < 3; i++) {
        if (t->y[i] < miny)
            miny = t->y[i];
        if (t->y[i] > maxy)
            maxy = t->y[i];
    }
    int y0 = iceil(miny - 0.5f), y1 = ifloor(maxy - 0.5f);
    if (y0 < 0)
        y0 = 0;
    if (y1 > m->h - 1)
        y1 = m->h - 1;
    int n = 0;
    for (int y = y0; y <= y1; y++) {
        float yc = y + 0.5f, xl = 1e9f, xr = -1e9f;
        for (int e = 0; e < 3; e++) {
            float ax = t->x[e], ay = t->y[e], bx = t->x[(e + 1) % 3], by = t->y[(e + 1) % 3];
            if ((ay <= yc && by > yc) || (by <= yc && ay > yc)) {
                float x = ax + (yc - ay) * (bx - ax) / (by - ay);
                if (x < xl)
                    xl = x;
                if (x > xr)
                    xr = x;
            }
        }
        int x1 = iceil(xl - 0.5f), x2 = ifloor(xr - 0.5f);
        if (x1 < 0)
            x1 = 0;
        if (x2 > m->w - 1)
            x2 = m->w - 1;
        if (x1 > x2)
            continue;
        m->lines[n].y = y;
        m->lines[n].x1 = x1;
        m->lines[n].x2 = x2;
        n++;
    }
    return n;
}
