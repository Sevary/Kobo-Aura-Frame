// The bits of JavaScript semantics the generator depends on, so the port can follow index.html line by line.
//   - Points are references (Pt *), as JS arrays [x, y] are: div(), concat(), slice() and reverse() share them, and
//     the generator sometimes moves a point through one list and relies on seeing the change in another.
//   - Number formatting and conversion exactly as JS does it (toFixed, String(number), "| 0").
//   - Everything a chunk needs while it is generated lives in one arena, freed when the chunk is done.
#ifndef JS_H
#define JS_H

#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include "prng.h"

#define PI 3.141592653589793

// Math.random()
static inline double rnd(void) { return prng_next(); }

// Math.min / Math.max of two numbers: NaN if either is NaN (fmin/fmax would ignore it).
static inline double js_min(double a, double b) { return a != a || b != b ? NAN : a < b ? a : b; }
static inline double js_max(double a, double b) { return a != a || b != b ? NAN : a > b ? a : b; }

// ---- arena ----
void *arena_alloc(size_t n);
char *arena_strdup(const char *s);
char *arena_printf(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
void arena_reset(void);
size_t arena_used(void);

// ---- numbers ----
// ToInt32(x): what "x | 0", "x << n" and "x & m" do to a number. Inline for the usual case (|x| < 2^31: the
// C conversion truncates towards zero, as ToInt32 does); js_int32_slow does the modulo-2^32 rest.
int32_t js_int32_slow(double x);
static inline int32_t js_int32(double x)
{
    if (x > -2147483648.0 && x < 2147483648.0)
        return (int32_t)x;
    return js_int32_slow(x);
}
// Number.prototype.toFixed(digits) for digits 0..20, into buf (at least 64 bytes). Returns buf.
char *js_tofixed(double x, int digits, char *buf);
// String(x): the shortest decimal that round-trips, in JS notation. Returns buf (at least 32 bytes).
char *js_numstr(double x, char *buf);
// parseFloat(s) for the short decimals the generator parses back (leaf colours).
double js_parsefloat(const char *s);
// toFixed(1) as an integer number of tenths, for drawing ("-0.0" and "0.0" are both 0). NaN gives INT32_MIN.
int32_t js_tenths(double x);

// ---- points and lists ----
typedef struct Pt {
    double x, y;
} Pt;

typedef struct PL {     // a JS array of points
    Pt **v;
    int n, cap;
} PL;

typedef struct PLL {    // a JS array of arrays of points
    PL **v;
    int n, cap;
} PLL;

Pt *P(double x, double y);
PL *pl_new(int cap);
void pl_push(PL *l, Pt *p);
void pl_unshift(PL *l, Pt *p);
PL *pl_of(int n, ...);                      // [a, b, ...] from Pt * arguments
PL *pl_concat(const PL *a, const PL *b);    // a.concat(b): same point references
PL *pl_slice(const PL *l, int a, int b);    // l.slice(a, b), negative indices as in JS
void pl_reverse(PL *l);                     // l.reverse(): in place
void pl_splice(PL *l, int start, int count);// l.splice(start, count): removes in place
PL *pl_off(const PL *l, double dx, double dy);  // l.map(v => [v[0] + dx, v[1] + dy]): new points
PL *pl_copy(const PL *l);                   // l.slice()
static inline Pt *pl_last(const PL *l) { return l->v[l->n - 1]; }

PLL *pll_new(int cap);
void pll_push(PLL *l, PL *p);
PLL *pll_concat(const PLL *a, const PLL *b);

// ---- output: what the JS builds as SVG text ----
enum { SH_POLY, SH_TEXT };

typedef struct Shape {
    int kind;
    int n;              // points
    int32_t *xy;        // coordinates in tenths, as toFixed(1) writes them (NaN already replaced by -1000)
    const char *fil;    // CSS colours exactly as the JS wrote them
    const char *str;
    double wid;
    const char *svg;    // trace mode: the SVG text of this element
} Shape;

typedef struct Canv {   // a JS "canv" string: a list of elements in drawing order
    Shape **v;
    int n, cap;
} Canv;

Canv *canv_new(void);
void canv_add(Canv *c, Shape *s);
void canv_append(Canv *c, const Canv *d);   // c += d

// Trace mode keeps each element's SVG text so it can be compared with the browser's byte for byte.
extern int js_trace;

// poly(plist, {xof, yof, fil, str, wid}): fil NULL = "rgba(0,0,0,0)", str NULL = fil.
void poly(Canv *c, const PL *plist, double xof, double yof, const char *fil, const char *str, double wid);
// The "<text ...>" element arch02's roof adds ("Pizza Hut"). resvg draws no text without fonts; kept for the trace.
void svg_text(Canv *c, const char *svg);

// "rgba(100,100,100," + x.toFixed(digits) + ")"
const char *grey(int level, double alpha, int digits);

#endif
