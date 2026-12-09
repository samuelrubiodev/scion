/* cache_reclamation.m — Independent functional, concurrency, fault-injection, and memory
 * regression suite for Objective-C method cache reclamation (both x86_64 and arm64).
 * Covers: cache hit/miss, growth, swizzling, subclass invalidation, categories, dynamic
 * resolution, dynamic classes, KVO, super/stret/fpret/variadic messaging, deterministic
 * blocked-reader pinning, post-writer drain on miss, OOM flush invalidation via empty
 * sentinel, runtime membarrier failure conservative retention, multi-reader/multi-writer
 * stress, thread churn, GCD+pthread stress, and 100/1000/10000 invalidation memory bounds. */
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

struct ScionObjcCacheStats {
    uint64_t active_tables, active_capacity, active_used, active_bytes;
    uint64_t retired_pending, retired_pending_bytes, retired_peak_bytes;
    uint64_t reclaimed_tables, reclaimed_bytes;
    uint64_t freed_tables, freed_bytes;
    uint64_t reused_tables, reused_bytes;
    uint64_t pool_tables, pool_bytes;
    uint64_t flushes, grows;
    uint64_t readers_registered, readers_total_slots, readers_active_now;
    uint64_t current_epoch, min_active_epoch;
    uint32_t reclaim_mode;
    uint32_t retention_reason;
};

extern void _scion_objc_cache_stats(struct ScionObjcCacheStats *out);
extern void _scion_objc_cache_reclaim(void);
extern void *_scion_objc_cache_debug_enter(void);
extern void _scion_objc_cache_debug_exit(void *token);
extern void _scion_objc_cache_debug_fail_membarrier(int on);
extern void _scion_objc_cache_debug_fail_alloc(int count);

static int g_fail = 0;
#define CHECK(cond, msg, ...) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL: " msg "\n", ##__VA_ARGS__); \
        g_fail++; \
    } \
} while (0)

typedef struct { double a, b, c, d; } BigRect;

@interface _CRBase : NSObject
@property (nonatomic, assign) NSInteger kvoVal;
- (int)alpha;
- (int)beta;
- (int)baseMethod;
- (BigRect)bigStruct:(double)x;
- (double)fpMethod:(double)x;
- (int)nestedDepth:(int)d;
@end

@implementation _CRBase
- (int)alpha { return 10; }
- (int)beta { return 20; }
- (int)baseMethod { return 100; }
- (BigRect)bigStruct:(double)x { BigRect r = {x, x + 1.0, x + 2.0, x + 3.0}; return r; }
- (double)fpMethod:(double)x { return x * 2.5 + 1.0; }
- (int)nestedDepth:(int)d {
    if (d <= 0) return [self alpha];
    return 1 + [self nestedDepth:d - 1];
}
@end

@interface _CRBase (ExtraCat)
- (int)catMethod;
@end
@implementation _CRBase (ExtraCat)
- (int)catMethod { return 77; }
@end

@interface _CRSub : _CRBase
- (int)callSuperBase;
@end
@implementation _CRSub
- (int)callSuperBase { return [super baseMethod] + 5; }
@end

static int dyn_inst_imp(id self, SEL _cmd) { (void)self; (void)_cmd; return 314; }
static int dyn_cls_imp(id self, SEL _cmd) { (void)self; (void)_cmd; return 628; }

@interface _CRDynResolve : NSObject
+ (int)resolvedClassVal;
- (int)resolvedInstVal;
@end
@implementation _CRDynResolve
+ (BOOL)resolveInstanceMethod:(SEL)sel {
    if (sel == @selector(resolvedInstVal)) {
        class_addMethod(self, sel, (IMP)dyn_inst_imp, "i@:");
        return YES;
    }
    return [super resolveInstanceMethod:sel];
}
+ (BOOL)resolveClassMethod:(SEL)sel {
    if (sel == @selector(resolvedClassVal)) {
        class_addMethod(object_getClass((id)self), sel, (IMP)dyn_cls_imp, "i@:");
        return YES;
    }
    return [super resolveClassMethod:sel];
}
@end

@interface _CRKvoObs : NSObject
@property (nonatomic, assign) int count;
@property (nonatomic, assign) NSInteger lastNew;
@end
@implementation _CRKvoObs
- (void)observeValueForKeyPath:(NSString *)kp ofObject:(id)obj change:(NSDictionary *)ch context:(void *)ctx {
    (void)kp; (void)obj; (void)ctx;
    self.count++;
    id nv = ch[NSKeyValueChangeNewKey];
    if ([nv isKindOfClass:[NSNumber class]]) self.lastNew = [nv integerValue];
}
@end

static int replaced_base_imp(id self, SEL _cmd) { (void)self; (void)_cmd; return 200; }
static int added_method_imp(id self, SEL _cmd) { (void)self; (void)_cmd; return 555; }
static int dyn_class_imp(id self, SEL _cmd) { (void)self; (void)_cmd; return 999; }

/* ---- 1. Functional tests ---- */
static void test_functional(void) {
    _CRBase *b = [[_CRBase alloc] init];
    _CRSub *sub = [[_CRSub alloc] init];

    /* Warm cache hit + ABI variants (normal, super, stret, fpret, variadic) */
    for (int i = 0; i < 64; i++) {
        CHECK([b alpha] == 10, "alpha baseline");
        CHECK([b beta] == 20, "beta baseline");
        CHECK([b catMethod] == 77, "category method");
        CHECK([sub baseMethod] == 100, "inherited baseMethod");
        CHECK([sub callSuperBase] == 105, "super callSuperBase");
        BigRect r = [b bigStruct:3.0];
        CHECK(r.a == 3.0 && r.d == 6.0, "stret bigStruct");
        CHECK([b fpMethod:4.0] == 11.0, "fpMethod");
    }
    NSString *fmt = [NSString stringWithFormat:@"v=%d %.1f %s", 42, 3.5, "ok"];
    CHECK([fmt isEqualToString:@"v=42 3.5 ok"], "variadic stringWithFormat");

    /* method_exchangeImplementations */
    Method ma = class_getInstanceMethod([_CRBase class], @selector(alpha));
    Method mb = class_getInstanceMethod([_CRBase class], @selector(beta));
    method_exchangeImplementations(ma, mb);
    CHECK([b alpha] == 20 && [b beta] == 10, "swizzled alpha/beta");
    CHECK([sub alpha] == 20 && [sub beta] == 10, "subclass sees swizzled alpha/beta");
    method_exchangeImplementations(ma, mb);
    CHECK([b alpha] == 10 && [b beta] == 20, "restored alpha/beta");

    /* method_setImplementation + subclass invalidation */
    Method mbase = class_getInstanceMethod([_CRBase class], @selector(baseMethod));
    IMP orig_base = method_setImplementation(mbase, (IMP)replaced_base_imp);
    CHECK([b baseMethod] == 200, "setImplementation on base");
    CHECK([sub baseMethod] == 200, "subclass sees setImplementation");
    CHECK([sub callSuperBase] == 205, "super sees setImplementation");
    method_setImplementation(mbase, orig_base);
    CHECK([sub baseMethod] == 100 && [sub callSuperBase] == 105, "restored baseMethod");

    /* class_addMethod + class_replaceMethod */
    SEL sadd = sel_registerName("_cr_added_method");
    CHECK(class_addMethod([_CRBase class], sadd, (IMP)added_method_imp, "i@:"), "class_addMethod");
    CHECK(((int (*)(id, SEL))objc_msgSend)(b, sadd) == 555, "added method call");
    IMP prev = class_replaceMethod([_CRBase class], sadd, (IMP)replaced_base_imp, "i@:");
    CHECK(prev == (IMP)added_method_imp, "class_replaceMethod returned old IMP");
    CHECK(((int (*)(id, SEL))objc_msgSend)(b, sadd) == 200, "replaced method call");

    /* Dynamic method resolution */
    _CRDynResolve *dr = [[_CRDynResolve alloc] init];
    CHECK([dr resolvedInstVal] == 314, "resolveInstanceMethod:");
    CHECK([_CRDynResolve resolvedClassVal] == 628, "resolveClassMethod:");

    /* Dynamic class pair */
    Class dynCls = objc_allocateClassPair([NSObject class], "_CRDynamicPair", 0);
    SEL sdyn = sel_registerName("_cr_dyn_val");
    class_addMethod(dynCls, sdyn, (IMP)dyn_class_imp, "i@:");
    objc_registerClassPair(dynCls);
    id dynObj = [[dynCls alloc] init];
    CHECK(((int (*)(id, SEL))objc_msgSend)(dynObj, sdyn) == 999, "dynamic class method");

    /* KVO */
    _CRKvoObs *obs = [[_CRKvoObs alloc] init];
    [b addObserver:obs forKeyPath:@"kvoVal" options:NSKeyValueObservingOptionNew context:NULL];
    b.kvoVal = 123;
    CHECK(obs.count == 1 && obs.lastNew == 123, "KVO notification fired");
    [b removeObserver:obs forKeyPath:@"kvoVal" context:NULL];
    b.kvoVal = 456;
    CHECK(obs.count == 1, "KVO stopped after removeObserver");
}

/* ---- 2. Deterministic blocked-reader pinning & post-writer drain test ---- */
typedef struct {
    _Atomic int pinned;
    _Atomic int release_now;
    _Atomic int done;
    _Atomic uintptr_t observed_mask;
    _Atomic uintptr_t pinned_ptr;
} PinCtx;

static void *pin_reader_thread(void *arg) {
    PinCtx *c = (PinCtx *)arg;
    /* Touch ObjC once so thread is active, then enter deterministic EBR pin */
    _CRBase *b = [[_CRBase alloc] init];
    (void)[b alpha];

    void *tbl = _scion_objc_cache_debug_enter();
    atomic_store_explicit(&c->pinned_ptr, (uintptr_t)tbl, memory_order_release);
    atomic_store_explicit(&c->pinned, 1, memory_order_release);

    while (!atomic_load_explicit(&c->release_now, memory_order_acquire)) {
        sched_yield();
    }

    /* Dereference pinned table AFTER concurrent invalidations: must still be valid & unpoisoned */
    size_t mask_after = tbl ? *(volatile size_t *)tbl : 0;
    atomic_store_explicit(&c->observed_mask, (uintptr_t)mask_after, memory_order_release);

    _scion_objc_cache_debug_exit(tbl);
    atomic_store_explicit(&c->done, 1, memory_order_release);
    return NULL;
}

static void test_deterministic_blocked_reader(void) {
    _scion_objc_cache_reclaim();
    struct ScionObjcCacheStats s0;
    _scion_objc_cache_stats(&s0);

    PinCtx ctx = {0};
    pthread_t th;
    CHECK(pthread_create(&th, NULL, pin_reader_thread, &ctx) == 0, "create pin reader");
    while (!atomic_load_explicit(&ctx.pinned, memory_order_acquire)) sched_yield();

    Method ma = class_getInstanceMethod([_CRBase class], @selector(alpha));
    Method mb = class_getInstanceMethod([_CRBase class], @selector(beta));

    /* Perform 200 invalidations while reader is deterministically paused inside EBR critical section */
    for (int i = 0; i < 200; i++) {
        method_exchangeImplementations(ma, mb);
    }

    struct ScionObjcCacheStats s_pinned;
    _scion_objc_cache_stats(&s_pinned);
    CHECK(s_pinned.retired_pending >= 200, "blocked reader must pin >=200 retired tables (got %llu)",
          (unsigned long long)s_pinned.retired_pending);
    CHECK(s_pinned.retention_reason == 1, "retention_reason should be active_reader (got %u)",
          s_pinned.retention_reason);
    CHECK(s_pinned.retired_peak_bytes >= 200 * s_pinned.active_bytes, "retired_peak_bytes reflects burst");

    /* Release reader and verify it read a valid (non-poisoned) table mask */
    atomic_store_explicit(&ctx.release_now, 1, memory_order_release);
    pthread_join(th, NULL);

    uintptr_t mask = atomic_load_explicit(&ctx.observed_mask, memory_order_acquire);
    CHECK(mask >= 4095 && (mask & (mask + 1)) == 0, "pinned table mask must be valid power-of-2-1 (got 0x%lx)",
          (unsigned long)mask);

    /* cache_reader_dtor on thread exit already triggers drain; verify pending == 0 */
    struct ScionObjcCacheStats s_after;
    _scion_objc_cache_stats(&s_after);
    CHECK(s_after.retired_pending == 0, "all pinned tables reclaimed after reader exit (pending=%llu)",
          (unsigned long long)s_after.retired_pending);
    CHECK(s_after.reclaimed_tables >= s0.reclaimed_tables + 200, "reclaimed_tables increased by >=200");
    CHECK(s_after.freed_tables > s0.freed_tables, "burst tables returned to allocator/OS (freed=%llu->%llu)",
          (unsigned long long)s0.freed_tables, (unsigned long long)s_after.freed_tables);
}

/* ---- 3. Multi-reader / multi-writer concurrency + GCD + nested calls ---- */
static _Atomic int g_stress_stop = 0;
static _Atomic uint64_t g_stress_calls = 0;
static _Atomic uint64_t g_stress_flushes = 0;

static void *stress_reader(void *arg) {
    (void)arg;
    @autoreleasepool {
        _CRBase *b = [[_CRBase alloc] init];
        _CRSub *sub = [[_CRSub alloc] init];
        uint64_t local = 0;
        while (local < 250000 || !atomic_load_explicit(&g_stress_stop, memory_order_relaxed)) {
            int a = [b alpha];
            int bv = [b beta];
            if ((a != 10 && a != 20) || (bv != 10 && bv != 20)) {
                __atomic_fetch_add(&g_fail, 1, __ATOMIC_SEQ_CST);
            }
            int s = [sub callSuperBase];
            if (s != 105) __atomic_fetch_add(&g_fail, 1, __ATOMIC_SEQ_CST);
            if ((local & 127) == 0) {
                int nd = [b nestedDepth:4];
                if (nd != 14 && nd != 24) __atomic_fetch_add(&g_fail, 1, __ATOMIC_SEQ_CST);
            }
            local += 3;
            if (local >= 1500000 && atomic_load_explicit(&g_stress_stop, memory_order_relaxed)) break;
        }
        atomic_fetch_add_explicit(&g_stress_calls, local, memory_order_relaxed);
    }
    return NULL;
}

static void *stress_writer(void *arg) {
    (void)arg;
    Method ma = class_getInstanceMethod([_CRBase class], @selector(alpha));
    Method mb = class_getInstanceMethod([_CRBase class], @selector(beta));
    for (int i = 0; i < 400; i++) {
        method_exchangeImplementations(ma, mb);
        atomic_fetch_add_explicit(&g_stress_flushes, 1, memory_order_relaxed);
        if ((i & 15) == 0) sched_yield();
    }
    return NULL;
}

static void *churn_thread(void *arg) {
    int idx = (int)(intptr_t)arg;
    @autoreleasepool {
        _CRBase *b = [[_CRBase alloc] init];
        for (int i = 0; i < 200; i++) {
            int v = [b alpha];
            if (v != 10 && v != 20) __atomic_fetch_add(&g_fail, 1, __ATOMIC_SEQ_CST);
        }
        if ((idx & 3) == 0) {
            Method ma = class_getInstanceMethod([_CRBase class], @selector(alpha));
            Method mb = class_getInstanceMethod([_CRBase class], @selector(beta));
            method_exchangeImplementations(ma, mb);
            method_exchangeImplementations(ma, mb);
        }
    }
    return NULL;
}

static void test_concurrency_and_gcd(void) {
    atomic_store(&g_stress_stop, 0);
    atomic_store(&g_stress_calls, 0);
    atomic_store(&g_stress_flushes, 0);

    pthread_t readers[4], writers[2];
    for (int i = 0; i < 4; i++)
        CHECK(pthread_create(&readers[i], NULL, stress_reader, (void *)(intptr_t)i) == 0, "create reader %d", i);
    for (int i = 0; i < 2; i++)
        CHECK(pthread_create(&writers[i], NULL, stress_writer, (void *)(intptr_t)i) == 0, "create writer %d", i);

    /* Combined GCD concurrent blocks during active pthread swizzling */
    dispatch_group_t grp = dispatch_group_create();
    dispatch_queue_t q = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    for (int i = 0; i < 16; i++) {
        dispatch_group_async(grp, q, ^{
            @autoreleasepool {
                _CRBase *b = [[_CRBase alloc] init];
                for (int k = 0; k < 2000; k++) {
                    int v = [b alpha];
                    if (v != 10 && v != 20) __atomic_fetch_add(&g_fail, 1, __ATOMIC_SEQ_CST);
                }
            }
        });
    }

    for (int i = 0; i < 2; i++) pthread_join(writers[i], NULL);
    dispatch_group_wait(grp, DISPATCH_TIME_FOREVER);
    atomic_store_explicit(&g_stress_stop, 1, memory_order_release);
    for (int i = 0; i < 4; i++) pthread_join(readers[i], NULL);

    _CRBase *chk = [[_CRBase alloc] init];
    if ([chk alpha] != 10) {
        method_exchangeImplementations(class_getInstanceMethod([_CRBase class], @selector(alpha)),
                                       class_getInstanceMethod([_CRBase class], @selector(beta)));
    }
    CHECK([chk alpha] == 10 && [chk beta] == 20, "alpha/beta valid after concurrent stress");
    CHECK(atomic_load(&g_stress_calls) >= 1000000, "stress readers executed >=1M calls (got %llu)",
          (unsigned long long)atomic_load(&g_stress_calls));

    /* Thread creation/exit churn: verify reader slots are reused, not leaked */
    struct ScionObjcCacheStats sb;
    _scion_objc_cache_stats(&sb);
    for (int round = 0; round < 32; round++) {
        pthread_t t;
        CHECK(pthread_create(&t, NULL, churn_thread, (void *)(intptr_t)round) == 0, "churn create %d", round);
        pthread_join(t, NULL);
    }
    _scion_objc_cache_reclaim();
    struct ScionObjcCacheStats sa;
    _scion_objc_cache_stats(&sa);
    CHECK(sa.retired_pending == 0, "no pending retired tables after churn (pending=%llu)",
          (unsigned long long)sa.retired_pending);
    CHECK(sa.readers_total_slots <= sb.readers_total_slots + 4,
          "reader slots reused across 32 sequential threads (before=%llu after=%llu)",
          (unsigned long long)sb.readers_total_slots, (unsigned long long)sa.readers_total_slots);
}

/* ---- 4. Memory tests: 100 / 1000 / 10000 invalidations + table expansion ---- */
static void run_invalidation_seq(int count) {
    Method ma = class_getInstanceMethod([_CRBase class], @selector(alpha));
    Method mb = class_getInstanceMethod([_CRBase class], @selector(beta));
    struct ScionObjcCacheStats s0, s1;
    _scion_objc_cache_reclaim();
    _scion_objc_cache_stats(&s0);

    for (int i = 0; i < count; i++) {
        method_exchangeImplementations(ma, mb);
    }
    _scion_objc_cache_reclaim();
    _scion_objc_cache_stats(&s1);

    CHECK(s1.flushes >= s0.flushes + (uint64_t)count, "seq %d flushes recorded", count);
    CHECK(s1.retired_pending == 0, "seq %d zero pending retired tables (got %llu)",
          count, (unsigned long long)s1.retired_pending);
    CHECK(s1.reclaimed_tables >= s0.reclaimed_tables + (uint64_t)count,
          "seq %d all %d retired tables reclaimed (delta=%llu)",
          count, count, (unsigned long long)(s1.reclaimed_tables - s0.reclaimed_tables));
    CHECK(s1.pool_tables <= 1, "seq %d reuse pool bounded to <=1 table (got %llu)",
          count, (unsigned long long)s1.pool_tables);
}

static void test_memory_and_growth(void) {
    run_invalidation_seq(100);
    run_invalidation_seq(1000);
    run_invalidation_seq(10000);

    /* Force cache expansion (> 75% of 4096 = 3072 entries) via dynamic classes & selectors */
    struct ScionObjcCacheStats sg0;
    _scion_objc_cache_stats(&sg0);
    size_t target_entries = (size_t)((sg0.active_capacity * 3) / 4) + 128;
    const int ncls = 32;
    int nsels = (int)(target_entries / ncls) + 4;
    Class dyn[32];
    id inst[32];
    SEL *sels = (SEL *)malloc((size_t)nsels * sizeof(SEL));
    for (int s = 0; s < nsels; s++) {
        char *sname = (char *)malloc(32);
        snprintf(sname, 32, "_cr_grow_sel_%d", s);
        sels[s] = sel_registerName(sname); /* sel_registerName interns the pointer; keep alive */
    }
    for (int c = 0; c < ncls; c++) {
        char cname[32];
        snprintf(cname, sizeof cname, "_CRGrowCls_%d", c);
        dyn[c] = objc_allocateClassPair([NSObject class], cname, 0);
        for (int s = 0; s < nsels; s++) {
            class_addMethod(dyn[c], sels[s], (IMP)dyn_class_imp, "i@:");
        }
        objc_registerClassPair(dyn[c]);
        inst[c] = [[dyn[c] alloc] init];
    }
    for (int c = 0; c < ncls; c++) {
        for (int s = 0; s < nsels; s++) {
            int v = ((int (*)(id, SEL))objc_msgSend)(inst[c], sels[s]);
            if (v != 999) { __atomic_fetch_add(&g_fail, 1, __ATOMIC_SEQ_CST); break; }
        }
    }
    free(sels);

    _scion_objc_cache_reclaim();
    struct ScionObjcCacheStats sg1;
    _scion_objc_cache_stats(&sg1);
    CHECK(sg1.grows > sg0.grows, "cache expansion triggered (grows %llu -> %llu, cap %llu -> %llu)",
          (unsigned long long)sg0.grows, (unsigned long long)sg1.grows,
          (unsigned long long)sg0.active_capacity, (unsigned long long)sg1.active_capacity);
    CHECK(sg1.active_capacity >= sg0.active_capacity * 2, "active capacity doubled on grow");
    CHECK(sg1.retired_pending == 0, "old table from expansion reclaimed (pending=%llu)",
          (unsigned long long)sg1.retired_pending);

    printf("cache_stats: mode=%u cap=%llu used=%llu flushes=%llu grows=%llu reclaimed=%llu freed=%llu reused=%llu pending=%llu\n",
           sg1.reclaim_mode,
           (unsigned long long)sg1.active_capacity,
           (unsigned long long)sg1.active_used,
           (unsigned long long)sg1.flushes,
           (unsigned long long)sg1.grows,
           (unsigned long long)sg1.reclaimed_tables,
           (unsigned long long)sg1.freed_tables,
           (unsigned long long)sg1.reused_tables,
           (unsigned long long)sg1.retired_pending);
}

/* ---- 5. Fault injection: OOM during cache_flush must never leave stale IMPs ---- */
static void test_alloc_failure_invalidation(void) {
    _CRBase *b = [[_CRBase alloc] init];
    Method ma = class_getInstanceMethod([_CRBase class], @selector(alpha));
    Method mb = class_getInstanceMethod([_CRBase class], @selector(beta));

    /* Warm cache with alpha=10, beta=20 */
    CHECK([b alpha] == 10 && [b beta] == 20, "oom pre-warm alpha/beta");

    struct ScionObjcCacheStats s0;
    _scion_objc_cache_stats(&s0);

    /* Fail next 3 table allocations: 1 for flush + 2 for subsequent cache_fill attempts */
    _scion_objc_cache_debug_fail_alloc(3);
    method_exchangeImplementations(ma, mb);

    struct ScionObjcCacheStats s_oom;
    _scion_objc_cache_stats(&s_oom);
    CHECK(s_oom.active_tables == 0 && s_oom.active_capacity == 0,
          "oom flush must switch to static empty sentinel (active=%llu cap=%llu)",
          (unsigned long long)s_oom.active_tables, (unsigned long long)s_oom.active_capacity);
    CHECK(s_oom.retired_pending == 0, "old table retired and freed even during OOM flush (pending=%llu)",
          (unsigned long long)s_oom.retired_pending);
    CHECK(s_oom.reclaimed_tables >= s0.reclaimed_tables + 1, "old table reclaimed during OOM flush");

    /* Calls during ongoing OOM must immediately observe swapped IMPs (never stale) */
    CHECK([b alpha] == 20, "oom call 1 sees swapped alpha=20");
    CHECK([b beta] == 10, "oom call 2 sees swapped beta=10");

    /* 3rd failure consumed above; next miss recovers a real cache table automatically */
    CHECK([b alpha] == 20, "post-oom call recovers cache");
    struct ScionObjcCacheStats s_rec;
    _scion_objc_cache_stats(&s_rec);
    CHECK(s_rec.active_tables == 1 && s_rec.active_capacity >= 4096,
          "cache recovered after OOM cleared (active=%llu cap=%llu)",
          (unsigned long long)s_rec.active_tables, (unsigned long long)s_rec.active_capacity);

    /* Restore canonical alpha/beta */
    method_exchangeImplementations(ma, mb);
    CHECK([b alpha] == 10 && [b beta] == 20, "oom test restored alpha/beta");
}

/* ---- 6. Non-flaky real objc_msgSend microbenchmark telemetry ---- */
static void test_msgsend_benchmark(void) {
    _CRBase *b = [[_CRBase alloc] init];
    for (int i = 0; i < 1000; i++) (void)[b alpha]; /* warm */
    struct ScionObjcCacheStats s;
    _scion_objc_cache_stats(&s);

    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    int acc = 0;
    const int N = 2000000;
    for (int i = 0; i < N; i++) {
        acc += [b alpha];
    }
    clock_gettime(CLOCK_MONOTONIC, &t1);
    CHECK(acc == N * 10, "benchmark accumulator exact");
    double ns = (double)(t1.tv_sec - t0.tv_sec) * 1e9 + (double)(t1.tv_nsec - t0.tv_nsec);
    printf("msgsend_bench: mode=%u calls=%d ns_per_call=%.2f\n", s.reclaim_mode, N, ns / (double)N);
}

/* ---- 7. Fault injection: runtime membarrier failure after asymmetric mode (MUST RUN LAST) ---- */
static void test_membarrier_failure_transition(void) {
    struct ScionObjcCacheStats s0;
    _scion_objc_cache_stats(&s0);
    if (s0.reclaim_mode != 1) {
        printf("membarrier_fault_test: skipped (started in mode=%u)\n", s0.reclaim_mode);
        return;
    }

    PinCtx ctx = {0};
    pthread_t th;
    CHECK(pthread_create(&th, NULL, pin_reader_thread, &ctx) == 0, "create pre-transition reader");
    while (!atomic_load_explicit(&ctx.pinned, memory_order_acquire)) sched_yield();

    Method ma = class_getInstanceMethod([_CRBase class], @selector(alpha));
    Method mb = class_getInstanceMethod([_CRBase class], @selector(beta));

    /* Inject runtime membarrier(0) failure while asymmetric reader is in flight */
    _scion_objc_cache_debug_fail_membarrier(1);
    method_exchangeImplementations(ma, mb);

    struct ScionObjcCacheStats s_fail;
    _scion_objc_cache_stats(&s_fail);
    CHECK(s_fail.reclaim_mode == 2, "runtime membarrier failure switches future readers to fence mode (got %u)",
          s_fail.reclaim_mode);
    CHECK(s_fail.retention_reason == 2, "retention_reason is barrier_unavailable (got %u)",
          s_fail.retention_reason);
    CHECK(s_fail.retired_pending >= 1, "retired table conservatively retained on barrier failure (pending=%llu)",
          (unsigned long long)s_fail.retired_pending);

    /* Release pre-transition reader and join (runs cache_reader_dtor) */
    atomic_store_explicit(&ctx.release_now, 1, memory_order_release);
    pthread_join(th, NULL);
    uintptr_t mask = atomic_load_explicit(&ctx.observed_mask, memory_order_acquire);
    CHECK(mask >= 4095 && (mask & (mask + 1)) == 0,
          "pre-transition reader safely dereferenced table (mask=0x%lx)", (unsigned long)mask);

    /* Perform 5 more flushes + explicit reclaim: sticky latch must prevent ANY premature reclamation */
    uint64_t reclaimed_at_fail = s_fail.reclaimed_tables;
    for (int i = 0; i < 5; i++) {
        method_exchangeImplementations(ma, mb);
    }
    _scion_objc_cache_reclaim();

    struct ScionObjcCacheStats s_post;
    _scion_objc_cache_stats(&s_post);
    CHECK(s_post.reclaimed_tables == reclaimed_at_fail,
          "no tables prematurely reclaimed after runtime membarrier failure (before=%llu after=%llu)",
          (unsigned long long)reclaimed_at_fail, (unsigned long long)s_post.reclaimed_tables);
    CHECK(s_post.retired_pending >= 6,
          "all 6 post-failure tables conservatively retained (pending=%llu)",
          (unsigned long long)s_post.retired_pending);
    CHECK(s_post.retention_reason == 2, "retention_reason remains barrier_unavailable (got %u)",
          s_post.retention_reason);

    _scion_objc_cache_debug_fail_membarrier(0);
    printf("membarrier_fault_test: OK (retained=%llu mode=%u reason=%u)\n",
           (unsigned long long)s_post.retired_pending, s_post.reclaim_mode, s_post.retention_reason);
}

int main(void) {
    @autoreleasepool {
        test_functional();
        test_deterministic_blocked_reader();
        test_concurrency_and_gcd();
        test_memory_and_growth();
        test_alloc_failure_invalidation();
        test_msgsend_benchmark();
        test_membarrier_failure_transition();
    }
    if (g_fail == 0) {
        printf("CACHE RECLAMATION OK\n");
        return 0;
    }
    fprintf(stderr, "CACHE RECLAMATION FAILED: %d failures\n", g_fail);
    return 1;
}
