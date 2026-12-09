/* cache.c — Concurrent Epoch-Based Reclamation (EBR) for Objective-C method cache tables.
 *
 * Architecture:
 * - Readers (msgsend_x86_64.s / msgsend_arm64.s) publish active_epoch = (global_epoch << 1) | 1
 *   in a per-thread, 64-byte cache-line-aligned slot stored at Apple-reserved TSD slot 121
 *   (byte offset 968 in struct gthread), probe _scion_objc_cache, and release-clear active_epoch = 0
 *   before tail-calling IMP or entering _scion_objc_lookup.
 * - Signal/nested reentrancy requires no extra counter: if active_epoch is already nonzero on entry,
 *   the nested probe leaves active_epoch untouched on both entry and exit (the outer epoch <= current).
 * - Writers (_scion_objc_cache_fill / _scion_objc_cache_flush) serialize under a dedicated leaf mutex
 *   (lock order: rtlock -> cache_lock), publish the replacement table with release semantics, advance
 *   _scion_objc_cache_epoch, execute a process-wide asymmetric barrier (UI_MEMBARRIER via Linux
 *   SYS_membarrier PRIVATE_EXPEDITED or native Windows FlushProcessWriteBuffers; automatic safe fallback
 *   to reader-side StoreLoad fence on Wine or unsupported kernels), and reclaim every retired table
 *   whose retire_epoch < min_active_epoch.
 * - Safety invariants:
 *   1. If UI_MEMBARRIER fails at runtime after asymmetric mode was active, switching future readers to
 *      fence mode does not establish a grace period for pre-transition readers; g_cache_barrier_failed
 *      latches permanently so retired tables are conservatively retained rather than freed prematurely.
 *   2. On allocation failure during cache_flush, _scion_objc_cache switches to a static read-only empty
 *      sentinel table so stale IMPs are invalidated immediately and never persist across method updates.
 *   3. Each heap ctable embeds its retired_node on a dedicated trailing 64B-aligned cache line, making
 *      retirement infallible (no separate malloc at retire time, no unaccounted leaks). */
#include <stdint.h>
#include <stddef.h>
#include "../hostcalls.h"
#include "../uibridge.h"

typedef struct objc_class *Class;
typedef struct objc_object *id;
typedef const char *SEL;
typedef id (*IMP)(id, SEL, ...);

void *malloc(size_t);
void *calloc(size_t, size_t);
void free(void *);
void *memset(void *, int, size_t);
char *getenv(const char *);
int atexit(void (*)(void));

typedef uint64_t pthread_mutex_t[8];
int pthread_mutex_lock(void *);
int pthread_mutex_unlock(void *);
int pthread_key_init_np(int, void (*)(void *));
int pthread_setspecific(unsigned long, const void *);
void *pthread_getspecific(unsigned long);

#ifdef __x86_64__
#define HCABI __attribute__((ms_abi))
#else
#define HCABI
#endif
typedef int64_t (HCABI *scion_hcfn)(int64_t, int64_t, int64_t, int64_t, int64_t, int64_t);
extern scion_hcfn scion_hc[HC_COUNT];
extern uint64_t scion_tsd_off;

#define CACHE_TSD_SLOT 121 /* offset 968 in struct gthread; < 256 so pthread_key_create never collides */

struct centry { Class isa; SEL sel; IMP imp; void *pad; };            /* 32 bytes: asm scales index by 32 */
struct ctable { size_t mask, maskshift, used, pad; struct centry e[]; }; /* entries at +32 */

struct cache_reader {
    uint64_t active_epoch;      /* 0 = inactive; (epoch << 1) | 1 = active */
    uint32_t in_use;            /* 1 = owned by a live thread, 0 = available for reuse */
    uint32_t pad0;
    struct cache_reader *next;  /* append-only list; never freed during process lifetime */
    uint64_t pad_cl[5];         /* 64-byte cache-line padding to eliminate false sharing */
};

struct retired_node {
    struct ctable *table;
    size_t cap, bytes;
    uint64_t retire_epoch;
    struct retired_node *next;
};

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
    uint32_t reclaim_mode;     /* 1 = asymmetric membarrier, 2 = symmetric reader fence */
    uint32_t retention_reason; /* 0 = none, 1 = active_reader_pinning_epoch, 2 = barrier_unavailable */
};

/* Static read-only empty sentinel table (mask=0, maskshift=0, e[0].isa=0): always misses in asm */
static struct {
    size_t mask, maskshift, used, pad;
    struct centry e[1];
} g_empty_table_storage;

static inline struct ctable *empty_ctable(void) {
    return (struct ctable *)&g_empty_table_storage;
}

/* Globals read by msgsend_x86_64.s / msgsend_arm64.s */
struct ctable *_scion_objc_cache;
uint64_t _scion_objc_cache_epoch = 1;
uint32_t _scion_objc_cache_need_fence = 1; /* conservative default until init verifies UI_MEMBARRIER */
uint64_t _scion_objc_tsd_off;

static pthread_mutex_t cache_lock; /* leaf mutex: never call user code while held; order: rtlock -> cache_lock */
static struct cache_reader *g_cache_readers;
static uint64_t g_cache_readers_live, g_cache_readers_total;
static struct retired_node *g_retired_head, *g_retired_tail;
static uint64_t g_retired_count, g_retired_bytes, g_retired_peak_bytes;
static uint64_t g_cache_active_cap, g_cache_active_bytes;
static size_t g_cache_target_cap = 4096;
static uint64_t g_cache_reclaimed_tables, g_cache_reclaimed_bytes;
static uint64_t g_cache_freed_tables, g_cache_freed_bytes;
static uint64_t g_cache_reused_tables, g_cache_reused_bytes;
static uint64_t g_cache_flushes, g_cache_grows, g_cache_flush_seq;
static struct ctable *g_reuse_table; /* bounded 1-table reuse pool for steady-state invalidations */
static size_t g_reuse_cap, g_reuse_bytes;
static int g_cache_poison;           /* SCION_CACHE_POISON=1 (test-only): disable reuse pool and poison freed tables */
static int g_cache_barrier_failed;   /* sticky safety latch: never reclaim after a runtime asymmetric barrier failure */
static int g_debug_fail_membarrier;  /* test-only fault injection */
static int g_debug_fail_alloc;       /* test-only fault injection (countdown, protected by cache_lock) */

/* Trailing 64B-aligned retired_node embedded in each heap ctable allocation:
 * readers bound indices by mask = n - 1 and never touch past e[n - 1], so writing the
 * trailing node at retire time is race-free and infallible (no separate malloc needed). */
static size_t ctable_rnode_off(size_t n) {
    size_t end = sizeof(struct ctable) + n * sizeof(struct centry);
    return (end + 63u) & ~(size_t)63u;
}

static size_t ctable_alloc_bytes(size_t n) {
    return ctable_rnode_off(n) + sizeof(struct retired_node);
}

static struct retired_node *ctable_rnode(struct ctable *t, size_t n) {
    return (struct retired_node *)((uint8_t *)t + ctable_rnode_off(n));
}

static int cache_host_membarrier(int query_only) {
    if (!query_only && __atomic_load_n(&g_debug_fail_membarrier, __ATOMIC_RELAXED))
        return 0;
    return (int)scion_hc[HC_ui](UI_MEMBARRIER, (int64_t)query_only, 0, 0, 0, 0);
}

static struct ctable *new_ctable(size_t n) {
    struct ctable *t = calloc(1, ctable_alloc_bytes(n));
    if (!t) return 0;
    t->mask = n - 1;
    t->maskshift = (n - 1) << 5;
    return t;
}

static size_t cidx(Class c, SEL s, size_t mask) {
    return (((uintptr_t)c >> 4) ^ ((uintptr_t)s >> 3)) & mask;
}

static void cache_reclaim_locked(void) {
    if (!g_retired_head || g_cache_barrier_failed) return;
    uint64_t min_ep = UINT64_MAX;
    uint64_t active_n = 0;
    for (struct cache_reader *r = g_cache_readers; r; r = r->next) {
        uint64_t v = __atomic_load_n(&r->active_epoch, __ATOMIC_ACQUIRE);
        if (v & 1u) {
            active_n++;
            uint64_t ep = v >> 1;
            if (ep < min_ep) min_ep = ep;
        }
    }
    while (g_retired_head) {
        struct retired_node *rn = g_retired_head;
        if (active_n > 0 && rn->retire_epoch >= min_ep) break; /* FIFO: later nodes have >= retire_epoch */
        struct ctable *t = rn->table;
        size_t cap = rn->cap, bytes = rn->bytes;
        g_retired_head = rn->next;
        if (!g_retired_head) g_retired_tail = 0;
        g_retired_count--;
        g_retired_bytes -= bytes;
        g_cache_reclaimed_tables++;
        g_cache_reclaimed_bytes += bytes;

        if (!g_cache_poison && !g_reuse_table && g_cache_active_cap > 0 && cap == g_cache_active_cap) {
            g_reuse_table = t;
            g_reuse_cap = cap;
            g_reuse_bytes = bytes;
        } else {
            if (g_cache_poison) memset(t, 0xDE, bytes);
            g_cache_freed_tables++;
            g_cache_freed_bytes += bytes;
            free(t);
        }
    }
}

static struct ctable *cache_alloc_table_locked(size_t n) {
    if (g_debug_fail_alloc > 0) {
        g_debug_fail_alloc--;
        return 0;
    }
    size_t bytes = ctable_alloc_bytes(n);
    if (!g_cache_poison && g_reuse_table && g_reuse_cap == n) {
        struct ctable *t = g_reuse_table;
        g_reuse_table = 0; g_reuse_cap = 0; g_reuse_bytes = 0;
        memset(t, 0, bytes);
        t->mask = n - 1;
        t->maskshift = (n - 1) << 5;
        g_cache_reused_tables++;
        g_cache_reused_bytes += bytes;
        return t;
    }
    if (g_reuse_table && g_reuse_cap != n) {
        struct ctable *stale = g_reuse_table;
        size_t sb = g_reuse_bytes;
        g_reuse_table = 0; g_reuse_cap = 0; g_reuse_bytes = 0;
        if (g_cache_poison) memset(stale, 0xDE, sb);
        g_cache_freed_tables++;
        g_cache_freed_bytes += sb;
        free(stale);
    }
    return new_ctable(n);
}

static void cache_publish_and_retire_locked(struct ctable *new_t, size_t new_cap) {
    struct ctable *old_t = _scion_objc_cache;
    struct ctable *empty_t = empty_ctable();
    size_t old_cap = (old_t && old_t != empty_t) ? (old_t->mask + 1) : 0;
    size_t old_bytes = old_cap ? ctable_alloc_bytes(old_cap) : 0;

    __atomic_store_n(&_scion_objc_cache, new_t, __ATOMIC_RELEASE);
    g_cache_active_cap = new_cap;
    g_cache_active_bytes = new_cap ? ctable_alloc_bytes(new_cap) : 0;

    uint64_t retire_ep = __atomic_load_n(&_scion_objc_cache_epoch, __ATOMIC_RELAXED);
    __atomic_store_n(&_scion_objc_cache_epoch, retire_ep + 1, __ATOMIC_RELEASE);

    if (old_t && old_t != empty_t) {
        struct retired_node *rn = ctable_rnode(old_t, old_cap);
        rn->table = old_t;
        rn->cap = old_cap;
        rn->bytes = old_bytes;
        rn->retire_epoch = retire_ep;
        rn->next = 0;
        if (g_retired_tail) g_retired_tail->next = rn;
        else g_retired_head = rn;
        g_retired_tail = rn;
        g_retired_count++;
        g_retired_bytes += old_bytes;
        if (g_retired_bytes > g_retired_peak_bytes) g_retired_peak_bytes = g_retired_bytes;
    }

    if (!g_retired_head) return;

    if (!__atomic_load_n(&_scion_objc_cache_need_fence, __ATOMIC_RELAXED)) {
        if (!cache_host_membarrier(0)) {
            /* Switching future readers to fence mode does NOT create a grace period for
             * readers that already entered in asymmetric mode without a StoreLoad fence.
             * Latch g_cache_barrier_failed permanently to retain retired tables safely. */
            __atomic_store_n(&_scion_objc_cache_need_fence, 1, __ATOMIC_RELEASE);
            g_cache_barrier_failed = 1;
            return;
        }
    } else {
        if (g_cache_barrier_failed) return;
        __atomic_thread_fence(__ATOMIC_SEQ_CST);
    }

    cache_reclaim_locked();
}

void _scion_objc_cache_reader_ensure(void) {
    struct cache_reader *r = (struct cache_reader *)pthread_getspecific(CACHE_TSD_SLOT);
    if (r) return;
    pthread_mutex_lock(&cache_lock);
    for (struct cache_reader *it = g_cache_readers; it; it = it->next) {
        if (!it->in_use) {
            it->in_use = 1;
            __atomic_store_n(&it->active_epoch, 0, __ATOMIC_RELEASE);
            g_cache_readers_live++;
            r = it;
            break;
        }
    }
    if (!r) {
        void *raw = calloc(1, sizeof(struct cache_reader) + 64);
        if (raw) {
            uintptr_t p = ((uintptr_t)raw + 63u) & ~(uintptr_t)63u;
            r = (struct cache_reader *)p;
            r->in_use = 1;
            r->next = g_cache_readers;
            g_cache_readers = r;
            g_cache_readers_total++;
            g_cache_readers_live++;
        }
    }
    pthread_mutex_unlock(&cache_lock);
    if (r) pthread_setspecific(CACHE_TSD_SLOT, r);
}

static void cache_reader_dtor(void *p) {
    struct cache_reader *r = (struct cache_reader *)p;
    if (!r) return;
    pthread_mutex_lock(&cache_lock);
    __atomic_store_n(&r->active_epoch, 0, __ATOMIC_RELEASE);
    if (r->in_use) {
        r->in_use = 0;
        if (g_cache_readers_live > 0) g_cache_readers_live--;
    }
    if (g_retired_head && !g_cache_barrier_failed) cache_reclaim_locked();
    pthread_mutex_unlock(&cache_lock);
}

static void cache_atexit(void) {
    pthread_mutex_lock(&cache_lock);
    cache_reclaim_locked();
    if (g_reuse_table) {
        struct ctable *t = g_reuse_table;
        size_t sb = g_reuse_bytes;
        g_reuse_table = 0; g_reuse_cap = 0; g_reuse_bytes = 0;
        if (g_cache_poison) memset(t, 0xDE, sb);
        g_cache_freed_tables++;
        g_cache_freed_bytes += sb;
        free(t);
    }
    pthread_mutex_unlock(&cache_lock);
}

void _scion_objc_cache_init(void) {
    _scion_objc_tsd_off = scion_tsd_off;
    g_cache_poison = getenv("SCION_CACHE_POISON") != 0;
    int force_fence = getenv("SCION_CACHE_FORCE_FENCE") != 0;
    int mb_ok = (!force_fence && cache_host_membarrier(1) == 1) ? 1 : 0;
    __atomic_store_n(&_scion_objc_cache_need_fence, mb_ok ? 0u : 1u, __ATOMIC_RELEASE);
    pthread_key_init_np(CACHE_TSD_SLOT, cache_reader_dtor);
    g_cache_target_cap = 4096;
    struct ctable *init_t = new_ctable(g_cache_target_cap);
    if (init_t) {
        _scion_objc_cache = init_t;
        g_cache_active_cap = g_cache_target_cap;
        g_cache_active_bytes = ctable_alloc_bytes(g_cache_target_cap);
    } else {
        _scion_objc_cache = empty_ctable();
        g_cache_active_cap = 0;
        g_cache_active_bytes = 0;
    }
    _scion_objc_cache_reader_ensure();
    atexit(cache_atexit);
}

uint64_t _scion_objc_cache_flush_seq(void) {
    return __atomic_load_n(&g_cache_flush_seq, __ATOMIC_ACQUIRE);
}

void _scion_objc_cache_fill(Class c, SEL s, IMP imp, uint64_t expected_flush_seq) {
    pthread_mutex_lock(&cache_lock);
    if (__builtin_expect(g_retired_head != 0 && !g_cache_barrier_failed, 0))
        cache_reclaim_locked();
    /* If any cache_flush() occurred after find_method() began, skip caching a potentially stale IMP. */
    if (__atomic_load_n(&g_cache_flush_seq, __ATOMIC_RELAXED) != expected_flush_seq) {
        pthread_mutex_unlock(&cache_lock);
        return;
    }
    struct ctable *t = _scion_objc_cache;
    if (!t || t == empty_ctable()) {
        size_t cap = g_cache_target_cap ? g_cache_target_cap : 4096;
        struct ctable *n = cache_alloc_table_locked(cap);
        if (!n) { pthread_mutex_unlock(&cache_lock); return; }
        cache_publish_and_retire_locked(n, cap);
        t = n;
    } else if ((t->used + 1) * 4 > (t->mask + 1) * 3) {
        size_t new_cap = (t->mask + 1) * 2;
        struct ctable *n = cache_alloc_table_locked(new_cap);
        if (!n) { pthread_mutex_unlock(&cache_lock); return; }
        for (size_t i = 0; i <= t->mask; i++) if (t->e[i].isa) {
            size_t j = cidx(t->e[i].isa, t->e[i].sel, n->mask);
            while (n->e[j].isa) j = (j + 1) & n->mask;
            n->e[j] = t->e[i]; n->used++;
        }
        g_cache_grows++;
        g_cache_target_cap = new_cap;
        cache_publish_and_retire_locked(n, new_cap);
        t = n;
    }
    size_t j = cidx(c, s, t->mask);
    for (; t->e[j].isa; j = (j + 1) & t->mask) {
        if (t->e[j].isa == c && t->e[j].sel == s) {
            pthread_mutex_unlock(&cache_lock);
            return;
        }
    }
    t->e[j].imp = imp;
    t->e[j].sel = s;
    __atomic_store_n(&t->e[j].isa, c, __ATOMIC_RELEASE); /* entries are published once and never change */
    t->used++;
    pthread_mutex_unlock(&cache_lock);
}

void _scion_objc_cache_flush(void) {
    pthread_mutex_lock(&cache_lock);
    struct ctable *cur = _scion_objc_cache;
    size_t cap = (cur && cur != empty_ctable()) ? (cur->mask + 1)
                                                : (g_cache_target_cap ? g_cache_target_cap : 4096);
    g_cache_flushes++;
    __atomic_store_n(&g_cache_flush_seq, g_cache_flushes, __ATOMIC_RELEASE);
    struct ctable *n = cache_alloc_table_locked(cap);
    if (n) {
        cache_publish_and_retire_locked(n, cap);
    } else {
        /* OOM fallback: publish static empty sentinel so stale IMPs are invalidated immediately. */
        cache_publish_and_retire_locked(empty_ctable(), 0);
    }
    pthread_mutex_unlock(&cache_lock);
}

void _scion_objc_cache_reclaim(void) {
    pthread_mutex_lock(&cache_lock);
    cache_reclaim_locked();
    pthread_mutex_unlock(&cache_lock);
}

void *_scion_objc_cache_debug_enter(void) {
    _scion_objc_cache_reader_ensure();
    struct cache_reader *r = (struct cache_reader *)pthread_getspecific(CACHE_TSD_SLOT);
    if (!r) return 0;
    if (__atomic_load_n(&r->active_epoch, __ATOMIC_RELAXED) == 0) {
        uint64_t ep = __atomic_load_n(&_scion_objc_cache_epoch, __ATOMIC_ACQUIRE);
        __atomic_store_n(&r->active_epoch, (ep << 1) | 1u, __ATOMIC_RELAXED);
        if (__atomic_load_n(&_scion_objc_cache_need_fence, __ATOMIC_RELAXED))
            __atomic_thread_fence(__ATOMIC_SEQ_CST);
    }
    return __atomic_load_n(&_scion_objc_cache, __ATOMIC_ACQUIRE);
}

void _scion_objc_cache_debug_exit(void *token) {
    (void)token;
    struct cache_reader *r = (struct cache_reader *)pthread_getspecific(CACHE_TSD_SLOT);
    if (r) __atomic_store_n(&r->active_epoch, 0, __ATOMIC_RELEASE);
}

/* Test-only fault-injection hooks (never used in production paths). */
void _scion_objc_cache_debug_fail_membarrier(int on) {
    __atomic_store_n(&g_debug_fail_membarrier, on ? 1 : 0, __ATOMIC_RELEASE);
}

void _scion_objc_cache_debug_fail_alloc(int count) {
    pthread_mutex_lock(&cache_lock);
    g_debug_fail_alloc = count > 0 ? count : 0;
    pthread_mutex_unlock(&cache_lock);
}

void _scion_objc_cache_stats(struct ScionObjcCacheStats *out) {
    if (!out) return;
    memset(out, 0, sizeof *out);
    pthread_mutex_lock(&cache_lock);
    struct ctable *cur = _scion_objc_cache;
    int is_real = (cur && cur != empty_ctable());
    out->active_tables = is_real ? 1 : 0;
    out->active_capacity = is_real ? (uint64_t)(cur->mask + 1) : 0;
    out->active_used = is_real ? (uint64_t)cur->used : 0;
    out->active_bytes = g_cache_active_bytes;
    out->retired_pending = g_retired_count;
    out->retired_pending_bytes = g_retired_bytes;
    out->retired_peak_bytes = g_retired_peak_bytes;
    out->reclaimed_tables = g_cache_reclaimed_tables;
    out->reclaimed_bytes = g_cache_reclaimed_bytes;
    out->freed_tables = g_cache_freed_tables;
    out->freed_bytes = g_cache_freed_bytes;
    out->reused_tables = g_cache_reused_tables;
    out->reused_bytes = g_cache_reused_bytes;
    out->pool_tables = g_reuse_table ? 1 : 0;
    out->pool_bytes = g_reuse_bytes;
    out->flushes = g_cache_flushes;
    out->grows = g_cache_grows;
    out->readers_registered = g_cache_readers_live;
    out->readers_total_slots = g_cache_readers_total;
    out->current_epoch = __atomic_load_n(&_scion_objc_cache_epoch, __ATOMIC_RELAXED);
    uint64_t min_ep = UINT64_MAX, active_n = 0;
    for (struct cache_reader *r = g_cache_readers; r; r = r->next) {
        uint64_t v = __atomic_load_n(&r->active_epoch, __ATOMIC_ACQUIRE);
        if (v & 1u) {
            active_n++;
            uint64_t ep = v >> 1;
            if (ep < min_ep) min_ep = ep;
        }
    }
    out->readers_active_now = active_n;
    out->min_active_epoch = active_n ? min_ep : 0;
    out->reclaim_mode = __atomic_load_n(&_scion_objc_cache_need_fence, __ATOMIC_RELAXED) ? 2u : 1u;
    if (g_retired_count > 0) {
        out->retention_reason = g_cache_barrier_failed ? 2u : (active_n > 0 ? 1u : 0u);
    }
    pthread_mutex_unlock(&cache_lock);
}
