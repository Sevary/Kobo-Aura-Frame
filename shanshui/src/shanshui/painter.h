// Paints frames incrementally onto a canvas wider than the screen.
// The canvas covers the view plus a margin on each side. For the next frame it shifts (scrolling) and only the newly
// uncovered columns are drawn, plus the columns that newly generated chunks reach into. Columns are always redrawn
// with every chunk in drawing order, so the result is what a full redraw gives.
#ifndef PAINTER_H
#define PAINTER_H

#include <stdint.h>
#include "raster.h"

typedef struct Painter Painter;

struct Painter {
    Canvas cv;
    int vw, vh;             // the view (screen) in pixels
    int margin;             // canvas columns on each side of the view
    int valid;              // the canvas holds a finished frame
    uint8_t *dirty;         // per canvas column: still to draw
    // While a full frame is drawn with live set, live_cb is called whenever a part of the view changed (at most every
    // live_every seconds) and once at the end, to show the drawing as it happens.
    void (*live_cb)(Painter *p, void *ctx);
    void *live_ctx;
    double live_every, live_last;
    double redraw_every, redraw_last;   // live: columns a new chunk must go behind are redrawn at most this often
    int live_on, live_pending;
};

// ink and alpha: see canvas_set_tone. margin_pct: margin on each side, in percent of the view width.
void painter_init(Painter *p, int vw, int vh, int margin_pct, int ink, double alpha);
void painter_free(Painter *p);
// Paints the frame whose view starts at landscape x. Loads chunks as render.mjs does (chunkloader(x, x + 946 + 700)),
// so the landscape is the browser's for the same seed, whatever the screen. full forces a complete redraw.
void painter_frame(Painter *p, double x, int live, int full);
// Writes the view as PGM.
int painter_write(const Painter *p, const char *path);

#endif
