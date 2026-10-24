// The picture at the screen's resolution: the triangles the optimiser found, scaled up and drawn anti-aliased.
#ifndef RENDER_H
#define RENDER_H

#include "image.h"
#include "model.h"

typedef struct {
    Gray img;               // the screen, w x h grey
    float sx, sy;           // screen pixels per working pixel
    float *acc;             // coverage accumulation for one triangle
    int acc_cap;
} Screen;

// A screen of w x h filled with grey bg, for a model of mw x mh working pixels. Returns 0 on success.
int screen_init(Screen *s, int w, int h, int mw, int mh, int bg);
void screen_free(Screen *s);
// Draws triangle t (working coordinates) in grey g with opacity alpha (1..255). box gets the pixels it touched:
// x0, y0, x1, y1 (exclusive); empty (x0 == x1) if it is off screen.
void screen_triangle(Screen *s, const Triangle *t, int g, int alpha, int box[4]);

#endif
