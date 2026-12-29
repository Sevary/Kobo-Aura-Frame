// The landscape's memory (MEM in index.html): mountplanner, chunkloader, the chunks sorted for drawing, and the
// view that render.mjs uses for each frame.
#ifndef PLAN_H
#define PLAN_H

#include <stdint.h>

// A finished element, kept after the chunk's arena is gone. Colours are parsed from the CSS strings.
typedef struct DShape {
    int32_t *xy;            // tenths
    int n;
    uint8_t fill[4];        // r, g, b, alpha * 255
    uint8_t stroke[4];
    float wid;
} DShape;

typedef struct Chunk {
    char tag[12];
    double x, y;
    int nshape;             // drawable elements (text is dropped)
    DShape *shapes;
    int elements;           // all elements, text included (for the trace)
    uint32_t bytes, hash;   // trace mode: length and FNV-1a of the chunk's SVG text
    int id;                 // creation order
    unsigned long size;     // bytes allocated for it
    double bx0, bx1;        // horizontal extent of its drawing, in landscape units (strokes included)
} Chunk;

typedef struct Mem {
    Chunk **chunks;         // sorted by y, as add() keeps them
    int n, cap;
    double xmin, xmax, cwid;
    int created;
} Mem;

extern Mem MEM;

void mem_init(void);
// chunkloader(xmin, xmax). on_chunk, if set, is called for every new chunk in creation order.
void chunkloader(double xmin, double xmax, void (*on_chunk)(const Chunk *ch, const char *svg));
// MEM.chunks = MEM.chunks.filter(c => c.x > xmin)
void mem_prune(double xmin);
// Memory held by the chunks in MEM.
unsigned long chunk_bytes(void);
// Visits the chunks chunkrender(xmin, xmax) would draw, in drawing order.
void chunkrender(double xmin, double xmax, void (*visit)(const Chunk *ch, void *ctx), void *ctx);

#endif
