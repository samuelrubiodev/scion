/* mt_atomics.m — Multithreaded C11 atomics, ObjC retain/release/weak/assoc/@synchronized,
 * and GCD lazy-watchdog overcommit regression test (both x86_64 and arm64). */
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <unistd.h>

static int g_fail = 0;
#define CHECK(cond, msg, ...) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL: " msg "\n", ##__VA_ARGS__); \
        g_fail++; \
    } \
} while (0)

/* ---- 1. C11 atomics (fetch_add, CAS loop, exchange, release/acquire handoff) ---- */
static _Atomic uint64_t g_add_sum = 0;
static _Atomic uint64_t g_cas_sum = 0;
static _Atomic uint64_t g_xchg_sum = 0;
static _Atomic uint32_t g_handoff_flag = 0;
static uint64_t g_handoff_payload = 0;

static void *c11_worker(void *arg) {
    (void)arg;
    for (int i = 0; i < 25000; i++) {
        atomic_fetch_add_explicit(&g_add_sum, 1, memory_order_acq_rel);

        uint64_t exp = atomic_load_explicit(&g_cas_sum, memory_order_relaxed);
        while (!atomic_compare_exchange_weak_explicit(&g_cas_sum, &exp, exp + 1,
                                                      memory_order_acq_rel, memory_order_relaxed)) {
        }

        uint64_t prev = atomic_exchange_explicit(&g_xchg_sum, 1, memory_order_acq_rel);
        atomic_fetch_add_explicit(&g_add_sum, prev ? 0 : 0, memory_order_relaxed);
    }
    return NULL;
}

static void *handoff_producer(void *arg) {
    (void)arg;
    g_handoff_payload = 0xCAFEBABE12345678ull;
    atomic_store_explicit(&g_handoff_flag, 1, memory_order_release);
    return NULL;
}

static void test_c11_atomics(void) {
    pthread_t th[4];
    for (int i = 0; i < 4; i++) {
        CHECK(pthread_create(&th[i], NULL, c11_worker, NULL) == 0, "pthread_create c11 %d", i);
    }
    for (int i = 0; i < 4; i++) pthread_join(th[i], NULL);

    uint64_t add_v = atomic_load(&g_add_sum);
    uint64_t cas_v = atomic_load(&g_cas_sum);
    uint64_t xchg_v = atomic_load(&g_xchg_sum);
    CHECK(add_v == 100000, "c11 fetch_add expected 100000 got %llu", (unsigned long long)add_v);
    CHECK(cas_v == 100000, "c11 cas expected 100000 got %llu", (unsigned long long)cas_v);
    CHECK(xchg_v == 1, "c11 exchange expected 1 got %llu", (unsigned long long)xchg_v);

    pthread_t prod;
    CHECK(pthread_create(&prod, NULL, handoff_producer, NULL) == 0, "pthread_create handoff");
    while (atomic_load_explicit(&g_handoff_flag, memory_order_acquire) == 0) {
        sched_yield();
    }
    CHECK(g_handoff_payload == 0xCAFEBABE12345678ull, "c11 release/acquire payload mismatch");
    pthread_join(prod, NULL);
}

/* ---- 2. Multithreaded ObjC retain/release, weak, associated objects, @synchronized ---- */
@interface _MTTarget : NSObject
@property (nonatomic, assign) NSInteger tag;
@end
@implementation _MTTarget
@end

static const char kAssocKeys[4] = {1, 2, 3, 4};

typedef struct {
    int tid;
    __unsafe_unretained _MTTarget *shared;
    __unsafe_unretained NSObject *syncObj;
    int64_t *syncCounter;
} ObjCWorkerCtx;

static void *objc_worker(void *arg) {
    ObjCWorkerCtx *c = (ObjCWorkerCtx *)arg;
    @autoreleasepool {
        for (int i = 0; i < 4000; i++) {
            @autoreleasepool {
                /* Concurrent retain/release on shared object */
                _MTTarget *localRef = c->shared;
                (void)localRef.tag;

                /* Short-lived object + weak zeroing */
                __weak _MTTarget *w = nil;
                @autoreleasepool {
                    _MTTarget *tmp = [[_MTTarget alloc] init];
                    tmp.tag = c->tid * 10000 + i;
                    w = tmp;
                    _MTTarget *strong = w;
                    if (!strong || strong.tag != c->tid * 10000 + i) {
                        __atomic_fetch_add(&g_fail, 1, __ATOMIC_SEQ_CST);
                    }
                    strong = nil;
                    tmp = nil;
                }
                if (w != nil) {
                    __atomic_fetch_add(&g_fail, 1, __ATOMIC_SEQ_CST);
                }

                /* Associated object set/get/clear on shared object */
                NSNumber *val = @(i);
                objc_setAssociatedObject(c->shared, &kAssocKeys[c->tid], val, OBJC_ASSOCIATION_RETAIN);
                NSNumber *got = objc_getAssociatedObject(c->shared, &kAssocKeys[c->tid]);
                if (!got || [got integerValue] != i) {
                    __atomic_fetch_add(&g_fail, 1, __ATOMIC_SEQ_CST);
                }
                if ((i & 31) == 31) {
                    objc_setAssociatedObject(c->shared, &kAssocKeys[c->tid], nil, OBJC_ASSOCIATION_RETAIN);
                }

                /* @synchronized mutual exclusion */
                @synchronized(c->syncObj) {
                    (*c->syncCounter)++;
                }
            }
        }
        objc_setAssociatedObject(c->shared, &kAssocKeys[c->tid], nil, OBJC_ASSOCIATION_RETAIN);
    }
    return NULL;
}

static void test_objc_multithreaded(void) {
    _MTTarget *shared = [[_MTTarget alloc] init];
    shared.tag = 77;
    NSObject *syncObj = [[NSObject alloc] init];
    int64_t syncCounter = 0;

    pthread_t th[4];
    ObjCWorkerCtx ctx[4];
    for (int i = 0; i < 4; i++) {
        ctx[i].tid = i;
        ctx[i].shared = shared;
        ctx[i].syncObj = syncObj;
        ctx[i].syncCounter = &syncCounter;
        CHECK(pthread_create(&th[i], NULL, objc_worker, &ctx[i]) == 0, "pthread_create objc %d", i);
    }
    for (int i = 0; i < 4; i++) pthread_join(th[i], NULL);

    CHECK(syncCounter == 16000, "@synchronized counter expected 16000 got %lld", (long long)syncCounter);
    for (int i = 0; i < 4; i++) {
        CHECK(objc_getAssociatedObject(shared, &kAssocKeys[i]) == nil, "assoc key %d not cleared", i);
    }
}

/* ---- 3. GCD lazy watchdog & real overcommit deadlock avoidance ---- */
static void test_gcd_overcommit(void) {
    dispatch_queue_t gq = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);

    /* Basic async before overcommit */
    dispatch_semaphore_t basic = dispatch_semaphore_create(0);
    __block int basicRan = 0;
    dispatch_async(gq, ^{
        basicRan = 1;
        dispatch_semaphore_signal(basic);
    });
    long basicRes = dispatch_semaphore_wait(basic, dispatch_time(DISPATCH_TIME_NOW, 3ll * NSEC_PER_SEC));
    CHECK(basicRes == 0 && basicRan == 1, "basic dispatch_async failed");

    /* Overcommit: saturate > ncpu*2 workers with blocking tasks; only the last queued item unblocks them. */
    long ncpu = sysconf(_SC_NPROCESSORS_ONLN);
    if (ncpu < 2) ncpu = 2;
    int blockers = (int)(ncpu * 2);
    if (blockers < 4) blockers = 4;
    if (blockers > 16) blockers = 16;

    dispatch_semaphore_t gate = dispatch_semaphore_create(0);
    dispatch_group_t grp = dispatch_group_create();
    __block _Atomic int completed = 0;

    for (int i = 0; i < blockers; i++) {
        dispatch_group_async(grp, gq, ^{
            dispatch_semaphore_wait(gate, DISPATCH_TIME_FOREVER);
            atomic_fetch_add(&completed, 1);
        });
    }
    /* Unblocker is queued after all blockers; requires overcommit worker if all initial workers are blocked. */
    dispatch_group_async(grp, gq, ^{
        for (int i = 0; i < blockers; i++) dispatch_semaphore_signal(gate);
        atomic_fetch_add(&completed, 1);
    });

    long waitRes = dispatch_group_wait(grp, dispatch_time(DISPATCH_TIME_NOW, 5ll * NSEC_PER_SEC));
    CHECK(waitRes == 0, "GCD overcommit timed out (blockers=%d completed=%d)", blockers, atomic_load(&completed));
    CHECK(atomic_load(&completed) == blockers + 1, "GCD overcommit completed=%d expected=%d",
          atomic_load(&completed), blockers + 1);

    /* Post-overcommit sanity check after pool drains */
    dispatch_semaphore_t after = dispatch_semaphore_create(0);
    __block int afterRan = 0;
    dispatch_async(gq, ^{
        afterRan = 1;
        dispatch_semaphore_signal(after);
    });
    long afterRes = dispatch_semaphore_wait(after, dispatch_time(DISPATCH_TIME_NOW, 3ll * NSEC_PER_SEC));
    CHECK(afterRes == 0 && afterRan == 1, "post-overcommit dispatch_async failed");
}

/* ---- 4. @synchronized safety: contention, recursion, handoff/dealloc race, ABA, stability ---- */
extern int objc_sync_enter(id);
extern int objc_sync_exit(id);
struct ScionObjcMemStats {
    uint64_t obj_alloc, obj_dealloc;
    int64_t obj_live;
    uint64_t rc_live, rc_cap, rc_bytes;
    uint64_t assoc_live, assoc_cap, assoc_bytes;
    uint64_t weak_live, weak_cap, weak_bytes;
    uint64_t synclock_count;
    uint64_t pool_pushes, pool_pops, pool_drained, pool_cur_depth, pool_max_depth, pool_buf_bytes;
};
extern void _scion_objc_mem_stats(struct ScionObjcMemStats *out);

@interface _SyncHandoffCtx : NSObject {
@public
    pthread_mutex_t slot_mu;
    NSObject *slot;
    int ready;
    int done;
    int64_t ops;
}
@end
@implementation _SyncHandoffCtx
- (instancetype)init {
    if ((self = [super init])) {
        pthread_mutex_init(&slot_mu, NULL);
    }
    return self;
}
- (void)dealloc {
    pthread_mutex_destroy(&slot_mu);
}
@end

static void *sync_handoff_consumer(void *arg) {
    _SyncHandoffCtx *ctx = (__bridge _SyncHandoffCtx *)arg;
    @autoreleasepool {
        __atomic_fetch_add(&ctx->ready, 1, __ATOMIC_RELEASE);
        for (;;) {
            NSObject *local = nil;
            pthread_mutex_lock(&ctx->slot_mu);
            local = ctx->slot;
            int done = ctx->done;
            pthread_mutex_unlock(&ctx->slot_mu);
            if (local) {
                @synchronized (local) {
                    @synchronized (local) {
                        __atomic_fetch_add(&ctx->ops, 1, __ATOMIC_RELEASE);
                    }
                }
                local = nil;
            } else if (done) {
                break;
            } else {
                sched_yield();
            }
        }
    }
    return NULL;
}

static void *sync_ephemeral_worker(void *arg) {
    (void)arg;
    @autoreleasepool {
        for (int i = 0; i < 3000; i++) {
            @autoreleasepool {
                NSObject *o = [[NSObject alloc] init];
                @synchronized (o) {
                    @synchronized (o) {
                        (void)o;
                    }
                }
                o = nil;
            }
        }
    }
    return NULL;
}

static void test_synchronized_lifecycle(void) {
    struct ScionObjcMemStats st0, st1;
    _scion_objc_mem_stats(&st0);

    /* Unmatched exit must return -1 and not leak a synclock entry */
    @autoreleasepool {
        NSObject *unowned = [[NSObject alloc] init];
        int r = objc_sync_exit(unowned);
        CHECK(r == -1, "unmatched objc_sync_exit expected -1 got %d", r);
        unowned = nil;
    }

    /* Handoff stress: producer swaps freshly allocated objects while 3 consumers concurrently
     * retain, recursively @synchronized, exit, and drop the last reference (racing exit vs dealloc). */
    _SyncHandoffCtx *hctx = [[_SyncHandoffCtx alloc] init];

    pthread_t cons[3];
    int created = 0;
    for (int i = 0; i < 3; i++) {
        int rc = pthread_create(&cons[i], NULL, sync_handoff_consumer, (__bridge void *)hctx);
        CHECK(rc == 0, "pthread_create handoff %d", i);
        if (rc == 0) created++;
    }
    /* Wait for all consumers to enter their loop so the producer always exercises real concurrency. */
    while (__atomic_load_n(&hctx->ready, __ATOMIC_ACQUIRE) < created) {
        sched_yield();
    }
    for (int i = 0; i < 2000; i++) {
        @autoreleasepool {
            NSObject *fresh = [[NSObject alloc] init];
            @synchronized (fresh) {
                pthread_mutex_lock(&hctx->slot_mu);
                hctx->slot = fresh;
                pthread_mutex_unlock(&hctx->slot_mu);
            }
            /* Release producer's strong ref while consumers may still be synchronizing on fresh */
            fresh = nil;
            if ((i & 31) == 0) sched_yield();
        }
    }
    /* Keep the final slot published until consumers have observed at least one handoff. */
    for (int w = 0; w < 2000 && __atomic_load_n(&hctx->ops, __ATOMIC_ACQUIRE) == 0; w++) {
        usleep(1000);
    }
    pthread_mutex_lock(&hctx->slot_mu);
    hctx->slot = nil;
    hctx->done = 1;
    pthread_mutex_unlock(&hctx->slot_mu);
    for (int i = 0; i < 3; i++) pthread_join(cons[i], NULL);
    CHECK(hctx->ops > 0, "sync handoff consumers performed 0 ops");

    /* Rapid alloc/sync/dealloc across 4 threads (address reuse / ABA + synclock table stability) */
    pthread_t eph[4];
    for (int i = 0; i < 4; i++) {
        CHECK(pthread_create(&eph[i], NULL, sync_ephemeral_worker, NULL) == 0, "pthread_create eph %d", i);
    }
    for (int i = 0; i < 4; i++) pthread_join(eph[i], NULL);

    _scion_objc_mem_stats(&st1);
    CHECK(st1.synclock_count <= st0.synclock_count,
          "synclock_count leaked: before=%llu after=%llu",
          (unsigned long long)st0.synclock_count, (unsigned long long)st1.synclock_count);
}

int main(void) {
    @autoreleasepool {
        test_c11_atomics();
        test_objc_multithreaded();
        test_gcd_overcommit();
        test_synchronized_lifecycle();
        /* AUD-09: Verify TIS constants and functions work in a Foundation-only binary (no AppKit linked) */
        {
            extern const void *kTISPropertyUnicodeKeyLayoutData;
            extern const void *kTISPropertyInputSourceIsASCIICapable;
            extern void *TISCopyCurrentASCIICapableKeyboardLayoutInputSource(void);
            extern void *TISGetInputSourceProperty(void *src, const void *key);
            extern void CFRelease(const void *cf);
            CHECK(kTISPropertyUnicodeKeyLayoutData != NULL && kTISPropertyInputSourceIsASCIICapable != NULL,
                  "AUD-09: kTISProperty* initialized in Foundation without AppKit");
            void *src = TISCopyCurrentASCIICapableKeyboardLayoutInputSource();
            if (src) {
                void *data = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData);
                CHECK(data != NULL, "AUD-09: TIS layout data accessible without AppKit");
                CFRelease(src);
            }
        }

        if (g_fail) {
            fprintf(stderr, "MT ATOMICS FAILED (%d)\n", g_fail);
            return 1;
        }
        printf("MT ATOMICS OK\n");
    }
    return 0;
}
