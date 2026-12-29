// The EXIF Orientation tag (0x0112) of a JPEG: phones store photos as the sensor saw them and note in this tag how to
// turn them upright. Only the markers before the image data are read.
#include <stdio.h>
#include <stdlib.h>
#include "image.h"

static unsigned get16(const unsigned char *p, int le) { return le ? p[0] | p[1] << 8 : p[0] << 8 | p[1]; }

static unsigned long get32(const unsigned char *p, int le)
{
    return le ? (unsigned long)p[0] | (unsigned long)p[1] << 8 | (unsigned long)p[2] << 16 | (unsigned long)p[3] << 24
              : (unsigned long)p[0] << 24 | (unsigned long)p[1] << 16 | (unsigned long)p[2] << 8 | p[3];
}

// The orientation in an APP1 segment's payload ("Exif\0\0" + TIFF), or 0.
static int from_app1(const unsigned char *p, unsigned long n)
{
    if (n < 14 || p[0] != 'E' || p[1] != 'x' || p[2] != 'i' || p[3] != 'f' || p[4] || p[5])
        return 0;
    const unsigned char *t = p + 6;     // TIFF header: byte order, 42, offset of IFD0
    unsigned long tn = n - 6;
    int le;
    if (t[0] == 'I' && t[1] == 'I')
        le = 1;
    else if (t[0] == 'M' && t[1] == 'M')
        le = 0;
    else
        return 0;
    unsigned long ifd = get32(t + 4, le);
    if (ifd + 2 > tn)
        return 0;
    unsigned count = get16(t + ifd, le);
    for (unsigned i = 0; i < count; i++) {
        unsigned long e = ifd + 2 + 12 * (unsigned long)i;   // tag, type, count, value
        if (e + 12 > tn)
            return 0;
        if (get16(t + e, le) == 0x0112 && get16(t + e + 2, le) == 3) {
            unsigned v = get16(t + e + 8, le);
            return v >= 1 && v <= 8 ? (int)v : 0;
        }
    }
    return 0;
}

int exif_orientation(const char *path)
{
    FILE *f = fopen(path, "rb");
    if (!f)
        return 1;
    int result = 1;
    unsigned char m[4];
    if (fread(m, 1, 2, f) != 2 || m[0] != 0xFF || m[1] != 0xD8)     // not a JPEG
        goto done;
    for (;;) {
        if (fread(m, 1, 4, f) != 4 || m[0] != 0xFF)
            break;
        int marker = m[1];
        unsigned long len = (unsigned long)m[2] << 8 | m[3];
        if (marker == 0xDA || marker == 0xD9 || len < 2)    // image data or the end: no EXIF before it
            break;
        if (marker == 0xE1) {
            unsigned char *p = malloc(len - 2);
            if (!p || fread(p, 1, len - 2, f) != len - 2) {
                free(p);
                break;
            }
            int o = from_app1(p, len - 2);
            free(p);
            if (o) {
                result = o;
                break;
            }
        } else if (fseek(f, (long)len - 2, SEEK_CUR) != 0) {
            break;
        }
    }
done:
    fclose(f);
    return result;
}
