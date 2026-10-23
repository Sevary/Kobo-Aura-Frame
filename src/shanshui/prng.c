// Prng from LingDong's index.html: s = s * s mod (p * q), in doubles exactly as JavaScript computes it.
// s * s exceeds 2^53, so the product is rounded; JS "%" on doubles is fmod. Both are exact IEEE operations, so the
// sequence is bit-identical to the browser's as long as the compiler doesn't fuse or reorder them.
#include <math.h>
#include <string.h>
#include "prng.h"

static const double P = 999979;
static const double Q = 999983;
static const double M = 999979.0 * 999983.0;
static double s = 1234;

// JSON.stringify(seed) followed by btoa(). Returns the length written to out.
static int json_base64(const char *seed, char *out, int cap)
{
    static const char b64[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    char json[512];
    int n = 0;
    json[n++] = '"';
    for (const unsigned char *c = (const unsigned char *)seed; *c && n < (int)sizeof json - 8; c++) {
        static const char hex[] = "0123456789abcdef";
        switch (*c) {
            case '"': json[n++] = '\\'; json[n++] = '"'; break;
            case '\\': json[n++] = '\\'; json[n++] = '\\'; break;
            case '\b': json[n++] = '\\'; json[n++] = 'b'; break;
            case '\f': json[n++] = '\\'; json[n++] = 'f'; break;
            case '\n': json[n++] = '\\'; json[n++] = 'n'; break;
            case '\r': json[n++] = '\\'; json[n++] = 'r'; break;
            case '\t': json[n++] = '\\'; json[n++] = 't'; break;
            default:
                if (*c < 0x20) {
                    memcpy(json + n, "\\u00", 4);
                    n += 4;
                    json[n++] = hex[*c >> 4];
                    json[n++] = hex[*c & 15];
                } else {
                    json[n++] = (char)*c;
                }
        }
    }
    json[n++] = '"';

    int o = 0;
    for (int i = 0; i < n && o < cap - 4; i += 3) {
        unsigned v = (unsigned char)json[i] << 16;
        if (i + 1 < n)
            v |= (unsigned char)json[i + 1] << 8;
        if (i + 2 < n)
            v |= (unsigned char)json[i + 2];
        out[o++] = b64[v >> 18 & 63];
        out[o++] = b64[v >> 12 & 63];
        out[o++] = i + 1 < n ? b64[v >> 6 & 63] : '=';
        out[o++] = i + 2 < n ? b64[v & 63] : '=';
    }
    out[o] = 0;
    return o;
}

double prng_hash(const char *seed)
{
    char y[720];
    int n = json_base64(seed, y, sizeof y);
    double z = 0;
    for (int i = 0; i < n; i++)
        z += (unsigned char)y[i] * pow(128, i);
    return z;
}

double prng_next(void)
{
    s = fmod(s * s, M);
    return s / M;
}

void prng_seed(const char *seed)
{
    double h = prng_hash(seed);
    double y = 0;
    double z = 0;
    while (fmod(y, P) == 0 || fmod(y, Q) == 0 || y == 0 || y == 1) {
        y = fmod(h + z, M);
        z += 1;
    }
    s = y;
    for (int i = 0; i < 10; i++)
        prng_next();
}

double prng_state(void)
{
    return s;
}
