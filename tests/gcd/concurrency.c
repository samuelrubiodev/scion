/* concurrency.c — Comprehensive GCD concurrency, barrier, lifecycle, target-queue,
 * context-assertion, overcommit, and idle worker retirement test (x86_64 and arm64).
 * Prints "GCD CONCURRENCY OK". */
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

extern void *os_retain(void *);
extern void os_release(void *);
extern void _scion_dispatch_stats(int *threads, int *idle, int *watchdog_active, int64_t *live_objs);

static _Atomic int g_fail = 0;
#define CHECK(cond, fmt, ...) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL: " fmt "\n", ##__VA_ARGS__); \
        atomic_fetch_add(&g_fail, 1); \
    } \
} while (0)

/* ---- 1. Idle state before any async work ---- */
static void test_initial_idle(void) {
    int th = -1, id = -1, wd = -1;
    int64_t live = -1;
    _scion_dispatch_stats(&th, &id, &wd, &live);
    CHECK(th == 0, "expected 0 worker threads before async work, got %d", th);
    CHECK(wd == 0, "expected watchdog off before async work, got %d", wd);
}

/* ---- 2. Serial FIFO, context assertions, queue-specific, target queues ---- */
static const char kSpecKey1 = 1;
static const char kSpecKey2 = 2;
static _Atomic int g_spec_dtor_calls = 0;
static void spec_dtor(void *v) {
    if (v == (void *)0x1111) atomic_fetch_add(&g_spec_dtor_calls, 1);
}

static void test_serial_and_target(void) {
    dispatch_queue_t parent = dispatch_queue_create("dev.scion.parent", DISPATCH_QUEUE_SERIAL);
    dispatch_queue_t child1 = dispatch_queue_create_with_target("dev.scion.child1", DISPATCH_QUEUE_SERIAL, parent);
    dispatch_queue_t child2 = dispatch_queue_create("dev.scion.child2", DISPATCH_QUEUE_SERIAL);
    dispatch_set_target_queue(child2, parent);

    dispatch_assert_queue_not(parent);
    dispatch_assert_queue_not(child1);
    dispatch_assert_queue_not(child2);

    dispatch_queue_set_specific(parent, &kSpecKey1, (void *)0x1111, spec_dtor);
    dispatch_queue_set_specific(child1, &kSpecKey2, (void *)0x2222, NULL);

    static int order[64];
    __block int idx = 0;
    for (int i = 0; i < 64; i++) {
        dispatch_async(parent, ^{
            dispatch_assert_queue(parent);
            dispatch_assert_queue_barrier(parent);
            order[idx++] = i;
        });
    }
    dispatch_sync(parent, ^{
        dispatch_assert_queue(parent);
        CHECK(strcmp(dispatch_queue_get_label(NULL), "dev.scion.parent") == 0, "current queue label mismatch");
    });
    int fifo_ok = (idx == 64);
    for (int i = 0; i < 64 && fifo_ok; i++) if (order[i] != i) fifo_ok = 0;
    CHECK(fifo_ok, "serial queue FIFO order violated (idx=%d)", idx);

    /* Two child serial queues targeting the same serial parent must never run concurrently */
    __block _Atomic int active = 0;
    __block _Atomic int overlap = 0;
    __block _Atomic int spec_ok = 1;
    dispatch_group_t grp = dispatch_group_create();
    for (int i = 0; i < 40; i++) {
        dispatch_queue_t q = (i & 1) ? child1 : child2;
        dispatch_group_async(grp, q, ^{
            dispatch_assert_queue(q);
            dispatch_assert_queue(parent);
            if (dispatch_get_specific(&kSpecKey1) != (void *)0x1111) atomic_store(&spec_ok, 0);
            if (q == child1 && dispatch_get_specific(&kSpecKey2) != (void *)0x2222) atomic_store(&spec_ok, 0);
            int c = atomic_fetch_add(&active, 1) + 1;
            if (c > 1) atomic_fetch_add(&overlap, 1);
            usleep(200);
            atomic_fetch_sub(&active, 1);
        });
    }
    CHECK(dispatch_group_wait(grp, dispatch_time(DISPATCH_TIME_NOW, 5ll * NSEC_PER_SEC)) == 0, "target queue group timed out");
    CHECK(atomic_load(&overlap) == 0, "child queues sharing serial target overlapped (%d)", atomic_load(&overlap));
    CHECK(atomic_load(&spec_ok) == 1, "dispatch_get_specific across target chain failed");

    dispatch_release(grp);
    dispatch_release(child2);
    dispatch_release(child1);
    dispatch_release(parent);
    /* Wait briefly for the worker thread to unwind nested drain() frames and drop its internal retain on parent. */
    for (int i = 0; i < 500 && atomic_load(&g_spec_dtor_calls) == 0; i++) usleep(1000);
    CHECK(atomic_load(&g_spec_dtor_calls) == 1, "queue-specific destructor not called on queue release (%d)", atomic_load(&g_spec_dtor_calls));
}

/* ---- 3. Concurrent queue parallelism & strict barrier exclusion/ordering ---- */
static void test_concurrent_barriers(void) {
    dispatch_queue_t cq = dispatch_queue_create("dev.scion.conc", DISPATCH_QUEUE_CONCURRENT);
    __block _Atomic int readers_active = 0;
    __block _Atomic int max_readers = 0;
    __block _Atomic int barrier_active = 0;
    __block _Atomic int violations = 0;
    __block _Atomic int phase = 0;
    __block _Atomic int wave0_done = 0;
    __block _Atomic int wave1_done = 0;
    __block _Atomic int wave2_done = 0;

    /* Wave 0: 16 concurrent readers */
    for (int i = 0; i < 16; i++) {
        dispatch_async(cq, ^{
            dispatch_assert_queue(cq);
            if (atomic_load(&barrier_active) != 0) atomic_fetch_add(&violations, 1);
            if (atomic_load(&phase) != 0) atomic_fetch_add(&violations, 1);
            int cur = atomic_fetch_add(&readers_active, 1) + 1;
            int mx = atomic_load(&max_readers);
            while (cur > mx && !atomic_compare_exchange_weak(&max_readers, &mx, cur)) {}
            usleep(1500);
            atomic_fetch_sub(&readers_active, 1);
            atomic_fetch_add(&wave0_done, 1);
        });
    }

    /* Barrier 1: must wait for all 16 wave0 readers, run exclusively, advance phase 0 -> 1 -> 2 */
    dispatch_barrier_async(cq, ^{
        dispatch_assert_queue(cq);
        dispatch_assert_queue_barrier(cq);
        if (atomic_load(&readers_active) != 0) atomic_fetch_add(&violations, 1);
        if (atomic_load(&wave0_done) != 16) atomic_fetch_add(&violations, 1);
        if (atomic_exchange(&barrier_active, 1) != 0) atomic_fetch_add(&violations, 1);
        atomic_store(&phase, 1);
        usleep(3000);
        atomic_store(&phase, 2);
        atomic_store(&barrier_active, 0);
    });

    /* Wave 1: 16 concurrent readers after Barrier 1 */
    for (int i = 0; i < 16; i++) {
        dispatch_async(cq, ^{
            dispatch_assert_queue(cq);
            if (atomic_load(&barrier_active) != 0) atomic_fetch_add(&violations, 1);
            if (atomic_load(&phase) != 2) atomic_fetch_add(&violations, 1);
            atomic_fetch_add(&readers_active, 1);
            usleep(1000);
            atomic_fetch_sub(&readers_active, 1);
            atomic_fetch_add(&wave1_done, 1);
        });
    }

    /* Barrier 2 (sync): waits for all Wave 1 readers, advances phase 2 -> 3 */
    dispatch_barrier_sync(cq, ^{
        dispatch_assert_queue(cq);
        dispatch_assert_queue_barrier(cq);
        if (atomic_load(&readers_active) != 0) atomic_fetch_add(&violations, 1);
        if (atomic_load(&wave1_done) != 16) atomic_fetch_add(&violations, 1);
        atomic_store(&phase, 3);
    });

    /* Wave 2 + trailing sync */
    for (int i = 0; i < 8; i++) {
        dispatch_async(cq, ^{
            if (atomic_load(&phase) != 3) atomic_fetch_add(&violations, 1);
            atomic_fetch_add(&wave2_done, 1);
        });
    }
    dispatch_barrier_sync(cq, ^{
        if (atomic_load(&wave2_done) != 8) atomic_fetch_add(&violations, 1);
    });

    CHECK(atomic_load(&violations) == 0, "barrier ordering/exclusion violations=%d", atomic_load(&violations));
    CHECK(atomic_load(&max_readers) >= 2, "concurrent queue did not run readers in parallel (max=%d)", atomic_load(&max_readers));
    CHECK(atomic_load(&wave0_done) == 16 && atomic_load(&wave1_done) == 16 && atomic_load(&wave2_done) == 8,
          "waves incomplete (%d, %d, %d)", atomic_load(&wave0_done), atomic_load(&wave1_done), atomic_load(&wave2_done));

    /* Global queue barrier must behave as regular async (no global exclusion) */
    dispatch_queue_t gq = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    dispatch_semaphore_t g1 = dispatch_semaphore_create(0);
    dispatch_semaphore_t g2 = dispatch_semaphore_create(0);
    dispatch_semaphore_t g4 = dispatch_semaphore_create(0);
    dispatch_barrier_async(gq, ^{
        dispatch_semaphore_signal(g1);
        dispatch_semaphore_wait(g2, dispatch_time(DISPATCH_TIME_NOW, 3ll * NSEC_PER_SEC));
        dispatch_semaphore_signal(g4);
    });
    CHECK(dispatch_semaphore_wait(g1, dispatch_time(DISPATCH_TIME_NOW, 3ll * NSEC_PER_SEC)) == 0, "global barrier start failed");
    dispatch_semaphore_t g3 = dispatch_semaphore_create(0);
    dispatch_async(gq, ^{
        dispatch_semaphore_signal(g2);
        dispatch_semaphore_signal(g3);
    });
    CHECK(dispatch_semaphore_wait(g3, dispatch_time(DISPATCH_TIME_NOW, 3ll * NSEC_PER_SEC)) == 0, "global queue blocked behind barrier");
    CHECK(dispatch_semaphore_wait(g4, dispatch_time(DISPATCH_TIME_NOW, 3ll * NSEC_PER_SEC)) == 0, "global barrier block did not finish");

    dispatch_release(g4);
    dispatch_release(g3);
    dispatch_release(g2);
    dispatch_release(g1);
    dispatch_release(cq);
}

/* ---- 4. Semaphores, Groups, Notify, Concurrent dispatch_once, Parallel dispatch_apply ---- */
static void test_primitives(void) {
    dispatch_semaphore_t s = dispatch_semaphore_create(0);
    CHECK(dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 10ll * NSEC_PER_MSEC)) != 0, "wait on 0 semaphore should time out");
    dispatch_semaphore_signal(s);
    CHECK(dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)) == 0, "wait after signal should succeed");

    /* Signal wakes a blocked waiter */
    dispatch_semaphore_t started = dispatch_semaphore_create(0);
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_queue_t gq = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    dispatch_async(gq, ^{
        dispatch_semaphore_signal(started);
        dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER);
        dispatch_semaphore_signal(done);
    });
    dispatch_semaphore_wait(started, DISPATCH_TIME_FOREVER);
    usleep(10000); /* let waiter enter cond_wait */
    dispatch_semaphore_signal(s);
    CHECK(dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 3ll * NSEC_PER_SEC)) == 0, "waiter did not wake");
    dispatch_release(done);
    dispatch_release(started);
    dispatch_release(s);

    /* Group notify */
    dispatch_group_t grp = dispatch_group_create();
    dispatch_semaphore_t nsem = dispatch_semaphore_create(0);
    __block _Atomic int work_done = 0;
    __block int notify_saw = 0;
    for (int i = 0; i < 20; i++) {
        dispatch_group_async(grp, gq, ^{
            usleep(500);
            atomic_fetch_add(&work_done, 1);
        });
    }
    dispatch_group_notify(grp, gq, ^{
        notify_saw = atomic_load(&work_done);
        dispatch_semaphore_signal(nsem);
    });
    CHECK(dispatch_semaphore_wait(nsem, dispatch_time(DISPATCH_TIME_NOW, 5ll * NSEC_PER_SEC)) == 0, "group notify timed out");
    CHECK(notify_saw == 20, "group notify ran early (saw %d/20)", notify_saw);
    dispatch_release(nsem);
    dispatch_release(grp);

    /* Concurrent dispatch_once */
    static dispatch_once_t once_tok = 0;
    __block _Atomic int once_runs = 0;
    __block uint64_t once_payload = 0;
    __block _Atomic int once_bad = 0;
    dispatch_group_t ogrp = dispatch_group_create();
    for (int i = 0; i < 16; i++) {
        dispatch_group_async(ogrp, gq, ^{
            dispatch_once(&once_tok, ^{
                usleep(5000);
                once_payload = 0xDEADBEEFCAFE1234ull;
                atomic_fetch_add(&once_runs, 1);
            });
            if (once_payload != 0xDEADBEEFCAFE1234ull) atomic_fetch_add(&once_bad, 1);
        });
    }
    CHECK(dispatch_group_wait(ogrp, dispatch_time(DISPATCH_TIME_NOW, 5ll * NSEC_PER_SEC)) == 0, "concurrent dispatch_once timed out");
    CHECK(atomic_load(&once_runs) == 1 && atomic_load(&once_bad) == 0, "dispatch_once runs=%d bad=%d",
          atomic_load(&once_runs), atomic_load(&once_bad));
    dispatch_release(ogrp);

    /* Parallel dispatch_apply */
    __block _Atomic long apply_sum = 0;
    dispatch_apply(500, gq, ^(size_t i) {
        atomic_fetch_add(&apply_sum, (long)i);
    });
    CHECK(atomic_load(&apply_sum) == 124750, "dispatch_apply sum=%ld expected 124750", atomic_load(&apply_sum));
}

/* ---- 4b. Semaphore lifecycle: dobj_hdr, negative init, signal return value, os_retain/release, finalizer ---- */
static _Atomic int g_sem_fin = 0;
static void sem_finalizer(void *ctx) {
    if (ctx == (void *)0x5E4A) atomic_fetch_add(&g_sem_fin, 1);
}

static void test_semaphore_lifecycle(void) {
    CHECK(dispatch_semaphore_create(-1) == NULL, "dispatch_semaphore_create(-1) must return NULL");

    int64_t live_before = 0, live_after = 0;
    _scion_dispatch_stats(NULL, NULL, NULL, &live_before);

    /* Signal return value: 0 with no waiters, non-zero when waking a blocked waiter */
    dispatch_semaphore_t s = dispatch_semaphore_create(0);
    CHECK(s != NULL, "dispatch_semaphore_create(0) returned NULL");
    CHECK(dispatch_semaphore_wait(s, DISPATCH_TIME_NOW) != 0, "DISPATCH_TIME_NOW wait on 0 must time out");
    CHECK(dispatch_semaphore_signal(s) == 0, "signal with no waiter must return 0");
    CHECK(dispatch_semaphore_wait(s, DISPATCH_TIME_NOW) == 0, "wait after signal must succeed");

    dispatch_semaphore_t ready = dispatch_semaphore_create(0);
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_queue_t gq = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    dispatch_async(gq, ^{
        dispatch_semaphore_signal(ready);
        dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER);
        dispatch_semaphore_signal(done);
    });
    dispatch_semaphore_wait(ready, DISPATCH_TIME_FOREVER);
    usleep(15000);
    long woke = dispatch_semaphore_signal(s);
    CHECK(woke != 0, "signal waking a blocked waiter must return non-zero (got %ld)", woke);
    CHECK(dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 3ll * NSEC_PER_SEC)) == 0, "waiter timed out");
    dispatch_release(done);
    dispatch_release(ready);

    /* Unified dobj_hdr ownership: dispatch_retain/os_retain + finalizer */
    dispatch_set_context(s, (void *)0x5E4A);
    dispatch_set_finalizer_f(s, sem_finalizer);
    dispatch_retain(s);
    os_retain(s);
    dispatch_release(s);
    CHECK(atomic_load(&g_sem_fin) == 0, "semaphore finalized early (refcount still 2)");
    os_release(s);
    CHECK(atomic_load(&g_sem_fin) == 0, "semaphore finalized early (refcount still 1)");
    dispatch_release(s);
    CHECK(atomic_load(&g_sem_fin) == 1, "semaphore finalizer did not run on final release");

    /* Repeated create -> concurrent signal/wait -> release cycle */
    for (int i = 0; i < 80; i++) {
        dispatch_semaphore_t ls = dispatch_semaphore_create(0);
        dispatch_retain(ls);
        dispatch_async(gq, ^{
            dispatch_semaphore_signal(ls);
            dispatch_release(ls);
        });
        CHECK(dispatch_semaphore_wait(ls, dispatch_time(DISPATCH_TIME_NOW, 3ll * NSEC_PER_SEC)) == 0, "loop sem wait %d", i);
        dispatch_release(ls);
    }

    for (int i = 0; i < 100; i++) {
        _scion_dispatch_stats(NULL, NULL, NULL, &live_after);
        if (live_after <= live_before) break;
        usleep(2000);
    }
    CHECK(live_after <= live_before, "semaphore leak detected: before=%lld after=%lld",
          (long long)live_before, (long long)live_after);
}

/* ---- 5. Ownership, release with pending work, repeated create/destroy ---- */
static _Atomic int g_fin_done = 0;
static void queue_finalizer(void *ctx) {
    if (ctx == (void *)0xCAFE) atomic_fetch_add(&g_fin_done, 1);
}

static void test_lifecycle_and_leaks(void) {
    int64_t live_before = 0, live_after = 0;
    _scion_dispatch_stats(NULL, NULL, NULL, &live_before);

    /* Release queue while work is pending; finalizer must run after work completes */
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    dispatch_queue_t q = dispatch_queue_create("dev.scion.ephemeral", DISPATCH_QUEUE_SERIAL);
    dispatch_set_context(q, (void *)0xCAFE);
    dispatch_set_finalizer_f(q, queue_finalizer);
    dispatch_async(q, ^{
        usleep(5000);
        dispatch_semaphore_signal(sem);
    });
    dispatch_release(q); /* caller drops its only reference while work is still pending */
    CHECK(dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 3ll * NSEC_PER_SEC)) == 0, "ephemeral queue work timed out");
    for (int i = 0; i < 200 && atomic_load(&g_fin_done) == 0; i++) usleep(1000);
    CHECK(atomic_load(&g_fin_done) == 1, "queue finalizer did not run after pending work finished");
    dispatch_release(sem);

    /* Release custom concurrent queue while barriers & readers are pending */
    dispatch_semaphore_t csem = dispatch_semaphore_create(0);
    dispatch_queue_t cq = dispatch_queue_create("dev.scion.ephem.conc", DISPATCH_QUEUE_CONCURRENT);
    for (int i = 0; i < 8; i++) dispatch_async(cq, ^{ usleep(1000); });
    dispatch_barrier_async(cq, ^{ dispatch_semaphore_signal(csem); });
    dispatch_release(cq);
    CHECK(dispatch_semaphore_wait(csem, dispatch_time(DISPATCH_TIME_NOW, 3ll * NSEC_PER_SEC)) == 0, "ephemeral concurrent barrier timed out");
    dispatch_release(csem);

    /* Repeated create/destroy cycle across queues, groups, semaphores, data */
    for (int i = 0; i < 200; i++) {
        dispatch_queue_t lq = dispatch_queue_create("dev.scion.loop", (i & 1) ? DISPATCH_QUEUE_CONCURRENT : DISPATCH_QUEUE_SERIAL);
        dispatch_group_t lg = dispatch_group_create();
        dispatch_semaphore_t ls = dispatch_semaphore_create(1);
        dispatch_data_t ld = dispatch_data_create("hello", 5, NULL, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
        dispatch_data_t sub = dispatch_data_create_subrange(ld, 1, 3);
        const void *ptr = NULL; size_t sz = 0;
        dispatch_data_t mp = dispatch_data_create_map(sub, &ptr, &sz);
        CHECK(sz == 3 && ptr && memcmp(ptr, "ell", 3) == 0, "dispatch_data map/subrange mismatch");
        dispatch_release(mp);
        dispatch_release(sub);
        dispatch_release(ld);
        dispatch_release(ls);
        dispatch_release(lg);
        dispatch_release(lq);
    }

    /* Wait briefly for ephemeral concurrent queue drain to finish its final dispatch_release */
    for (int i = 0; i < 100; i++) {
        _scion_dispatch_stats(NULL, NULL, NULL, &live_after);
        if (live_after <= live_before) break;
        usleep(2000);
    }
    CHECK(live_after <= live_before, "dispatch object leak detected: before=%lld after=%lld",
          (long long)live_before, (long long)live_after);
}

/* ---- 6. Overcommit & idle overcommit worker retirement ---- */
static void test_overcommit_and_retirement(void) {
    dispatch_queue_t gq = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    long ncpu = sysconf(_SC_NPROCESSORS_ONLN);
    if (ncpu < 2) ncpu = 2;
    int base_limit = (int)(ncpu * 2);
    int blockers = base_limit + 2;
    if (blockers > 18) blockers = 18;

    dispatch_semaphore_t gate = dispatch_semaphore_create(0);
    dispatch_group_t grp = dispatch_group_create();
    for (int i = 0; i < blockers; i++) {
        dispatch_group_async(grp, gq, ^{
            dispatch_semaphore_wait(gate, DISPATCH_TIME_FOREVER);
        });
    }
    /* Queued after all blockers: requires overcommit workers from watchdog */
    dispatch_group_async(grp, gq, ^{
        for (int i = 0; i < blockers; i++) dispatch_semaphore_signal(gate);
    });
    CHECK(dispatch_group_wait(grp, dispatch_time(DISPATCH_TIME_NOW, 8ll * NSEC_PER_SEC)) == 0, "overcommit burst timed out");
    dispatch_release(grp);
    dispatch_release(gate);

    int peak_th = 0;
    _scion_dispatch_stats(&peak_th, NULL, NULL, NULL);
    /* Wait up to 3.5 s for excess overcommit workers (> base_limit, 1 s timeout) to retire */
    int after_th = peak_th;
    for (int i = 0; i < 35; i++) {
        usleep(100000);
        _scion_dispatch_stats(&after_th, NULL, NULL, NULL);
        if (after_th <= base_limit) break;
    }
    CHECK(after_th <= base_limit, "overcommit workers did not retire (peak=%d after=%d base_limit=%d)",
          peak_th, after_th, base_limit);

    /* Second normal burst reuses base workers without growing past base_limit */
    dispatch_group_t grp2 = dispatch_group_create();
    for (int i = 0; i < base_limit * 2; i++) {
        dispatch_group_async(grp2, gq, ^{ usleep(1000); });
    }
    CHECK(dispatch_group_wait(grp2, dispatch_time(DISPATCH_TIME_NOW, 5ll * NSEC_PER_SEC)) == 0, "second burst timed out");
    dispatch_release(grp2);
    int after2_th = 0;
    _scion_dispatch_stats(&after2_th, NULL, NULL, NULL);
    CHECK(after2_th <= base_limit, "second normal burst grew past base_limit (%d > %d)", after2_th, base_limit);
}

static void apply_noop(void *ctx, size_t idx) {
    (void)idx;
    atomic_fetch_add_explicit((atomic_int *)ctx, 1, memory_order_relaxed);
}

static void test_apply_stack_uaf_stress(void) {
    dispatch_queue_t gq = dispatch_get_global_queue(0, 0);
    for (int round = 0; round < 300; round++) {
        atomic_int count = 0;
        dispatch_apply_f(8, gq, &count, apply_noop);
        CHECK(atomic_load(&count) == 8, "dispatch_apply_f rapid round=%d count=%d", round, atomic_load(&count));
    }
}

int main(void) {
    test_initial_idle();
    test_serial_and_target();
    test_concurrent_barriers();
    test_primitives();
    test_semaphore_lifecycle();
    test_lifecycle_and_leaks();
    test_overcommit_and_retirement();
    test_apply_stack_uaf_stress();

    if (atomic_load(&g_fail)) {
        fprintf(stderr, "GCD CONCURRENCY FAIL (%d)\n", atomic_load(&g_fail));
        return 1;
    }
    printf("GCD CONCURRENCY OK\n");
    return 0;
}
