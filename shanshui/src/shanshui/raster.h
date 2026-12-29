// Draws chunks into an 8-bit grey image, as resvg draws the SVG for render.mjs.
// The canvas is a window onto one global pixel grid: landscape x (units) maps to global column x * s, and canvas
// column 0 is global column p0. Scrolling shifts the pixels and moves p0, so everything already drawn stays exactly
// where a full redraw would put it, and only the uncovered columns need drawing.
#ifndef RASTER_H
#define RASTER_H

#include <stdint.h>
#include "plan.h"

typedef struct Canvas {
    int w, h;               // pixels
    uint16_t *px;           // grey, 0..65535 (16 bits so that thousands of faint layers don't lose precision)
    double s;               // pixels per landscape unit (both axes)
    long p0;                // global column of canvas column 0
    int cx0, cx1;           // drawing is clipped to columns [cx0, cx1)
    float ink_k;            // ink tone: grey g becomes 255 - (255 - g) * ink_k
    float alpha_k;          // opacity is multiplied by this (capped at 1)
    float *acc;             // coverage accumulation for one shape
    int acc_cap;
} Canvas;

void canvas_init(Canvas *c, int w, int h, double s);
void canvas_free(Canvas *c);
// ink: the grey the generator's usual ink (rgb 100) becomes, 0 = black, 100 = as in the browser. alpha: opacity factor.
void canvas_set_tone(Canvas *c, int ink, double alpha);
// Clears columns [a, b) to white and clips drawing to them.
void canvas_clear_cols(Canvas *c, int a, int b);
// Clips drawing to columns [a, b) without clearing them.
void canvas_set_clip(Canvas *c, int a, int b);
// Moves the window dp columns to the right (left if negative); the uncovered columns are white.
void canvas_shift(Canvas *c, long dp);
// Draws a chunk, clipped to the current clip columns.
void canvas_draw_chunk(Canvas *c, const Chunk *ch);
// The chunk's columns on this canvas, [*a, *b), clamped; returns 0 if it doesn't touch the canvas.
int canvas_chunk_cols(const Canvas *c, const Chunk *ch, int *a, int *b);
// Writes columns [x0, x0 + w) as a binary PGM (which fbink can show). Returns 0 on success.
int canvas_write_pgm(const Canvas *c, const char *path, int x0, int w);

#endif
