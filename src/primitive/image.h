// Grey images: loading a photo (JPEG, PNG, BMP, GIF, PGM through stb_image) upright, cropped and scaled for the screen.
#ifndef IMAGE_H
#define IMAGE_H

#include <stdint.h>

typedef struct {
    int w, h;
    uint8_t *px;            // w * h grey values, row by row
} Gray;

// The EXIF orientation (1-8) of a JPEG; 1 (upright) for anything else or if there is none.
int exif_orientation(const char *path);

// The image's size as it is shown, after its EXIF orientation. Reads only the headers. Returns 0 on success.
int image_info(const char *path, int *w, int *h);

// Loads the image upright, crops it to the aspect ratio sw:sh (centred, so it covers the whole screen) and scales it
// so that its longer side is size pixels (box filter). Transparent pixels count as white. Returns 0 on success; on
// failure out is empty and *why says what went wrong.
int image_load(const char *path, int sw, int sh, int size, Gray *out, const char **why);

void gray_free(Gray *g);

// Writes columns [x, x + w) and rows [y, y + h) of g as a binary PGM (P5, which fbink shows). Returns 0 on success.
int gray_write_pgm(const Gray *g, const char *path, int x, int y, int w, int h);
// The same in 31 grey levels for a 16-level panel: every pixel goes to the nearest of 31 levels; the even ones are the
// panel's own greys (0, 17, ... 255), an odd one is a checkerboard of its two neighbours. The checkerboard follows g's
// coordinates, so a part written at x, y matches the whole image around it.
int gray_write_pgm_dithered(const Gray *g, const char *path, int x, int y, int w, int h);

#endif
