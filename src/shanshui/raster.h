// Draws chunks into an 8-bit grey image, as resvg draws the SVG for render.mjs.
#ifndef RASTER_H
#define RASTER_H

#include <stdint.h>
#include "plan.h"

typedef struct Canvas {
    int w, h;
    uint16_t *px;           // grey, 0..65535 (16 bits so that thousands of faint layers don't lose precision)
    double viewx;           // left edge of the view in landscape units
    double sx, sy;          // landscape units -> pixels
    float *acc;             // coverage accumulation for one shape
    int acc_cap;
} Canvas;

void canvas_init(Canvas *c, int w, int h);
// Clears to white and sets the view: x .. x + vw wide, vh high, stretched to the canvas.
void canvas_begin(Canvas *c, double viewx, double vw, double vh);
void canvas_draw_chunk(Canvas *c, const Chunk *ch);
// Writes the canvas as a binary PGM (which fbink can show). Returns 0 on success.
int canvas_write_pgm(const Canvas *c, const char *path);

#endif
