/* autolayout_bench.m — Deterministic, general-purpose Auto Layout solver benchmark.
 * Measures cold, hot, no-op, constant change, add/remove constraint, root resize,
 * dynamic intrinsicContentSize, priority change, and embedded NSViewController
 * preferredContentSize across small (10/20), medium (40/60/70/100), and large (200/500)
 * view hierarchies. Prints "[bench]" lines and "AUTOLAYOUT BENCH OK". */
#import <AppKit/AppKit.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>

struct ScionObjcMemStats {
    uint64_t obj_alloc, obj_dealloc;
    int64_t obj_live;
    uint64_t rc_live, rc_cap, rc_bytes;
    uint64_t assoc_live, assoc_cap, assoc_bytes;
    uint64_t weak_live, weak_cap, weak_bytes;
    uint64_t synclock_count;
    uint64_t pool_pushes, pool_pops, pool_drained, pool_cur_depth, pool_max_depth, pool_buf_bytes;
};
extern void _scion_objc_mem_tracking_set(int on);
extern void _scion_objc_mem_stats(struct ScionObjcMemStats *out);

@interface BenchIntrinsicView : NSView {
@public
    NSSize _intr;
}
@end
@implementation BenchIntrinsicView
- (instancetype)initWithIntrinsic:(NSSize)s {
    if ((self = [super initWithFrame:NSZeroRect])) {
        _intr = s;
        self.translatesAutoresizingMaskIntoConstraints = NO;
    }
    return self;
}
- (NSSize)intrinsicContentSize { return _intr; }
@end

@interface BenchChildVC : NSViewController {
@public
    int willLayoutCount, didLayoutCount;
}
@end
@implementation BenchChildVC
- (void)loadView {
    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 120, 80)];
    v.translatesAutoresizingMaskIntoConstraints = NO;
    self.view = v;
}
- (void)viewWillLayout { willLayoutCount++; }
- (void)viewDidLayout { didLayoutCount++; }
@end

static int cmp_double(const void *a, const void *b) {
    double da = *(const double *)a, db = *(const double *)b;
    return (da > db) - (da < db);
}

static double pct(const double *sorted, int n, double p) {
    if (n <= 0) return 0.0;
    double idx = p * (double)(n - 1);
    int lo = (int)idx;
    int hi = lo + 1 < n ? lo + 1 : lo;
    double f = idx - (double)lo;
    return sorted[lo] * (1.0 - f) + sorted[hi] * f;
}

static long current_rss_kb(void) {
    struct rusage ru;
    memset(&ru, 0, sizeof(ru));
    if (getrusage(RUSAGE_SELF, &ru) == 0) return ru.ru_maxrss;
    return 0;
}

typedef struct {
    NSView *root;
    NSMutableArray<BenchIntrinsicView *> *views;
    NSLayoutConstraint *mutConst;
    NSLayoutConstraint *mutPrio;
    BenchIntrinsicView *mutIntr;
} BenchHierarchy;

static BenchHierarchy build_hierarchy(int nviews, BOOL coupled) {
    BenchHierarchy h = {0};
    h.root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 640, 480)];
    h.views = [NSMutableArray arrayWithCapacity:(NSUInteger)nviews];
    int cols = 4;
    for (int i = 0; i < nviews; i++) {
        double iw = 70.0 + (double)((i * 17) % 50);
        double ih = 20.0 + (double)((i * 11) % 16);
        BenchIntrinsicView *v = [[BenchIntrinsicView alloc] initWithIntrinsic:NSMakeSize(iw, ih)];
        [h.root addSubview:v];
        [h.views addObject:v];
    }
    NSMutableArray<NSLayoutConstraint *> *cons = [NSMutableArray arrayWithCapacity:(NSUInteger)(nviews * 3)];
    for (int i = 0; i < nviews; i++) {
        int row = i / cols, col = i % cols;
        BenchIntrinsicView *v = h.views[(NSUInteger)i];
        if (col == 0) {
            NSLayoutConstraint *c = [v.leadingAnchor constraintEqualToAnchor:h.root.leadingAnchor constant:12.0];
            if (i == 0) h.mutConst = c;
            [cons addObject:c];
        } else {
            BenchIntrinsicView *prev = h.views[(NSUInteger)(i - 1)];
            [cons addObject:[v.leadingAnchor constraintEqualToAnchor:prev.trailingAnchor constant:8.0]];
        }
        if (col == cols - 1 || i == nviews - 1) {
            NSLayoutConstraint *c = [v.trailingAnchor constraintLessThanOrEqualToAnchor:h.root.trailingAnchor constant:-12.0];
            if (!h.mutPrio) { c.priority = NSLayoutPriorityDefaultHigh; h.mutPrio = c; }
            [cons addObject:c];
        }
        if (row == 0) {
            [cons addObject:[v.topAnchor constraintEqualToAnchor:h.root.topAnchor constant:12.0]];
        } else {
            BenchIntrinsicView *above = h.views[(NSUInteger)(i - cols)];
            [cons addObject:[v.topAnchor constraintEqualToAnchor:above.bottomAnchor constant:8.0]];
        }
        if (i + cols >= nviews) {
            [cons addObject:[v.bottomAnchor constraintLessThanOrEqualToAnchor:h.root.bottomAnchor constant:-12.0]];
        }
        if (coupled && (i % 10 == 0)) {
            NSLayoutConstraint *ar = [v.heightAnchor constraintEqualToAnchor:v.widthAnchor multiplier:0.4];
            ar.priority = NSLayoutPriorityDefaultHigh;
            [cons addObject:ar];
        }
    }
    h.mutIntr = h.views[(NSUInteger)(nviews / 2)];
    [NSLayoutConstraint activateConstraints:cons];
    return h;
}

static void report_samples(const char *arch, int nv, const char *scen, double *samples, int n, uint64_t alloc_delta) {
    qsort(samples, (size_t)n, sizeof(double), cmp_double);
    double med = pct(samples, n, 0.50);
    double p95 = pct(samples, n, 0.95);
    double p99 = pct(samples, n, 0.99);
    double mx  = samples[n - 1];
    double alloc_per_op = n > 0 ? (double)alloc_delta / (double)n : 0.0;
    printf("[bench] arch=%s views=%d scen=%s n=%d med=%.3fms p95=%.3fms p99=%.3fms max=%.3fms allocs=%.1f rss_kb=%ld\n",
           arch, nv, scen, n, med, p95, p99, mx, alloc_per_op, current_rss_kb());
}

static double bench_size(const char *arch, int nv, BOOL coupled, int reps) {
    double *samples = calloc((size_t)reps, sizeof(double));
    struct ScionObjcMemStats m0, m1;

    /* 1. cold */
    _scion_objc_mem_stats(&m0);
    for (int r = 0; r < reps; r++) {
        @autoreleasepool {
            BenchHierarchy h = build_hierarchy(nv, coupled);
            double t0 = CACurrentMediaTime();
            [h.root layoutSubtreeIfNeeded];
            samples[r] = (CACurrentMediaTime() - t0) * 1000.0;
        }
    }
    _scion_objc_mem_stats(&m1);
    report_samples(arch, nv, coupled ? "cold_cpl" : "cold", samples, reps, m1.obj_alloc - m0.obj_alloc);
    double cold_med = pct(samples, reps, 0.50);

    @autoreleasepool {
        BenchHierarchy h = build_hierarchy(nv, coupled);
        [h.root layoutSubtreeIfNeeded];

        /* 2. noop */
        _scion_objc_mem_stats(&m0);
        for (int r = 0; r < reps; r++) {
            double t0 = CACurrentMediaTime();
            [h.root layoutSubtreeIfNeeded];
            samples[r] = (CACurrentMediaTime() - t0) * 1000.0;
        }
        _scion_objc_mem_stats(&m1);
        report_samples(arch, nv, coupled ? "noop_cpl" : "noop", samples, reps, m1.obj_alloc - m0.obj_alloc);

        /* 3. hot */
        _scion_objc_mem_stats(&m0);
        for (int r = 0; r < reps; r++) {
            @autoreleasepool {
                h.root.needsLayout = YES;
                double t0 = CACurrentMediaTime();
                [h.root layoutSubtreeIfNeeded];
                samples[r] = (CACurrentMediaTime() - t0) * 1000.0;
            }
        }
        _scion_objc_mem_stats(&m1);
        report_samples(arch, nv, coupled ? "hot_cpl" : "hot", samples, reps, m1.obj_alloc - m0.obj_alloc);

        /* 4. const_change */
        _scion_objc_mem_stats(&m0);
        for (int r = 0; r < reps; r++) {
            @autoreleasepool {
                h.mutConst.constant = (r & 1) ? 20.0 : 12.0;
                double t0 = CACurrentMediaTime();
                [h.root layoutSubtreeIfNeeded];
                samples[r] = (CACurrentMediaTime() - t0) * 1000.0;
            }
        }
        _scion_objc_mem_stats(&m1);
        report_samples(arch, nv, coupled ? "const_cpl" : "const", samples, reps, m1.obj_alloc - m0.obj_alloc);

        /* 5. add_remove */
        _scion_objc_mem_stats(&m0);
        for (int r = 0; r < reps; r++) {
            @autoreleasepool {
                NSLayoutConstraint *tmp = [h.mutIntr.widthAnchor constraintGreaterThanOrEqualToConstant:140.0];
                tmp.active = YES;
                double t0 = CACurrentMediaTime();
                [h.root layoutSubtreeIfNeeded];
                samples[r] = (CACurrentMediaTime() - t0) * 1000.0;
                tmp.active = NO;
            }
        }
        _scion_objc_mem_stats(&m1);
        report_samples(arch, nv, coupled ? "addrem_cpl" : "addrem", samples, reps, m1.obj_alloc - m0.obj_alloc);

        /* 6. resize */
        _scion_objc_mem_stats(&m0);
        for (int r = 0; r < reps; r++) {
            @autoreleasepool {
                CGFloat w = (r & 1) ? 720.0 : 640.0;
                [h.root setFrameSize:NSMakeSize(w, 480.0)];
                double t0 = CACurrentMediaTime();
                [h.root layoutSubtreeIfNeeded];
                samples[r] = (CACurrentMediaTime() - t0) * 1000.0;
            }
        }
        _scion_objc_mem_stats(&m1);
        report_samples(arch, nv, coupled ? "resize_cpl" : "resize", samples, reps, m1.obj_alloc - m0.obj_alloc);

        /* 7. intrinsic_change */
        _scion_objc_mem_stats(&m0);
        for (int r = 0; r < reps; r++) {
            @autoreleasepool {
                h.mutIntr->_intr = (r & 1) ? NSMakeSize(130.0, 28.0) : NSMakeSize(90.0, 22.0);
                [h.mutIntr invalidateIntrinsicContentSize];
                double t0 = CACurrentMediaTime();
                [h.root layoutSubtreeIfNeeded];
                samples[r] = (CACurrentMediaTime() - t0) * 1000.0;
            }
        }
        _scion_objc_mem_stats(&m1);
        report_samples(arch, nv, coupled ? "intr_cpl" : "intr", samples, reps, m1.obj_alloc - m0.obj_alloc);

        /* 8. priority_change */
        _scion_objc_mem_stats(&m0);
        for (int r = 0; r < reps; r++) {
            @autoreleasepool {
                h.mutPrio.priority = (r & 1) ? 600.0f : 750.0f;
                double t0 = CACurrentMediaTime();
                [h.root layoutSubtreeIfNeeded];
                samples[r] = (CACurrentMediaTime() - t0) * 1000.0;
            }
        }
        _scion_objc_mem_stats(&m1);
        report_samples(arch, nv, coupled ? "prio_cpl" : "prio", samples, reps, m1.obj_alloc - m0.obj_alloc);
    }

    free(samples);
    return cold_med;
}

static void bench_vc_preferred(const char *arch, int reps) {
    double *samples = calloc((size_t)reps, sizeof(double));
    struct ScionObjcMemStats m0, m1;
    @autoreleasepool {
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 120)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
        NSView *root = w.contentView;
        BenchChildVC *vc = [[BenchChildVC alloc] init];
        [root addSubview:vc.view];
        [NSLayoutConstraint activateConstraints:@[
            [vc.view.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
            [vc.view.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
            [vc.view.topAnchor constraintEqualToAnchor:root.topAnchor],
            [vc.view.bottomAnchor constraintEqualToAnchor:root.bottomAnchor]
        ]];
        _scion_objc_mem_stats(&m0);
        for (int r = 0; r < reps; r++) {
            @autoreleasepool {
                NSSize s = (r % 3 == 0) ? NSMakeSize(220, 140) : (r % 3 == 1 ? NSMakeSize(460, 320) : NSMakeSize(240, 160));
                vc.preferredContentSize = s;
                double t0 = CACurrentMediaTime();
                [root layoutSubtreeIfNeeded];
                samples[r] = (CACurrentMediaTime() - t0) * 1000.0;
            }
        }
        _scion_objc_mem_stats(&m1);
        report_samples(arch, 1, "vc_pref", samples, reps, m1.obj_alloc - m0.obj_alloc);
        printf("[bench] arch=%s vc_willLayout=%d vc_didLayout=%d\n", arch, vc->willLayoutCount, vc->didLayoutCount);
    }
    free(samples);
}

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
#if defined(__aarch64__)
    const char *arch = "arm64";
#else
    const char *arch = "x86_64";
#endif
    @autoreleasepool {
        [NSApplication sharedApplication];
        _scion_objc_mem_tracking_set(1);

        const int sizes[] = {10, 20, 40, 60, 70, 100, 200};
        const int reps[]  = {15, 15,  9,  7,  5,   5,   3};
        double med200 = 999.0;
        for (int i = 0; i < 7; i++) {
            double m = bench_size(arch, sizes[i], NO, reps[i]);
            if (sizes[i] == 200) med200 = m;
        }
        /* Coupled X/Y representative medium hierarchy (60 views) */
        bench_size(arch, 60, YES, 7);
        /* 500 views when solver is fast enough to avoid CI timeout on dense O(n^3) baseline */
        if (med200 < 30.0) {
            bench_size(arch, 500, NO, 3);
        } else {
            printf("[bench] arch=%s views=500 scen=skipped reason=baseline_200_too_slow(%.2fms)\n", arch, med200);
        }
        bench_vc_preferred(arch, 15);
        _scion_objc_mem_tracking_set(0);
    }
    printf("AUTOLAYOUT BENCH OK\n");
    return 0;
}
