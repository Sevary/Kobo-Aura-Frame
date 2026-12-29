// Noise from index.html (<script id="PerlinNoise">, after p5.js): Perlin noise over a 4096-entry table that is
// filled with Math.random() on the first call. The JS mixes doubles with int32 shifts and masks; js_int32 keeps
// those conversions exact.
#include "gen.h"

enum { YWRAPB = 4, YWRAP = 1 << YWRAPB, ZWRAPB = 8, ZWRAP = 1 << ZWRAPB, SIZE = 4095, OCTAVES = 4 };

static double perlin[SIZE + 1];
static int ready;

static double scaled_cosine(double i)
{
    return 0.5 * (1.0 - cos(i * PI));
}

// x << n on a JS number: ToInt32, shift, back to int32.
static double shl(double x, int n)
{
    return (double)(int32_t)((uint32_t)js_int32(x) << n);
}

static double at(double of)
{
    return perlin[js_int32(of) & SIZE];
}

double noise(double x, double y, double z)
{
    if (isnan(y))   // y = y || 0
        y = 0;
    if (isnan(z))
        z = 0;
    if (!ready) {
        for (int i = 0; i < SIZE + 1; i++)
            perlin[i] = rnd();
        ready = 1;
    }
    if (x < 0)
        x = -x;
    if (y < 0)
        y = -y;
    if (z < 0)
        z = -z;
    double xi = floor(x), yi = floor(y), zi = floor(z);
    double xf = x - xi;
    double yf = y - yi;
    double zf = z - zi;
    double rxf, ryf;
    double r = 0;
    double ampl = 0.5;
    double n1, n2, n3;
    for (int o = 0; o < OCTAVES; o++) {
        double of = xi + shl(yi, YWRAPB) + shl(zi, ZWRAPB);
        rxf = scaled_cosine(xf);
        ryf = scaled_cosine(yf);
        n1 = at(of);
        n1 += rxf * (at(of + 1) - n1);
        n2 = at(of + YWRAP);
        n2 += rxf * (at(of + YWRAP + 1) - n2);
        n1 += ryf * (n2 - n1);
        of += ZWRAP;
        n2 = at(of);
        n2 += rxf * (at(of + 1) - n2);
        n3 = at(of + YWRAP);
        n3 += rxf * (at(of + YWRAP + 1) - n3);
        n2 += ryf * (n3 - n2);
        n1 += scaled_cosine(zf) * (n2 - n1);
        r += n1 * ampl;
        ampl *= 0.5;
        xi = shl(xi, 1);
        xf *= 2;
        yi = shl(yi, 1);
        yf *= 2;
        zi = shl(zi, 1);
        zf *= 2;
        if (xf >= 1.0) {
            xi++;
            xf--;
        }
        if (yf >= 1.0) {
            yi++;
            yf--;
        }
        if (zf >= 1.0) {
            zi++;
            zf--;
        }
    }
    return r;
}
