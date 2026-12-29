// Loading photos for the optimiser: stb_image decodes them, EXIF turns them upright, then they are cropped to the
// screen's aspect ratio and scaled down to the working size.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "image.h"

#define STB_IMAGE_IMPLEMENTATION
#define STBI_NO_THREAD_LOCALS       // no TLS in this static newlib build
#define STBI_NO_HDR
#define STBI_NO_LINEAR
#define STBI_NO_PSD
#define STBI_NO_PIC
#define STBI_NO_TGA
#define STBI_ASSERT(x) ((void)0)
#if defined(__GNUC__)
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wsign-compare"
#pragma GCC diagnostic ignored "-Wunused-function"
#pragma GCC diagnostic ignored "-Wimplicit-fallthrough"
#pragma GCC diagnostic ignored "-Wtype-limits"
#pragma GCC diagnostic ignored "-Wunused-but-set-variable"
#endif
#include "stb_image.h"
#if defined(__GNUC__)
#pragma GCC diagnostic pop
#endif

int image_info(const char *path, int *w, int *h)
{
    int comp;
    if (!stbi_info(path, w, h, &comp))
        return -1;
    if (exif_orientation(path) >= 5) {      // turned by 90 degrees
        int t = *w;
        *w = *h;
        *h = t;
    }
    return 0;
}

// Pixel (x, y) of the upright image: where it is in the stored one (w x h), for EXIF orientation o.
static size_t stored_index(int o, int x, int y, int w, int h)
{
    int sx, sy;
    switch (o) {
        case 2: sx = w - 1 - x; sy = y; break;              // mirrored
        case 3: sx = w - 1 - x; sy = h - 1 - y; break;      // upside down
        case 4: sx = x; sy = h - 1 - y; break;              // mirrored upside down
        case 5: sx = y; sy = x; break;                      // transposed
        case 6: sx = y; sy = h - 1 - x; break;              // to be turned clockwise
        case 7: sx = w - 1 - y; sy = h - 1 - x; break;      // transversed
        case 8: sx = w - 1 - y; sy = x; break;              // to be turned anticlockwise
        default: sx = x; sy = y; break;
    }
    return (size_t)sy * w + sx;
}

int image_load(const char *path, int sw, int sh, int size, Gray *out, const char **why)
{
    memset(out, 0, sizeof *out);
    int w, h, comp;
    unsigned char *ga = stbi_load(path, &w, &h, &comp, 2);     // grey and alpha
    if (!ga) {
        *why = stbi_failure_reason();
        return -1;
    }
    // Over white, so that transparent parts of a PNG don't come out black.
    unsigned char *g = malloc((size_t)w * h);
    if (!g) {
        stbi_image_free(ga);
        *why = "out of memory";
        return -1;
    }
    for (size_t i = 0; i < (size_t)w * h; i++) {
        unsigned v = ga[2 * i], a = ga[2 * i + 1];
        g[i] = (unsigned char)((v * a + 255 * (255 - a) + 127) / 255);
    }
    stbi_image_free(ga);

    int o = exif_orientation(path);
    int uw = o >= 5 ? h : w, uh = o >= 5 ? w : h;      // upright size
    // The largest centred part with the screen's aspect ratio.
    int cw = uw, ch = uh, cx = 0, cy = 0;
    if ((long long)uw * sh > (long long)uh * sw) {
        cw = (int)(((long long)uh * sw + sh / 2) / sh);
        cx = (uw - cw) / 2;
    } else {
        ch = (int)(((long long)uw * sh + sw / 2) / sw);
        cy = (uh - ch) / 2;
    }
    if (cw < 1 || ch < 1) {
        free(g);
        *why = "image too small";
        return -1;
    }
    int tw, th;
    if (sw >= sh) {
        tw = size;
        th = (size * sh + sw / 2) / sw;
    } else {
        th = size;
        tw = (size * sw + sh / 2) / sh;
    }
    out->px = malloc((size_t)tw * th);
    if (!out->px) {
        free(g);
        *why = "out of memory";
        return -1;
    }
    out->w = tw;
    out->h = th;
    // Box filter: each target pixel is the mean of the upright pixels it covers (at least one).
    for (int ty = 0; ty < th; ty++) {
        int y0 = cy + (int)((long long)ty * ch / th), y1 = cy + (int)((long long)(ty + 1) * ch / th);
        if (y1 <= y0)
            y1 = y0 + 1;
        for (int tx = 0; tx < tw; tx++) {
            int x0 = cx + (int)((long long)tx * cw / tw), x1 = cx + (int)((long long)(tx + 1) * cw / tw);
            if (x1 <= x0)
                x1 = x0 + 1;
            unsigned long sum = 0;
            for (int y = y0; y < y1; y++)
                for (int x = x0; x < x1; x++)
                    sum += g[stored_index(o, x, y, w, h)];
            unsigned long n = (unsigned long)(x1 - x0) * (y1 - y0);
            out->px[(size_t)ty * tw + tx] = (uint8_t)((sum + n / 2) / n);
        }
    }
    free(g);
    return 0;
}

void gray_free(Gray *g)
{
    free(g->px);
    memset(g, 0, sizeof *g);
}

int gray_write_pgm(const Gray *g, const char *path, int x, int y, int w, int h)
{
    FILE *f = fopen(path, "wb");
    if (!f)
        return -1;
    fprintf(f, "P5\n%d %d\n255\n", w, h);
    for (int r = 0; r < h; r++)
        fwrite(g->px + (size_t)(y + r) * g->w + x, 1, w, f);
    return fclose(f) == 0 ? 0 : -1;
}

int gray_write_pgm_dithered(const Gray *g, const char *path, int x, int y, int w, int h)
{
    // For each grey: the panel grey on even and on odd squares of the checkerboard.
    uint8_t even[256], odd[256];
    for (int v = 0; v < 256; v++) {
        int l = (v * 30 + 127) / 255;       // nearest of 31 levels: 0 (black) to 30 (white)
        even[v] = (uint8_t)(l / 2 * 17);
        odd[v] = (uint8_t)((l + 1) / 2 * 17);
    }
    FILE *f = fopen(path, "wb");
    if (!f)
        return -1;
    uint8_t *row = malloc(w);
    if (!row) {
        fclose(f);
        return -1;
    }
    fprintf(f, "P5\n%d %d\n255\n", w, h);
    for (int r = 0; r < h; r++) {
        const uint8_t *src = g->px + (size_t)(y + r) * g->w + x;
        for (int c = 0; c < w; c++)
            row[c] = ((x + c + y + r) & 1) ? odd[src[c]] : even[src[c]];
        fwrite(row, 1, w, f);
    }
    free(row);
    return fclose(f) == 0 ? 0 : -1;
}
