// Incremental frames: see painter.h.
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include "painter.h"
#include "sys/kobo.h"

enum { VH_UNITS = 700, VW_LOAD = 946 };     // render.mjs's view: what chunkloader is asked for

void painter_init(Painter *p, int vw, int vh, int margin_pct, int ink, double alpha)
{
    memset(p, 0, sizeof *p);
    p->vw = vw;
    p->vh = vh;
    p->margin = vw * margin_pct / 100;
    canvas_init(&p->cv, vw + 2 * p->margin, vh, (double)vh / VH_UNITS);
    canvas_set_tone(&p->cv, ink, alpha);
    p->dirty = calloc(p->cv.w, 1);
    p->live_every = 0.4;
}

void painter_free(Painter *p)
{
    canvas_free(&p->cv);
    free(p->dirty);
    memset(p, 0, sizeof *p);
}

static void live(Painter *p, int force)
{
    if (!p->live_on || !p->live_cb || !p->live_pending)
        return;
    double now = kobo_now();
    if (!force && now - p->live_last < p->live_every)
        return;
    p->live_cb(p, p->live_ctx);
    p->live_last = now;
    p->live_pending = 0;
}

// Redraws the dirty columns within [lo, hi), each run of them with every chunk, in drawing order.
static void process_dirty(Painter *p, int lo, int hi)
{
    if (lo < 0)
        lo = 0;
    if (hi > p->cv.w)
        hi = p->cv.w;
    for (int a = lo; a < hi; a++) {
        if (!p->dirty[a])
            continue;
        int b = a;
        while (b < hi && p->dirty[b])
            b++;
        canvas_clear_cols(&p->cv, a, b);
        for (int i = 0; i < MEM.n; i++)
            canvas_draw_chunk(&p->cv, MEM.chunks[i]);
        memset(p->dirty + a, 0, b - a);
        if (a < p->margin + p->vw && b > p->margin)
            p->live_pending = 1;
        a = b;
    }
}

static Painter *current;

static void on_chunk(const Chunk *ch, const char *svg)
{
    Painter *p = current;
    int a, b;
    if (!canvas_chunk_cols(&p->cv, ch, &a, &b))
        return;
    memset(p->dirty + a, 1, b - a);
    if (p->live_on) {           // show it now: its part of the view, with everything already there
        process_dirty(p, p->margin, p->margin + p->vw);
        live(p, 0);
    }
}

void painter_frame(Painter *p, double x, int live_on, int full)
{
    long np0 = lround(x * p->cv.s) - p->margin;
    long dp = np0 - p->cv.p0;
    if (!p->valid || full || dp >= p->cv.w || -dp >= p->cv.w) {
        p->cv.p0 = np0;
        memset(p->dirty, 1, p->cv.w);
    } else if (dp) {
        canvas_shift(&p->cv, dp);
        if (dp > 0)
            memset(p->dirty + p->cv.w - dp, 1, dp);
        else
            memset(p->dirty, 1, -dp);
    }
    p->live_on = live_on;
    p->live_last = 0;
    // The view first, with what is already generated, so it shows up at once.
    process_dirty(p, p->margin, p->margin + p->vw);
    live(p, 1);
    current = p;
    chunkloader(x, x + VW_LOAD + 700, on_chunk);
    process_dirty(p, p->margin, p->margin + p->vw);
    live(p, 1);
    process_dirty(p, 0, p->cv.w);
    p->live_on = 0;
    p->valid = 1;
}

int painter_write(const Painter *p, const char *path)
{
    return canvas_write_pgm(&p->cv, path, p->margin, p->vw);
}
