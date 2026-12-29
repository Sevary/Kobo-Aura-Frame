// fogleman/primitive's optimiser, for grey triangles only: the picture so far, the photo it should become, and the
// search for the triangle that brings it closest.
#ifndef MODEL_H
#define MODEL_H

#include <stdint.h>
#include "image.h"

// Vertices in working pixels: pixel (i, j) covers [i, i + 1) x [j, j + 1); a pixel belongs to the triangle if its
// centre does.
typedef struct {
    float x[3], y[3];
} Triangle;

typedef struct {
    int y, x1, x2;          // pixels x1..x2 (inclusive) of row y
} Scanline;

typedef struct {
    int w, h;
    const uint8_t *target;  // the photo, w * h
    uint8_t *current;       // the picture so far
    int64_t err;            // sum of squared differences between them
    int background;         // the photo's mean grey, the picture's starting colour
    Scanline *lines;        // one triangle's rows (at most h)
    uint64_t rng;
    long evals;             // triangles tried, for statistics
} Model;

// How hard to search for each triangle (primitive's n, age, m and alpha).
typedef struct {
    int candidates;         // random triangles per run; the best one is improved by hill climbing
    int age;                // a hill climb stops after this many mutations in a row that didn't help
    int runs;               // independent runs; the best result wins
    int alpha;              // the triangles' opacity, 1..255
} Effort;

void model_init(Model *m, const Gray *target, uint64_t seed);
void model_free(Model *m);
// Finds the next triangle, adds it to the picture and returns it with its grey.
void model_step(Model *m, const Effort *e, Triangle *t, int *grey);
// How far the picture is from the photo: root mean square difference, 0..1.
double model_rms(const Model *m);

// Used by triangle.c and optimize.c.
uint32_t rng_next(uint64_t *s);
int rng_int(uint64_t *s, int n);           // 0..n-1
double rng_normal(uint64_t *s);
void triangle_random(Model *m, Triangle *t);
void triangle_mutate(Model *m, Triangle *t);
int triangle_rasterize(const Model *m, const Triangle *t);   // fills m->lines, returns how many
// The picture's error if t were added in its best grey (into *grey), with opacity alpha.
int64_t model_energy(Model *m, const Triangle *t, int alpha, int *grey);

#endif
