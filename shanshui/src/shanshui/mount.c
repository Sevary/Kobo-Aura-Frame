// Mount from index.html (lines 1727-2523) and water (3667-3704): foot, mountain, flatMount, flatDec, distMount,
// rock. Loops whose bound draws a random number ("j < Math.random() * 5") draw it again on every test, as in JS.
#include <string.h>
#include "gen.h"

static PLL *grid(int rows, int cols)
{
    PLL *g = pll_new(rows);
    for (int i = 0; i < rows; i++)
        pll_push(g, pl_new(cols));
    return g;
}

static void foot(Canv *c, const PLL *ptlist, double xof, double yof)
{
    PLL *ftlist = pll_new(16);
    int span = 10;
    double ni = 0;
    for (int i = 0; i < ptlist->n - 2; i += 1) {
        if (i == ni) {
            ni = js_min(ni + randChoice(1, 2), ptlist->n - 1);
            PL *a = pl_new(32), *b = pl_new(32);
            pll_push(ftlist, a);
            pll_push(ftlist, b);
            const PL *row = ptlist->v[i];
            for (int j = 0; j < js_min(row->n / 8.0, 10); j++) {
                pl_push(a, P(row->v[j]->x + noise(j * 0.1, i, 0) * 10, row->v[j]->y));
                pl_push(b, P(row->v[row->n - 1 - j]->x - noise(j * 0.1, i, 0) * 10, row->v[row->n - 1 - j]->y));
            }
            pl_reverse(a);
            pl_reverse(b);
            const PL *nrow = ptlist->v[(int)ni];
            for (int j = 0; j < span; j++) {
                double p = (double)j / span;
                double x1 = row->v[0]->x * (1 - p) + nrow->v[0]->x * p;
                double y1 = row->v[0]->y * (1 - p) + nrow->v[0]->y * p;
                double x2 = row->v[row->n - 1]->x * (1 - p) + nrow->v[row->n - 1]->x * p;
                double y2 = row->v[row->n - 1]->y * (1 - p) + nrow->v[row->n - 1]->y * p;
                double vib = -1.7 * (p - 1) * pow(p, 1 / 5.0);
                y1 += vib * 5 + noise(xof * 0.05, i, 0) * 5;
                y2 += vib * 5 + noise(xof * 0.05, i, 0) * 5;
                pl_push(a, P(x1, y1));
                pl_push(b, P(x2, y2));
            }
        }
    }
    for (int i = 0; i < ftlist->n; i++)
        poly(c, ftlist->v[i], xof, yof, "white", "none", 0);
    for (int j = 0; j < ftlist->n; j++) {
        PL *pts = pl_off(ftlist->v[j], xof, yof);
        stroke(c, pts, STROKE_ARGS(.col = grey(100, 0.1 + rnd() * 0.1, 3), .wid = 1));
    }
}

// vegetate(): which grid points a rule picks, as copies [x, y].
typedef struct Mnt {
    const PLL *ptlist;
    double h, seed;
} Mnt;

typedef int (*Rule)(const Mnt *m, int i, int j);

static PL *veg_points(const Mnt *m, Rule rule)
{
    PL *veglist = pl_new(32);
    for (int i = 0; i < m->ptlist->n; i += 1)
        for (int j = 0; j < m->ptlist->v[i]->n; j += 1)
            if (rule(m, i, j))
                pl_push(veglist, P(m->ptlist->v[i]->v[j]->x, m->ptlist->v[i]->v[j]->y));
    return veglist;
}

static double ptY(const Mnt *m, int i, int j)
{
    return m->ptlist->v[i]->v[j]->y;
}

static int rule_rim(const Mnt *m, int i, int j)
{
    double ns = noise(j * 0.1, m->seed, 0);
    return i == 0 && ns * ns * ns < 0.1 && fabs(ptY(m, i, j)) / m->h > 0.2;
}

static int rule_top(const Mnt *m, int i, int j)
{
    double ns = noise(i * 0.1, j * 0.1, m->seed + 2);
    return ns * ns * ns < 0.1 && fabs(ptY(m, i, j)) / m->h > 0.5;
}

static int rule_middle(const Mnt *m, int i, int j)
{
    double ns = noise(i * 0.2, j * 0.05, m->seed);
    return j % 2 && ns * ns * ns * ns < 0.012 && fabs(ptY(m, i, j)) / m->h < 0.3;
}

static int rule_bottom(const Mnt *m, int i, int j)
{
    double ns = noise(i * 0.2, j * 0.05, m->seed);
    return (j == 0 || j == m->ptlist->v[i]->n - 1) && ns * ns * ns * ns < 0.012;
}

static int rule_bottarch(const Mnt *m, int i, int j)
{
    double ns = noise(i * 0.2, j * 0.05, m->seed + 10);
    return i != 0 && (j == 1 || j == m->ptlist->v[i]->n - 2) && ns * ns * ns * ns < 0.008;
}

static int rule_toparch(const Mnt *m, int i, int j)
{
    return i == 1 && fabs(j - m->ptlist->v[i]->n / 2.0) < 1 && rnd() < 0.02;
}

static int rule_transm(const Mnt *m, int i, int j)
{
    double ns = noise(i * 0.2, j * 0.05, m->seed + 20 * PI);
    return i % 2 == 0 && (j == 1 || j == m->ptlist->v[i]->n - 2) && ns * ns * ns * ns < 0.002;
}

static int rule_bottrock(const Mnt *m, int i, int j)
{
    return (j == 0 || j == m->ptlist->v[i]->n - 1) && rnd() < 0.1;
}

static int crowded(const PL *veglist, int i)
{
    int counter = 0;
    for (int j = 0; j < veglist->n; j++) {
        if (i != j && pow(veglist->v[i]->x - veglist->v[j]->x, 2) + pow(veglist->v[i]->y - veglist->v[j]->y, 2) < 30 * 30)
            counter++;
        if (counter > 2)
            return 1;
    }
    return 0;
}

static double ben03(const void *ctx, double x)
{
    const double *b = ctx;      // {bc, bp}
    return pow(x * b[0], b[1]);
}

static const char *veg_col(double x, double y, double base)
{
    return grey(100, noise(0.01 * x, 0.01 * y, 0) * 0.5 * 0.3 + base, 3);
}

void mountain(Canv *c, double xoff, double yoff, double seed, MountArgs a)
{
    double hei = DEF(a.hei, 100 + rnd() * 400);
    double wid = DEF(a.wid, 400 + rnd() * 200);
    double tex = DEF(a.tex, 200);

    double h = hei;
    double w = wid;
    int reso0 = 10, reso1 = 50;
    PLL *ptlist = grid(reso0, reso1);
    double hoff = 0;
    for (int j = 0; j < reso0; j++) {
        hoff += (rnd() * yoff) / 100;
        for (int i = 0; i < reso1; i++) {
            double x = ((double)i / reso1 - 0.5) * PI;
            double y = cos(x);
            y *= noise(x + 10, j * 0.15, seed);
            double p = 1 - (double)j / reso0;
            pl_push(ptlist->v[j], P((x / PI) * w * p, -y * h * p + hoff));
        }
    }
    Mnt m = { ptlist, h, seed };
    PL *veg;

    // RIM
    veg = veg_points(&m, rule_rim);
    for (int i = 0; i < veg->n; i++) {
        double x = veg->v[i]->x, y = veg->v[i]->y;
        tree02(c, x + xoff, y + yoff - 5, TREE_ARGS(.col = veg_col(x, y, 0.5), .clu = 2));
    }

    // WHITE BG
    poly(c, pl_concat(ptlist->v[0], pl_of(1, P(0, reso0 * 4))), xoff, yoff, "white", "none", 0);
    // OUTLINE
    stroke(c, pl_off(ptlist->v[0], xoff, yoff), STROKE_ARGS(.col = "rgba(100,100,100,0.3)", .noi = 1, .wid = 3));

    foot(c, ptlist, xoff, yoff);
    double sha = randChoice(0, 0, 0, 0, 5);
    texture(c, ptlist, TEX_ARGS(.xof = xoff, .yof = yoff, .tex = tex, .sha = sha));

    // TOP
    veg = veg_points(&m, rule_top);
    for (int i = 0; i < veg->n; i++) {
        double x = veg->v[i]->x, y = veg->v[i]->y;
        tree02(c, x + xoff, y + yoff, TREE_ARGS(.col = veg_col(x, y, 0.5)));
    }

    // MIDDLE
    veg = veg_points(&m, rule_middle);
    for (int i = 0; i < veg->n; i++) {
        if (!crowded(veg, i))
            continue;
        double x = veg->v[i]->x, y = veg->v[i]->y;
        double ht = ((h + y) / h) * 70;
        ht = ht * 0.3 + rnd() * ht * 0.7;
        double tw = rnd() * 3 + 1;
        tree01(c, x + xoff, y + yoff, TREE_ARGS(.hei = ht, .wid = tw, .col = veg_col(x, y, 0.3)));
    }

    // BOTTOM
    veg = veg_points(&m, rule_bottom);
    for (int i = 0; i < veg->n; i++) {
        double x = veg->v[i]->x, y = veg->v[i]->y;
        double ht = ((h + y) / h) * 120;
        ht = ht * 0.5 + rnd() * ht * 0.5;
        double *b = arena_alloc(2 * sizeof *b);
        b[0] = rnd() * 0.1;
        b[1] = 1;
        tree03(c, x + xoff, y + yoff, TREE_ARGS(.hei = ht, .ben = { ben03, b }, .col = veg_col(x, y, 0.3)));
    }

    // BOTT ARCH
    veg = veg_points(&m, rule_bottarch);
    for (int i = 0; i < veg->n; i++) {
        double x = veg->v[i]->x, y = veg->v[i]->y;
        double tt = randChoice(0, 0, 1, 1, 1, 2);
        if (tt == 1) {
            double aw = normRand(40, 70);
            double sto = randChoice(1, 2, 2, 3);
            double rot = rnd();
            double sty = randChoice(1, 2, 3);
            arch02(c, x + xoff, y + yoff, seed, ARCH_ARGS(.wid = aw, .sto = sto, .rot = rot, .sty = sty));
        } else if (tt == 2) {
            double sto = randChoice(1, 1, 1, 2, 2);
            arch04(c, x + xoff, y + yoff, seed, ARCH_ARGS(.sto = sto));
        }
    }

    // TOP ARCH
    veg = veg_points(&m, rule_toparch);
    for (int i = 0; i < veg->n; i++) {
        double x = veg->v[i]->x, y = veg->v[i]->y;
        double sto = randChoice(5, 7);
        double aw = 40 + rnd() * 20;
        arch03(c, x + xoff, y + yoff, seed, ARCH_ARGS(.sto = sto, .wid = aw));
    }

    // TRANSM
    veg = veg_points(&m, rule_transm);
    for (int i = 0; i < veg->n; i++)
        transmissionTower01(c, veg->v[i]->x + xoff, veg->v[i]->y + yoff, seed);

    // BOTT ROCK
    veg = veg_points(&m, rule_bottrock);
    for (int i = 0; i < veg->n; i++) {
        double x = veg->v[i]->x, y = veg->v[i]->y;
        double rw = 20 + rnd() * 20;
        double rh = 20 + rnd() * 20;
        rock(c, x + xoff, y + yoff, seed, MOUNT_ARGS(.wid = rw, .hei = rh, .sha = 2));
    }
}

static double flat_dis(const void *ctx, double x)
{
    if (rnd() > 0.5)
        return 0.1 + 0.4 * rnd();
    return 0.9 - 0.4 * rnd();
}

typedef struct {
    double xmin, xmax, ymin, ymax;
} Bound;

static void big_rock(Canv *c, double xoff, double yoff, const Bound *g)
{
    double rx = xoff + normRand(g->xmin, g->xmax);
    double ry = yoff + (g->ymin + g->ymax) / 2 + normRand(-5, 5) + 20;
    double rs = rnd() * 100;
    double rw = 50 + rnd() * 20;
    double rh = 40 + rnd() * 20;
    rock(c, rx, ry, rs, MOUNT_ARGS(.wid = rw, .hei = rh, .sha = 5));
}

static void flatDec(Canv *c, double xoff, double yoff, const Bound *g)
{
    double tt = randChoice(0, 0, 1, 2, 3, 4);

    for (int j = 0; j < rnd() * 5; j++) {
        double rx = xoff + normRand(g->xmin, g->xmax);
        double ry = yoff + (g->ymin + g->ymax) / 2 + normRand(-10, 10) + 10;
        double rs = rnd() * 100;
        double rw = 10 + rnd() * 20;
        double rh = 10 + rnd() * 20;
        rock(c, rx, ry, rs, MOUNT_ARGS(.wid = rw, .hei = rh, .sha = 2));
    }
    for (int j = 0; j < randChoice(0, 0, 1, 2); j++) {
        double xr = xoff + normRand(g->xmin, g->xmax);
        double yr = yoff + (g->ymin + g->ymax) / 2 + normRand(-5, 5) + 20;
        for (int k = 0; k < 2 + rnd() * 3; k++) {
            double tx = xr + js_min(js_max(normRand(-30, 30), g->xmin), g->xmax);
            double th = 60 + rnd() * 40;
            tree08(c, tx, yr, TREE_ARGS(.hei = th));
        }
    }

    if (tt == 0) {
        for (int j = 0; j < rnd() * 3; j++)
            big_rock(c, xoff, yoff, g);
    }
    if (tt == 1) {
        double pmin = rnd() * 0.5;
        double pmax = rnd() * 0.5 + 0.5;
        double xmin = g->xmin * (1 - pmin) + g->xmax * pmin;
        double xmax = g->xmin * (1 - pmax) + g->xmax * pmax;
        for (double i = xmin; i < xmax; i += 30) {
            double tx = xoff + i + 20 * normRand(-1, 1);
            double th = 100 + rnd() * 200;
            tree05(c, tx, yoff + (g->ymin + g->ymax) / 2 + 20, TREE_ARGS(.hei = th));
        }
        for (int j = 0; j < rnd() * 4; j++)
            big_rock(c, xoff, yoff, g);
    } else if (tt == 2) {
        for (int i = 0; i < randChoice(1, 1, 1, 1, 2, 2, 3); i++) {
            double xr = normRand(g->xmin, g->xmax);
            double yr = (g->ymin + g->ymax) / 2;
            tree04(c, xoff + xr, yoff + yr + 20, TREE_ARGS());
            for (int j = 0; j < rnd() * 2; j++) {
                double rx = xoff + js_max(g->xmin, js_min(g->xmax, xr + normRand(-50, 50)));
                double ry = yoff + yr + normRand(-5, 5) + 20;
                double rs = j * i * rnd() * 100;
                double rw = 50 + rnd() * 20;
                double rh = 40 + rnd() * 20;
                rock(c, rx, ry, rs, MOUNT_ARGS(.wid = rw, .hei = rh, .sha = 5));
            }
        }
    } else if (tt == 3) {
        for (int i = 0; i < randChoice(1, 1, 1, 1, 2, 2, 3); i++) {
            double tx = xoff + normRand(g->xmin, g->xmax);
            double th = 60 + rnd() * 60;
            tree06(c, tx, yoff + (g->ymin + g->ymax) / 2, TREE_ARGS(.hei = th));
        }
    } else if (tt == 4) {
        double pmin = rnd() * 0.5;
        double pmax = rnd() * 0.5 + 0.5;
        double xmin = g->xmin * (1 - pmin) + g->xmax * pmin;
        double xmax = g->xmin * (1 - pmax) + g->xmax * pmax;
        for (double i = xmin; i < xmax; i += 20) {
            double tx = xoff + i + 20 * normRand(-1, 1);
            double ty = yoff + (g->ymin + g->ymax) / 2 + normRand(-1, 1) + 0;
            double th = normRand(40, 80);
            tree07(c, tx, ty, TREE_ARGS(.hei = th));
        }
    }

    for (int i = 0; i < 50 * rnd(); i++) {
        double tx = xoff + normRand(g->xmin, g->xmax);
        double ty = yoff + normRand(g->ymin, g->ymax);
        tree02(c, tx, ty, TREE_ARGS());
    }

    double ts = randChoice(0, 0, 0, 0, 1);
    if (ts == 1 && tt != 4) {
        double ax = xoff + normRand(g->xmin, g->xmax);
        double ay = yoff + (g->ymin + g->ymax) / 2 + 20;
        double as = rnd();
        double aw = normRand(160, 200);
        double ah = normRand(80, 100);
        double ap = rnd();
        arch01(c, ax, ay, as, ARCH_ARGS(.wid = aw, .hei = ah, .per = ap));
    }
}

void flatMount(Canv *c, double xoff, double yoff, double seed, MountArgs a)
{
    double hei = DEF(a.hei, 40 + rnd() * 400);
    double wid = DEF(a.wid, 400 + rnd() * 200);
    double tex = DEF(a.tex, 80);
    double cho = DEF(a.cho, 0.5);

    int reso0 = 5, reso1 = 50;
    PLL *ptlist = grid(reso0, reso1);
    PLL *flat = grid(reso0, 8);
    double hoff = 0;
    for (int j = 0; j < reso0; j++) {
        hoff += (rnd() * yoff) / 100;
        PL *row = ptlist->v[j], *fl = flat->v[j];
        for (int i = 0; i < reso1; i++) {
            double x = ((double)i / reso1 - 0.5) * PI;
            double y = cos(x * 2) + 1;
            y *= noise(x + 10, j * 0.1, seed);
            double p = 1 - ((double)j / reso0) * 0.6;
            double nx = (x / PI) * wid * p;
            double ny = -y * hei * p + hoff;
            double h = 100;
            if (ny < -h * cho + hoff) {
                ny = -h * cho + hoff;
                if (fl->n % 2 == 0)
                    pl_push(fl, P(nx, ny));
            } else {
                if (fl->n % 2 == 1)
                    pl_push(fl, pl_last(row));
            }
            pl_push(row, P(nx, ny));
        }
    }

    // WHITE BG
    poly(c, pl_concat(ptlist->v[0], pl_of(1, P(0, reso0 * 4))), xoff, yoff, "white", "none", 0);
    // OUTLINE
    stroke(c, pl_off(ptlist->v[0], xoff, yoff), STROKE_ARGS(.col = "rgba(100,100,100,0.3)", .noi = 1, .wid = 3));

    texture(c, ptlist, TEX_ARGS(.xof = xoff, .yof = yoff, .tex = tex, .wid = 2, .dis = { flat_dis, NULL }));

    PL *grlist1 = pl_new(16), *grlist2 = pl_new(16);
    for (int i = 0; i < flat->n; i += 2) {
        if (flat->v[i]->n >= 2) {
            pl_push(grlist1, flat->v[i]->v[0]);
            pl_push(grlist2, pl_last(flat->v[i]));
        }
    }
    if (grlist1->n == 0)
        return;
    double wb0 = grlist1->v[0]->x, wb1 = grlist2->v[0]->x;
    for (int i = 0; i < 3; i++) {
        double p = 0.8 - i * 0.2;
        pl_unshift(grlist1, P(wb0 * p, grlist1->v[0]->y - 5));
        pl_unshift(grlist2, P(wb1 * p, grlist2->v[0]->y - 5));
    }
    wb0 = pl_last(grlist1)->x;
    wb1 = pl_last(grlist2)->x;
    for (int i = 0; i < 3; i++) {
        double p = 0.6 - i * i * 0.1;
        pl_push(grlist1, P(wb0 * p, pl_last(grlist1)->y + 1));
        pl_push(grlist2, P(wb1 * p, pl_last(grlist2)->y + 1));
    }
    int d = 5;
    grlist1 = div_(grlist1, d);
    grlist2 = div_(grlist2, d);
    pl_reverse(grlist1);
    PL *grlist = pl_concat(grlist1, pl_concat(grlist2, pl_of(1, grlist1->v[0])));
    for (int i = 0; i < grlist->n; i++) {
        double v = (1 - fabs((i % d) - d / 2.0) / (d / 2.0)) * 0.12;
        grlist->v[i]->x *= 1 - v + noise(grlist->v[i]->y * 0.5, 0, 0) * v;
    }
    poly(c, grlist, xoff, yoff, "white", "none", 2);
    stroke(c, pl_off(grlist, xoff, yoff), STROKE_ARGS(.wid = 3, .col = "rgba(100,100,100,0.2)"));

    Bound b = { grlist->v[0]->x, grlist->v[0]->x, grlist->v[0]->y, grlist->v[0]->y };
    for (int i = 0; i < grlist->n; i++) {
        const Pt *q = grlist->v[i];
        if (q->x < b.xmin)
            b.xmin = q->x;
        if (q->x > b.xmax)
            b.xmax = q->x;
        if (q->y < b.ymin)
            b.ymin = q->y;
        if (q->y > b.ymax)
            b.ymax = q->y;
    }
    flatDec(c, xoff, yoff, &b);
}

static const char *dist_col(double x, double y, double yoff)
{
    int cv = js_int32(noise(x * 0.02, y * 0.02, yoff) * 55 + 200);
    return arena_printf("rgb(%d,%d,%d)", cv, cv, cv);
}

void distMount(Canv *c, double xoff, double yoff, double seed, MountArgs a)
{
    double hei = DEF(a.hei, 300);
    double len = DEF(a.len, 2000);
    int seg = 5;
    double span = 10;

    PLL *ptlist = pll_new(64);
    for (int i = 0; i < len / span / seg; i++) {
        PL *row = pl_new(16);
        pll_push(ptlist, row);
        for (int j = 0; j < seg + 1; j++) {
            double k = i * seg + j;
            pl_push(row, P(xoff + k * span, yoff - hei * noise(k * 0.05, seed, 0) * pow(sin((PI * k) / (len / span)), 0.5)));
        }
        for (int j = 0; j < seg / 2.0 + 1; j++) {
            double k = i * seg + j * 2;
            pl_unshift(row, P(xoff + k * span, yoff + 24 * noise(k * 0.05, 2, seed) * pow(sin((PI * k) / (len / span)), 1)));
        }
    }
    for (int i = 0; i < ptlist->n; i++) {
        const PL *row = ptlist->v[i];
        poly(c, row, 0, 0, dist_col(pl_last(row)->x, pl_last(row)->y, yoff), "none", 1);
        PLL *T = triangulate(row, 100, 1, 0);
        for (int k = 0; k < T->n; k++) {
            Pt *m = midPt(T->v[k]);
            const char *co = dist_col(m->x, m->y, yoff);
            poly(c, T->v[k], 0, 0, co, co, 1);
        }
    }
}

static const char *rock_col(const void *ctx, double x)
{
    return grey(180, 0.3 + rnd() * 0.3, 3);
}

static double rock_dis(const void *ctx, double x)
{
    if (rnd() > 0.5)
        return 0.15 + 0.15 * rnd();
    return 0.85 - 0.15 * rnd();
}

void rock(Canv *c, double xoff, double yoff, double seed, MountArgs a)
{
    double hei = DEF(a.hei, 80);
    double wid = DEF(a.wid, 100);
    double tex = DEF(a.tex, 40);
    double sha = DEF(a.sha, 10);

    int reso0 = 10, reso1 = 50;
    PLL *ptlist = grid(reso0, reso1);
    for (int i = 0; i < reso0; i++) {
        double nslist[50];
        for (int j = 0; j < reso1; j++)
            nslist[j] = noise(i, j * 0.2, seed);
        loopNoise(nslist, reso1);
        for (int j = 0; j < reso1; j++) {
            double an = ((double)j / reso1) * PI * 2 - PI / 2;
            double l = (wid * hei) / sqrt(pow(hei * cos(an), 2) + pow(wid * sin(an), 2));
            l *= 0.7 + 0.3 * nslist[j];
            double p = 1 - (double)i / reso0;
            double nx = cos(an) * l * p;
            double ny = -sin(an) * l * p;
            if (PI < an || an < 0)
                ny *= 0.2;
            ny += hei * ((double)i / reso0) * 0.2;
            pl_push(ptlist->v[i], P(nx, ny));
        }
    }
    // WHITE BG
    poly(c, pl_concat(ptlist->v[0], pl_of(1, P(0, 0))), xoff, yoff, "white", "none", 0);
    // OUTLINE
    stroke(c, pl_off(ptlist->v[0], xoff, yoff), STROKE_ARGS(.col = "rgba(100,100,100,0.3)", .noi = 1, .wid = 3));
    texture(c, ptlist, TEX_ARGS(.xof = xoff, .yof = yoff, .tex = tex, .wid = 3, .sha = sha, .col = { rock_col, NULL },
                                .dis = { rock_dis, NULL }));
}

void water(Canv *c, double xoff, double yoff, double seed)
{
    double hei = 2, len = 800;
    int clu = 10;
    PLL *ptlist = pll_new(clu);
    double yk = 0;
    for (int i = 0; i < clu; i++) {
        PL *row = pl_new(128);
        pll_push(ptlist, row);
        double xk = (rnd() - 0.5) * (len / 8);
        yk += rnd() * 5;
        double lk = len / 4 + rnd() * (len / 4);
        double reso = 5;
        for (double j = -lk; j < lk; j += reso)
            pl_push(row, P(j + xk, sin(j * 0.2) * hei * noise(j * 0.1, 0, 0) - 20 + yk));
    }
    for (int j = 1; j < ptlist->n; j += 1) {
        PL *pts = pl_off(ptlist->v[j], xoff, yoff);
        stroke(c, pts, STROKE_ARGS(.col = grey(100, 0.3 + rnd() * 0.3, 3), .wid = 1));
    }
}
