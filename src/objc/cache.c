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
 *   whose retire_epoch < min_active_epoch. */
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

/* Globals read by msgsend_x86_64.s / msgsend_arm64.s */
struct ctable *_scion_objc_cache;
uint64_t _scion_objc_cache_epoch = 1;
uint32_t _scion_objc_cache_need_fence = 1; /* conservative default until init verifies UI_MEMBARRIER */
uint64_t _scion_objc_tsd_off;

static pthread_mutex_t cache_lock; /* leaf mutex: never call user code while held; order: rtlock -> cache_lock */
static struct cache_reader *g_cache_readers;
static uint64_t g_cache_readers_live, g_cache_readers_total;
static struct retired_node *g_retired_head, *g_retired_tail, *g_rnode_free;
static uint64_t g_retired_count, g_retired_bytes, g_retired_peak_bytes;
static uint64_t g_cache_active_cap, g_cache_active_bytes;
static uint64_t g_cache_reclaimed_tables, g_cache_reclaimed_bytes;
static uint64_t g_cache_freed_tables, g_cache_freed_bytes;
static uint64_t g_cache_reused_tables, g_cache_reused_bytes;
static uint64_t g_cache_flushes, g_cache_grows, g_cache_flush_seq;
static struct ctable *g_reuse_table; /* bounded 1-table reuse pool for steady-state invalidations */
static size_t g_reuse_cap, g_reuse_bytes;
static int g_cache_poison;           /* SCION_CACHE_POISON=1 (test-only): disable reuse pool and poison freed tables */
static int g_cache_barrier_failed;

static int cache_host_membarrier(int query_only) {
    return (int)scion_hc[HC_ui](UI_MEMBARRIER, (int64_t)query_only, 0, 0, 0, 0);
}

static struct ctable *new_ctable(size_t n) {
    struct ctable *t = calloc(1, sizeof *t + n * sizeof(struct centry));
    if (!t) return 0;
    t->mask = n - 1;
    t->maskshift = (n - 1) << 5;
    return t;
}

static size_t cidx(Class c, SEL s, size_t mask) {
    return (((uintptr_t)c >> 4) ^ ((uintptr_t)s >> 3)) & mask;
}

static void cache_reclaim_locked(void) {
    if (!g_retired_head) return;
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
        g_retired_head = rn->next;
        if (!g_retired_head) g_retired_tail = 0;
        g_retired_count--;
        g_retired_bytes -= rn->bytes;
        g_cache_reclaimed_tables++;
        g_cache_reclaimed_bytes += rn->bytes;

        struct ctable *t = rn->table;
        size_t cap = rn->cap, bytes = rn->bytes;
        rn->next = g_rnode_free;
        g_rnode_free = rn;

        if (!g_cache_poison && !g_reuse_table && cap == g_cache_active_cap) {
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
    size_t bytes = sizeof(struct ctable) + n * sizeof(struct centry);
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
    size_t old_cap = old_t ? (old_t->mask + 1) : 0;
    size_t old_bytes = old_t ? (sizeof(struct ctable) + old_cap * sizeof(struct centry)) : 0;

    __atomic_store_n(&_scion_objc_cache, new_t, __ATOMIC_RELEASE);
    g_cache_active_cap = new_cap;
    g_cache_active_bytes = sizeof(struct ctable) + new_cap * sizeof(struct centry);

    uint64_t retire_ep = __atomic_load_n(&_scion_objc_cache_epoch, __ATOMIC_RELAXED);
    __atomic_store_n(&_scion_objc_cache_epoch, retire_ep + 1, __ATOMIC_RELEASE);

    if (!old_t) return;

    struct retired_node *rn = g_rnode_free;
    if (rn) g_rnode_free = rn->next;
    else rn = malloc(sizeof *rn);
    if (rn) {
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

    if (!__atomic_load_n(&_scion_objc_cache_need_fence, __ATOMIC_RELAXED)) {
        if (!cache_host_membarrier(0)) {
            __atomic_store_n(&_scion_objc_cache_need_fence, 1, __ATOMIC_RELEASE);
            g_cache_barrier_failed = 1;
            return;
        }
    } else {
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
    if (g_retired_head) cache_reclaim_locked();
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
    _scion_objc_cache = new_ctable(4096);
    g_cache_active_cap = 4096;
    g_cache_active_bytes = sizeof(struct ctable) + 4096 * sizeof(struct centry);
    _scion_objc_cache_reader_ensure();
    atexit(cache_atexit);
}

uint64_t _scion_objc_cache_flush_seq(void) {
    return __atomic_load_n(&g_cache_flush_seq, __ATOMIC_ACQUIRE);
}

void _scion_objc_cache_fill(Class c, SEL s, IMP imp, uint64_t expected_flush_seq) {
    pthread_mutex_lock(&cache_lock);
    /* If any cache_flush() occurred after find_method() began, skip caching a potentially stale IMP. */
    if (__atomic_load_n(&g_cache_flush_seq, __ATOMIC_RELAXED) != expected_flush_seq) {
        pthread_mutex_unlock(&cache_lock);
        return;
    }
    struct ctable *t = _scion_objc_cache;
    if ((t->used + 1) * 4 > (t->mask + 1) * 3) {
        size_t new_cap = (t->mask + 1) * 2;
        struct ctable *n = cache_alloc_table_locked(new_cap);
        if (!n) { pthread_mutex_unlock(&cache_lock); return; }
        for (size_t i = 0; i <= t->mask; i++) if (t->e[i].isa) {
            size_t j = cidx(t->e[i].isa, t->e[i].sel, n->mask);
            while (n->e[j].isa) j = (j + 1) & n->mask;
            n->e[j] = t->e[i]; n->used++;
        }
        g_cache_grows++;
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
    size_t cap = cur ? (cur->mask + 1) : 4096;
    struct ctable *n = cache_alloc_table_locked(cap);
    if (n) {
        g_cache_flushes++;
        __atomic_store_n(&g_cache_flush_seq, g_cache_flushes, __ATOMIC_RELEASE);
        cache_publish_and_retire_locked(n, cap);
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

void _scion_objc_cache_stats(struct ScionObjcCacheStats *out) {
    if (!out) return;
    memset(out, 0, sizeof *out);
    pthread_mutex_lock(&cache_lock);
    struct ctable *cur = _scion_objc_cache;
    out->active_tables = cur ? 1 : 0;
    out->active_capacity = cur ? (uint64_t)(cur->mask + 1) : 0;
    out->active_used = cur ? (uint64_t)cur->used : 0;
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
