// JavaScript semantics for the generator port: arena, number formatting, point lists, SVG elements.
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/reent.h>
#include "js.h"

int js_trace;

// ---- arena: a chain of large blocks, reused after each reset ----

typedef struct Block {
    struct Block *next;
    size_t size, used;
    char data[];
} Block;

static Block *first, *cur;
enum { BLOCK = 4 << 20 };

void *arena_alloc(size_t n)
{
    n = (n + 7) & ~(size_t)7;
    while (!cur || cur->used + n > cur->size) {
        if (cur && cur->next) {
            cur = cur->next;
            cur->used = 0;
            continue;
        }
        size_t size = n > BLOCK ? n : BLOCK;
        Block *b = malloc(sizeof *b + size);
        if (!b) {
            fprintf(stderr, "shanshui: out of memory (arena %u bytes)\n", (unsigned)arena_used());
            exit(3);
        }
        b->next = NULL;
        b->size = size;
        b->used = 0;
        if (cur)
            cur->next = b;
        else
            first = b;
        cur = b;
    }
    void *p = cur->data + cur->used;
    cur->used += n;
    return p;
}

void arena_reset(void)
{
    // Keep two blocks for the next chunk, give the rest back.
    if (!first)
        return;
    Block *keep = first->next;
    if (keep) {
        Block *b = keep->next;
        keep->next = NULL;
        while (b) {
            Block *n = b->next;
            free(b);
            b = n;
        }
        keep->used = 0;
    }
    first->used = 0;
    cur = first;
}

size_t arena_used(void)
{
    size_t n = 0;
    for (Block *b = first; b; b = b->next) {
        n += b->used;
        if (b == cur)
            break;
    }
    return n;
}

char *arena_strdup(const char *s)
{
    size_t n = strlen(s) + 1;
    return memcpy(arena_alloc(n), s, n);
}

char *arena_printf(const char *fmt, ...)
{
    char buf[512];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof buf, fmt, ap);
    va_end(ap);
    return arena_strdup(buf);
}

// ---- numbers ----

int32_t js_int32_slow(double x)
{
    if (!isfinite(x))
        return 0;
    double d = fmod(trunc(x), 4294967296.0);
    if (d < 0)
        d += 4294967296.0;
    if (d >= 2147483648.0)
        d -= 4294967296.0;
    return (int32_t)d;
}

static const double P10[] = { 1, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10,
                              1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20 };

// For x >= 0: the integer nearest to x * 10^digits, ties up (the toFixed rule), if one double multiplication
// decides it. Returns 0 when x is too close to a tie (or too large) to tell.
static int fixed_fast(double x, int digits, long long *out)
{
    double t = x * P10[digits];
    if (!(t < 4e15))
        return 0;
    double n = floor(t);
    double fr = t - n;
    double slack = t * 4.5e-16 + 1e-300;     // error bound of the multiplication
    if (fr >= 0.5 - slack && fr <= 0.5 + slack)
        return 0;
    *out = (long long)(fr > 0.5 ? n + 1 : n);
    return 1;
}

// The same as decimal digits in out, falling back to the exact decimal expansion of x.
static void fixed_digits(double x, int digits, char *out)
{
    long long n;
    if (fixed_fast(x, digits, &n)) {
        sprintf(out, "%lld", n);
        return;
    }
    // Exact path: printf gives correctly rounded digits; 30 extra are far beyond any double's distance to a tie.
    char s[400];
    snprintf(s, sizeof s, "%.*f", digits + 30, x);
    char *dot = strchr(s, '.');
    int ip = (int)(dot - s);
    char d[400];
    memcpy(d, s, ip);
    memcpy(d + ip, dot + 1, digits);
    int len = ip + digits;
    d[len] = 0;
    if (dot[1 + digits] >= '5') {
        int i = len - 1;
        while (i >= 0 && d[i] == '9')
            d[i--] = '0';
        if (i >= 0) {
            d[i]++;
        } else {
            memmove(d + 1, d, len + 1);
            d[0] = '1';
        }
    }
    char *p = d;
    while (p[0] == '0' && p[1])     // "0012" -> "12"
        p++;
    strcpy(out, p);
}

char *js_tofixed(double x, int digits, char *buf)
{
    if (isnan(x))
        return strcpy(buf, "NaN");
    if (fabs(x) >= 1e21)
        return js_numstr(x, buf);
    char *o = buf;
    if (x < 0) {
        *o++ = '-';
        x = -x;
    }
    char n[400];
    fixed_digits(x, digits, n);
    int len = (int)strlen(n);
    if (digits == 0) {
        strcpy(o, n);
        return buf;
    }
    if (len <= digits) {    // pad: "5" with 3 digits -> "0.005"
        *o++ = '0';
        *o++ = '.';
        for (int i = len; i < digits; i++)
            *o++ = '0';
        strcpy(o, n);
        return buf;
    }
    memcpy(o, n, len - digits);
    o += len - digits;
    *o++ = '.';
    strcpy(o, n + len - digits);
    return buf;
}

int32_t js_tenths(double x)
{
    if (isnan(x))
        return INT32_MIN;
    if (!(fabs(x) < 1e8))
        return x < 0 ? -1000000000 : 1000000000;
    int neg = x < 0;
    long long v;
    if (!fixed_fast(neg ? -x : x, 1, &v)) {
        char n[400];
        fixed_digits(neg ? -x : x, 1, n);
        v = atoll(n);
    }
    return (int32_t)(neg ? -v : v);
}

double js_parsefloat(const char *s)
{
    // Short decimals ("0.5", "0.123", as toFixed writes them): digits / 10^k is one correctly rounded division, which
    // is what JS gives. newlib's strtod is not always correctly rounded.
    const char *p = s;
    int neg = 0;
    if (*p == '-' || *p == '+')
        neg = *p++ == '-';
    long long m = 0;
    int nd = 0, frac = 0, dot = 0;
    for (; *p; p++) {
        if (*p == '.' && !dot) {
            dot = 1;
        } else if (*p >= '0' && *p <= '9') {
            m = m * 10 + (*p - '0');
            nd++;
            frac += dot;
        } else {
            break;
        }
    }
    if (nd == 0 || nd > 15 || frac > 20 || (*p && *p != ' '))
        return strtod(s, NULL);
    double v = (double)m / P10[frac];
    return neg ? -v : v;
}

char *js_numstr(double x, char *buf)
{
    if (isnan(x))
        return strcpy(buf, "NaN");
    if (x == 0)
        return strcpy(buf, "0");
    if (isinf(x))
        return strcpy(buf, x < 0 ? "-Infinity" : "Infinity");
    char *o = buf;
    if (x < 0) {
        *o++ = '-';
        x = -x;
    }
    // Shortest digits that read back as x: dtoa mode 0 (David Gay), as JS engines do. A printf/strtod search is not
    // safe here: newlib's strtod accepts some 15-digit strings that are not the nearest to x.
    int n, sign;
    char *end;
    char *digits = _dtoa_r(_REENT, x, 0, 0, &n, &sign, &end);     // x = 0.d1d2... * 10^n
    char d[24];
    int k = (int)(end - digits);
    if (k > 20)
        k = 20;
    memcpy(d, digits, k);
    d[k] = 0;

    if (k <= n && n <= 21) {
        memcpy(o, d, k);
        o += k;
        for (int i = k; i < n; i++)
            *o++ = '0';
        *o = 0;
    } else if (0 < n && n <= 21) {
        memcpy(o, d, n);
        o += n;
        *o++ = '.';
        strcpy(o, d + n);
    } else if (-6 < n && n <= 0) {
        *o++ = '0';
        *o++ = '.';
        for (int i = 0; i < -n; i++)
            *o++ = '0';
        strcpy(o, d);
    } else {
        *o++ = d[0];
        if (k > 1) {
            *o++ = '.';
            memcpy(o, d + 1, k - 1);
            o += k - 1;
        }
        sprintf(o, "e%c%d", n - 1 >= 0 ? '+' : '-', abs(n - 1));
    }
    return buf;
}

// ---- points and lists ----

Pt *P(double x, double y)
{
    Pt *p = arena_alloc(sizeof *p);
    p->x = x;
    p->y = y;
    return p;
}

PL *pl_new(int cap)
{
    PL *l = arena_alloc(sizeof *l);
    l->cap = cap > 4 ? cap : 4;
    l->n = 0;
    l->v = arena_alloc(l->cap * sizeof *l->v);
    return l;
}

static void pl_grow(PL *l, int need)
{
    if (need <= l->cap)
        return;
    int cap = l->cap * 2 > need ? l->cap * 2 : need;
    Pt **v = arena_alloc(cap * sizeof *v);
    memcpy(v, l->v, l->n * sizeof *v);
    l->v = v;
    l->cap = cap;
}

void pl_push(PL *l, Pt *p)
{
    pl_grow(l, l->n + 1);
    l->v[l->n++] = p;
}

void pl_unshift(PL *l, Pt *p)
{
    pl_grow(l, l->n + 1);
    memmove(l->v + 1, l->v, l->n * sizeof *l->v);
    l->v[0] = p;
    l->n++;
}

PL *pl_of(int n, ...)
{
    PL *l = pl_new(n);
    va_list ap;
    va_start(ap, n);
    for (int i = 0; i < n; i++)
        pl_push(l, va_arg(ap, Pt *));
    va_end(ap);
    return l;
}

PL *pl_concat(const PL *a, const PL *b)
{
    PL *l = pl_new(a->n + b->n);
    memcpy(l->v, a->v, a->n * sizeof *l->v);
    memcpy(l->v + a->n, b->v, b->n * sizeof *l->v);
    l->n = a->n + b->n;
    return l;
}

PL *pl_slice(const PL *l, int a, int b)
{
    if (a < 0)
        a = l->n + a < 0 ? 0 : l->n + a;
    if (b < 0)
        b = l->n + b < 0 ? 0 : l->n + b;
    if (a > l->n)
        a = l->n;
    if (b > l->n)
        b = l->n;
    PL *r = pl_new(b - a);
    for (int i = a; i < b; i++)
        r->v[r->n++] = l->v[i];
    return r;
}

PL *pl_copy(const PL *l)
{
    return pl_slice(l, 0, l->n);
}

void pl_reverse(PL *l)
{
    for (int i = 0, j = l->n - 1; i < j; i++, j--) {
        Pt *t = l->v[i];
        l->v[i] = l->v[j];
        l->v[j] = t;
    }
}

void pl_splice(PL *l, int start, int count)
{
    if (start < 0)
        start = l->n + start < 0 ? 0 : l->n + start;
    if (start > l->n)
        start = l->n;
    if (count > l->n - start)
        count = l->n - start;
    if (count <= 0)
        return;
    memmove(l->v + start, l->v + start + count, (l->n - start - count) * sizeof *l->v);
    l->n -= count;
}

PL *pl_off(const PL *l, double dx, double dy)
{
    PL *r = pl_new(l->n);
    for (int i = 0; i < l->n; i++)
        r->v[r->n++] = P(l->v[i]->x + dx, l->v[i]->y + dy);
    return r;
}

PLL *pll_new(int cap)
{
    PLL *l = arena_alloc(sizeof *l);
    l->cap = cap > 4 ? cap : 4;
    l->n = 0;
    l->v = arena_alloc(l->cap * sizeof *l->v);
    return l;
}

void pll_push(PLL *l, PL *p)
{
    if (l->n == l->cap) {
        PL **v = arena_alloc(l->cap * 2 * sizeof *v);
        memcpy(v, l->v, l->n * sizeof *v);
        l->v = v;
        l->cap *= 2;
    }
    l->v[l->n++] = p;
}

PLL *pll_concat(const PLL *a, const PLL *b)
{
    PLL *l = pll_new(a->n + b->n);
    for (int i = 0; i < a->n; i++)
        pll_push(l, a->v[i]);
    for (int i = 0; i < b->n; i++)
        pll_push(l, b->v[i]);
    return l;
}

// ---- output ----

Canv *canv_new(void)
{
    Canv *c = arena_alloc(sizeof *c);
    c->n = 0;
    c->cap = 16;
    c->v = arena_alloc(c->cap * sizeof *c->v);
    return c;
}

void canv_add(Canv *c, Shape *s)
{
    if (c->n == c->cap) {
        Shape **v = arena_alloc(c->cap * 2 * sizeof *v);
        memcpy(v, c->v, c->n * sizeof *v);
        c->v = v;
        c->cap *= 2;
    }
    c->v[c->n++] = s;
}

void canv_append(Canv *c, const Canv *d)
{
    for (int i = 0; i < d->n; i++)
        canv_add(c, d->v[i]);
}

// Replaces every "NaN" by "-1000", as chunkloader's add() does to the chunk's SVG text.
static char *fix_nan(char *s)
{
    if (!strstr(s, "NaN"))
        return s;
    size_t n = strlen(s);
    char *o = arena_alloc(n * 2 + 1);
    char *w = o;
    for (const char *r = s; *r;) {
        if (r[0] == 'N' && r[1] == 'a' && r[2] == 'N') {
            memcpy(w, "-1000", 5);
            w += 5;
            r += 3;
        } else {
            *w++ = *r++;
        }
    }
    *w = 0;
    return o;
}

void poly(Canv *c, const PL *plist, double xof, double yof, const char *fil, const char *str, double wid)
{
    if (!fil)
        fil = "rgba(0,0,0,0)";
    if (!str)
        str = fil;
    Shape *s = arena_alloc(sizeof *s);
    s->kind = SH_POLY;
    s->n = plist->n;
    s->xy = arena_alloc(2 * plist->n * sizeof *s->xy + 1);
    s->fil = fil;
    s->str = str;
    s->wid = isnan(wid) ? -1000 : wid;
    s->svg = NULL;
    for (int i = 0; i < plist->n; i++) {
        int32_t x = js_tenths(plist->v[i]->x + xof);
        int32_t y = js_tenths(plist->v[i]->y + yof);
        s->xy[2 * i] = x == INT32_MIN ? -10000 : x;
        s->xy[2 * i + 1] = y == INT32_MIN ? -10000 : y;
    }
    if (js_trace) {
        size_t cap = 128 + strlen(fil) + strlen(str) + plist->n * 2 * 26;
        char *t = arena_alloc(cap);
        char a[64], b[64];
        int n = sprintf(t, "<polyline points='");
        for (int i = 0; i < plist->n; i++)
            n += sprintf(t + n, " %s,%s", js_tofixed(plist->v[i]->x + xof, 1, a), js_tofixed(plist->v[i]->y + yof, 1, b));
        sprintf(t + n, "' style='fill:%s;stroke:%s;stroke-width:%s'/>", fil, str, js_numstr(wid, a));
        s->svg = fix_nan(t);
    }
    canv_add(c, s);
}

void svg_text(Canv *c, const char *svg)
{
    Shape *s = arena_alloc(sizeof *s);
    memset(s, 0, sizeof *s);
    s->kind = SH_TEXT;
    s->svg = js_trace ? fix_nan(arena_strdup(svg)) : NULL;
    canv_add(c, s);
}

const char *grey(int level, double alpha, int digits)
{
    char a[64];
    return arena_printf("rgba(%d,%d,%d,%s)", level, level, level, js_tofixed(alpha, digits, a));
}
