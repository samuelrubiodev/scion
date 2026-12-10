/* thread_lifecycle.m — Host thread lifecycle, state machine, reclamation, TSD/autorelease/EBR
 * teardown ordering, ARM64 JIT reuse, and GCD worker creation failure recovery (x86_64 & arm64).
 * Prints "THREAD LIFECYCLE OK". */
#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "../../src/uibridge.h"

extern int _scion_ui_mem_stats(void *out);
extern void _scion_dispatch_debug_fail_create(int n);
extern uint64_t _scion_dispatch_debug_create_fails(void);
extern void _scion_dispatch_stats(int *threads, int *idle, int *watchdog_active, int64_t *live_objs);

struct cache_mem_stats {
    uint64_t active_tables, active_capacity, active_used, active_bytes;
    uint64_t retired_pending, retired_pending_bytes, retired_peak_bytes;
    uint64_t reclaimed_tables, reclaimed_bytes;
    uint64_t freed_tables, freed_bytes;
    uint64_t reused_tables, reused_bytes;
    uint64_t pool_tables, pool_bytes;
    uint64_t flushes, grows;
    uint64_t readers_registered, readers_total_slots, readers_active_now;
    uint32_t reclaim_mode, retention_reason;
};
extern void _scion_objc_cache_stats(struct cache_mem_stats *out);
extern void _scion_objc_cache_reclaim(void);

static _Atomic int g_fail = 0;
#define CHECK(cond, fmt, ...) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL: " fmt "\n", ##__VA_ARGS__); \
        atomic_fetch_add(&g_fail, 1); \
    } \
} while (0)

static int get_stats(MwMemStats *st) {
    memset(st, 0, sizeof *st);
    return _scion_ui_mem_stats(st);
}

/* ---- 1. GCD fault injection (must run BEFORE any GCD worker is created) ---- */
static void test_gcd_create_failure_no_inline_drain(void) {
    int th = -1;
    _scion_dispatch_stats(&th, NULL, NULL, NULL);
    CHECK(th == 0, "expected 0 GCD workers before first async work, got %d", th);

    pthread_t caller = pthread_self();
    __block _Atomic int ran_inline = 0;
    __block _Atomic int ran_count = 0;
    __block _Atomic int gate = 0;

    /* Fail enough pthread_create attempts so initial attempt + bounded retries fail cleanly */
    _scion_dispatch_debug_fail_create(8);
    dispatch_queue_t q = dispatch_queue_create("dev.scion.failtest", DISPATCH_QUEUE_SERIAL);
    dispatch_async(q, ^{
        if (pthread_equal(pthread_self(), caller)) atomic_store(&ran_inline, 1);
        /* Would deadlock if executed inline before caller sets gate = 1 */
        while (atomic_load(&gate) == 0) usleep(100);
        atomic_fetch_add(&ran_count, 1);
    });
    /* If pool_push had drained inline, we would never reach here (deadlock on gate) */
    CHECK(atomic_load(&ran_inline) == 0, "dispatch_async ran inline on caller thread");
    CHECK(atomic_load(&ran_count) == 0, "first block should still be queued while worker creation fails");
    CHECK(_scion_dispatch_debug_create_fails() >= 1, "expected recorded worker creation failure");

    /* Clear fault injection, open gate, submit a second block to trigger async recovery */
    _scion_dispatch_debug_fail_create(0);
    atomic_store(&gate, 1);
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(q, ^{
        atomic_fetch_add(&ran_count, 1);
        dispatch_semaphore_signal(done);
    });
    CHECK(dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5ll * NSEC_PER_SEC)) == 0,
          "queued work did not recover asynchronously after clearing fault injection");
    CHECK(atomic_load(&ran_count) == 2, "expected both deferred and follow-up blocks to run, got %d",
          atomic_load(&ran_count));
    CHECK(atomic_load(&ran_inline) == 0, "recovered block unexpectedly ran on caller");
}

/* ---- 2. POSIX pthread state machine, return values, and negative cases ---- */
static void *ret_normal_fn(void *arg) {
    return (void *)((uintptr_t)arg + 0x1234);
}
static void *ret_exit_fn(void *arg) {
    pthread_exit((void *)((uintptr_t)arg + 0x5678));
    return NULL;
}
struct gate_ctx {
    _Atomic int ready;
    _Atomic int go;
};
static void *gated_fn(void *arg) {
    struct gate_ctx *g = (struct gate_ctx *)arg;
    atomic_store(&g->ready, 1);
    while (atomic_load(&g->go) == 0) usleep(200);
    return (void *)(uintptr_t)0xCAFEBABEull;
}
static void *quick_exit_fn(void *arg) {
    _Atomic int *done = (_Atomic int *)arg;
    if (done) atomic_fetch_add(done, 1);
    return (void *)(uintptr_t)0xBEEFull;
}

static void test_pthread_semantics(void) {
    /* Return value via normal return */
    pthread_t t1 = NULL;
    void *res = NULL;
    CHECK(pthread_create(&t1, NULL, ret_normal_fn, (void *)(uintptr_t)0x100) == 0, "create t1 failed");
    CHECK(pthread_join(t1, &res) == 0, "join t1 failed");
    CHECK((uintptr_t)res == 0x1334, "normal return value mismatch: got %p", res);

    /* Return value via pthread_exit */
    pthread_t t2 = NULL;
    res = NULL;
    CHECK(pthread_create(&t2, NULL, ret_exit_fn, (void *)(uintptr_t)0x200) == 0, "create t2 failed");
    CHECK(pthread_join(t2, &res) == 0, "join t2 failed");
    CHECK((uintptr_t)res == 0x5878, "pthread_exit return value mismatch: got %p", res);

    /* Join after thread has already terminated (TERMINATED_JOINABLE) */
    _Atomic int exited = 0;
    pthread_t t3 = NULL;
    CHECK(pthread_create(&t3, NULL, quick_exit_fn, &exited) == 0, "create t3 failed");
    while (atomic_load(&exited) == 0) usleep(200);
    usleep(5000);
    res = NULL;
    CHECK(pthread_join(t3, &res) == 0, "join already-exited t3 failed");
    CHECK((uintptr_t)res == 0xBEEF, "already-exited return value mismatch: got %p", res);

    /* Self-join -> EDEADLK */
    int rc_self = pthread_join(pthread_self(), NULL);
    CHECK(rc_self == EDEADLK, "self-join expected EDEADLK (%d), got %d", EDEADLK, rc_self);

    /* Invalid / NULL IDs -> ESRCH */
    CHECK(pthread_join(NULL, NULL) == ESRCH, "join(NULL) expected ESRCH");
    CHECK(pthread_detach(NULL) == ESRCH, "detach(NULL) expected ESRCH");

    /* Detach running thread -> join fails, second detach fails */
    struct gate_ctx g = {0, 0};
    pthread_t t4 = NULL;
    CHECK(pthread_create(&t4, NULL, gated_fn, &g) == 0, "create t4 failed");
    while (atomic_load(&g.ready) == 0) usleep(200);
    CHECK(pthread_detach(t4) == 0, "detach running t4 failed");
    int rc_jdet = pthread_join(t4, NULL);
    CHECK(rc_jdet == EINVAL || rc_jdet == ESRCH, "join detached t4 expected EINVAL/ESRCH, got %d", rc_jdet);
    int rc_ddet = pthread_detach(t4);
    CHECK(rc_ddet == EINVAL || rc_ddet == ESRCH, "double detach t4 expected EINVAL/ESRCH, got %d", rc_ddet);
    atomic_store(&g.go, 1);

    /* Detach already-terminated joinable thread -> succeeds and reaps */
    _Atomic int ex5 = 0;
    pthread_t t5 = NULL;
    CHECK(pthread_create(&t5, NULL, quick_exit_fn, &ex5) == 0, "create t5 failed");
    while (atomic_load(&ex5) == 0) usleep(200);
    usleep(5000);
    CHECK(pthread_detach(t5) == 0, "detach terminated joinable t5 failed");
    CHECK(pthread_join(t5, NULL) == ESRCH, "join after detach-reaped t5 expected ESRCH");

    /* PTHREAD_CREATE_DETACHED attribute */
    pthread_attr_t attr;
    int ds = 0;
    CHECK(pthread_attr_init(&attr) == 0, "attr_init failed");
    CHECK(pthread_attr_setdetachstate(&attr, 99) == EINVAL, "invalid detachstate expected EINVAL");
    CHECK(pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED) == 0, "setdetachstate DETACHED failed");
    CHECK(pthread_attr_getdetachstate(&attr, &ds) == 0 && ds == PTHREAD_CREATE_DETACHED, "getdetachstate mismatch");
    struct gate_ctx g6 = {0, 0};
    pthread_t t6 = NULL;
    CHECK(pthread_create(&t6, &attr, gated_fn, &g6) == 0, "create detached t6 failed");
    pthread_attr_destroy(&attr);
    while (atomic_load(&g6.ready) == 0) usleep(200);
    int rc_j6 = pthread_join(t6, NULL);
    CHECK(rc_j6 == EINVAL || rc_j6 == ESRCH, "join PTHREAD_CREATE_DETACHED expected EINVAL/ESRCH, got %d", rc_j6);
    atomic_store(&g6.go, 1);
}

/* ---- 3. TSD destructor order + Autorelease Pool + EBR coordination ---- */
static _Atomic int g_dealloc_count = 0;
static _Atomic int g_dtor_objc_calls = 0;

@interface TLTrackedObj : NSObject
- (int)ping;
@end
@implementation TLTrackedObj
- (int)ping { return 42; }
- (void)dealloc {
    atomic_fetch_add(&g_dealloc_count, 1);
}
@end

static pthread_key_t g_objc_tsd_key;
static void objc_tsd_dtor(void *v) {
    uintptr_t round = (uintptr_t)v;
    /* Send ObjC messages and create autoreleased objects INSIDE a user TSD destructor!
     * Because EBR slot 121 runs AFTER all user/pool TSD rounds, this must stay 100% safe. */
    @autoreleasepool {
        TLTrackedObj *o = [[TLTrackedObj alloc] init];
        if ([o ping] == 42) atomic_fetch_add(&g_dtor_objc_calls, 1);
        (void)o;
    }
    /* Also leave an autoreleased object in the thread's top-level pool on round 1 */
    if (round == 1) {
        id leaked_into_thread_pool = [[TLTrackedObj alloc] init];
        (void)leaked_into_thread_pool;
        /* Re-arm key for round 2 to test multi-round TSD + EBR ordering */
        pthread_setspecific(g_objc_tsd_key, (void *)(uintptr_t)2);
    }
}

static void *tsd_ebr_worker(void *arg) {
    (void)arg;
    pthread_setspecific(g_objc_tsd_key, (void *)(uintptr_t)1);
    @autoreleasepool {
        TLTrackedObj *o = [[TLTrackedObj alloc] init];
        (void)[o ping];
    }
    return NULL;
}

static void test_tsd_autorelease_ebr_order(void) {
    CHECK(pthread_key_create(&g_objc_tsd_key, objc_tsd_dtor) == 0, "pthread_key_create failed");
    const int N = 16;
    pthread_t ts[16];
    for (int i = 0; i < N; i++) {
        CHECK(pthread_create(&ts[i], NULL, tsd_ebr_worker, NULL) == 0, "create tsd_ebr worker %d", i);
    }
    for (int i = 0; i < N; i++) {
        CHECK(pthread_join(ts[i], NULL) == 0, "join tsd_ebr worker %d", i);
    }
    /* Each thread: 1 in worker + 1 in dtor round 1 + 1 extra in round 1 + 1 in dtor round 2 = 4 objects */
    CHECK(atomic_load(&g_dtor_objc_calls) == N * 2,
          "expected %d ObjC calls in 2-round TSD dtors, got %d", N * 2, atomic_load(&g_dtor_objc_calls));
    CHECK(atomic_load(&g_dealloc_count) == N * 4,
          "autorelease/TSD object leak: expected %d deallocs, got %d", N * 4, atomic_load(&g_dealloc_count));
    pthread_key_delete(g_objc_tsd_key);
}

/* ---- 4. Lifecycle stress: 20/100/bursts + slot, handle & JIT reclamation ---- */
static void test_lifecycle_stress_and_reclamation(void) {
    MwMemStats s0, s1;
    CHECK(get_stats(&s0) == 1 && (s0.flags & MW_MEM_HAS_THREADS), "UI_MEM_STATS missing MW_MEM_HAS_THREADS");

    /* Wave A: 20 joinable threads */
    for (int i = 0; i < 20; i++) {
        pthread_t t = NULL;
        void *rv = NULL;
        CHECK(pthread_create(&t, NULL, ret_normal_fn, (void *)(uintptr_t)i) == 0, "wave A create %d", i);
        CHECK(pthread_join(t, &rv) == 0 && (uintptr_t)rv == (uintptr_t)i + 0x1234, "wave A join %d", i);
    }

    /* Wave B: 100 detached threads (50 via attr DETACHED, 50 via pthread_detach) in batches of 10 */
    _Atomic int det_done = 0;
    pthread_attr_t dattr;
    pthread_attr_init(&dattr);
    pthread_attr_setdetachstate(&dattr, PTHREAD_CREATE_DETACHED);
    for (int w = 0; w < 10; w++) {
        int target = (w + 1) * 10;
        for (int i = 0; i < 10; i++) {
            pthread_t t = NULL;
            if ((i & 1) == 0) {
                CHECK(pthread_create(&t, &dattr, quick_exit_fn, &det_done) == 0, "wave B attr create");
            } else {
                CHECK(pthread_create(&t, NULL, quick_exit_fn, &det_done) == 0, "wave B create");
                pthread_detach(t);
            }
        }
        for (int spin = 0; spin < 5000 && atomic_load(&det_done) < target; spin++) usleep(1000);
        CHECK(atomic_load(&det_done) >= target, "wave B batch %d timed out", w);
    }
    pthread_attr_destroy(&dattr);

    /* Wave C: 16 unjoined joinables -> verify thr_joinable_exited, then 8 detach + 8 join */
    _Atomic int uj_done = 0;
    pthread_t ujs[16];
    for (int i = 0; i < 16; i++) {
        CHECK(pthread_create(&ujs[i], NULL, quick_exit_fn, &uj_done) == 0, "wave C create %d", i);
    }
    for (int spin = 0; spin < 5000 && atomic_load(&uj_done) < 16; spin++) usleep(1000);
    usleep(10000);
    MwMemStats suj;
    get_stats(&suj);
    CHECK(suj.thr_joinable_exited >= 16, "expected >=16 terminated_joinable threads, got %u", suj.thr_joinable_exited);
    for (int i = 0; i < 8; i++) CHECK(pthread_detach(ujs[i]) == 0, "wave C detach %d", i);
    for (int i = 8; i < 16; i++) CHECK(pthread_join(ujs[i], NULL) == 0, "wave C join %d", i);

    /* Wave D: high-volume churn (1000 threads on x86_64, 200 on arm64 to stay fast under JIT) */
    const int waves = s0.is_arm64 ? 50 : 100;
    const int batch = s0.is_arm64 ? 4 : 10;
    for (int w = 0; w < waves; w++) {
        pthread_t ts[10];
        for (int i = 0; i < batch; i++) {
            CHECK(pthread_create(&ts[i], NULL, ret_normal_fn, (void *)(uintptr_t)(w * batch + i)) == 0, "wave D create");
        }
        for (int i = 0; i < batch; i++) {
            void *rv = NULL;
            CHECK(pthread_join(ts[i], &rv) == 0, "wave D join");
        }
    }

    /* Wait briefly for all detached threads to finish final reap */
    uint64_t expected_reaped = s0.thr_reaped_total + 20 + 100 + 16 + (uint64_t)(waves * batch);
    for (int spin = 0; spin < 200; spin++) {
        get_stats(&s1);
        if (s1.thr_reaped_total >= expected_reaped && s1.thr_detached_active <= s0.thr_detached_active) break;
        usleep(5000);
    }
    CHECK(s1.thr_reaped_total >= expected_reaped,
          "reaped count too low: got %llu expected >= %llu",
          (unsigned long long)s1.thr_reaped_total, (unsigned long long)expected_reaped);
    CHECK(s1.thr_joinable_exited == 0, "leaked terminated_joinable threads: %u", s1.thr_joinable_exited);
    CHECK(s1.thr_detached_active <= s0.thr_detached_active, "leaked active detached threads: baseline=%u after=%u", s0.thr_detached_active, s1.thr_detached_active);
    CHECK(s1.thr_slots_total <= 48, "g_threads slot table grew unboundedly: %u slots", s1.thr_slots_total);
    CHECK(s1.thr_reused_slots >= (uint64_t)(waves * batch),
          "expected slot reuse >= %d, got %llu", waves * batch, (unsigned long long)s1.thr_reused_slots);
    if (s1.flags & MW_MEM_HAS_JIT) {
        CHECK(s1.jit_created <= 32, "ARM64 JITs grew unboundedly: created=%u", s1.jit_created);
        CHECK(s1.jit_reused >= (uint64_t)(waves * batch),
              "expected ARM64 JIT reuse >= %d, got %llu", waves * batch, (unsigned long long)s1.jit_reused);
    }
    fprintf(stderr, "[thread-lifecycle] created=%llu reaped=%llu slots=%u(free=%u reused=%llu) peak_live=%u os_handles=%u->%u",
            (unsigned long long)s1.thr_created_total, (unsigned long long)s1.thr_reaped_total,
            s1.thr_slots_total, s1.thr_slots_free, (unsigned long long)s1.thr_reused_slots,
            s1.thr_peak_live, s0.thr_os_handles, s1.thr_os_handles);
    if (s1.flags & MW_MEM_HAS_JIT) {
        fprintf(stderr, " jit(created=%u spare=%u active=%u peak=%u reused=%llu)",
                s1.jit_created, s1.jit_spare, s1.jit_active, s1.jit_peak_active, (unsigned long long)s1.jit_reused);
    }
    fprintf(stderr, "\n");
}

/* ---- 5. Adversarial GCD + pthread + ObjC EBR cache flush interaction ---- */
@interface TLEbrTarget : NSObject
- (int)val;
@end
@implementation TLEbrTarget
- (int)val { return 1; }
@end
static int ebr_imp_a(id self, SEL _cmd) { (void)self; (void)_cmd; return 10; }
static int ebr_imp_b(id self, SEL _cmd) { (void)self; (void)_cmd; return 20; }

static _Atomic int g_ebr_stop = 0;
static void *ebr_short_thread(void *arg) {
    TLEbrTarget *obj = (__bridge TLEbrTarget *)arg;
    for (int i = 0; i < 50; i++) {
        int v = [obj val];
        if (v != 1 && v != 10 && v != 20) atomic_fetch_add(&g_fail, 1);
    }
    return NULL;
}

static void test_gcd_pthread_ebr_interaction(void) {
    TLEbrTarget *obj = [[TLEbrTarget alloc] init];
    Method m = class_getInstanceMethod([TLEbrTarget class], @selector(val));
    CHECK(m != NULL, "method lookup failed");

    dispatch_queue_t gq = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    dispatch_group_t grp = dispatch_group_create();
    atomic_store(&g_ebr_stop, 0);

    for (int i = 0; i < 16; i++) {
        dispatch_group_async(grp, gq, ^{
            for (int k = 0; k < 200; k++) {
                int v = [obj val];
                if (v != 1 && v != 10 && v != 20) atomic_fetch_add(&g_fail, 1);
            }
        });
    }

    /* Concurrently churn short-lived threads and flush ObjC caches */
    for (int round = 0; round < 16; round++) {
        pthread_t t = NULL;
        CHECK(pthread_create(&t, NULL, ebr_short_thread, (__bridge void *)obj) == 0, "ebr thread create");
        method_setImplementation(m, (round & 1) ? (IMP)ebr_imp_a : (IMP)ebr_imp_b);
        CHECK(pthread_join(t, NULL) == 0, "ebr thread join");
    }
    CHECK(dispatch_group_wait(grp, dispatch_time(DISPATCH_TIME_NOW, 10ll * NSEC_PER_SEC)) == 0, "ebr group timed out");

    _scion_objc_cache_reclaim();
    struct cache_mem_stats cs;
    memset(&cs, 0, sizeof cs);
    _scion_objc_cache_stats(&cs);
    CHECK(cs.retired_pending == 0, "EBR retired_pending=%llu after threads exited",
          (unsigned long long)cs.retired_pending);
    CHECK(cs.reclaimed_tables > 0, "expected EBR to reclaim flushed cache tables");
}

int main(void) {
    test_gcd_create_failure_no_inline_drain();
    test_pthread_semantics();
    test_tsd_autorelease_ebr_order();
    test_lifecycle_stress_and_reclamation();
    test_gcd_pthread_ebr_interaction();

    if (atomic_load(&g_fail)) {
        fprintf(stderr, "THREAD LIFECYCLE FAIL (%d)\n", atomic_load(&g_fail));
        return 1;
    }
    printf("THREAD LIFECYCLE OK\n");
    return 0;
}
