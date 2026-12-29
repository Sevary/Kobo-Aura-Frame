// Tree from index.html (lines 743-1725): tree01-tree08 and their helpers branch, twig and barkify.
// C leaves the order of function arguments open, so every random draw is its own statement, in JS order.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "gen.h"

static const char *DEFCOL = "rgba(100,100,100,0.5)";

// col.replace("rgba(", "").replace(")", "").split(","), or the given fallback.
typedef struct {
    char s[4][32];
} LeafCol;

static LeafCol leafcol_of(const char *col, const char *last)
{
    LeafCol l;
    memset(&l, 0, sizeof l);
    const char *r = strstr(col, "rgba(");
    if (!r) {
        strcpy(l.s[0], "100");
        strcpy(l.s[1], "100");
        strcpy(l.s[2], "100");
        strcpy(l.s[3], last);
        return l;
    }
    char t[128];
    snprintf(t, sizeof t, "%.*s%s", (int)(r - col), col, r + 5);
    char *close = strchr(t, ')');
    if (close)
        memmove(close, close + 1, strlen(close));
    int k = 0, n = 0;
    for (char *p = t; *p && k < 4; p++) {
        if (*p == ',') {
            k++;
            n = 0;
        } else if (n < 31) {
            l.s[k][n++] = *p;
        }
    }
    return l;
}

static const char *leaf_rgba(const LeafCol *l, double alpha, int digits)
{
    char a[64];
    return arena_printf("rgba(%s,%s,%s,%s)", l->s[0], l->s[1], l->s[2], js_tofixed(alpha, digits, a));
}

// x <= 1 ? (sin(x pi) x)^0.5 : -(sin((x - 2) pi (x - 2)))^0.5: the leaf shape of tree02 and twig.
static double leaf_fun(const void *ctx, double x)
{
    return x <= 1 ? pow(sin(x * PI) * x, 0.5) : -pow(sin((x - 2) * PI * (x - 2)), 0.5);
}

static double sin1(const void *ctx, double x)
{
    return sin(1);
}

void tree01(Canv *c, double x, double y, TreeArgs a)
{
    double hei = DEF(a.hei, 50);
    double wid = DEF(a.wid, 3);
    const char *col = a.col ? a.col : DEFCOL;

    int reso = 10;
    double ns0[10], ns1[10];
    for (int i = 0; i < reso; i++) {
        ns0[i] = noise(i * 0.5, 0, 0);
        ns1[i] = noise(i * 0.5, 0.5, 0);
    }
    LeafCol leafcol = leafcol_of(col, "0.5");
    PL *line1 = pl_new(reso), *line2 = pl_new(reso);
    for (int i = 0; i < reso; i++) {
        double nx = x;
        double ny = y - (i * hei) / reso;
        if (i >= reso / 4.0) {
            for (int j = 0; j < (reso - i) / 5.0; j++) {
                double bx = nx + (rnd() - 0.5) * wid * 1.2 * (reso - i);
                double by = ny + (rnd() - 0.5) * wid;
                double len = rnd() * 20 * (reso - i) * 0.2 + 10;
                double bw = rnd() * 6 + 3;
                double ang = ((rnd() - 0.5) * PI) / 6;
                const char *bc = leaf_rgba(&leafcol, rnd() * 0.2 + js_parsefloat(leafcol.s[3]), 1);
                blob(c, bx, by, BLOB_ARGS(.len = len, .wid = bw, .ang = ang, .col = bc));
            }
        }
        pl_push(line1, P(nx + (ns0[i] - 0.5) * wid - wid / 2, ny));
        pl_push(line2, P(nx + (ns1[i] - 0.5) * wid + wid / 2, ny));
    }
    poly(c, line1, 0, 0, "none", col, 1.5);
    poly(c, line2, 0, 0, "none", col, 1.5);
}

void tree02(Canv *c, double x, double y, TreeArgs a)
{
    double hei = DEF(a.hei, 16);
    double wid = DEF(a.wid, 8);
    double clu = DEF(a.clu, 5);
    const char *col = a.col ? a.col : DEFCOL;

    for (int i = 0; i < clu; i++) {
        double bx = x + randGaussian() * clu * 4;
        double by = y + randGaussian() * clu * 4;
        double bw = rnd() * wid * 0.75 + wid * 0.5;
        double bl = rnd() * hei * 0.75 + hei * 0.5;
        blob(c, bx, by, BLOB_ARGS(.ang = PI / 2, .col = col, .fun = { leaf_fun, NULL }, .wid = bw, .len = bl));
    }
}

typedef struct {
    double bc, bp;
} BenCtx;

static double ben_zero(const void *ctx, double x)
{
    return 0;
}

void tree03(Canv *c, double x, double y, TreeArgs a)
{
    double hei = DEF(a.hei, 50);
    double wid = DEF(a.wid, 5);
    Fn ben = a.ben.f ? a.ben : (Fn){ ben_zero, NULL };
    const char *col = a.col ? a.col : DEFCOL;

    int reso = 10;
    double ns0[10], ns1[10];
    for (int i = 0; i < reso; i++) {
        ns0[i] = noise(i * 0.5, 0, 0);
        ns1[i] = noise(i * 0.5, 0.5, 0);
    }
    LeafCol leafcol = leafcol_of(col, "0.5");
    Canv *blobs = canv_new();
    PL *line1 = pl_new(reso), *line2 = pl_new(reso);
    for (int i = 0; i < reso; i++) {
        double nx = x + CALL(ben, (double)i / reso) * 100;
        double ny = y - (i * hei) / reso;
        if (i >= reso / 5.0) {
            for (int j = 0; j < (reso - i) * 2; j++) {
                double ox = rnd() * wid * 2 * (log(50 * ((double)(reso - i) / reso) + 1) / 3.95);
                double bx = nx + ox * randChoice(-1, 1);
                double by = ny + (rnd() - 0.5) * wid * 2;
                double bw = rnd() * 6 + 3;
                double ang = ((rnd() - 0.5) * PI) / 6;
                const char *bc = leaf_rgba(&leafcol, rnd() * 0.2 + js_parsefloat(leafcol.s[3]), 3);
                blob(blobs, bx, by, BLOB_ARGS(.len = ox * 2, .wid = bw, .ang = ang, .col = bc));
            }
        }
        pl_push(line1, P(nx + (((ns0[i] - 0.5) * wid - wid / 2) * (reso - i)) / reso, ny));
        pl_push(line2, P(nx + (((ns1[i] - 0.5) * wid + wid / 2) * (reso - i)) / reso, ny));
    }
    pl_reverse(line2);
    poly(c, pl_concat(line1, line2), 0, 0, "white", col, 1.5);
    canv_append(c, blobs);
}

// branch(args): returns the two outlines [trlist1, trlist2].
typedef struct {
    PL *l1, *l2;
} Branch;

static Branch branch(double hei, double wid, double ang, double det, double ben)
{
    PL *tlist = pl_new(4);
    double nx = 0, ny = 0;
    pl_push(tlist, P(nx, ny));
    double a0 = 0;
    int g = 3;
    for (int i = 0; i < g; i++) {
        double t = ben / 2 + (rnd() * ben) / 2;
        a0 += t * randChoice(-1, 1);
        nx += (cos(a0) * hei) / g;
        ny -= (sin(a0) * hei) / g;
        pl_push(tlist, P(nx, ny));
    }
    double ta = atan2(pl_last(tlist)->y, pl_last(tlist)->x);
    for (int i = 0; i < tlist->n; i++) {
        Pt *t = tlist->v[i];
        double a = atan2(t->y, t->x);
        double d = sqrt(t->x * t->x + t->y * t->y);
        t->x = d * cos(a - ta + ang);
        t->y = d * sin(a - ta + ang);
    }

    Branch b = { pl_new(32), pl_new(32) };
    double span = det;
    double tl = (tlist->n - 1) * span;
    double lx = 0, ly = 0;
    for (int i = 0; i < tl; i += 1) {
        const Pt *lastp = tlist->v[(int)floor(i / span)];
        const Pt *nextp = tlist->v[(int)ceil(i / span)];
        double p = fmod(i, span) / span;
        nx = lastp->x * (1 - p) + nextp->x * p;
        ny = lastp->y * (1 - p) + nextp->y * p;
        double an = atan2(ny - ly, nx - lx);
        double woff = ((noise(i * 0.3, 0, 0) - 0.5) * wid * hei) / 80;
        double bb = 0;
        if (p == 0)
            bb = rnd() * wid;
        double nw = wid * (((tl - i) / tl) * 0.5 + 0.5);
        pl_push(b.l1, P(nx + cos(an + PI / 2) * (nw + woff + bb), ny + sin(an + PI / 2) * (nw + woff + bb)));
        pl_push(b.l2, P(nx + cos(an - PI / 2) * (nw - woff + bb), ny + sin(an - PI / 2) * (nw - woff + bb)));
        lx = nx;
        ly = ny;
    }
    return b;
}

static double twig_stroke(const void *ctx, double x)
{
    return cos((x * PI) / 2);
}

static void twig(Canv *c, double tx, double ty, double dep, double dir, double sca, double wid, double ang,
                 int lea0, double lea1)
{
    PL *twlist = pl_new(10);
    int tl = 10;
    double hs = rnd() * 0.5 + 0.5;
    randChoice(0);      // tfun = randChoice([fun2])
    double a0 = ((rnd() * PI) / 6) * dir + ang;
    for (int i = 0; i < tl; i++) {
        double fun2 = -1 / pow((double)i / tl + 1, 5) + 1;
        double mx = dir * fun2 * 50 * sca * hs;
        double my = -(double)i * 5 * sca;
        double a = atan2(my, mx);
        double d = pow(mx * mx + my * my, 0.5);
        double nx = cos(a + a0) * d;
        double ny = sin(a + a0) * d;
        pl_push(twlist, P(nx + tx, ny + ty));
        if ((i == (int)(tl / 3) || i == (int)((tl * 2) / 3)) && dep > 0) {
            double d2 = dir * randChoice(-1, 1);
            twig(c, nx + tx, ny + ty, dep - 1, d2, sca * 0.8, wid, ang, lea0, lea1);
        }
        if (i == tl - 1 && lea0) {
            for (int j = 0; j < 5; j++) {
                double dj = (j - 2.5) * 5;
                double bw = (6 + 3 * rnd()) * wid;
                double bl = (15 + 12 * rnd()) * wid;
                double ba = ang / 2 + PI / 2 + PI * 0.2 * (rnd() - 0.5);
                blob(c, nx + tx + cos(ang) * dj * wid, ny + ty + (sin(ang) * dj - lea1 / (dep + 1)) * wid,
                     BLOB_ARGS(.wid = bw, .len = bl, .ang = ba, .col = grey(100, 0.5 + dep * 0.2, 3),
                               .fun = { leaf_fun, NULL }));
            }
        }
    }
    stroke(c, twlist, STROKE_ARGS(.wid = 1, .fun = { twig_stroke, NULL }, .col = "rgba(100,100,100,0.5)"));
}

static double bark_stroke(const void *ctx, double x)
{
    return sin((x + *(const double *)ctx) * PI * 3);
}

static void bark(Canv *c, double x, double y, double wid, double ang)
{
    double len = 10 + 10 * rnd();
    double noi = 0.5;
    enum { RESO = 20 };
    double lal[RESO + 1], laa[RESO + 1];
    for (int i = 0; i < RESO + 1; i++) {
        double p = (i / 20.0) * 2;
        double xo = len / 2 - fabs(p - 1) * len;
        double fp = p <= 1 ? pow(sin(p * PI), 0.5) : -pow(sin((p + 1) * PI), 0.5);
        double yo = (fp * wid) / 2;
        laa[i] = atan2(yo, xo);
        lal[i] = sqrt(xo * xo + yo * yo);
    }
    double nslist[RESO + 1];
    double n0 = rnd() * 10;
    for (int i = 0; i < RESO + 1; i++)
        nslist[i] = noise(i * 0.05, n0, 0);
    loopNoise(nslist, RESO + 1);
    PL *brklist = pl_new(RESO + 1);
    for (int i = 0; i < RESO + 1; i++) {
        double ns = nslist[i] * noi + (1 - noi);
        pl_push(brklist, P(x + cos(laa[i] + ang) * lal[i] * ns, y + sin(laa[i] + ang) * lal[i] * ns));
    }
    double *fr = arena_alloc(sizeof *fr);
    *fr = rnd();
    stroke(c, brklist, STROKE_ARGS(.wid = 0.8, .noi = 0, .col = "rgba(100,100,100,0.4)", .out = 0,
                                   .fun = { bark_stroke, fr }));
}

static void barkify(Canv *c, double x, double y, PL *t0, PL *t1)
{
    for (int i = 2; i < t0->n - 1; i++) {
        double a0 = atan2(t0->v[i]->y - t0->v[i - 1]->y, t0->v[i]->x - t0->v[i - 1]->x);
        double a1 = atan2(t1->v[i]->y - t1->v[i - 1]->y, t1->v[i]->x - t1->v[i - 1]->x);
        double p = rnd();
        double nx = t0->v[i]->x * (1 - p) + t1->v[i]->x * p;
        double ny = t0->v[i]->y * (1 - p) + t1->v[i]->y * p;
        if (rnd() < 0.2) {
            blob(c, nx + x, ny + y, BLOB_ARGS(.noi = 1, .len = 15, .wid = 6 - fabs(p - 0.5) * 10, .ang = (a0 + a1) / 2,
                                              .col = "rgba(100,100,100,0.6)"));
        } else {
            bark(c, nx + x, ny + y, 5 - fabs(p - 0.5) * 10, (a0 + a1) / 2);
        }
        if (rnd() < 0.05) {
            double jl = rnd() * 2 + 2;
            int pick = (int)randChoice(0, 1);
            double xa = pick ? t1->v[i]->x : t0->v[i]->x;
            double ya = pick ? t1->v[i]->y : t0->v[i]->y;
            double aa = pick ? a1 : a0;
            for (int j = 0; j < jl; j++) {
                double bl = 4 + 6 * rnd();
                blob(c, xa + x + cos(aa) * (j - jl / 2) * 4, ya + y + sin(aa) * (j - jl / 2) * 4,
                     BLOB_ARGS(.wid = 4, .len = bl, .ang = a0 + PI / 2, .col = "rgba(100,100,100,0.6)"));
            }
        }
    }
    PL *r1 = pl_copy(t1);
    pl_reverse(r1);
    PL *trflist = pl_concat(t0, r1);
    PLL *rglist = pll_new(16);
    pll_push(rglist, pl_new(8));
    for (int i = 0; i < trflist->n; i++) {
        if (rnd() < 0.5)
            pll_push(rglist, pl_new(8));
        else
            pl_push(rglist->v[rglist->n - 1], trflist->v[i]);
    }
    for (int i = 0; i < rglist->n; i++) {
        rglist->v[i] = div_(rglist->v[i], 4);
        PL *l = rglist->v[i];
        for (int j = 0; j < l->n; j++) {
            double g = randGaussian();
            l->v[j]->x += (noise(i, j * 0.1, 1) - 0.5) * (15 + 5 * g);
            g = randGaussian();
            l->v[j]->y += (noise(i, j * 0.1, 2) - 0.5) * (15 + 5 * g);
        }
        stroke(c, pl_off(l, x, y), STROKE_ARGS(.wid = 1.5, .col = "rgba(100,100,100,0.7)", .out = 0));
    }
}

// The trunk outline and its stroke, shared by tree04, tree05, tree06 and tree08.
static void trunk(Canv *c, PL *trmlist, double x, double y, const char *col, double alpha0, int splice)
{
    poly(c, trmlist, x, y, "white", col, 0);
    if (splice) {
        pl_splice(trmlist, 0, 1);
        pl_splice(trmlist, trmlist->n - 1, 1);
    }
    PL *pts = pl_off(trmlist, x, y);
    const char *sc = grey(100, alpha0 + rnd() * 0.1, 3);
    stroke(c, pts, STROKE_ARGS(.col = sc, .wid = 2.5, .fun = { sin1, NULL }, .noi = 0.9, .out = 0));
}

void tree04(Canv *c, double x, double y, TreeArgs a)
{
    double hei = DEF(a.hei, 300);
    double wid = DEF(a.wid, 6);
    const char *col = a.col ? a.col : DEFCOL;

    Canv *txcanv = canv_new(), *twcanv = canv_new();
    Branch tr = branch(hei, wid, -PI / 2, 10, PI * 0.2);
    barkify(txcanv, x, y, tr.l1, tr.l2);
    pl_reverse(tr.l2);
    PL *trlist = pl_concat(tr.l1, tr.l2);

    PL *trmlist = pl_new(trlist->n * 2);
    for (int i = 0; i < trlist->n; i++) {
        int n = trlist->n;
        if ((i >= n * 0.3 && i <= n * 0.7 && rnd() < 0.1) || i == n / 2.0 - 1) {
            double ba = PI * 0.2 - PI * 1.4 * (i > n / 2.0);
            double bh = hei * (rnd() + 1) * 0.3;
            Branch br = branch(bh, wid * 0.5, ba, 10, PI * 0.2);
            pl_splice(br.l1, 0, 1);
            pl_splice(br.l2, 0, 1);
            Pt *ti = trlist->v[i];
            barkify(txcanv, x, y, pl_off(br.l1, ti->x, ti->y), pl_off(br.l2, ti->x, ti->y));
            for (int j = 0; j < br.l1->n; j++) {
                if (rnd() < 0.2 || j == br.l1->n - 1) {
                    twig(twcanv, br.l1->v[j]->x + ti->x + x, br.l1->v[j]->y + ti->y + y, 1,
                         ba > -PI / 2 ? 1 : -1, (0.5 * hei) / 300, hei / 300, ba > -PI / 2 ? ba : ba + PI, 1, 12);
                }
            }
            pl_reverse(br.l2);
            PL *brlist = pl_concat(br.l1, br.l2);
            trmlist = pl_concat(trmlist, pl_off(brlist, ti->x, ti->y));
        } else {
            pl_push(trmlist, trlist->v[i]);
        }
    }
    trunk(c, trmlist, x, y, col, 0.4, 1);
    canv_append(c, txcanv);
    canv_append(c, twcanv);
}

void tree05(Canv *c, double x, double y, TreeArgs a)
{
    double hei = DEF(a.hei, 300);
    double wid = DEF(a.wid, 5);
    const char *col = a.col ? a.col : DEFCOL;

    Canv *txcanv = canv_new(), *twcanv = canv_new();
    Branch tr = branch(hei, wid, -PI / 2, 10, 0);
    barkify(txcanv, x, y, tr.l1, tr.l2);
    pl_reverse(tr.l2);
    PL *trlist = pl_concat(tr.l1, tr.l2);

    PL *trmlist = pl_new(trlist->n * 2);
    for (int i = 0; i < trlist->n; i++) {
        int n = trlist->n;
        double p = fabs(i - n * 0.5) / (n * 0.5);
        if ((i >= n * 0.2 && i <= n * 0.8 && i % 3 == 0 && rnd() > p) || i == n / 2.0 - 1) {
            double bar = rnd() * 0.2;
            double ba = -bar * PI - (1 - bar * 2) * PI * (i > n / 2.0);
            double bh = hei * (0.3 * p - rnd() * 0.05);
            Branch br = branch(bh, wid * 0.5, ba, 10, 0.5);
            pl_splice(br.l1, 0, 1);
            pl_splice(br.l2, 0, 1);
            Pt *ti = trlist->v[i];
            for (int j = 0; j < br.l1->n; j++) {
                if (j % 20 == 0 || j == br.l1->n - 1) {
                    twig(twcanv, br.l1->v[j]->x + ti->x + x, br.l1->v[j]->y + ti->y + y, 0,
                         ba > -PI / 2 ? 1 : -1, (0.2 * hei) / 300, hei / 300, ba > -PI / 2 ? ba : ba + PI, 1, 5);
                }
            }
            pl_reverse(br.l2);
            PL *brlist = pl_concat(br.l1, br.l2);
            trmlist = pl_concat(trmlist, pl_off(brlist, ti->x, ti->y));
        } else {
            pl_push(trmlist, trlist->v[i]);
        }
    }
    trunk(c, trmlist, x, y, col, 0.4, 1);
    canv_append(c, txcanv);
    canv_append(c, twcanv);
}

static PL *fracTree06(Canv *txcanv, Canv *twcanv, double xoff, double yoff, int dep, double hei, double wid,
                      double ang, double ben)
{
    Branch tr = branch(hei, wid, ang, hei / 20, ben);
    barkify(txcanv, xoff, yoff, tr.l1, tr.l2);
    pl_reverse(tr.l2);
    PL *trlist = pl_concat(tr.l1, tr.l2);

    PL *trmlist = pl_new(trlist->n * 2);
    for (int i = 0; i < trlist->n; i++) {
        int n = trlist->n;
        int half = js_int32(n / 2.0);
        if (((rnd() < 0.025 && i >= n * 0.2 && i <= n * 0.8) || i == half - 1 || i == half + 1) && dep > 0) {
            double bar = 0.02 + rnd() * 0.08;
            double ba = bar * PI - bar * 2 * PI * (i > n / 2.0);
            Pt *ti = trlist->v[i];
            double bh = hei * (0.7 + rnd() * 0.2);
            PL *brlist = fracTree06(txcanv, twcanv, ti->x + xoff, ti->y + yoff, dep - 1, bh, wid * 0.6, ang + ba, 0.55);
            for (int j = 0; j < brlist->n; j++) {
                if (rnd() < 0.03) {
                    double ta = ba * (rnd() * 0.5 + 0.75);
                    twig(twcanv, brlist->v[j]->x + ti->x + xoff, brlist->v[j]->y + ti->y + yoff, 2,
                         ba > 0 ? 1 : -1, 0.3, 1, ta, 0, 0);
                }
            }
            trmlist = pl_concat(trmlist, pl_off(brlist, ti->x, ti->y));
        } else {
            pl_push(trmlist, trlist->v[i]);
        }
    }
    return trmlist;
}

void tree06(Canv *c, double x, double y, TreeArgs a)
{
    double hei = DEF(a.hei, 100);
    double wid = DEF(a.wid, 6);
    const char *col = a.col ? a.col : DEFCOL;

    Canv *txcanv = canv_new(), *twcanv = canv_new();
    PL *trmlist = fracTree06(txcanv, twcanv, x, y, 3, hei, wid, -PI / 2, 0);
    trunk(c, trmlist, x, y, col, 0.4, 1);
    canv_append(c, txcanv);
    canv_append(c, twcanv);
}

static double ben07(const void *ctx, double x)
{
    return sqrt(x) * 0.2;
}

static double leaf07(const void *ctx, double x)
{
    return x <= 1 ? 2.75 * x * pow(1 - x, 1 / 1.8) : 2.75 * (x - 2) * pow(x - 1, 1 / 1.8);
}

void tree07(Canv *c, double x, double y, TreeArgs a)
{
    double hei = DEF(a.hei, 60);
    double wid = DEF(a.wid, 4);
    Fn ben = a.ben.f ? a.ben : (Fn){ ben07, NULL };
    const char *col = a.col ? a.col : "rgba(100,100,100,1)";

    int reso = 10;
    double ns0[10], ns1[10];
    for (int i = 0; i < reso; i++) {
        ns0[i] = noise(i * 0.5, 0, 0);
        ns1[i] = noise(i * 0.5, 0.5, 0);
    }
    LeafCol leafcol = leafcol_of(col, "1");
    PL *line1 = pl_new(reso), *line2 = pl_new(reso);
    PLL *T = pll_new(64);
    for (int i = 0; i < reso; i++) {
        double nx = x + CALL(ben, (double)i / reso) * 100;
        double ny = y - (i * hei) / reso;
        if (i >= reso / 4.0) {
            for (int j = 0; j < 1; j++) {
                double bx = nx + (rnd() - 0.5) * wid * 1.2 * (reso - i) * 0.5;
                double by = ny + (rnd() - 0.5) * wid * 0.5;
                double bl = rnd() * 50 + 20;
                double bw = rnd() * 12 + 12;
                double ba = (-rnd() * PI) / 6;
                const char *bc = leaf_rgba(&leafcol, js_parsefloat(leafcol.s[3]), 3);
                PL *bpl = blob_pts(bx, by, BLOB_ARGS(.len = bl, .wid = bw, .ang = ba, .col = bc,
                                                     .fun = { leaf07, NULL }));
                T = pll_concat(T, triangulate(bpl, 50, 1, 0));
            }
        }
        pl_push(line1, P(nx + (ns0[i] - 0.5) * wid - wid / 2, ny));
        pl_push(line2, P(nx + (ns1[i] - 0.5) * wid + wid / 2, ny));
    }
    pl_reverse(line2);
    T = pll_concat(triangulate(pl_concat(line1, line2), 50, 1, 1), T);
    for (int k = 0; k < T->n; k++) {
        Pt *m = midPt(T->v[k]);
        int cv = js_int32(noise(m->x * 0.02, m->y * 0.02, 0) * 200 + 50);
        const char *co = arena_printf("rgba(%d,%d,%d,0.8)", cv, cv, cv);
        poly(c, T->v[k], 0, 0, co, co, 0);
    }
}

static double frac08_end(const void *ctx, double x)
{
    return cos(0.5 * PI * x);
}

static double one(const void *ctx, double x)
{
    return 1;
}

static void fracTree08(Canv *c, double xoff, double yoff, double dep, double ang, double len, double ben)
{
    Fn fun = dep == 0 ? (Fn){ frac08_end, NULL } : (Fn){ one, NULL };
    Pt spt = { xoff, yoff };
    Pt ept = { xoff + cos(ang) * len, yoff + sin(ang) * len };
    PL *trmlist = pl_of(2, P(xoff, yoff), P(xoff + len, yoff));
    double bsign = randChoice(1, -1);      // sin(x pi) or -sin(x pi)
    trmlist = div_(trmlist, 10);
    for (int i = 0; i < trmlist->n; i++) {
        double s = sin(((double)i / trmlist->n) * PI);
        trmlist->v[i]->y += (bsign > 0 ? s : -s) * 2;
    }
    for (int i = 0; i < trmlist->n; i++) {
        Pt *t = trmlist->v[i];
        double d = distance(t, &spt);
        double a = atan2(t->y - spt.y, t->x - spt.x);
        t->x = spt.x + d * cos(a + ang);
        t->y = spt.y + d * sin(a + ang);
    }
    stroke(c, trmlist, STROKE_ARGS(.fun = fun, .wid = 0.8, .col = "rgba(100,100,100,0.5)"));
    if (dep != 0) {
        double nben = ben + randChoice(-1, 1) * PI * 0.001 * dep * dep;
        if (rnd() < 0.5) {
            double n1 = normRand(-1, 0.5), n2 = normRand(0.5, 1);
            double a1 = ang + ben + PI * randChoice(n1, n2) * 0.2;
            double l1 = len * normRand(0.8, 0.9);
            fracTree08(c, ept.x, ept.y, dep - 1, a1, l1, nben);
            n1 = normRand(-1, -0.5);
            n2 = normRand(0.5, 1);
            double a2 = ang + ben + PI * randChoice(n1, n2) * 0.2;
            double l2 = len * normRand(0.8, 0.9);
            fracTree08(c, ept.x, ept.y, dep - 1, a2, l2, nben);
        } else {
            double l1 = len * normRand(0.8, 0.9);
            fracTree08(c, ept.x, ept.y, dep - 1, ang + ben, l1, nben);
        }
    }
}

void tree08(Canv *c, double x, double y, TreeArgs a)
{
    double hei = DEF(a.hei, 80);
    double wid = DEF(a.wid, 1);
    const char *col = a.col ? a.col : DEFCOL;

    Canv *twcanv = canv_new();
    double ang = normRand(-1, 1) * PI * 0.2;
    Branch tr = branch(hei, wid, -PI / 2 + ang, hei / 20, PI * 0.2);
    pl_reverse(tr.l2);
    PL *trlist = pl_concat(tr.l1, tr.l2);

    for (int i = 0; i < trlist->n; i++) {
        if (rnd() < 0.2) {
            double dep = floor(4 * rnd());
            double fa = -PI / 2 - ang * rnd();
            fracTree08(twcanv, x + trlist->v[i]->x, y + trlist->v[i]->y, dep, fa, 15, 0);
        } else if (i == (int)floor(trlist->n / 2.0)) {
            fracTree08(twcanv, x + trlist->v[i]->x, y + trlist->v[i]->y, 3, -PI / 2 + ang, 15, 0);
        }
    }
    trunk(c, trlist, x, y, col, 0.6, 0);
    canv_append(c, twcanv);
}
