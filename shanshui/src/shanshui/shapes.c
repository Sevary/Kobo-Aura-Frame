// PolyTools, Util and the drawing primitives from index.html (lines 206-741): midPt, triangulate, the random
// helpers, bezmh, stroke, blob, div and texture. Expressions keep the JS order of operations so that every double
// rounds as it does in the browser.
#include <string.h>
#include "gen.h"

// ---- PolyTools ----

Pt *midPt(const PL *plist)
{
    double ax = 0, ay = 0;
    for (int i = 0; i < plist->n; i++) {
        double nx = plist->v[i]->x / plist->n + ax;
        double ny = plist->v[i]->y / plist->n + ay;
        ax = nx;
        ay = ny;
    }
    return P(ax, ay);
}

static void lineExpr(const Pt *pt0, const Pt *pt1, double *m, double *k)
{
    double den = pt1->x - pt0->x;
    *m = den == 0 ? INFINITY : (pt1->y - pt0->y) / den;
    *k = pt0->y - *m * pt0->x;
}

static int onSeg(double px, double py, const Pt *a, const Pt *b)
{
    return js_min(a->x, b->x) <= px && px <= js_max(a->x, b->x) && js_min(a->y, b->y) <= py && py <= js_max(a->y, b->y);
}

// intersect([a0, a1], [b0, b1]) != false
static int intersect(const Pt *a0, const Pt *a1, const Pt *b0, const Pt *b1)
{
    double m0, k0, m1, k1;
    lineExpr(a0, a1, &m0, &k0);
    lineExpr(b0, b1, &m1, &k1);
    double den = m0 - m1;
    if (den == 0)
        return 0;
    double x = (k1 - k0) / den;
    double y = m0 * x + k0;
    return onSeg(x, y, a0, a1) && onSeg(x, y, b0, b1);
}

static int ptInPoly(const Pt *pt, const PL *plist)
{
    int scount = 0;
    Pt far = { pt->x + 999, pt->y + 999 };
    for (int i = 0; i < plist->n; i++) {
        const Pt *np = plist->v[i != plist->n - 1 ? i + 1 : 0];
        if (intersect(plist->v[i], np, pt, &far))
            scount++;
    }
    return scount % 2 == 1;
}

static int lnInPoly(const Pt *l0, const Pt *l1, const PL *plist)
{
    double ep = 0.01;
    Pt c0 = { l0->x * (1 - ep) + l1->x * ep, l0->y * (1 - ep) + l1->y * ep };
    Pt c1 = { l0->x * ep + l1->x * (1 - ep), l0->y * ep + l1->y * (1 - ep) };
    for (int i = 0; i < plist->n; i++) {
        const Pt *np = plist->v[i != plist->n - 1 ? i + 1 : 0];
        if (intersect(&c0, &c1, plist->v[i], np))
            return 0;
    }
    PL *ln = pl_of(2, (Pt *)l0, (Pt *)l1);
    return ptInPoly(midPt(ln), plist);
}

// Side lengths; a missing side (fewer than 3 points) is undefined, which makes the area NaN, as in JS.
static double side(const PL *plist, int i)
{
    if (i >= plist->n)
        return NAN;
    const Pt *pt = plist->v[i];
    const Pt *np = plist->v[i != plist->n - 1 ? i + 1 : 0];
    return sqrt(pow(np->x - pt->x, 2) + pow(np->y - pt->y, 2));
}

static double areaOf(const PL *plist)
{
    double a = side(plist, 0), b = side(plist, 1), c = side(plist, 2);
    double s = (a + b + c) / 2;
    return sqrt(s * (s - a) * (s - b) * (s - c));
}

static double sliverRatio(const PL *plist)
{
    double A = areaOf(plist);
    double per = 0;
    for (int i = 0; i < plist->n; i++)
        per = per + side(plist, i);
    return A / per;
}

// shatter(plist, a). The depth limit only matters where the browser would overflow its stack and stop.
static void shatter(PLL *out, PL *plist, double a, int depth)
{
    if (plist->n == 0 || depth > 2000)
        return;
    if (areaOf(plist) < a) {
        pll_push(out, plist);
        return;
    }
    int ind = 0;
    double best = side(plist, 0);
    for (int i = 1; i < plist->n; i++) {
        double x = side(plist, i);
        if (x > best) {
            ind = i;
            best = x;
        }
    }
    int nind = (ind + 1) % plist->n;
    int lind = (ind + 2) % plist->n;
    Pt *mid = midPt(pl_of(2, plist->v[ind], plist->v[nind]));
    shatter(out, pl_of(3, plist->v[ind], mid, plist->v[lind]), a, depth + 1);
    shatter(out, pl_of(3, plist->v[lind], plist->v[nind], mid), a, depth + 1);
}

PLL *triangulate(const PL *plist, double area, int convex, int optimize)
{
    PLL *out = pll_new(16);
    PL *rest = (PL *)plist;
    while (rest->n > 3) {
        // bestEar
        PL *bestTri = rest, *bestRest = pl_new(0);
        double bestRatio = 0;
        for (int i = 0; i < rest->n; i++) {
            Pt *pt = rest->v[i];
            Pt *lp = rest->v[i != 0 ? i - 1 : rest->n - 1];
            Pt *np = rest->v[i != rest->n - 1 ? i + 1 : 0];
            if (convex || lnInPoly(lp, np, rest)) {
                PL *tri = pl_of(3, lp, pt, np);
                PL *q = pl_copy(rest);
                pl_splice(q, i, 1);
                if (!optimize) {
                    bestTri = tri;
                    bestRest = q;
                    break;
                }
                double r = sliverRatio(tri);
                if (r >= bestRatio) {
                    bestTri = tri;
                    bestRest = q;
                    bestRatio = r;
                }
            }
        }
        shatter(out, bestTri, area, 0);
        rest = bestRest;
    }
    shatter(out, rest, area, 0);
    return out;
}

// ---- Util ----

double distance(const Pt *p0, const Pt *p1)
{
    return sqrt(pow(p0->x - p1->x, 2) + pow(p0->y - p1->y, 2));
}

double mapval(double value, double istart, double istop, double ostart, double ostop)
{
    return ostart + (ostop - ostart) * (((value - istart) * 1.0) / (istop - istart));
}

void loopNoise(double *nslist, int n)
{
    double dif = nslist[n - 1] - nslist[0];
    double b0 = 100, b1 = -100;
    for (int i = 0; i < n; i++) {
        nslist[i] += (dif * (n - 1 - i)) / (n - 1);
        if (nslist[i] < b0)
            b0 = nslist[i];
        if (nslist[i] > b1)
            b1 = nslist[i];
    }
    for (int i = 0; i < n; i++)
        nslist[i] = mapval(nslist[i], b0, b1, 0, 1);
}

double randChoice_d(const double *arr, int n)
{
    return arr[(int)floor(n * rnd())];
}

double normRand(double m, double M)
{
    return mapval(rnd(), 0, 1, m, M);
}

double wtrand(Fn func)
{
    for (;;) {
        double x = rnd();
        double y = rnd();
        if (y < CALL(func, x))
            return x;
    }
}

static double gauss_w(const void *ctx, double x)
{
    return pow(2.718281828459045, -24 * pow(x - 0.5, 2));
}

double randGaussian(void)
{
    return wtrand((Fn){ gauss_w, NULL }) * 2 - 1;
}

PL *bezmh(const PL *Pin, double w)
{
    const PL *Pl = Pin;
    if (Pl->n == 2)
        Pl = pl_of(3, Pl->v[0], midPt(pl_of(2, Pl->v[0], Pl->v[1])), Pl->v[1]);
    PL *plist = pl_new(Pl->n * 20);
    for (int j = 0; j < Pl->n - 2; j++) {
        const Pt *p0, *p1, *p2;
        if (j == 0)
            p0 = Pl->v[j];
        else
            p0 = midPt(pl_of(2, Pl->v[j], Pl->v[j + 1]));
        p1 = Pl->v[j + 1];
        if (j == Pl->n - 3)
            p2 = Pl->v[j + 2];
        else
            p2 = midPt(pl_of(2, Pl->v[j + 1], Pl->v[j + 2]));
        int pl = 20;
        for (int i = 0; i < pl + (j == Pl->n - 3); i += 1) {
            double t = (double)i / pl;
            double u = pow(1 - t, 2) + 2 * t * (1 - t) * w + t * t;
            pl_push(plist, P((pow(1 - t, 2) * p0->x + 2 * t * (1 - t) * p1->x * w + t * t * p2->x) / u,
                             (pow(1 - t, 2) * p0->y + 2 * t * (1 - t) * p1->y * w + t * t * p2->y) / u));
        }
    }
    return plist;
}

PL *div_(const PL *plist, double reso)
{
    double tl = (plist->n - 1) * reso;
    PL *rlist = pl_new((int)(tl > 0 ? tl : 0) + 1);
    for (int i = 0; i < tl; i += 1) {
        const Pt *lastp = plist->v[(int)floor(i / reso)];
        const Pt *nextp = plist->v[(int)ceil(i / reso)];
        double p = fmod(i, reso) / reso;
        double nx = lastp->x * (1 - p) + nextp->x * p;
        double ny = lastp->y * (1 - p) + nextp->y * p;
        pl_push(rlist, P(nx, ny));
    }
    if (plist->n > 0)
        pl_push(rlist, pl_last(plist));
    return rlist;
}

// ---- primitives ----

void stroke(Canv *c, const PL *ptlist, StrokeArgs a)
{
    if (ptlist->n == 0)
        return;
    int n = ptlist->n;
    PL *v0 = pl_new(n), *v1 = pl_new(n);
    double n0 = rnd() * 10;
    for (int i = 1; i < n - 1; i++) {
        double w = a.wid * (a.fun.f ? CALL(a.fun, (double)i / n) : sin((double)i / n * PI));
        w = w * (1 - a.noi) + w * a.noi * noise(i * 0.5, n0, 0);
        const Pt *p = ptlist->v[i], *lp = ptlist->v[i - 1], *np = ptlist->v[i + 1];
        double a1 = atan2(p->y - lp->y, p->x - lp->x);
        double a2 = atan2(p->y - np->y, p->x - np->x);
        double an = (a1 + a2) / 2;
        if (an < a2)
            an += PI;
        pl_push(v0, P(p->x + w * cos(an), p->y + w * sin(an)));
        pl_push(v1, P(p->x - w * cos(an), p->y - w * sin(an)));
    }
    // [p0] + vtxlist0 + (vtxlist1 + [plast]).reverse() + [p0]
    PL *vtx = pl_new(2 * n + 2);
    pl_push(vtx, ptlist->v[0]);
    for (int i = 0; i < v0->n; i++)
        pl_push(vtx, v0->v[i]);
    pl_push(vtx, ptlist->v[n - 1]);
    for (int i = v1->n - 1; i >= 0; i--)
        pl_push(vtx, v1->v[i]);
    pl_push(vtx, ptlist->v[0]);
    poly(c, vtx, a.xof, a.yof, a.col, a.col, a.out);
}

static double blob_fun(double x)
{
    return x <= 1 ? pow(sin(x * PI), 0.5) : -pow(sin((x + 1) * PI), 0.5);
}

PL *blob_pts(double x, double y, BlobArgs a)
{
    enum { RESO = 20 };
    double lal[RESO + 1], laa[RESO + 1];
    for (int i = 0; i < RESO + 1; i++) {
        double p = (i / 20.0) * 2;
        double xo = a.len / 2 - fabs(p - 1) * a.len;
        double yo = ((a.fun.f ? CALL(a.fun, p) : blob_fun(p)) * a.wid) / 2;
        laa[i] = atan2(yo, xo);
        lal[i] = sqrt(xo * xo + yo * yo);
    }
    double nslist[RESO + 1];
    double n0 = rnd() * 10;
    for (int i = 0; i < RESO + 1; i++)
        nslist[i] = noise(i * 0.05, n0, 0);
    loopNoise(nslist, RESO + 1);
    PL *plist = pl_new(RESO + 1);
    for (int i = 0; i < RESO + 1; i++) {
        double ns = nslist[i] * a.noi + (1 - a.noi);
        double nx = x + cos(laa[i] + a.ang) * lal[i] * ns;
        double ny = y + sin(laa[i] + a.ang) * lal[i] * ns;
        pl_push(plist, P(nx, ny));
    }
    return plist;
}

void blob(Canv *c, double x, double y, BlobArgs a)
{
    poly(c, blob_pts(x, y, a), 0, 0, a.col, a.col, 0);
}

static double tex_dis(void)
{
    if (rnd() > 0.5)
        return (1.0 / 3) * rnd();
    return (1.0 * 2) / 3 + (1.0 / 3) * rnd();
}

void texture(Canv *c, const PLL *ptlist, TexArgs a)
{
    int reso0 = ptlist->n, reso1 = ptlist->v[0]->n;
    PLL *texlist = pll_new((int)a.tex + 1);
    for (int i = 0; i < a.tex; i++) {
        int mid = js_int32((a.dis.f ? CALL(a.dis, 0) : tex_dis()) * reso1);
        double hlen = floor(rnd() * (reso1 * a.len));
        double start = mid - hlen;
        double end = mid + hlen;
        start = js_min(js_max(start, 0), reso1);
        end = js_min(js_max(end, 0), reso1);
        double layer = (i / a.tex) * (reso0 - 1);
        PL *t = pl_new((int)(end - start) + 1);
        pll_push(texlist, t);
        for (double j = start; j < end; j++) {
            double p = layer - floor(layer);
            const PL *lo = ptlist->v[(int)floor(layer)], *hi = ptlist->v[(int)ceil(layer)];
            double x = lo->v[(int)j]->x * p + hi->v[(int)j]->x * (1 - p);
            double y = lo->v[(int)j]->y * p + hi->v[(int)j]->y * (1 - p);
            double k0 = a.noi.f ? CALL(a.noi, layer + 1) : 30 / (layer + 1);
            double ns0 = k0 * (noise(x, j * 0.5, 0) - 0.5);
            double k1 = a.noi.f ? CALL(a.noi, layer + 1) : 30 / (layer + 1);
            double ns1 = k1 * (noise(y, j * 0.5, 0) - 0.5);
            pl_push(t, P(x + ns0, y + ns1));
        }
    }
    if (a.sha) {
        for (double j = 0; j < texlist->n; j += 1 + (a.sha != 0))
            stroke(c, pl_off(texlist->v[(int)j], a.xof, a.yof), STROKE_ARGS(.col = "rgba(100,100,100,0.1)", .wid = a.sha));
    }
    for (double j = 0 + a.sha; j < texlist->n; j += 1 + a.sha) {
        PL *pts = pl_off(texlist->v[(int)j], a.xof, a.yof);
        const char *col = a.col.f ? a.col.f(a.col.ctx, j / texlist->n) : grey(100, rnd() * 0.3, 3);
        stroke(c, pts, STROKE_ARGS(.col = col, .wid = a.wid));
    }
}
