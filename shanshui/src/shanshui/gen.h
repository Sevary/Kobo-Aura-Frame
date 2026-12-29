// The generator from LingDong's Shan Shui Infinite (shan-shui-inf-LingDong/index.html), ported to C.
// Function names and argument names follow the JS. Optional arguments ("args.x != undefined ? args.x : default")
// are structs filled by the *_ARGS() macros: a field left out keeps its "undefined" marker (UNSET / NULL), so the
// callee computes the default, random draws included, in the same order as the JS does.
#ifndef GEN_H
#define GEN_H

#include "js.h"

#define UNSET (-7.7e307)
#define DEF(v, d) ((v) != UNSET ? (v) : (d))

// A JS callback of one number, with its closure.
typedef struct Fn {
    double (*f)(const void *ctx, double x);
    const void *ctx;
} Fn;
#define CALL(fn, x) ((fn).f((fn).ctx, (x)))

// A JS callback that returns a colour string.
typedef struct ColFn {
    const char *(*f)(const void *ctx, double x);
    const void *ctx;
} ColFn;

// ---- Noise (p5.js Perlin noise) ----
double noise(double x, double y, double z);

// ---- PolyTools, Util ----
Pt *midPt(const PL *plist);
PLL *triangulate(const PL *plist, double area, int convex, int optimize);
double distance(const Pt *p0, const Pt *p1);
double mapval(double value, double istart, double istop, double ostart, double ostop);
void loopNoise(double *nslist, int n);
double randChoice_d(const double *arr, int n);
#define randChoice(...) randChoice_d((const double[]){ __VA_ARGS__ }, sizeof((const double[]){ __VA_ARGS__ }) / sizeof(double))
double normRand(double m, double M);
double wtrand(Fn func);
double randGaussian(void);
PL *bezmh(const PL *P, double w);
PL *div_(const PL *plist, double reso);

// ---- primitives ----
typedef struct {
    double xof, yof, wid;
    const char *col;
    double noi, out;
    Fn fun;
} StrokeArgs;
#define STROKE_ARGS(...) ((StrokeArgs){ .xof = 0, .yof = 0, .wid = 2, .col = "rgba(200,200,200,0.9)", .noi = 0.5, \
                                        .out = 1, .fun = { NULL, NULL }, __VA_ARGS__ })
void stroke(Canv *c, const PL *ptlist, StrokeArgs a);

typedef struct {
    double len, wid, ang;
    const char *col;
    double noi;
    Fn fun;
} BlobArgs;
#define BLOB_ARGS(...) ((BlobArgs){ .len = 20, .wid = 5, .ang = 0, .col = "rgba(200,200,200,0.9)", .noi = 0.5, \
                                    .fun = { NULL, NULL }, __VA_ARGS__ })
void blob(Canv *c, double x, double y, BlobArgs a);
PL *blob_pts(double x, double y, BlobArgs a);     // blob(..., {ret: 1})

typedef struct {
    double xof, yof, tex, wid, len, sha;
    Fn noi;         // NULL: 30 / x
    ColFn col;      // NULL: "rgba(100,100,100," + (Math.random() * 0.3).toFixed(3) + ")"
    Fn dis;         // NULL: one of the outer thirds
} TexArgs;
#define TEX_ARGS(...) ((TexArgs){ .xof = 0, .yof = 0, .tex = 400, .wid = 1.5, .len = 0.2, .sha = 0, \
                                  .noi = { NULL, NULL }, .col = { NULL, NULL }, .dis = { NULL, NULL }, __VA_ARGS__ })
void texture(Canv *c, const PLL *ptlist, TexArgs a);

// ---- Tree ----
typedef struct {
    double hei, wid, clu;
    const char *col;
    Fn ben;
} TreeArgs;
#define TREE_ARGS(...) ((TreeArgs){ .hei = UNSET, .wid = UNSET, .clu = UNSET, .col = NULL, .ben = { NULL, NULL }, \
                                    __VA_ARGS__ })
void tree01(Canv *c, double x, double y, TreeArgs a);
void tree02(Canv *c, double x, double y, TreeArgs a);
void tree03(Canv *c, double x, double y, TreeArgs a);
void tree04(Canv *c, double x, double y, TreeArgs a);
void tree05(Canv *c, double x, double y, TreeArgs a);
void tree06(Canv *c, double x, double y, TreeArgs a);
void tree07(Canv *c, double x, double y, TreeArgs a);
void tree08(Canv *c, double x, double y, TreeArgs a);

// ---- Mount ----
typedef struct {
    double hei, wid, tex, cho, sha, len;
} MountArgs;
#define MOUNT_ARGS(...) ((MountArgs){ .hei = UNSET, .wid = UNSET, .tex = UNSET, .cho = UNSET, .sha = UNSET, \
                                      .len = UNSET, __VA_ARGS__ })
void mountain(Canv *c, double xoff, double yoff, double seed, MountArgs a);
void flatMount(Canv *c, double xoff, double yoff, double seed, MountArgs a);
void distMount(Canv *c, double xoff, double yoff, double seed, MountArgs a);
void rock(Canv *c, double xoff, double yoff, double seed, MountArgs a);
void water(Canv *c, double xoff, double yoff, double seed);

// ---- Arch, Man ----
typedef struct {
    double hei, wid, rot, per, sto, sty, sca;
    int fli;    // -1 = unset
} ArchArgs;
#define ARCH_ARGS(...) ((ArchArgs){ .hei = UNSET, .wid = UNSET, .rot = UNSET, .per = UNSET, .sto = UNSET, \
                                    .sty = UNSET, .sca = UNSET, .fli = -1, __VA_ARGS__ })
void arch01(Canv *c, double xoff, double yoff, double seed, ArchArgs a);
void arch02(Canv *c, double xoff, double yoff, double seed, ArchArgs a);
void arch03(Canv *c, double xoff, double yoff, double seed, ArchArgs a);
void arch04(Canv *c, double xoff, double yoff, double seed, ArchArgs a);
void boat01(Canv *c, double xoff, double yoff, double seed, ArchArgs a);
void transmissionTower01(Canv *c, double xoff, double yoff, double seed);

#endif
