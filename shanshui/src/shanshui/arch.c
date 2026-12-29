// Arch and Man from index.html (lines 2525-3665): huts, boxes, rails, roofs, pagodas, boats, transmission towers
// and the little figures.
#include <string.h>
#include "gen.h"

static double one(const void *ctx, double x)
{
    return 1;
}

static double half(const void *ctx, double x)
{
    return 0.5;
}

// flip(ptlist) on a list of points: mirrors x around 0, in place.
static PL *flip(PL *ptlist)
{
    for (int i = 0; i < ptlist->n; i++)
        ptlist->v[i]->x = 0 - (ptlist->v[i]->x - 0);
    return ptlist;
}

static PL *seg2(double x0, double y0, double x1, double y1)
{
    return pl_of(2, P(x0, y0), P(x1, y1));
}

static void hut(Canv *c, double xoff, double yoff, double hei, double wid);
static void man(Canv *c, double xoff, double yoff, double sca, int boat, int fli);

static const char *hut_col(const void *ctx, double x)
{
    return grey(120, 0.3 + rnd() * 0.3, 3);
}

static double hut_w(const void *ctx, double a)
{
    return a * a;
}

static double hut_dis(const void *ctx, double x)
{
    return wtrand((Fn){ hut_w, NULL });
}

static double five(const void *ctx, double x)
{
    return 5;
}

static void hut(Canv *c, double xoff, double yoff, double hei, double wid)
{
    double tex = 300;
    int reso0 = 10, reso1 = 10;
    PLL *ptlist = pll_new(reso0);
    for (int i = 0; i < reso0; i++) {
        PL *row = pl_new(reso1);
        pll_push(ptlist, row);
        double heir = hei + hei * 0.2 * rnd();
        for (int j = 0; j < reso1; j++) {
            double nx = wid * ((double)i / (reso0 - 1) - 0.5) * pow((double)j / (reso1 - 1), 0.7);
            double ny = heir * ((double)j / (reso1 - 1));
            pl_push(row, P(nx, ny));
        }
    }
    PL *back = pl_slice(ptlist->v[reso0 - 1], 0, -1);
    pl_reverse(back);
    poly(c, pl_concat(pl_slice(ptlist->v[0], 0, -1), back), xoff, yoff, "white", "none", 0);
    poly(c, ptlist->v[0], xoff, yoff, "none", "rgba(100,100,100,0.3)", 2);
    poly(c, ptlist->v[reso0 - 1], xoff, yoff, "none", "rgba(100,100,100,0.3)", 2);
    texture(c, ptlist, TEX_ARGS(.xof = xoff, .yof = yoff, .tex = tex, .wid = 1, .len = 0.25, .col = { hut_col, NULL },
                                .dis = { hut_dis, NULL }, .noi = { five, NULL }));
}

// deco(style, {pul, pur, pdl, pdr, hsp, vsp}): window and door lines on a box face.
static PLL *deco(int style, Pt *pul, Pt *pur, Pt *pdl, Pt *pdr, const int hsp[2], const int vsp[2])
{
    PLL *plist = pll_new(16);
    PL *dl = div_(pl_of(2, pul, pdl), vsp[1]);
    PL *dr = div_(pl_of(2, pur, pdr), vsp[1]);
    PL *du = div_(pl_of(2, pul, pur), hsp[1]);
    PL *dd = div_(pl_of(2, pdl, pdr), hsp[1]);

    if (style == 1 || style == 3) {
        Pt *mlu = du->v[hsp[0]];
        Pt *mru = du->v[du->n - 1 - hsp[0]];
        Pt *mld = dd->v[hsp[0]];
        Pt *mrd = dd->v[du->n - 1 - hsp[0]];
        for (int i = vsp[0]; i < dl->n - vsp[0]; i += vsp[0]) {
            Pt *mml = div_(pl_of(2, mlu, mld), vsp[1])->v[i];
            Pt *mmr = div_(pl_of(2, mru, mrd), vsp[1])->v[i];
            if (style == 1) {
                pll_push(plist, div_(pl_of(2, mml, dl->v[i]), 5));
                pll_push(plist, div_(pl_of(2, mmr, dr->v[i]), 5));
            } else {
                Pt *mmu = div_(pl_of(2, mlu, mru), vsp[1])->v[i];
                Pt *mmd = div_(pl_of(2, mld, mrd), vsp[1])->v[i];
                pll_push(plist, div_(pl_of(2, mml, mmr), 5));
                pll_push(plist, div_(pl_of(2, mmu, mmd), 5));
            }
        }
        pll_push(plist, div_(pl_of(2, mlu, mld), 5));
        pll_push(plist, div_(pl_of(2, mru, mrd), 5));
    } else if (style == 2) {
        for (int i = hsp[0]; i < du->n - hsp[0]; i += hsp[0])
            pll_push(plist, div_(pl_of(2, du->v[i], dd->v[i]), 5));
    }
    return plist;
}

// box(xoff, yoff, args). dec_style 0 = no decoration (the default and arch04's), else deco(dec_style, ...).
static void box(Canv *c, double xoff, double yoff, double hei, double wid, double rot, double per, int tra, int bot,
                double wei, int dec_style, const int hsp[2], const int vsp[2])
{
    double mid = -wid * 0.5 + wid * rot;
    double bmid = -wid * 0.5 + wid * (1 - rot);
    PLL *ptlist = pll_new(16);
    pll_push(ptlist, div_(seg2(-wid * 0.5, -hei, -wid * 0.5, 0), 5));
    pll_push(ptlist, div_(seg2(wid * 0.5, -hei, wid * 0.5, 0), 5));
    if (bot) {
        pll_push(ptlist, div_(seg2(-wid * 0.5, 0, mid, per), 5));
        pll_push(ptlist, div_(seg2(wid * 0.5, 0, mid, per), 5));
    }
    pll_push(ptlist, div_(seg2(mid, -hei, mid, per), 5));
    if (tra) {
        if (bot) {
            pll_push(ptlist, div_(seg2(-wid * 0.5, 0, bmid, -per), 5));
            pll_push(ptlist, div_(seg2(wid * 0.5, 0, bmid, -per), 5));
        }
        pll_push(ptlist, div_(seg2(bmid, -hei, bmid, -per), 5));
    }
    double surf = (rot < 0.5) * 2 - 1;
    if (dec_style)
        ptlist = pll_concat(ptlist, deco(dec_style, P(surf * wid * 0.5, -hei), P(mid, -hei + per), P(surf * wid * 0.5, 0),
                                         P(mid, per), hsp, vsp));
    if (!tra) {
        PL *polist = pl_of(5, P(-wid * 0.5, -hei), P(wid * 0.5, -hei), P(wid * 0.5, 0), P(mid, per), P(-wid * 0.5, 0));
        poly(c, polist, xoff, yoff, "white", "none", 0);
    }
    for (int i = 0; i < ptlist->n; i++)
        stroke(c, pl_off(ptlist->v[i], xoff, yoff),
               STROKE_ARGS(.col = "rgba(100,100,100,0.4)", .noi = 1, .wid = wei, .fun = { one, NULL }));
}

static void rail(Canv *c, double xoff, double yoff, double seed, double hei, double wid, double rot, double per,
                 double seg, double wei, int tra, int fro)
{
    double mid = -wid * 0.5 + wid * rot;
    double bmid = -wid * 0.5 + wid * (1 - rot);
    PLL *ptlist = pll_new(8);
    if (fro) {
        pll_push(ptlist, div_(seg2(-wid * 0.5, 0, mid, per), seg));
        pll_push(ptlist, div_(seg2(mid, per, wid * 0.5, 0), seg));
    }
    if (tra) {
        pll_push(ptlist, div_(seg2(-wid * 0.5, 0, bmid, -per), seg));
        pll_push(ptlist, div_(seg2(bmid, -per, wid * 0.5, 0), seg));
    }
    if (fro) {
        pll_push(ptlist, div_(seg2(-wid * 0.5, -hei, mid, -hei + per), seg));
        pll_push(ptlist, div_(seg2(mid, -hei + per, wid * 0.5, -hei), seg));
    }
    if (tra) {
        pll_push(ptlist, div_(seg2(-wid * 0.5, -hei, bmid, -hei - per), seg));
        pll_push(ptlist, div_(seg2(bmid, -hei - per, wid * 0.5, -hei), seg));
    }
    int n = ptlist->n;
    if (tra) {
        int open = (int)floor(rnd() * n);
        ptlist->v[open] = pl_slice(ptlist->v[open], 0, -1);
        ptlist->v[(open + n) % n] = pl_slice(ptlist->v[(open + n) % n], 0, -1);
    }
    for (int i = 0; i < n / 2.0; i++) {
        for (int j = 0; j < ptlist->v[i]->n; j++) {
            ptlist->v[i]->v[j]->y += (noise(i, j * 0.5, seed) - 0.5) * hei;
            PL *other = ptlist->v[(int)fmod(n / 2.0 + i, n)];
            other->v[j % other->n]->y += (noise(i + 0.5, j * 0.5, seed) - 0.5) * hei;
            PL *ln = div_(pl_of(2, ptlist->v[i]->v[j], other->v[j % other->n]), 2);
            ln->v[0]->x += (rnd() - 0.5) * hei * 0.5;
            poly(c, ln, xoff, yoff, "none", "rgba(100,100,100,0.5)", 2);
        }
    }
    for (int i = 0; i < n; i++)
        stroke(c, pl_off(ptlist->v[i], xoff, yoff),
               STROKE_ARGS(.col = "rgba(100,100,100,0.5)", .noi = 0.5, .wid = wei, .fun = { one, NULL }));
}

static void roof(Canv *c, double xoff, double yoff, double hei, double wid, double rot, double per, double wei,
                 int pla)
{
    double cor = 5;
    int fl = rot < 0.5;
#define OPF(l) (fl ? flip(l) : (l))
    double rrot = rot < 0.5 ? 1 - rot : rot;
    double mid = -wid * 0.5 + wid * rrot;
    double quat = (mid + wid * 0.5) * 0.5 - mid;

    PLL *ptlist = pll_new(8);
    pll_push(ptlist, div_(OPF(pl_of(3, P(-wid * 0.5 + quat, -hei - per / 2), P(-wid * 0.5 + quat * 0.5, -hei / 2 - per / 4),
                                    P(-wid * 0.5 - cor, 0))), 5));
    pll_push(ptlist, div_(OPF(pl_of(3, P(mid + quat, -hei), P((mid + quat + wid * 0.5) / 2, -hei / 2),
                                    P(wid * 0.5 + cor, 0))), 5));
    pll_push(ptlist, div_(OPF(pl_of(3, P(mid + quat, -hei), P(mid + quat / 2, -hei / 2 + per / 2), P(mid + cor, per))), 5));
    pll_push(ptlist, div_(OPF(seg2(-wid * 0.5 - cor, 0, mid + cor, per)), 5));
    pll_push(ptlist, div_(OPF(seg2(wid * 0.5 + cor, 0, mid + cor, per)), 5));
    pll_push(ptlist, div_(OPF(seg2(-wid * 0.5 + quat, -hei - per / 2, mid + quat, -hei)), 5));

    PL *polist = OPF(pl_of(5, P(-wid * 0.5, 0), P(-wid * 0.5 + quat, -hei - per / 2), P(mid + quat, -hei), P(wid * 0.5, 0),
                           P(mid, per)));
    poly(c, polist, xoff, yoff, "white", "none", 0);
    for (int i = 0; i < ptlist->n; i++)
        stroke(c, pl_off(ptlist->v[i], xoff, yoff),
               STROKE_ARGS(.col = "rgba(100,100,100,0.4)", .noi = 1, .wid = wei, .fun = { one, NULL }));

    if (pla) {
        PL *pp = OPF(seg2(mid + quat / 2, -hei / 2 + per / 2, -wid * 0.5 + quat * 0.5, -hei / 2 - per / 4));
        if (pp->v[0]->x > pp->v[1]->x)
            pp = pl_of(2, pp->v[1], pp->v[0]);
        Pt *mp = midPt(pp);
        double a = atan2(pp->v[1]->y - pp->v[0]->y, pp->v[1]->x - pp->v[0]->x);
        double adeg = (a * 180) / PI;
        char s1[32], s2[32], s3[32], s4[32];
        svg_text(c, arena_printf("<text font-size='%s' font-family='Verdana' style='fill:rgba(100,100,100,0.9)' "
                                 "text-anchor='middle' transform='translate(%s,%s) rotate(%s)'>Pizza Hut</text>",
                                 js_numstr(hei * 0.6, s1), js_numstr(mp->x + xoff, s2), js_numstr(mp->y + yoff, s3),
                                 js_numstr(adeg, s4)));
    }
#undef OPF
}

static void pagroof(Canv *c, double xoff, double yoff, double hei, double wid, double per, double wei)
{
    double cor = 10;
    int sid = 4;
    PLL *ptlist = pll_new(8);
    PL *polist = pl_of(1, P(0, -hei));
    for (int i = 0; i < sid; i++) {
        double fx = wid * ((i * 1.0) / (sid - 1) - 0.5);
        double fy = per * (1 - fabs((i * 1.0) / (sid - 1) - 0.5) * 2);
        double fxx = (wid + cor) * ((i * 1.0) / (sid - 1) - 0.5);
        if (i > 0)
            pll_push(ptlist, pl_of(2, ptlist->v[ptlist->n - 1]->v[2], P(fxx, fy)));
        pll_push(ptlist, pl_of(3, P(0, -hei), P(fx * 0.5, (-hei + fy) * 0.5), P(fxx, fy)));
        pl_push(polist, P(fxx, fy));
    }
    poly(c, polist, xoff, yoff, "white", "none", 0);
    for (int i = 0; i < ptlist->n; i++)
        stroke(c, pl_off(div_(ptlist->v[i], 5), xoff, yoff),
               STROKE_ARGS(.col = "rgba(100,100,100,0.4)", .noi = 1, .wid = wei, .fun = { one, NULL }));
}

void arch01(Canv *c, double xoff, double yoff, double seed, ArchArgs a)
{
    double hei = DEF(a.hei, 70);
    double wid = DEF(a.wid, 180);
    double per = DEF(a.per, 5);

    double p = 0.4 + rnd() * 0.2;
    double h0 = hei * p;
    double h1 = hei * (1 - p);
    hut(c, xoff, yoff - hei, h0, wid);
    box(c, xoff, yoff, h1, (wid * 2) / 3, 0.7, per, 1, 0, 3, 0, NULL, NULL);
    double seg = js_int32(3 + rnd() * 3);
    rail(c, xoff, yoff, seed, 10, wid, 0.7, per * 2, seg, 1, 1, 0);
    double mcnt = randChoice(0, 1, 1, 2);
    if (mcnt == 1) {
        double mx = xoff + normRand(-wid / 3, wid / 3);
        int fli = randChoice(1, 0) != 0;
        man(c, mx, yoff, 0.42, 0, fli);
    } else if (mcnt == 2) {
        man(c, xoff + normRand(-wid / 4, -wid / 5), yoff, 0.42, 0, 0);
        man(c, xoff + normRand(wid / 5, wid / 4), yoff, 0.42, 0, 1);
    }
    seg = js_int32(3 + rnd() * 3);
    rail(c, xoff, yoff, seed, 10, wid, 0.7, per * 2, seg, 1, 0, 1);
}

void arch02(Canv *c, double xoff, double yoff, double seed, ArchArgs a)
{
    double hei = DEF(a.hei, 10);
    double wid = DEF(a.wid, 50);
    double rot = DEF(a.rot, 0.3);
    double per = DEF(a.per, 5);
    double sto = DEF(a.sto, 3);
    int sty = (int)DEF(a.sty, 1);
    static const int HSP[4][2] = { { 0, 0 }, { 1, 5 }, { 1, 5 }, { 1, 4 } };
    static const int VSP[4][2] = { { 0, 0 }, { 1, 2 }, { 1, 2 }, { 1, 3 } };

    double hoff = 0;
    for (int i = 0; i < sto; i++) {
        box(c, xoff, yoff - hoff, hei, wid * pow(0.85, i), rot, per, 0, 1, 1.5, sty, HSP[sty], VSP[sty]);
        int pla = 0;
        if (sto == 1 && rnd() < 1.0 / 3)
            pla = 1;
        roof(c, xoff, yoff - hoff - hei, hei, wid * pow(0.9, i), rot, per, 1.5, pla);
        hoff += hei * 1.5;
    }
}

void arch03(Canv *c, double xoff, double yoff, double seed, ArchArgs a)
{
    double hei = DEF(a.hei, 10);
    double wid = DEF(a.wid, 50);
    double rot = DEF(a.rot, 0.7);
    double per = DEF(a.per, 5);
    double sto = DEF(a.sto, 7);
    static const int hsp[2] = { 1, 4 }, vsp[2] = { 1, 2 };

    double hoff = 0;
    for (int i = 0; i < sto; i++) {
        box(c, xoff, yoff - hoff, hei, wid * pow(0.85, i), rot, per / 2, 0, 1, 1.5, 1, hsp, vsp);
        rail(c, xoff, yoff - hoff, i * 0.2, hei / 2, wid * pow(0.85, i) * 1.1, rot, per / 2, 5, 0.5, 0, 1);
        pagroof(c, xoff, yoff - hoff - hei, hei * 1.5, wid * pow(0.9, i), per, 1.5);
        hoff += hei * 1.5;
    }
}

void arch04(Canv *c, double xoff, double yoff, double seed, ArchArgs a)
{
    double hei = DEF(a.hei, 15);
    double wid = DEF(a.wid, 30);
    double rot = DEF(a.rot, 0.7);
    double per = DEF(a.per, 5);
    double sto = DEF(a.sto, 2);

    double hoff = 0;
    for (int i = 0; i < sto; i++) {
        box(c, xoff, yoff - hoff, hei, wid * pow(0.85, i), rot, per / 2, 1, 1, 1.5, 0, NULL, NULL);
        rail(c, xoff, yoff - hoff, i * 0.2, hei / 3, wid * pow(0.85, i) * 1.2, rot, per / 2, 3, 0.5, 1, 1);
        pagroof(c, xoff, yoff - hoff - hei, hei * 1, wid * pow(0.9, i), per, 1.5);
        hoff += hei * 1.2;
    }
}

static double boat_stroke(const void *ctx, double x)
{
    return sin(x * PI * 2);
}

void boat01(Canv *c, double xoff, double yoff, double seed, ArchArgs a)
{
    double len = 120;
    double sca = DEF(a.sca, 1);
    int fli = a.fli < 0 ? 0 : a.fli;

    double dir = fli ? -1 : 1;
    man(c, xoff + 20 * sca * dir, yoff, 0.5 * sca, 1, !fli);

    PL *plist1 = pl_new(32), *plist2 = pl_new(32);
    for (double i = 0; i < len * sca; i += 5 * sca) {
        pl_push(plist1, P(i * dir, pow(sin((i / len) * PI), 0.5) * 7 * sca));
        pl_push(plist2, P(i * dir, pow(sin((i / len) * PI), 0.5) * 10 * sca));
    }
    pl_reverse(plist2);
    PL *plist = pl_concat(plist1, plist2);
    poly(c, plist, xoff, yoff, "white", NULL, 0);
    stroke(c, pl_off(plist, xoff, yoff),
           STROKE_ARGS(.wid = 1, .fun = { boat_stroke, NULL }, .col = "rgba(100,100,100,0.4)"));
}

static void quickstroke(Canv *c, PL *pl, double xoff, double yoff)
{
    stroke(c, pl_off(div_(pl, 5), xoff, yoff), STROKE_ARGS(.wid = 1, .fun = { half, NULL }, .col = "rgba(100,100,100,0.4)"));
}

void transmissionTower01(Canv *c, double xoff, double yoff, double seed)
{
    double hei = 100, wid = 20;
    Pt *p00 = P(-wid * 0.05, -hei), *p01 = P(wid * 0.05, -hei);
    Pt *p10 = P(-wid * 0.1, -hei * 0.9), *p11 = P(wid * 0.1, -hei * 0.9);
    Pt *p20 = P(-wid * 0.2, -hei * 0.5), *p21 = P(wid * 0.2, -hei * 0.5);
    Pt *p30 = P(-wid * 0.5, 0), *p31 = P(wid * 0.5, 0);
    static const double bch[3][2] = { { 0.7, -0.85 }, { 1, -0.675 }, { 0.7, -0.5 } };

    for (int i = 0; i < 3; i++) {
        quickstroke(c, seg2(-bch[i][0] * wid, bch[i][1] * hei, bch[i][0] * wid, bch[i][1] * hei), xoff, yoff);
        quickstroke(c, seg2(-bch[i][0] * wid, bch[i][1] * hei, 0, (bch[i][1] - 0.05) * hei), xoff, yoff);
        quickstroke(c, seg2(bch[i][0] * wid, bch[i][1] * hei, 0, (bch[i][1] - 0.05) * hei), xoff, yoff);
        quickstroke(c, seg2(-bch[i][0] * wid, bch[i][1] * hei, -bch[i][0] * wid, (bch[i][1] + 0.1) * hei), xoff, yoff);
        quickstroke(c, seg2(bch[i][0] * wid, bch[i][1] * hei, bch[i][0] * wid, (bch[i][1] + 0.1) * hei), xoff, yoff);
    }
    PL *l10 = div_(pl_of(4, p00, p10, p20, p30), 5);
    PL *l11 = div_(pl_of(4, p01, p11, p21, p31), 5);
    for (int i = 0; i < l10->n - 1; i++) {
        quickstroke(c, pl_of(2, l10->v[i], l11->v[i + 1]), xoff, yoff);
        quickstroke(c, pl_of(2, l11->v[i], l10->v[i + 1]), xoff, yoff);
    }
    quickstroke(c, pl_of(2, p00, p01), xoff, yoff);
    quickstroke(c, pl_of(2, p10, p11), xoff, yoff);
    quickstroke(c, pl_of(2, p20, p21), xoff, yoff);
    quickstroke(c, pl_of(4, p00, p10, p20, p30), xoff, yoff);
    quickstroke(c, pl_of(4, p01, p11, p21, p31), xoff, yoff);
}

// ---- Man ----

typedef struct {
    double sca;
    int kind;   // 0 sleeve, 1 body, 2 head
} ManFn;

static double man_w(const void *ctx, double x)
{
    const ManFn *m = ctx;
    if (m->kind == 2)
        return m->sca * 7 * pow(0.25 - pow(x - 0.5, 2), 0.3);
    double k = m->kind == 0 ? 8 : 11, t = m->kind == 0 ? 0.4 : 0.5;
    return m->sca * k * (sin(0.5 * x * PI) * pow(sin(x * PI), 0.1) + (1 - x) * t);
}

// expand(ptlist, wfun): the two outlines of a limb.
static void expand(const PL *ptlist, Fn wfun, PL **out0, PL **out1)
{
    PL *v0 = pl_new(ptlist->n + 2), *v1 = pl_new(ptlist->n + 2);
    rnd();      // n0, unused
    int n = ptlist->n;
    for (int i = 1; i < n - 1; i++) {
        double w = CALL(wfun, (double)i / n);
        const Pt *p = ptlist->v[i], *lp = ptlist->v[i - 1], *np = ptlist->v[i + 1];
        double a1 = atan2(p->y - lp->y, p->x - lp->x);
        double a2 = atan2(p->y - np->y, p->x - np->x);
        double a = (a1 + a2) / 2;
        if (a < a2)
            a += PI;
        pl_push(v0, P(p->x + w * cos(a), p->y + w * sin(a)));
        pl_push(v1, P(p->x - w * cos(a), p->y - w * sin(a)));
    }
    int l = n - 1;
    const Pt *q0 = ptlist->v[0], *q1 = ptlist->v[1], *ql = ptlist->v[l], *qm = ptlist->v[l - 1];
    double a0 = atan2(q1->y - q0->y, q1->x - q0->x) - PI / 2;
    double a1 = atan2(ql->y - qm->y, ql->x - qm->x) - PI / 2;
    double w0 = CALL(wfun, 0);
    double w1 = CALL(wfun, 1);
    pl_unshift(v0, P(q0->x + w0 * cos(a0), q0->y + w0 * sin(a0)));
    pl_unshift(v1, P(q0->x - w0 * cos(a0), q0->y - w0 * sin(a0)));
    pl_push(v0, P(ql->x + w1 * cos(a1), ql->y + w1 * sin(a1)));
    pl_push(v1, P(ql->x - w1 * cos(a1), ql->y - w1 * sin(a1)));
    *out0 = v0;
    *out1 = v1;
}

static PL *tranpoly(const Pt *p0, const Pt *p1, const PL *ptlist)
{
    double ang = atan2(p1->y - p0->y, p1->x - p0->x) - PI / 2;
    double scl = distance(p0, p1);
    Pt o = { 0, 0 };
    PL *q = pl_new(ptlist->n);
    for (int i = 0; i < ptlist->n; i++) {
        Pt v = { -ptlist->v[i]->x, ptlist->v[i]->y };
        double d = distance(&v, &o);
        double a = atan2(v.y, v.x);
        pl_push(q, P(p0->x + d * scl * cos(ang + a), p0->y + d * scl * sin(ang + a)));
    }
    return q;
}

// f = fli ? flipper : identity
static PL *flipper(const PL *l, int fli)
{
    if (!fli)
        return (PL *)l;
    PL *r = pl_new(l->n);
    for (int i = 0; i < l->n; i++)
        pl_push(r, P(-l->v[i]->x, l->v[i]->y));
    return r;
}

static PL *pts_of(const double (*xy)[2], int n)
{
    PL *l = pl_new(n);
    for (int i = 0; i < n; i++)
        pl_push(l, P(xy[i][0], xy[i][1]));
    return l;
}

static void hat01(Canv *c, const Pt *p0, const Pt *p1, int fli)
{
    double seed = rnd();
    static const double shape[7][2] = { { -0.3, 0.5 }, { 0.3, 0.8 }, { 0.2, 1 }, { 0, 1.1 }, { -0.3, 1.15 },
                                        { -0.55, 1 }, { -0.65, 0.5 } };
    poly(c, tranpoly(p0, p1, flipper(pts_of(shape, 7), fli)), 0, 0, "rgba(100,100,100,0.8)", NULL, 0);
    PL *qlist1 = pl_new(10);
    for (int i = 0; i < 10; i++)
        pl_push(qlist1, P(-0.3 - noise(i * 0.2, seed, 0) * i * 0.1, 0.5 - i * 0.3));
    poly(c, tranpoly(p0, p1, flipper(qlist1, fli)), 0, 0, NULL, "rgba(100,100,100,0.8)", 1);
}

static void hat02(Canv *c, const Pt *p0, const Pt *p1, int fli)
{
    rnd();      // seed, unused
    static const double shape[10][2] = { { -0.3, 0.5 }, { -1.1, 0.5 }, { -1.2, 0.6 }, { -1.1, 0.7 }, { -0.3, 0.8 },
                                         { 0.3, 0.8 }, { 1.0, 0.7 }, { 1.3, 0.6 }, { 1.2, 0.5 }, { 0.3, 0.5 } };
    poly(c, tranpoly(p0, p1, flipper(pts_of(shape, 10), fli)), 0, 0, "rgba(100,100,100,0.8)", NULL, 0);
}

static void stick01(Canv *c, const Pt *p0, const Pt *p1, int fli)
{
    double seed = rnd();
    PL *qlist1 = pl_new(12);
    int l = 12;
    for (int i = 0; i < l; i++)
        pl_push(qlist1, P(-noise(i * 0.1, seed, 0) * 0.1 * sin(((double)i / l) * PI) * 5, 0 + i * 0.3));
    poly(c, tranpoly(p0, p1, flipper(qlist1, fli)), 0, 0, NULL, "rgba(100,100,100,0.5)", 1);
}

// Joint chains of the skeleton {0: {1: {2, 5: {6}, 7: {8}}, 3: {4}}}, as gpar() finds them.
static const int CHAIN[9][5] = {
    { 1, 0 }, { 2, 0, 1 }, { 3, 0, 1, 2 }, { 2, 0, 3 }, { 3, 0, 3, 4 },
    { 3, 0, 1, 5 }, { 4, 0, 1, 5, 6 }, { 3, 0, 1, 7 }, { 4, 0, 1, 7, 8 },
};

static double grot(const double *ang, int ind)
{
    double rot = 0;
    for (int i = 0; i < CHAIN[ind][0]; i++)
        rot += ang[CHAIN[ind][1 + i]];
    return rot;
}

typedef struct {
    double xoff, yoff, sx;
} ToGlobal;

static PL *to_global(const PL *l, const ToGlobal *g)
{
    PL *r = pl_new(l->n);
    for (int i = 0; i < l->n; i++)
        pl_push(r, P(g->sx * l->v[i]->x + g->xoff, l->v[i]->y + g->yoff));
    return r;
}

static void cloth(Canv *c, PL *plist, Fn fun, const ToGlobal *g)
{
    PL *tlist = bezmh(plist, 2);
    PL *t1, *t2;
    expand(tlist, fun, &t1, &t2);
    pl_reverse(t2);
    poly(c, to_global(pl_concat(t1, t2), g), 0, 0, "white", NULL, 0);
    stroke(c, to_global(t1, g), STROKE_ARGS(.wid = 1, .col = "rgba(100,100,100,0.5)"));
    stroke(c, to_global(t2, g), STROKE_ARGS(.wid = 1, .col = "rgba(100,100,100,0.6)"));
}

// Man.man(xoff, yoff, {sca, fli}) with the default hat and no item; boat = boat01's fisherman (stick01, hat02, len).
static void man(Canv *c, double xoff, double yoff, double sca, int boat, int fli)
{
    double ang[9];
    ang[0] = 0;
    ang[1] = -PI / 2;
    ang[2] = normRand(0, 0);
    ang[3] = (PI / 4) * rnd();
    ang[4] = ((PI * 3) / 4) * rnd();
    ang[5] = (PI * 3) / 4;
    ang[6] = -PI / 4;
    ang[7] = (-PI * 3) / 4 - (PI / 4) * rnd();
    ang[8] = -PI / 4;
    static const double LEN[9] = { 0, 30, 20, 30, 30, 30, 30, 30, 30 };
    static const double BOATLEN[9] = { 0, 30, 20, 30, 10, 30, 30, 30, 30 };
    double len[9];
    for (int i = 0; i < 9; i++)
        len[i] = (boat ? BOATLEN : LEN)[i] * sca;

    Pt *pts[9];
    for (int i = 0; i < 9; i++) {
        double px = 0, py = 0;
        for (int k = 0; k < CHAIN[i][0]; k++) {
            int p = CHAIN[i][1 + k];
            double a = grot(ang, p);
            px += len[p] * cos(a);
            py += len[p] * sin(a);
        }
        pts[i] = P(px, py);
    }
    yoff -= pts[4]->y;
    ToGlobal g = { xoff, yoff, fli ? -1 : 1 };

    if (boat) {
        Pt a8 = { g.sx * pts[8]->x + xoff, pts[8]->y + yoff };
        Pt a6 = { g.sx * pts[6]->x + xoff, pts[6]->y + yoff };
        stick01(c, &a8, &a6, fli);
    }
    ManFn sleeve = { sca, 0 }, body = { sca, 1 }, head = { sca, 2 };
    cloth(c, pl_of(3, pts[1], pts[7], pts[8]), (Fn){ man_w, &sleeve }, &g);
    cloth(c, pl_of(4, pts[1], pts[0], pts[3], pts[4]), (Fn){ man_w, &body }, &g);
    cloth(c, pl_of(3, pts[1], pts[5], pts[6]), (Fn){ man_w, &sleeve }, &g);
    cloth(c, pl_of(2, pts[1], pts[2]), (Fn){ man_w, &head }, &g);

    PL *hlist = bezmh(pl_of(2, pts[1], pts[2]), 2);
    PL *h1, *h2;
    expand(hlist, (Fn){ man_w, &head }, &h1, &h2);
    pl_splice(h1, 0, (int)floor(h1->n * 0.1));
    pl_splice(h2, 0, (int)floor(h2->n * 0.95));
    pl_reverse(h2);
    poly(c, to_global(pl_concat(h1, h2), &g), 0, 0, "rgba(100,100,100,0.6)", NULL, 0);

    Pt a1 = { g.sx * pts[1]->x + xoff, pts[1]->y + yoff };
    Pt a2 = { g.sx * pts[2]->x + xoff, pts[2]->y + yoff };
    if (boat)
        hat02(c, &a1, &a2, fli);
    else
        hat01(c, &a1, &a2, fli);
}
