/* layout.m — Auto Layout: the active constraints of a view subtree, solved as weighted least squares.
 * Variables: the edges (left, right, top, bottom) of every view in the subtree that does not translate its autoresizing
 * mask into constraints (and is not placed by a stack or grid view), in the root view's coordinates with y growing
 * downwards whatever the views' flipping (as in Auto Layout: top + 20 is 20 points lower). Every other view or
 * layout guide a constraint mentions is a constant (its current frame).
 * Each constraint becomes a residual weighted by its priority (required >> high >> low); inequalities only count while
 * they are violated (an active set, grown until nothing is violated); intrinsic sizes add hugging (<=) and compression
 * (>=) terms with the view's priorities; a very weak diagonal stay-put term (1e-2) keeps each edge where it was, so an
 * underconstrained view stays put and the normal-equation matrix A = 1e-2*I + sum w_i a_i a_i^T is symmetric positive
 * definite (SPD).
 * Solver architecture:
 *   1. O(1) pointer hash map for view-to-variable lookup and non-copying subview/constraint/priority traversal.
 *   2. Union-Find partitioning into independent connected components (automatically separating X and Y axes whenever
 *      there is no cross-axis coupling such as aspect-ratio constraints).
 *   3. Small components (m <= 24) solve via a stack-allocated dense LDL^T / Gaussian elimination fast path (zero heap
 *      allocations); larger components use degree-bucket Minimum Degree fill-reducing ordering + up-looking sparse
 *      LDL^T factorization with precomputed CSC scatter slots and automatic dense fallback on near-singular pivots.
 *   4. A 4-slot reentrancy-safe, non-retaining plan cache keyed by bit-for-bit TermKey structure (n, nt, variable
 *      indices, coefficients, relations, weights) reuses the symbolic plan and numeric L/D factorization across
 *      constant-only updates and repeated passes, and is cleared on NSView dealloc.
 * Two/three passes: a wrapping label's height depends on the width the first pass gave it, and a window may resize to
 * match its content.
 * ponytail: positions times a multiplier are taken in the root's coordinates (Auto Layout uses the nearest common
 * ancestor's). */
#import "internal.h"
#include <math.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <objc/runtime.h>

static pthread_once_t g_iv_once = PTHREAD_ONCE_INIT;
static Ivar g_iv_subs = NULL, g_iv_cons = NULL, g_iv_prio = NULL;
static IMP g_base_hug_imp = NULL, g_base_comp_imp = NULL;
static IMP g_base_subs_imp = NULL, g_base_cons_imp = NULL;

static void init_view_ivars(void) {
    Class cls = [NSView class];
    g_iv_subs = class_getInstanceVariable(cls, "_subs");
    g_iv_cons = class_getInstanceVariable(cls, "_cons");
    g_iv_prio = class_getInstanceVariable(cls, "_prio");
    g_base_hug_imp = class_getMethodImplementation(cls, @selector(contentHuggingPriorityForOrientation:));
    g_base_comp_imp = class_getMethodImplementation(cls, @selector(contentCompressionResistancePriorityForOrientation:));
    g_base_subs_imp = class_getMethodImplementation(cls, @selector(subviews));
    g_base_cons_imp = class_getMethodImplementation(cls, @selector(constraints));
}

static inline NSArray *raw_subviews(NSView *v) {
    if (g_iv_subs && class_getMethodImplementation(object_getClass(v), @selector(subviews)) == g_base_subs_imp)
        return (NSArray *)object_getIvar(v, g_iv_subs);
    return v.subviews;
}
static inline NSArray *raw_constraints(NSView *v) {
    if (g_iv_cons && class_getMethodImplementation(object_getClass(v), @selector(constraints)) == g_base_cons_imp)
        return (NSArray *)object_getIvar(v, g_iv_cons);
    return v.constraints;
}
static inline double view_hugging(NSView *v, int axis) {
    if (g_iv_prio && class_getMethodImplementation(object_getClass(v), @selector(contentHuggingPriorityForOrientation:)) == g_base_hug_imp) {
        NSDictionary *d = (NSDictionary *)object_getIvar(v, g_iv_prio);
        if (!d) return NSLayoutPriorityDefaultLow;
        NSNumber *n = d[axis ? @"h1" : @"h0"];
        return n ? [n doubleValue] : NSLayoutPriorityDefaultLow;
    }
    return [v contentHuggingPriorityForOrientation:axis];
}
static inline double view_compression(NSView *v, int axis) {
    if (g_iv_prio && class_getMethodImplementation(object_getClass(v), @selector(contentCompressionResistancePriorityForOrientation:)) == g_base_comp_imp) {
        NSDictionary *d = (NSDictionary *)object_getIvar(v, g_iv_prio);
        if (!d) return NSLayoutPriorityDefaultHigh;
        NSNumber *n = d[axis ? @"c1" : @"c0"];
        return n ? [n doubleValue] : NSLayoutPriorityDefaultHigh;
    }
    return [v contentCompressionResistancePriorityForOrientation:axis];
}

typedef struct { double c[4]; int v[4]; int n; double k; } Expr; /* sum c[i] * var[v[i]] + k */
typedef struct { Expr e; int rel; double w; BOOL active; } Term; /* e (rel) 0 */

/* Bit-exact structural key for a term (excludes constant e.k so constant-only changes hit cache). */
typedef struct {
    int n, rel;
    int v[4];
    double c[4];
    double w;
} TermKey;

/* Open-addressing pointer -> 1-based view index hash table (0 = empty / constant). */
typedef struct {
    uintptr_t *keys;
    int *vals;
    size_t mask;
} ViewMap;

typedef struct {
    NSView *root;
    BOOL flipped;
    NSRect rootBounds;
    NSMutableArray *views; /* variable views; view i owns variables 4i..4i+3: left right top bottom (y down) */
    ViewMap vmap;
    Term *t;
    size_t nt, cap;
} Sys;

static void vmap_init(ViewMap *m, NSArray *views) {
    NSUInteger count = [views count];
    size_t cap = 16;
    while (cap < (size_t)count * 2 + 8) cap <<= 1;
    m->keys = calloc(cap, sizeof(uintptr_t));
    m->vals = calloc(cap, sizeof(int));
    m->mask = cap - 1;
    for (NSUInteger i = 0; i < count; i++) {
        uintptr_t k = (uintptr_t)views[i];
        size_t h = ((k >> 4) * 11400714819323198485ULL) & m->mask;
        while (m->keys[h]) h = (h + 1) & m->mask;
        m->keys[h] = k;
        m->vals[h] = (int)i + 1;
    }
}
static void vmap_free(ViewMap *m) {
    free(m->keys); free(m->vals);
    m->keys = NULL; m->vals = NULL; m->mask = 0;
}
static inline int vmap_get(const ViewMap *m, id obj) {
    if (!obj || !m->keys) return 0;
    uintptr_t k = (uintptr_t)obj;
    size_t h = ((k >> 4) * 11400714819323198485ULL) & m->mask;
    while (m->keys[h]) {
        if (m->keys[h] == k) return m->vals[h];
        h = (h + 1) & m->mask;
    }
    return 0;
}

static double weight(double priority) {
    if (!isfinite(priority)) priority = NSLayoutPriorityRequired;
    if (priority < 0.0) priority = 0.0;
    if (priority > 1000.0) priority = 1000.0;
    return pow(10.0, priority / 125.0); /* 1000 -> 1e8, 750 -> 1e6, 250 -> 1e2 */
}
static void term(Sys *s, Expr e, int rel, double priority) {
    if (!isfinite(e.k)) return;
    for (int i = 0; i < e.n; i++) if (!isfinite(e.c[i])) return;
    if (s->nt == s->cap) {
        s->cap = s->cap ? s->cap * 2 : 64;
        s->t = realloc(s->t, s->cap * sizeof(Term));
    }
    s->t[s->nt++] = (Term){e, rel, weight(priority), rel == NSLayoutRelationEqual};
}
static void add(Expr *e, int var, double c) {
    if (!isfinite(c) || c == 0.0) return;
    for (int i = 0; i < e->n; i++) if (e->v[i] == var) { e->c[i] += c; return; }
    if (e->n < 4) { e->v[e->n] = var; e->c[e->n] = c; e->n++; }
}
static NSRect rect_in_root(Sys *s, id item) {
    if ([item isKindOfClass:[NSLayoutGuide class]]) {
        NSView *o = [item owningView];
        if (!o) return NSZeroRect;
        return o == s->root ? s->rootBounds : [o convertRect:o.bounds toView:s->root];
    }
    NSView *v = item;
    return v == s->root ? s->rootBounds : [v convertRect:v.bounds toView:s->root];
}
/* the vertical span of r (root coordinates) with y growing downwards */
static inline void down(const Sys *s, NSRect r, double *top, double *bottom) {
    if (s->flipped) { *top = NSMinY(r); *bottom = NSMaxY(r); }
    else { *top = -NSMaxY(r); *bottom = -NSMinY(r); }
}
/* e += m * attribute(item) */
static void attr(Sys *s, Expr *e, id item, NSLayoutAttribute a, double m) {
    if (!item || a == NSLayoutAttributeNotAnAttribute || !isfinite(m) || m == 0.0) return;
    /* a guide of a variable view moves with it: its edges are the owner's, inset (the safe area) */
    double off_lo = 0, off_hi = 0;
    int idx = 0;
    if ([item isKindOfClass:[NSLayoutGuide class]]) {
        NSLayoutGuide *g = item;
        NSView *o = g.owningView;
        int oidx = vmap_get(&s->vmap, o);
        if (oidx) {
            NSEdgeInsets in = g->_mwSafeArea ? o.safeAreaInsets : NSEdgeInsetsZero;
            BOOL axx = a == NSLayoutAttributeLeft || a == NSLayoutAttributeLeading || a == NSLayoutAttributeRight ||
                       a == NSLayoutAttributeTrailing || a == NSLayoutAttributeWidth || a == NSLayoutAttributeCenterX;
            off_lo = axx ? in.left : in.top;
            off_hi = axx ? -in.right : -in.bottom;
            item = o;
            idx = oidx;
        }
    } else {
        idx = vmap_get(&s->vmap, item);
    }
    BOOL ax = a == NSLayoutAttributeLeft || a == NSLayoutAttributeLeading || a == NSLayoutAttributeRight ||
              a == NSLayoutAttributeTrailing || a == NSLayoutAttributeWidth || a == NSLayoutAttributeCenterX;
    double lo = 0, hi = 0;
    switch (a) {
    case NSLayoutAttributeLeft: case NSLayoutAttributeLeading: case NSLayoutAttributeTop: case NSLayoutAttributeFirstBaseline: lo = 1; break;
    case NSLayoutAttributeRight: case NSLayoutAttributeTrailing: case NSLayoutAttributeBottom: case NSLayoutAttributeLastBaseline: hi = 1; break;
    case NSLayoutAttributeWidth: case NSLayoutAttributeHeight: lo = -1; hi = 1; break;
    case NSLayoutAttributeCenterX: case NSLayoutAttributeCenterY: lo = hi = 0.5; break;
    default: break;
    }
    if (idx) {
        int base = (idx - 1) * 4 + (ax ? 0 : 2);
        if (lo) add(e, base, lo * m);
        if (hi) add(e, base + 1, hi * m);
        e->k += m * (lo * off_lo + hi * off_hi);
    } else {
        NSRect r = rect_in_root(s, item);
        double l = NSMinX(r), h = NSMaxX(r);
        if (!ax) down(s, r, &l, &h);
        e->k += m * (lo * l + hi * h);
    }
}
static BOOL placed_by_container(NSView *v) {
    NSView *sv = v.superview;
    return [sv isKindOfClass:[NSStackView class]] || [sv isKindOfClass:[NSGridView class]];
}
/* Wrapper views (such as custom NSControl subclasses hosting a single autoresizing NSGridView or NSStackView)
 * report no intrinsic size of their own; derive it from the hosted container so Auto Layout does not collapse them. */
static NSSize effective_intrinsic(NSView *v) {
    NSSize in = [v intrinsicContentSize];
    if (in.width < 0 && in.height < 0) {
        NSArray *cons = raw_constraints(v);
        NSArray *subs = raw_subviews(v);
        if ((!cons || ![cons count]) && subs && [subs count] == 1) {
            NSView *only = subs[0];
            if (only.translatesAutoresizingMaskIntoConstraints &&
                ([only isKindOfClass:[NSGridView class]] || [only isKindOfClass:[NSStackView class]])) {
                NSSize fs = [only fittingSize];
                if (fs.width > 0 || fs.height > 0) return fs;
            }
        }
    }
    return in;
}
static void collect(Sys *s, NSView *v, NSMutableArray *cons, BOOL isRoot) {
    if (!isRoot && !v.translatesAutoresizingMaskIntoConstraints && !placed_by_container(v)) {
        [s->views addObject:v];
    }
    NSArray *vc = raw_constraints(v);
    if (vc) {
        for (NSUInteger i = 0, n = [vc count]; i < n; i++) {
            NSLayoutConstraint *c = vc[i];
            if (c.isActive) [cons addObject:c];
        }
    }
    NSArray *subs = raw_subviews(v);
    if (subs) {
        for (NSUInteger i = 0, n = [subs count]; i < n; i++) collect(s, subs[i], cons, NO);
    }
}

/* ============================================================================
 * Linear algebra kernels: dense fallback + sparse up-looking LDL^T
 * ============================================================================ */

static inline double eval_expr(const Expr *e, const double *x) {
    double v = e->k;
    for (int i = 0; i < e->n; i++) v += e->c[i] * x[e->v[i]];
    return v;
}

/* Dense Gaussian elimination with partial pivoting (fallback & small components). */
static void gauss_dense(double *A, double *b, double *x, int n) {
    for (int c = 0; c < n; c++) {
        int p = c;
        double best = fabs(A[c * n + c]);
        for (int r = c + 1; r < n; r++) {
            double v = fabs(A[r * n + c]);
            if (v > best) { best = v; p = r; }
        }
        if (p != c) {
            for (int k = c; k < n; k++) { double t = A[c * n + k]; A[c * n + k] = A[p * n + k]; A[p * n + k] = t; }
            double t = b[c]; b[c] = b[p]; b[p] = t;
        }
        double d = A[c * n + c];
        if (fabs(d) < 1e-300 || !isfinite(d)) continue;
        for (int r = c + 1; r < n; r++) {
            double f = A[r * n + c] / d;
            if (f == 0.0) continue;
            for (int k = c + 1; k < n; k++) A[r * n + k] -= f * A[c * n + k];
            b[r] -= f * b[c];
        }
    }
    for (int r = n - 1; r >= 0; r--) {
        double v = b[r];
        for (int k = r + 1; k < n; k++) v -= A[r * n + k] * x[k];
        double d = A[r * n + r];
        x[r] = (fabs(d) < 1e-300 || !isfinite(d)) ? 0.0 : v / d;
    }
}

/* Dense LDL^T for small SPD components (m <= 24), returning 1 on success or 0 to fall back to gauss_dense. */
static int dense_ldlt_solve(const double *A, const double *b, double *x, int m) {
    double L[24 * 24];
    double D[24];
    for (int j = 0; j < m; j++) {
        double dj = A[j * m + j];
        for (int k = 0; k < j; k++) {
            double ljk = L[j * m + k];
            dj -= ljk * ljk * D[k];
        }
        if (fabs(dj) <= 1e-18 || !isfinite(dj)) return 0;
        D[j] = dj;
        L[j * m + j] = 1.0;
        for (int i = j + 1; i < m; i++) {
            double s = A[i * m + j];
            for (int k = 0; k < j; k++) s -= L[i * m + k] * L[j * m + k] * D[k];
            L[i * m + j] = s / dj;
        }
    }
    for (int i = 0; i < m; i++) {
        double s = b[i];
        for (int k = 0; k < i; k++) s -= L[i * m + k] * x[k];
        x[i] = s;
    }
    for (int i = 0; i < m; i++) x[i] /= D[i];
    for (int i = m - 1; i >= 0; i--) {
        double s = x[i];
        for (int k = i + 1; k < m; k++) s -= L[k * m + i] * x[k];
        x[i] = s;
    }
    for (int i = 0; i < m; i++) if (!isfinite(x[i])) return 0;
    return 1;
}

typedef struct {
    int m;
    int nnzA, nnzL;
    int *Ap, *Ai;     /* upper-triangle CSC of A (length m+1, nnzA; diagonal is last entry of each col) */
    double *Ax;       /* numeric values of upper-triangle A */
    int *Lp, *Li;     /* strict lower-triangle CSC of L (length m+1, nnzL) */
    double *Lx, *D;   /* numeric L and diagonal D */
    int *Parent;      /* elimination tree */
    /* Reusable workspace for numeric factorization (zero per-round mallocs) */
    int *Flag, *Pattern, *Lnz;
    double *Y;
} SparseLDLT;

static void sparse_ldlt_free(SparseLDLT *S) {
    free(S->Ap); free(S->Ai); free(S->Ax);
    free(S->Lp); free(S->Li); free(S->Lx); free(S->D);
    free(S->Parent); free(S->Flag); free(S->Pattern); free(S->Lnz); free(S->Y);
    memset(S, 0, sizeof(*S));
}

/* Symbolic analysis of upper-triangle CSC A (Ap, Ai) for up-looking LDL^T (Davis's LDL). */
static void sparse_ldlt_symbolic(SparseLDLT *S) {
    int m = S->m;
    S->Parent = malloc((size_t)m * sizeof(int));
    S->Flag = malloc((size_t)m * sizeof(int));
    S->Pattern = malloc((size_t)m * sizeof(int));
    S->Lnz = calloc((size_t)m, sizeof(int));
    S->Y = calloc((size_t)m, sizeof(double));
    S->D = calloc((size_t)m, sizeof(double));
    S->Lp = malloc((size_t)(m + 1) * sizeof(int));
    for (int k = 0; k < m; k++) {
        S->Parent[k] = -1;
        S->Flag[k] = k;
        S->Lnz[k] = 0;
        int p2 = S->Ap[k + 1];
        for (int p = S->Ap[k]; p < p2; p++) {
            int i = S->Ai[p];
            if (i < k) {
                for (; S->Flag[i] != k; i = S->Parent[i]) {
                    if (S->Parent[i] == -1) S->Parent[i] = k;
                    S->Lnz[i]++;
                    S->Flag[i] = k;
                }
            }
        }
    }
    S->Lp[0] = 0;
    for (int k = 0; k < m; k++) S->Lp[k + 1] = S->Lp[k] + S->Lnz[k];
    S->nnzL = S->Lp[m];
    S->Li = malloc((size_t)(S->nnzL > 0 ? S->nnzL : 1) * sizeof(int));
    S->Lx = malloc((size_t)(S->nnzL > 0 ? S->nnzL : 1) * sizeof(double));
}

/* Numeric up-looking sparse LDL^T factorization. Returns 1 on success, 0 on near-singular/non-finite pivot. */
static int sparse_ldlt_numeric(SparseLDLT *S) {
    int m = S->m;
    int *Ap = S->Ap, *Ai = S->Ai, *Lp = S->Lp, *Li = S->Li;
    int *Parent = S->Parent, *Flag = S->Flag, *Pattern = S->Pattern, *Lnz = S->Lnz;
    double *Ax = S->Ax, *Lx = S->Lx, *D = S->D, *Y = S->Y;
    for (int k = 0; k < m; k++) {
        Y[k] = 0.0;
        int top = m;
        Flag[k] = k;
        Lnz[k] = 0;
        int p2 = Ap[k + 1];
        for (int p = Ap[k]; p < p2; p++) {
            int i = Ai[p];
            if (i <= k) {
                Y[i] += Ax[p];
                int len = 0;
                for (; Flag[i] != k; i = Parent[i]) {
                    Pattern[len++] = i;
                    Flag[i] = k;
                }
                while (len > 0) Pattern[--top] = Pattern[--len];
            }
        }
        double dk = Y[k];
        Y[k] = 0.0;
        for (; top < m; top++) {
            int i = Pattern[top];
            double yi = Y[i];
            Y[i] = 0.0;
            int l2 = Lp[i] + Lnz[i];
            int p;
            for (p = Lp[i]; p < l2; p++) Y[Li[p]] -= Lx[p] * yi;
            double l_ki = yi / D[i];
            dk -= l_ki * yi;
            Li[p] = k;
            Lx[p] = l_ki;
            Lnz[i]++;
        }
        if (fabs(dk) <= 1e-18 || !isfinite(dk)) return 0;
        D[k] = dk;
    }
    return 1;
}

static void sparse_ldlt_solve(const SparseLDLT *S, const double *b, double *x) {
    int m = S->m;
    const int *Lp = S->Lp, *Li = S->Li;
    const double *Lx = S->Lx, *D = S->D;
    memcpy(x, b, (size_t)m * sizeof(double));
    for (int j = 0; j < m; j++) {
        double xj = x[j];
        int p2 = Lp[j + 1];
        for (int p = Lp[j]; p < p2; p++) x[Li[p]] -= Lx[p] * xj;
    }
    for (int j = 0; j < m; j++) x[j] /= D[j];
    for (int j = m - 1; j >= 0; j--) {
        double xj = x[j];
        int p2 = Lp[j + 1];
        for (int p = Lp[j]; p < p2; p++) xj -= Lx[p] * x[Li[p]];
        x[j] = xj;
    }
}

/* Precomputed CSC indices for O(1) numeric scatter of a Term into SparseLDLT.Ax. */
typedef struct {
    int pv[4];
    int apos[4][4]; /* upper-triangle CSC offset for (min(pv[p], pv[q]), max(pv[p], pv[q])) */
} TermSlots;

typedef struct {
    int m;          /* number of variables in this component */
    int cnt;        /* number of terms in this component */
    int *gvars;     /* length m: component local var -> global var */
    int *ctidx;     /* length cnt: component local term -> global term index */
    uint8_t *active;/* length cnt: cached active-set flags */
    BOOL use_sparse;
    BOOL has_factor;
    /* Sparse path (m > 24) */
    int *perm;      /* length m: permuted index -> component local var */
    TermSlots *slots;
    SparseLDLT S;
    /* Small dense path (m <= 24) */
    int *lv;        /* length cnt * 4: local var index for each term variable */
} CompPlan;

typedef struct {
    BOOL valid;
    BOOL in_use;
    void *root;     /* identity-only pointer (never dereferenced); cleared in mw_layout_view_dealloc */
    int n;
    size_t nt;
    uint64_t hash;
    uint64_t lru;
    TermKey *keys;
    int ncomps;
    CompPlan *comps;
    int *iso_vars;
    int niso;
} LayoutPlan;

static void comp_plan_free(CompPlan *cp) {
    free(cp->gvars); free(cp->ctidx); free(cp->active);
    free(cp->perm); free(cp->slots); free(cp->lv);
    if (cp->use_sparse) sparse_ldlt_free(&cp->S);
    memset(cp, 0, sizeof(*cp));
}

static void layout_plan_free(LayoutPlan *P) {
    if (!P->valid) return;
    free(P->keys);
    for (int c = 0; c < P->ncomps; c++) comp_plan_free(&P->comps[c]);
    free(P->comps);
    free(P->iso_vars);
    memset(P, 0, sizeof(*P));
}

static uint64_t hash_term_keys(const Term *terms, size_t nt, int n, TermKey *out_keys) {
    uint64_t h = 14695981039346656037ULL ^ (uint64_t)(unsigned)n ^ ((uint64_t)nt << 32);
    for (size_t k = 0; k < nt; k++) {
        TermKey tk;
        memset(&tk, 0, sizeof(tk));
        tk.n = terms[k].e.n;
        tk.rel = terms[k].rel;
        tk.w = terms[k].w;
        for (int p = 0; p < tk.n; p++) {
            tk.v[p] = terms[k].e.v[p];
            tk.c[p] = terms[k].e.c[p];
        }
        out_keys[k] = tk;
        const uint8_t *bytes = (const uint8_t *)&tk;
        for (size_t b = 0; b < sizeof(tk); b++) {
            h ^= bytes[b];
            h *= 1099511628211ULL;
        }
    }
    return h;
}

static int uf_find(int *p, int x) {
    while (p[x] != x) { p[x] = p[p[x]]; x = p[x]; }
    return x;
}
static void uf_union(int *p, int a, int b) {
    a = uf_find(p, a); b = uf_find(p, b);
    if (a != b) p[a] = b;
}
static int cmp_int_asc(const void *a, const void *b) {
    int x = *(const int *)a, y = *(const int *)b;
    return (x > y) - (x < y);
}

/* O(m + nnz) degree-bucket Minimum Degree ordering on component adjacency graph. */
static void min_degree_order(int m, int *adj_p, int *adj_i, int *perm, int *iperm) {
    int *deg = calloc((size_t)m, sizeof(int));
    int *head = malloc((size_t)(m + 1) * sizeof(int));
    int *next = malloc((size_t)m * sizeof(int));
    int *prev = malloc((size_t)m * sizeof(int));
    uint8_t *elim = calloc((size_t)m, 1);
    for (int i = 0; i <= m; i++) head[i] = -1;
    int min_d = m;
    for (int i = 0; i < m; i++) {
        int d = adj_p[i + 1] - adj_p[i];
        if (d > m) d = m;
        deg[i] = d;
        if (d < min_d) min_d = d;
        next[i] = head[d];
        prev[i] = -1;
        if (head[d] != -1) prev[head[d]] = i;
        head[d] = i;
    }
    for (int step = 0; step < m; step++) {
        while (min_d <= m && head[min_d] == -1) min_d++;
        int u = head[min_d];
        head[min_d] = next[u];
        if (next[u] != -1) prev[next[u]] = -1;
        elim[u] = 1;
        perm[step] = u;
        iperm[u] = step;
        for (int p = adj_p[u]; p < adj_p[u + 1]; p++) {
            int v = adj_i[p];
            if (elim[v]) continue;
            int d = deg[v];
            if (prev[v] != -1) next[prev[v]] = next[v];
            else head[d] = next[v];
            if (next[v] != -1) prev[next[v]] = prev[v];
            d = d > 0 ? d - 1 : 0;
            deg[v] = d;
            next[v] = head[d];
            prev[v] = -1;
            if (head[d] != -1) prev[head[d]] = v;
            head[d] = v;
            if (d < min_d) min_d = d;
        }
    }
    free(deg); free(head); free(next); free(prev); free(elim);
}

static void layout_plan_build(LayoutPlan *P, void *root, int n, const Term *terms, size_t nt, TermKey *keys, uint64_t hash) {
    memset(P, 0, sizeof(*P));
    P->valid = YES;
    P->root = root;
    P->n = n;
    P->nt = nt;
    P->hash = hash;
    P->keys = keys; /* takes ownership */

    int *uf = malloc((size_t)n * sizeof(int));
    uint8_t *used = calloc((size_t)n, 1);
    for (int i = 0; i < n; i++) uf[i] = i;
    for (size_t k = 0; k < nt; k++) {
        const Expr *e = &terms[k].e;
        if (e->n <= 0) continue;
        used[e->v[0]] = 1;
        for (int p = 1; p < e->n; p++) {
            used[e->v[p]] = 1;
            uf_union(uf, e->v[0], e->v[p]);
        }
    }

    int *root_to_cid = malloc((size_t)n * sizeof(int));
    for (int i = 0; i < n; i++) root_to_cid[i] = -1;
    int ncomps = 0, niso = 0;
    for (int i = 0; i < n; i++) {
        if (!used[i]) { niso++; continue; }
        int r = uf_find(uf, i);
        if (root_to_cid[r] == -1) root_to_cid[r] = ncomps++;
    }
    P->ncomps = ncomps;
    P->niso = niso;
    P->iso_vars = niso ? malloc((size_t)niso * sizeof(int)) : NULL;
    P->comps = ncomps ? calloc((size_t)ncomps, sizeof(CompPlan)) : NULL;

    int *var_cid = malloc((size_t)n * sizeof(int));
    int *var_loc = malloc((size_t)n * sizeof(int));
    int iso_pos = 0;
    for (int i = 0; i < n; i++) {
        if (!used[i]) {
            P->iso_vars[iso_pos++] = i;
            var_cid[i] = -1; var_loc[i] = -1;
            continue;
        }
        int cid = root_to_cid[uf_find(uf, i)];
        var_cid[i] = cid;
        var_loc[i] = P->comps[cid].m++;
    }
    for (size_t k = 0; k < nt; k++) {
        if (terms[k].e.n <= 0) continue;
        int cid = var_cid[terms[k].e.v[0]];
        P->comps[cid].cnt++;
    }
    for (int c = 0; c < ncomps; c++) {
        CompPlan *cp = &P->comps[c];
        cp->gvars = malloc((size_t)cp->m * sizeof(int));
        cp->ctidx = malloc((size_t)cp->cnt * sizeof(int));
        cp->active = malloc((size_t)cp->cnt);
        cp->m = 0; cp->cnt = 0;
    }
    for (int i = 0; i < n; i++) {
        int cid = var_cid[i];
        if (cid >= 0) P->comps[cid].gvars[P->comps[cid].m++] = i;
    }
    for (size_t k = 0; k < nt; k++) {
        if (terms[k].e.n <= 0) continue;
        int cid = var_cid[terms[k].e.v[0]];
        CompPlan *cp = &P->comps[cid];
        cp->active[cp->cnt] = (terms[k].rel == NSLayoutRelationEqual) ? 1 : 0;
        cp->ctidx[cp->cnt++] = (int)k;
    }

    for (int c = 0; c < ncomps; c++) {
        CompPlan *cp = &P->comps[c];
        int m = cp->m, cnt = cp->cnt;
        if (m <= 24) {
            cp->use_sparse = NO;
            cp->lv = malloc((size_t)cnt * 4 * sizeof(int));
            for (int ti = 0; ti < cnt; ti++) {
                const Expr *e = &terms[cp->ctidx[ti]].e;
                for (int p = 0; p < e->n; p++) cp->lv[ti * 4 + p] = var_loc[e->v[p]];
            }
            continue;
        }
        cp->use_sparse = YES;
        /* Build undirected adjacency graph for Minimum Degree ordering. */
        int *deg = calloc((size_t)m, sizeof(int));
        for (int ti = 0; ti < cnt; ti++) {
            const Expr *e = &terms[cp->ctidx[ti]].e;
            for (int p = 0; p < e->n; p++) deg[var_loc[e->v[p]]] += (e->n - 1);
        }
        int *ap = malloc((size_t)(m + 1) * sizeof(int));
        ap[0] = 0;
        for (int i = 0; i < m; i++) ap[i + 1] = ap[i] + deg[i];
        int *ai = malloc((size_t)(ap[m] > 0 ? ap[m] : 1) * sizeof(int));
        int *curp = malloc((size_t)m * sizeof(int));
        memcpy(curp, ap, (size_t)m * sizeof(int));
        for (int ti = 0; ti < cnt; ti++) {
            const Expr *e = &terms[cp->ctidx[ti]].e;
            for (int p = 0; p < e->n; p++) {
                int u = var_loc[e->v[p]];
                for (int q = 0; q < e->n; q++) if (p != q) ai[curp[u]++] = var_loc[e->v[q]];
            }
        }
        int *adj_p = malloc((size_t)(m + 1) * sizeof(int));
        int *adj_i = malloc((size_t)(ap[m] > 0 ? ap[m] : 1) * sizeof(int));
        int *mark = malloc((size_t)m * sizeof(int));
        for (int i = 0; i < m; i++) mark[i] = -1;
        adj_p[0] = 0;
        int pos = 0;
        for (int i = 0; i < m; i++) {
            mark[i] = i;
            for (int p = ap[i]; p < ap[i + 1]; p++) {
                int v = ai[p];
                if (mark[v] != i) { mark[v] = i; adj_i[pos++] = v; }
            }
            adj_p[i + 1] = pos;
        }
        free(deg); free(ap); free(ai); free(curp); free(mark);

        cp->perm = malloc((size_t)m * sizeof(int));
        int *iperm = malloc((size_t)m * sizeof(int));
        min_degree_order(m, adj_p, adj_i, cp->perm, iperm);

        /* Build upper-triangle CSC of permuted A (diagonal is last entry of every column). */
        int *col_cnt = calloc((size_t)m, sizeof(int));
        for (int u = 0; u < m; u++) {
            int pu = iperm[u];
            col_cnt[pu]++; /* diagonal */
            for (int p = adj_p[u]; p < adj_p[u + 1]; p++) {
                int pv = iperm[adj_i[p]];
                if (pu < pv) col_cnt[pv]++;
            }
        }
        SparseLDLT *S = &cp->S;
        S->m = m;
        S->Ap = malloc((size_t)(m + 1) * sizeof(int));
        S->Ap[0] = 0;
        for (int j = 0; j < m; j++) S->Ap[j + 1] = S->Ap[j] + col_cnt[j];
        S->nnzA = S->Ap[m];
        S->Ai = malloc((size_t)S->nnzA * sizeof(int));
        S->Ax = calloc((size_t)S->nnzA, sizeof(double));
        int *cp_pos = malloc((size_t)m * sizeof(int));
        memcpy(cp_pos, S->Ap, (size_t)m * sizeof(int));
        for (int u = 0; u < m; u++) {
            int pu = iperm[u];
            for (int p = adj_p[u]; p < adj_p[u + 1]; p++) {
                int pv = iperm[adj_i[p]];
                if (pu < pv) S->Ai[cp_pos[pv]++] = pu;
            }
        }
        for (int j = 0; j < m; j++) {
            int start = S->Ap[j], len = cp_pos[j] - start;
            if (len > 1) qsort(S->Ai + start, (size_t)len, sizeof(int), cmp_int_asc);
            S->Ai[cp_pos[j]++] = j; /* diagonal last */
        }
        free(col_cnt); free(cp_pos); free(adj_p); free(adj_i);

        sparse_ldlt_symbolic(S);

        /* Precompute CSC scatter offsets for each term. */
        cp->slots = malloc((size_t)cnt * sizeof(TermSlots));
        for (int ti = 0; ti < cnt; ti++) {
            const Expr *e = &terms[cp->ctidx[ti]].e;
            TermSlots *ts = &cp->slots[ti];
            for (int p = 0; p < e->n; p++) ts->pv[p] = iperm[var_loc[e->v[p]]];
            for (int p = 0; p < e->n; p++) {
                for (int q = p; q < e->n; q++) {
                    int r = ts->pv[p], col = ts->pv[q];
                    if (r > col) { int tmp = r; r = col; col = tmp; }
                    int lo = S->Ap[col], hi = S->Ap[col + 1] - 1;
                    while (lo < hi) {
                        int mid = (lo + hi) >> 1;
                        if (S->Ai[mid] < r) lo = mid + 1; else hi = mid;
                    }
                    ts->apos[p][q] = ts->apos[q][p] = lo;
                }
            }
        }
        free(iperm);
    }

    free(uf); free(used); free(root_to_cid); free(var_cid); free(var_loc);
}

/* ============================================================================
 * 4-slot reentrancy-safe, non-retaining plan cache
 * ============================================================================ */

#define MW_LAYOUT_CACHE_SLOTS 4
static pthread_mutex_t g_plan_mu = PTHREAD_MUTEX_INITIALIZER;
static LayoutPlan g_plan_cache[MW_LAYOUT_CACHE_SLOTS];
static uint64_t g_plan_clock = 0;

void mw_layout_view_dealloc(NSView *v) {
    if (!v) return;
    pthread_mutex_lock(&g_plan_mu);
    for (int i = 0; i < MW_LAYOUT_CACHE_SLOTS; i++) {
        if (g_plan_cache[i].valid && !g_plan_cache[i].in_use && g_plan_cache[i].root == (void *)v) {
            layout_plan_free(&g_plan_cache[i]);
        }
    }
    pthread_mutex_unlock(&g_plan_mu);
}

/* Acquire a matching cached plan (cache_hit = YES) or allocate/build a fresh one. */
static LayoutPlan *plan_acquire(void *root, int n, const Term *terms, size_t nt, BOOL *cache_hit, BOOL *owned_temp) {
    TermKey *keys = malloc((nt ? nt : 1) * sizeof(TermKey));
    uint64_t hash = hash_term_keys(terms, nt, n, keys);

    pthread_mutex_lock(&g_plan_mu);
    for (int i = 0; i < MW_LAYOUT_CACHE_SLOTS; i++) {
        LayoutPlan *P = &g_plan_cache[i];
        if (!P->valid || P->in_use) continue;
        if (P->root == root && P->n == n && P->nt == nt && P->hash == hash &&
            (nt == 0 || memcmp(P->keys, keys, nt * sizeof(TermKey)) == 0)) {
            P->in_use = YES;
            P->lru = ++g_plan_clock;
            pthread_mutex_unlock(&g_plan_mu);
            free(keys);
            *cache_hit = YES;
            *owned_temp = NO;
            return P;
        }
    }
    /* Find an empty or LRU non-in-use slot. */
    int slot = -1;
    uint64_t best_lru = UINT64_MAX;
    for (int i = 0; i < MW_LAYOUT_CACHE_SLOTS; i++) {
        if (g_plan_cache[i].in_use) continue;
        if (!g_plan_cache[i].valid) { slot = i; break; }
        if (g_plan_cache[i].lru < best_lru) { best_lru = g_plan_cache[i].lru; slot = i; }
    }
    if (slot >= 0) {
        layout_plan_free(&g_plan_cache[slot]);
        g_plan_cache[slot].valid = NO;
        g_plan_cache[slot].in_use = YES;
        pthread_mutex_unlock(&g_plan_mu);
        LayoutPlan local_plan;
        layout_plan_build(&local_plan, root, n, terms, nt, keys, hash);
        pthread_mutex_lock(&g_plan_mu);
        local_plan.valid = YES;
        local_plan.in_use = YES;
        local_plan.lru = ++g_plan_clock;
        g_plan_cache[slot] = local_plan;
        pthread_mutex_unlock(&g_plan_mu);
        *cache_hit = NO;
        *owned_temp = NO;
        return &g_plan_cache[slot];
    }
    pthread_mutex_unlock(&g_plan_mu);
    /* All 4 slots active (deep reentrancy): build a temporary plan on heap. */
    LayoutPlan *tmp = calloc(1, sizeof(LayoutPlan));
    layout_plan_build(tmp, root, n, terms, nt, keys, hash);
    *cache_hit = NO;
    *owned_temp = YES;
    return tmp;
}

static void plan_release(LayoutPlan *P, BOOL owned_temp) {
    if (owned_temp) {
        layout_plan_free(P);
        free(P);
        return;
    }
    pthread_mutex_lock(&g_plan_mu);
    P->in_use = NO;
    pthread_mutex_unlock(&g_plan_mu);
}

static void plan_solve(LayoutPlan *P, const double *cur, const Term *terms, double *x,
                       uint64_t *out_nnz, uint64_t *out_rounds, uint64_t *out_reused) {
    uint64_t total_nnz = 0, total_rounds = 0, total_reused = 0;
    for (int i = 0; i < P->niso; i++) {
        int v = P->iso_vars[i];
        x[v] = cur[v];
    }
    for (int c = 0; c < P->ncomps; c++) {
        CompPlan *cp = &P->comps[c];
        int m = cp->m, cnt = cp->cnt;
        if (!cp->use_sparse) {
            /* Stack-allocated small dense fast path (m <= 24, zero heap allocations). */
            total_nnz += (uint64_t)m * (uint64_t)m;
            double A[24 * 24], b[24], lx[24];
            for (int ti = 0; ti < cnt; ti++) cp->active[ti] = (terms[cp->ctidx[ti]].rel == NSLayoutRelationEqual) ? 1 : 0;
            for (int round = 0; round < 30; round++) {
                total_rounds++;
                memset(A, 0, (size_t)m * (size_t)m * sizeof(double));
                for (int j = 0; j < m; j++) {
                    A[j * m + j] = 1e-2;
                    b[j] = 1e-2 * cur[cp->gvars[j]];
                }
                for (int ti = 0; ti < cnt; ti++) {
                    if (!cp->active[ti]) continue;
                    const Term *t = &terms[cp->ctidx[ti]];
                    const int *lv = &cp->lv[ti * 4];
                    for (int p = 0; p < t->e.n; p++) {
                        int lp = lv[p];
                        double wp = t->w * t->e.c[p];
                        for (int q = 0; q < t->e.n; q++) A[lp * m + lv[q]] += wp * t->e.c[q];
                        b[lp] -= wp * t->e.k;
                    }
                }
                if (!dense_ldlt_solve(A, b, lx, m)) gauss_dense(A, b, lx, m);
                for (int j = 0; j < m; j++) {
                    int gv = cp->gvars[j];
                    x[gv] = isfinite(lx[j]) ? lx[j] : cur[gv];
                }
                BOOL moved = NO;
                for (int ti = 0; ti < cnt; ti++) {
                    const Term *t = &terms[cp->ctidx[ti]];
                    if (t->rel == NSLayoutRelationEqual) continue;
                    double r = eval_expr(&t->e, x) * (t->rel == NSLayoutRelationGreaterThanOrEqual ? 1.0 : -1.0);
                    if (!cp->active[ti] && r < -0.01) { cp->active[ti] = 1; moved = YES; }
                    else if (cp->active[ti] && r > 1e-6) { cp->active[ti] = 0; moved = YES; }
                }
                if (!moved) break;
            }
            continue;
        }

        /* Sparse LDL^T path (m > 24). */
        total_nnz += (uint64_t)cp->S.nnzA + (uint64_t)cp->S.nnzL;
        double *lb = malloc((size_t)m * sizeof(double));
        double *lx = malloc((size_t)m * sizeof(double));

        /* Fast path: reuse cached L/D factorization if active set remains optimal for the new RHS. */
        if (cp->has_factor) {
            total_rounds++;
            for (int j = 0; j < m; j++) lb[j] = 1e-2 * cur[cp->gvars[cp->perm[j]]];
            for (int ti = 0; ti < cnt; ti++) {
                if (!cp->active[ti]) continue;
                const Term *t = &terms[cp->ctidx[ti]];
                const TermSlots *ts = &cp->slots[ti];
                for (int p = 0; p < t->e.n; p++) lb[ts->pv[p]] -= t->w * t->e.c[p] * t->e.k;
            }
            sparse_ldlt_solve(&cp->S, lb, lx);
            BOOL ok = YES;
            for (int j = 0; j < m; j++) {
                if (!isfinite(lx[j])) { ok = NO; break; }
                x[cp->gvars[cp->perm[j]]] = lx[j];
            }
            if (ok) {
                BOOL moved = NO;
                for (int ti = 0; ti < cnt; ti++) {
                    const Term *t = &terms[cp->ctidx[ti]];
                    if (t->rel == NSLayoutRelationEqual) continue;
                    double r = eval_expr(&t->e, x) * (t->rel == NSLayoutRelationGreaterThanOrEqual ? 1.0 : -1.0);
                    if ((!cp->active[ti] && r < -0.01) || (cp->active[ti] && r > 1e-6)) { moved = YES; break; }
                }
                if (!moved) {
                    total_reused++;
                    free(lb); free(lx);
                    continue;
                }
            }
            /* Active set changed: reset to equalities to match deterministic cold-start trajectory. */
            for (int ti = 0; ti < cnt; ti++) cp->active[ti] = (terms[cp->ctidx[ti]].rel == NSLayoutRelationEqual) ? 1 : 0;
            cp->has_factor = NO;
        }

        for (int round = 0; round < 30; round++) {
            total_rounds++;
            memset(cp->S.Ax, 0, (size_t)cp->S.nnzA * sizeof(double));
            for (int j = 0; j < m; j++) {
                cp->S.Ax[cp->S.Ap[j + 1] - 1] = 1e-2;
                lb[j] = 1e-2 * cur[cp->gvars[cp->perm[j]]];
            }
            for (int ti = 0; ti < cnt; ti++) {
                if (!cp->active[ti]) continue;
                const Term *t = &terms[cp->ctidx[ti]];
                const TermSlots *ts = &cp->slots[ti];
                for (int p = 0; p < t->e.n; p++) {
                    double wp = t->w * t->e.c[p];
                    int r = ts->pv[p];
                    lb[r] -= wp * t->e.k;
                    cp->S.Ax[ts->apos[p][p]] += wp * t->e.c[p];
                    for (int q = p + 1; q < t->e.n; q++) {
                        cp->S.Ax[ts->apos[p][q]] += wp * t->e.c[q];
                    }
                }
            }
            BOOL factored = sparse_ldlt_numeric(&cp->S) != 0;
            if (factored) {
                sparse_ldlt_solve(&cp->S, lb, lx);
                for (int j = 0; j < m; j++) {
                    if (!isfinite(lx[j])) { factored = NO; break; }
                }
            }
            if (factored) {
                for (int j = 0; j < m; j++) x[cp->gvars[cp->perm[j]]] = lx[j];
            } else {
                /* Automatic dense Gaussian elimination fallback on near-singular / ill-conditioned pivot. */
                double *A = calloc((size_t)m * (size_t)m, sizeof(double));
                double *db = malloc((size_t)m * sizeof(double));
                memcpy(db, lb, (size_t)m * sizeof(double));
                for (int j = 0; j < m; j++) {
                    for (int p = cp->S.Ap[j]; p < cp->S.Ap[j + 1]; p++) {
                        int i = cp->S.Ai[p];
                        A[i * m + j] = cp->S.Ax[p];
                        A[j * m + i] = cp->S.Ax[p];
                    }
                }
                gauss_dense(A, db, lx, m);
                for (int j = 0; j < m; j++) {
                    int gv = cp->gvars[cp->perm[j]];
                    x[gv] = isfinite(lx[j]) ? lx[j] : cur[gv];
                }
                free(A); free(db);
            }
            BOOL moved = NO;
            for (int ti = 0; ti < cnt; ti++) {
                const Term *t = &terms[cp->ctidx[ti]];
                if (t->rel == NSLayoutRelationEqual) continue;
                double r = eval_expr(&t->e, x) * (t->rel == NSLayoutRelationGreaterThanOrEqual ? 1.0 : -1.0);
                if (!cp->active[ti] && r < -0.01) { cp->active[ti] = 1; moved = YES; }
                else if (cp->active[ti] && r > 1e-6) { cp->active[ti] = 0; moved = YES; }
            }
            if (!moved) {
                cp->has_factor = factored;
                break;
            }
        }
        free(lb); free(lx);
    }
    *out_nnz = total_nnz;
    *out_rounds = total_rounds;
    *out_reused = total_reused;
}

/* ============================================================================
 * Public entry points: mw_solve_layout & mw_fitting_size
 * ============================================================================ */

/* rootSize: the root's size is a variable too (resizable windows hold at 500; non-resizable and fittingSize at 50). */
static BOOL solve_once_ex(NSView *root, BOOL *any, NSSize *rootSize, BOOL fitting, double stayPriority, BOOL applyFrames) {
    pthread_once(&g_iv_once, init_view_ivars);
    BOOL prof = mw_ui_prof_enabled() != 0;
    double t_build0 = prof ? CACurrentMediaTime() : 0.0;
    Sys s = {root, root.isFlipped, root.bounds, [NSMutableArray array], {NULL, NULL, 0}, NULL, 0, 0};
    NSMutableArray *cons = [NSMutableArray array];
    if (rootSize) [s.views addObject:root];
    collect(&s, root, cons, YES);
    NSUInteger nv = [s.views count];
    if (nv <= (rootSize ? 1u : 0u) || ![cons count]) { *any = NO; return NO; }
    *any = YES;

    vmap_init(&s.vmap, s.views);
    int n = (int)nv * 4;
    double *cur = calloc((size_t)n, sizeof(double));
    double *x = calloc((size_t)n, sizeof(double));
    for (NSUInteger i = 0; i < nv; i++) {
        NSRect r = rect_in_root(&s, s.views[i]);
        double l = NSMinX(r), h = NSMaxX(r), top = 0.0, bot = 0.0;
        down(&s, r, &top, &bot);
        cur[i * 4] = isfinite(l) ? l : 0.0;
        cur[i * 4 + 1] = isfinite(h) ? h : 0.0;
        cur[i * 4 + 2] = isfinite(top) ? top : 0.0;
        cur[i * 4 + 3] = isfinite(bot) ? bot : 0.0;
    }
    for (NSUInteger ci = 0, nc = [cons count]; ci < nc; ci++) {
        NSLayoutConstraint *c = cons[ci];
        double mult = c.multiplier, kc = c.constant;
        if (!isfinite(mult) || !isfinite(kc)) continue;
        Expr e = {{0}, {0}, 0, 0};
        attr(&s, &e, c.firstItem, c.firstAttribute, 1.0);
        if (c.secondItem) attr(&s, &e, c.secondItem, c.secondAttribute, -mult);
        e.k -= kc;
        if (!e.n) continue; /* only constants: nothing to solve */
        term(&s, e, (int)c.relation, c.priority);
    }
    for (NSUInteger i = 0; i < nv; i++) {
        NSView *v = s.views[i];
        NSSize in = effective_intrinsic(v);
        NSViewController *vc = (rootSize && i == 0) ? nil : mw_view_controller_for_view(v);
        NSSize pref = vc ? vc.preferredContentSize : NSZeroSize;
        for (int axis = 0; axis < 2; axis++) {
            double size = axis ? in.height : in.width;
            Expr w = {{-1, 1}, {(int)i * 4 + axis * 2, (int)i * 4 + axis * 2 + 1}, 2, 0};
            if (isfinite(size) && size >= 0.0) {
                w.k = -size;
                term(&s, w, NSLayoutRelationLessThanOrEqual, view_hugging(v, axis));
                term(&s, w, NSLayoutRelationGreaterThanOrEqual, view_compression(v, axis));
            }
            double psize = axis ? pref.height : pref.width;
            if (isfinite(psize) && psize > 0.0) {
                w.k = -psize;
                term(&s, w, NSLayoutRelationEqual, 400.0);
            }
            w.k = 0.0;
            term(&s, w, NSLayoutRelationGreaterThanOrEqual, NSLayoutPriorityRequired); /* no negative sizes */
        }
    }
    if (rootSize) { /* the root's top-left corner is fixed */
        for (int k = 0; k < 4; k++) {
            Expr e = {{1}, {k}, 1, -cur[k]};
            if (k == 0 || k == 2) term(&s, e, NSLayoutRelationEqual, NSLayoutPriorityRequired);
        }
        if (fitting) {
            /* NSLayoutPriorityFittingSizeCompression (50): minimize root size while satisfying constraints */
            Expr w = {{-1, 1}, {0, 1}, 2, 0}, h = {{-1, 1}, {2, 3}, 2, 0};
            term(&s, w, NSLayoutRelationEqual, 50.0);
            term(&s, h, NSLayoutRelationEqual, 50.0);
        } else {
            Expr w = {{-1, 1}, {0, 1}, 2, -(cur[1] - cur[0])}, h = {{-1, 1}, {2, 3}, 2, -(cur[3] - cur[2])};
            term(&s, w, NSLayoutRelationEqual, stayPriority);
            term(&s, h, NSLayoutRelationEqual, stayPriority);
        }
    }
    vmap_free(&s.vmap);

    double t_solve0 = prof ? CACurrentMediaTime() : 0.0;
    BOOL cache_hit = NO, owned_temp = NO;
    LayoutPlan *plan = plan_acquire((void *)root, n, s.t, s.nt, &cache_hit, &owned_temp);
    uint64_t prof_nnz = 0, prof_rounds = 0, prof_reused_comps = 0;
    uint64_t prof_comps = (uint64_t)plan->ncomps;
    plan_solve(plan, cur, s.t, x, &prof_nnz, &prof_rounds, &prof_reused_comps);
    plan_release(plan, owned_temp);

    double t_apply0 = prof ? CACurrentMediaTime() : 0.0;
    BOOL changed = NO;
    uint64_t prof_changed = 0;
    CGFloat root_sc = root.window ? root.window.backingScaleFactor : mw_scale0();
    if (!isfinite(root_sc) || root_sc <= 0.0) root_sc = 1.0;
    if (rootSize) {
        double rw = x[1] - x[0], rh = x[3] - x[2];
        *rootSize = NSMakeSize(isfinite(rw) ? fmax(0.0, round(rw * root_sc) / root_sc) : 0.0,
                               isfinite(rh) ? fmax(0.0, round(rh * root_sc) / root_sc) : 0.0);
    }
    if (applyFrames) {
        for (NSUInteger i = rootSize ? 1 : 0; i < nv; i++) {
            NSView *v = s.views[i];
            CGFloat sc = root_sc;
            #define PX(q) (round((q) * sc) / sc)
            double top = s.flipped ? x[i * 4 + 2] : -x[i * 4 + 3];
            double bottom = s.flipped ? x[i * 4 + 3] : -x[i * 4 + 2]; /* back to the root's y */
            NSRect r = NSMakeRect(PX(x[i * 4]), PX(top), PX(x[i * 4 + 1]) - PX(x[i * 4]), PX(bottom) - PX(top));
            #undef PX
            r.size.width = fmax(0.0, r.size.width);
            r.size.height = fmax(0.0, r.size.height);
            NSRect f = v.superview == root ? r : [v.superview convertRect:r fromView:root];
            NSRect vf = v.frame;
            if (fabs(f.origin.x - vf.origin.x) > 1e-3 || fabs(f.origin.y - vf.origin.y) > 1e-3 ||
                fabs(f.size.width - vf.size.width) > 1e-3 || fabs(f.size.height - vf.size.height) > 1e-3) {
                v.frame = f;
                changed = YES;
                prof_changed++;
            }
        }
    }
    if (prof) {
        double t_end = CACurrentMediaTime();
        mw_perf_layout_solver((t_solve0 - t_build0) * 1000.0,
                              (t_apply0 - t_solve0) * 1000.0,
                              (t_end - t_apply0) * 1000.0,
                              (uint64_t)n, (uint64_t)s.nt, prof_nnz,
                              prof_comps, prof_rounds, (cache_hit || prof_reused_comps > 0) ? 1 : 0, prof_changed);
    }
    free(cur); free(x); free(s.t);
    return changed;
}

NSSize mw_fitting_size(NSView *root) {
    if (!root) return NSZeroSize;
    BOOL any = NO;
    NSSize sz = NSZeroSize;
    solve_once_ex(root, &any, &sz, YES, 50.0, NO);
    if (any) return sz;
    NSSize in = effective_intrinsic(root);
    if (in.width >= 0 && in.height >= 0) return in;
    return root.frame.size;
}

void mw_solve_layout(NSView *root) {
    BOOL any = NO;
    NSWindow *w = root.window;
    BOOL sizesWindow = w && [w _mwRootView] == root && !w.isZoomed && !(w.styleMask & NSWindowStyleMaskFullScreen);
    double stayPriority = (w && !(w.styleMask & NSWindowStyleMaskResizable)) ? 50.0 : 500.0;
    for (int pass = 0; pass < 3; pass++) {
        NSSize sz = root.frame.size;
        BOOL changed = solve_once_ex(root, &any, sizesWindow ? &sz : NULL, NO, stayPriority, YES);
        if (!any) break;
        if (sizesWindow && (fabs(sz.width - root.frame.size.width) > 0.5 || fabs(sz.height - root.frame.size.height) > 0.5)) {
            /* the content needs another size: the window follows (top-left corner kept), then lay out again */
            NSRect f = w.frame, c = [w contentRectForFrameRect:f];
            c.origin.y += c.size.height - sz.height; c.size = sz;
            [w setFrame:[w frameRectForContentRect:c] display:NO];
            continue;
        }
        if (!changed) break;
    }
}
