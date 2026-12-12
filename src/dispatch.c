/* dispatch.c — Blocks runtime (libclosure ABI) and libdispatch for scion's libSystem.
 * Built only on public pthread/malloc/kqueue APIs. Written from the public Block ABI spec and
 * the libdispatch API contract. */
#include <stdint.h>
#include <stddef.h>

typedef uint64_t pthread_mutex_t[8];
typedef uint64_t pthread_cond_t[6];
void *malloc(size_t); void free(void *); void *calloc(size_t, size_t); void *realloc(void *, size_t);
void *memmove(void *, const void *, size_t); void *memcpy(void *, const void *, size_t);
size_t strlen(const char *);
int munmap(void *, size_t);
long write(int, const void *, size_t);
void abort(void);
int pthread_mutex_lock(void *); int pthread_mutex_unlock(void *);
int pthread_cond_wait(void *, void *); int pthread_cond_signal(void *); int pthread_cond_broadcast(void *);
struct timespec { int64_t tv_sec, tv_nsec; };
int pthread_cond_timedwait_relative_np(void *, void *, const struct timespec *);
int pthread_attr_init(uint64_t *);
int pthread_attr_setdetachstate(uint64_t *, int);
int pthread_attr_destroy(uint64_t *);
int pthread_create(void **, const void *, void *(*)(void *), void *);
int pthread_detach(void *);
int pthread_key_create(unsigned long *, void (*)(void *));
void *pthread_getspecific(unsigned long);
int pthread_setspecific(unsigned long, const void *);
int pthread_main_np(void);
uint64_t mach_absolute_time(void);
long sysconf(int);
void *pthread_self(void);
int usleep(uint32_t);

/* ===================================================================== Blocks */
enum {
    BLOCK_DEALLOCATING = 0x0001, BLOCK_REFCOUNT_MASK = 0xfffe, BLOCK_NEEDS_FREE = 1 << 24,
    BLOCK_HAS_COPY_DISPOSE = 1 << 25, BLOCK_IS_GLOBAL = 1 << 28, BLOCK_BYREF_LAYOUT_EXTENDED = 1 << 28,
    BLOCK_FIELD_IS_OBJECT = 3, BLOCK_FIELD_IS_BLOCK = 7, BLOCK_FIELD_IS_BYREF = 8, BLOCK_FIELD_IS_WEAK = 16,
    BLOCK_BYREF_CALLER = 128,
};
struct Block_descriptor { uint64_t reserved, size; void (*copy)(void *, const void *); void (*dispose)(const void *); };
struct Block_layout { void *isa; volatile int32_t flags; int32_t reserved; void (*invoke)(void *, ...); struct Block_descriptor *descriptor; };
struct Block_byref { void *isa; struct Block_byref *forwarding; volatile int32_t flags; uint32_t size;
                     void (*keep)(struct Block_byref *, struct Block_byref *); void (*destroy)(struct Block_byref *); };

void *_NSConcreteStackBlock[32], *_NSConcreteMallocBlock[32], *_NSConcreteGlobalBlock[32];
void *_NSConcreteAutoBlock[32], *_NSConcreteFinalizingBlock[32], *_NSConcreteWeakBlockVariable[32];

/* libobjc installs retain/release for captured objects (same entry point Apple's runtime uses) */
struct Block_callbacks_RR { size_t size; void (*retain)(const void *); void (*release)(const void *); void (*destructInstance)(const void *); };
static void nop_obj(const void *o) {}
static void (*retain_obj)(const void *) = nop_obj, (*release_obj)(const void *) = nop_obj;
void _Block_use_RR2(const struct Block_callbacks_RR *cb) { retain_obj = cb->retain; release_obj = cb->release; }

static void latch_incr(volatile int32_t *f) {
    int32_t old = __atomic_load_n(f, __ATOMIC_RELAXED);
    while ((old & BLOCK_REFCOUNT_MASK) != BLOCK_REFCOUNT_MASK &&
           !__atomic_compare_exchange_n(f, &old, old + 2, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)) ;
}
static int latch_decr(volatile int32_t *f) { /* 1 when the count reached zero */
    int32_t old = __atomic_load_n(f, __ATOMIC_RELAXED);
    for (;;) {
        if ((old & BLOCK_REFCOUNT_MASK) == BLOCK_REFCOUNT_MASK) return 0;
        if ((old & BLOCK_REFCOUNT_MASK) == 0) return 0;
        int32_t nw = (old & BLOCK_REFCOUNT_MASK) == 2 ? ((old - 2) | BLOCK_DEALLOCATING) : old - 2;
        if (__atomic_compare_exchange_n(f, &old, nw, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)) return (old & BLOCK_REFCOUNT_MASK) == 2;
    }
}
void *_Block_copy(const void *arg) {
    struct Block_layout *b = (struct Block_layout *)arg;
    if (!b) return 0;
    if (b->flags & BLOCK_NEEDS_FREE) { latch_incr(&b->flags); return b; }
    if (b->flags & BLOCK_IS_GLOBAL) return b;
    struct Block_layout *r = malloc(b->descriptor->size);
    if (!r) return 0;
    memmove(r, b, b->descriptor->size);
    r->flags &= ~(BLOCK_REFCOUNT_MASK | BLOCK_DEALLOCATING);
    r->flags |= BLOCK_NEEDS_FREE | 2;
    r->isa = _NSConcreteMallocBlock;
    if (b->flags & BLOCK_HAS_COPY_DISPOSE) b->descriptor->copy(r, b);
    return r;
}
void _Block_release(const void *arg) {
    struct Block_layout *b = (struct Block_layout *)arg;
    if (!b || (b->flags & BLOCK_IS_GLOBAL) || !(b->flags & BLOCK_NEEDS_FREE)) return;
    if (latch_decr(&b->flags)) {
        if (b->flags & BLOCK_HAS_COPY_DISPOSE) b->descriptor->dispose(b);
        free(b);
    }
}
static struct Block_byref *byref_copy(struct Block_byref *src) {
    if ((src->forwarding->flags & BLOCK_REFCOUNT_MASK) == 0) { /* still on the stack: move to the heap */
        struct Block_byref *c = malloc(src->size);
        c->isa = 0;
        c->flags = src->flags | BLOCK_NEEDS_FREE | 4; /* one for the caller, one for the stack */
        c->forwarding = c; src->forwarding = c; c->size = src->size;
        if (src->flags & BLOCK_HAS_COPY_DISPOSE) {
            c->keep = src->keep; c->destroy = src->destroy;
            size_t hdr = sizeof *c;
            if (src->flags & BLOCK_BYREF_LAYOUT_EXTENDED) { ((void **)(c + 1))[0] = ((void **)(src + 1))[0]; hdr += 8; }
            (void)hdr;
            src->keep(c, src);
        } else memmove(&c->keep, &src->keep, src->size - 24);
    } else if (src->forwarding->flags & BLOCK_NEEDS_FREE) latch_incr(&src->forwarding->flags);
    return src->forwarding;
}
static void byref_release(struct Block_byref *b) {
    b = b->forwarding;
    if (!(b->flags & BLOCK_NEEDS_FREE)) return;
    if (latch_decr(&b->flags)) { if (b->flags & BLOCK_HAS_COPY_DISPOSE) b->destroy(b); free(b); }
}
void _Block_object_assign(void *dst, const void *obj, int flags) {
    switch (flags & (BLOCK_FIELD_IS_OBJECT | BLOCK_FIELD_IS_BLOCK | BLOCK_FIELD_IS_BYREF | BLOCK_FIELD_IS_WEAK | BLOCK_BYREF_CALLER)) {
    case BLOCK_FIELD_IS_OBJECT: retain_obj(obj); *(const void **)dst = obj; break;
    case BLOCK_FIELD_IS_BLOCK: *(void **)dst = _Block_copy(obj); break;
    case BLOCK_FIELD_IS_BYREF | BLOCK_FIELD_IS_WEAK:
    case BLOCK_FIELD_IS_BYREF: *(void **)dst = byref_copy((struct Block_byref *)obj); break;
    default: *(const void **)dst = obj; break; /* BYREF_CALLER variants: plain assignment */
    }
}
void _Block_object_dispose(const void *obj, int flags) {
    switch (flags & (BLOCK_FIELD_IS_OBJECT | BLOCK_FIELD_IS_BLOCK | BLOCK_FIELD_IS_BYREF | BLOCK_FIELD_IS_WEAK | BLOCK_BYREF_CALLER)) {
    case BLOCK_FIELD_IS_BYREF | BLOCK_FIELD_IS_WEAK:
    case BLOCK_FIELD_IS_BYREF: byref_release((struct Block_byref *)obj); break;
    case BLOCK_FIELD_IS_BLOCK: _Block_release(obj); break;
    case BLOCK_FIELD_IS_OBJECT: release_obj(obj); break;
    default: break;
    }
}
static void call_block(void *b) { ((void (*)(void *))((struct Block_layout *)b)->invoke)(b); }

/* ===================================================================== libdispatch */
typedef void (*dfunc)(void *);

/* Common header for every dispatch object so dispatch_retain/release, ARC (OS_dispatch_object),
 * context, and finalizers share one uniform, thread-safe lifecycle. */
#define DOBJ_MAGIC 0x5343444fu /* "SCDO" */
#define DOBJ_IMMORTAL ((int32_t)-1)

enum { DK_QUEUE = 0, DK_GROUP, DK_SEMAPHORE, DK_SOURCE, DK_DATA, DK_IO, DK_ATTR, DK_COUNT };

struct dobj_hdr {
    void *isa;
    uint32_t magic;
    uint16_t kind;
    uint16_t flags;
    volatile int32_t refs; /* atomic refcount; DOBJ_IMMORTAL for global/static objects */
    void *ctx;
    dfunc finalizer;
};

static volatile int64_t g_live_dispatch_objs;

/* Every dispatch object starts with an isa: libobjc copies its OS_dispatch_object class here, so ARC code can
 * objc_retain/objc_release queues, groups and semaphores (as on macOS, where they are Objective-C objects). */
void *_dispatch_object_class[32];
/* The Objective-C class of each kind of object (OS_dispatch_queue, ...), set by libobjc when it loads: Swift casts
 * (a source to DispatchSourceTimer) look at the real class. Until then, the copy above. */
static void *dk_class[DK_COUNT];
void *_scion_dispatch_isa(int k) {
    void *c = __atomic_load_n(&dk_class[k], __ATOMIC_ACQUIRE);
    return c ? c : (void *)_dispatch_object_class;
}
#define ISA(k) _scion_dispatch_isa(DK_##k)

static void dobj_init(struct dobj_hdr *h, int kind) {
    h->isa = _scion_dispatch_isa(kind);
    h->magic = DOBJ_MAGIC;
    h->kind = (uint16_t)kind;
    h->flags = 0;
    h->refs = 1;
    h->ctx = 0;
    h->finalizer = 0;
    __atomic_fetch_add(&g_live_dispatch_objs, 1, __ATOMIC_RELAXED);
}

static void dobj_dispose(void *o);

static int dobj_is_valid(void *o) {
    return o && ((struct dobj_hdr *)o)->magic == DOBJ_MAGIC;
}

void dispatch_retain(void *o) {
    if (!dobj_is_valid(o)) return;
    struct dobj_hdr *h = (struct dobj_hdr *)o;
    int32_t old = __atomic_load_n(&h->refs, __ATOMIC_RELAXED);
    for (;;) {
        if (old == DOBJ_IMMORTAL || old <= 0) return;
        if (__atomic_compare_exchange_n(&h->refs, &old, old + 1, 0, __ATOMIC_RELAXED, __ATOMIC_RELAXED))
            return;
    }
}

static int dobj_try_retain(void *o) {
    if (!dobj_is_valid(o)) return 0;
    struct dobj_hdr *h = (struct dobj_hdr *)o;
    int32_t old = __atomic_load_n(&h->refs, __ATOMIC_RELAXED);
    for (;;) {
        if (old == DOBJ_IMMORTAL) return 1;
        if (old <= 0) return 0;
        if (__atomic_compare_exchange_n(&h->refs, &old, old + 1, 0, __ATOMIC_ACQ_REL, __ATOMIC_RELAXED))
            return 1;
    }
}

void dispatch_release(void *o) {
    if (!dobj_is_valid(o)) return;
    struct dobj_hdr *h = (struct dobj_hdr *)o;
    int32_t old = __atomic_load_n(&h->refs, __ATOMIC_RELAXED);
    for (;;) {
        if (old == DOBJ_IMMORTAL || old <= 0) return;
        if (__atomic_compare_exchange_n(&h->refs, &old, old - 1, 0, __ATOMIC_ACQ_REL, __ATOMIC_RELAXED)) {
            if (old == 1) dobj_dispose(o);
            return;
        }
    }
}

unsigned long _scion_dispatch_retain_count(void *o) {
    if (!dobj_is_valid(o)) return ~(unsigned long)0;
    int32_t r = __atomic_load_n(&((struct dobj_hdr *)o)->refs, __ATOMIC_RELAXED);
    return r == DOBJ_IMMORTAL ? ~(unsigned long)0 : (unsigned long)r;
}

/* ===================================================================== Queues */
struct ditem {
    dfunc fn;
    void *ctx;
    int is_barrier;
    struct ditem *next;
};

struct dqueue {
    struct dobj_hdr hdr;
    char *label_owned;
    const char *label;
    int serial;          /* 1 = serial (incl. main), 0 = concurrent */
    int is_main;         /* 1 = _dispatch_main_q */
    int is_global;       /* 1 = global_q[0..5] */
    unsigned qos;        /* QOS_CLASS_* */
    int relpri;
    struct dqueue *target; /* retained target queue, if any */
    pthread_mutex_t lock;
    struct ditem *head, *tail;
    int running;         /* serial queue: drain or sync is active */
    int active;          /* custom concurrent queue: active regular items */
    int barrier_running; /* custom concurrent queue: barrier item is running exclusively */
};

struct dqueue_attr {
    struct dobj_hdr hdr;
    int concurrent;
    unsigned qos;
    int relpri;
    int inactive;
};

/* set by AppKit: wakes the main thread when it sleeps in the event loop */
void (*_scion_main_wake)(void);
void (*_scion_main_rl_wake)(void);   /* Foundation: the main NSRunLoop */
static pthread_cond_t main_cv;        /* zero = initialized, as pool_cv */

#define STATIC_HDR(k) { _dispatch_object_class, DOBJ_MAGIC, (k), 0, DOBJ_IMMORTAL, 0, 0 }

struct dqueue _dispatch_main_q = {
    STATIC_HDR(DK_QUEUE), 0, "com.apple.main-thread", 1, 1, 0, 0x21, 0, 0
};
struct dqueue_attr _dispatch_queue_attr_concurrent = {
    STATIC_HDR(DK_ATTR), 1, 0x15, 0, 0
};
static struct dqueue global_q[6] = {
    { STATIC_HDR(DK_QUEUE), 0, "com.apple.root.default-qos",          0, 0, 1, 0x15, 0, 0 },
    { STATIC_HDR(DK_QUEUE), 0, "com.apple.root.user-interactive-qos", 0, 0, 1, 0x21, 0, 0 },
    { STATIC_HDR(DK_QUEUE), 0, "com.apple.root.user-initiated-qos",   0, 0, 1, 0x19, 0, 0 },
    { STATIC_HDR(DK_QUEUE), 0, "com.apple.root.utility-qos",          0, 0, 1, 0x11, 0, 0 },
    { STATIC_HDR(DK_QUEUE), 0, "com.apple.root.background-qos",       0, 0, 1, 0x09, 0, 0 },
    { STATIC_HDR(DK_QUEUE), 0, "com.apple.root.low-qos",              0, 0, 1, 0x09, 0, 0 },
};

/* Immortal queue-attribute singletons for QoS classes (callers do not release queue attrs) */
static struct dqueue_attr attr_qos_table[2][6] = {
    {
        { STATIC_HDR(DK_ATTR), 0, 0x15, 0, 0 }, { STATIC_HDR(DK_ATTR), 0, 0x21, 0, 0 },
        { STATIC_HDR(DK_ATTR), 0, 0x19, 0, 0 }, { STATIC_HDR(DK_ATTR), 0, 0x11, 0, 0 },
        { STATIC_HDR(DK_ATTR), 0, 0x09, 0, 0 }, { STATIC_HDR(DK_ATTR), 0, 0x00, 0, 0 },
    },
    {
        { STATIC_HDR(DK_ATTR), 1, 0x15, 0, 0 }, { STATIC_HDR(DK_ATTR), 1, 0x21, 0, 0 },
        { STATIC_HDR(DK_ATTR), 1, 0x19, 0, 0 }, { STATIC_HDR(DK_ATTR), 1, 0x11, 0, 0 },
        { STATIC_HDR(DK_ATTR), 1, 0x09, 0, 0 }, { STATIC_HDR(DK_ATTR), 1, 0x00, 0, 0 },
    },
};

/* ===================================================================== Active queue stack (TLS) */
struct dqueue_frame {
    struct dqueue *q;
    int is_barrier;
    struct dqueue_frame *prev;
};

static unsigned long cur_key;
static volatile long cur_once;
void dispatch_once_f(volatile long *pred, void *ctx, dfunc fn);
static void cur_key_init(void *u) { (void)u; pthread_key_create(&cur_key, 0); }

static struct dqueue_frame *cur_frame_get(void) {
    dispatch_once_f(&cur_once, 0, cur_key_init);
    return (struct dqueue_frame *)pthread_getspecific(cur_key);
}
static void cur_frame_push(struct dqueue_frame *f, struct dqueue *q, int is_barrier) {
    dispatch_once_f(&cur_once, 0, cur_key_init);
    f->q = q;
    f->is_barrier = is_barrier;
    f->prev = (struct dqueue_frame *)pthread_getspecific(cur_key);
    pthread_setspecific(cur_key, f);
}
static void cur_frame_pop(struct dqueue_frame *f) {
    pthread_setspecific(cur_key, f->prev);
}

/* ===================================================================== Worker pool & lazy watchdog */
#define POOL_MAX_THREADS        256
#define POOL_OVERCOMMIT_IDLE_NS 1000000000ll  /* 1 s idle retirement for overcommit workers */
#define WATCHDOG_IDLE_NS        5000000000ll  /* 5 s idle retirement for watchdog */

static pthread_mutex_t pool_lock;
static pthread_cond_t pool_cv;
static pthread_cond_t watchdog_cv;
static struct ditem *pool_head, *pool_tail;
static int pool_threads, pool_idle, pool_len, watchdog_on;
static unsigned long pool_taken;

static int pool_base_limit(void) {
    long ncpu = sysconf(58);
    if (ncpu < 2) ncpu = 2;
    long lim = ncpu * 2;
    if (lim > POOL_MAX_THREADS) lim = POOL_MAX_THREADS;
    return (int)lim;
}

/* Test-only fault-injection hook for deterministic pthread_create failure testing (zero overhead when 0). */
static int g_debug_fail_create;
static uint64_t g_pool_create_fails;
static int g_pool_warned;
static int g_pool_needs_worker;
void _scion_dispatch_debug_fail_create(int n) {
    __atomic_store_n(&g_debug_fail_create, n, __ATOMIC_RELEASE);
}
uint64_t _scion_dispatch_debug_create_fails(void) {
    return __atomic_load_n(&g_pool_create_fails, __ATOMIC_ACQUIRE);
}
static int dispatch_spawn_detached(void *(*fn)(void *), void *arg) {
    int f = __atomic_load_n(&g_debug_fail_create, __ATOMIC_ACQUIRE);
    while (f > 0) {
        if (__atomic_compare_exchange_n(&g_debug_fail_create, &f, f - 1, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
            __atomic_fetch_add(&g_pool_create_fails, 1, __ATOMIC_RELAXED);
            return 35; /* EAGAIN */
        }
    }
    uint64_t attr[8];
    pthread_attr_init(attr);
    pthread_attr_setdetachstate(attr, 2); /* PTHREAD_CREATE_DETACHED */
    void *t = 0;
    int rc = pthread_create(&t, attr, fn, arg);
    pthread_attr_destroy(attr);
    if (rc != 0) __atomic_fetch_add(&g_pool_create_fails, 1, __ATOMIC_RELAXED);
    return rc;
}

/* Lazily-created base workers (<= base_limit) remain parked once created so repeated bursts avoid
 * thread-creation latency. Overcommit workers (> base_limit) and the lazy watchdog are created
 * detached, retire cleanly after their idle timeout, and are fully reaped by the host layer
 * (reclaiming Win32 HANDLEs, Linux pthreads, gthread slots, guest stacks, and returning ARM64 JITs). */
static void *worker(void *a) {
    int base_limit = pool_base_limit();
    pthread_mutex_lock(&pool_lock);
    for (;;) {
        while (!pool_head) {
            pool_idle++;
            if (pool_threads > base_limit) {
                struct timespec ts = { POOL_OVERCOMMIT_IDLE_NS / 1000000000ll, POOL_OVERCOMMIT_IDLE_NS % 1000000000ll };
                int rc = pthread_cond_timedwait_relative_np(&pool_cv, &pool_lock, &ts);
                pool_idle--;
                if (!pool_head && rc != 0 && pool_threads > base_limit) {
                    pool_threads--;
                    pthread_mutex_unlock(&pool_lock);
                    return a;
                }
            } else {
                pthread_cond_wait(&pool_cv, &pool_lock);
                pool_idle--;
            }
        }
        struct ditem *it = pool_head;
        pool_head = it->next;
        if (!pool_head) pool_tail = 0;
        pool_len--;
        pool_taken++;
        pthread_mutex_unlock(&pool_lock);

        it->fn(it->ctx);
        free(it);

        pthread_mutex_lock(&pool_lock);
    }
}

/* Lazy overcommit watchdog: never created while idle; sleeps on watchdog_cv when pool_len <= pool_idle,
 * spawns an overcommit worker if work is stalled for 20 ms, and retires cleanly after WATCHDOG_IDLE_NS. */
static void *watchdog(void *a) {
    pthread_mutex_lock(&pool_lock);
    for (;;) {
        while (pool_len <= pool_idle) {
            struct timespec ts = { WATCHDOG_IDLE_NS / 1000000000ll, WATCHDOG_IDLE_NS % 1000000000ll };
            int rc = pthread_cond_timedwait_relative_np(&watchdog_cv, &pool_lock, &ts);
            if (pool_len <= pool_idle && rc != 0) {
                watchdog_on = 0;
                pthread_mutex_unlock(&pool_lock);
                return a;
            }
        }
        unsigned long last = pool_taken;
        pthread_mutex_unlock(&pool_lock);

        usleep(20000);

        pthread_mutex_lock(&pool_lock);
        if (pool_len && !pool_idle && pool_taken == last && pool_threads < POOL_MAX_THREADS) {
            pool_threads++;
            pthread_mutex_unlock(&pool_lock);
            if (dispatch_spawn_detached(worker, 0) != 0) {
                pthread_mutex_lock(&pool_lock);
                pool_threads--;
            } else {
                pthread_mutex_lock(&pool_lock);
            }
        }
    }
}

static void pool_push(dfunc fn, void *ctx) {
    struct ditem *it = malloc(sizeof *it);
    if (!it) return;
    it->fn = fn;
    it->ctx = ctx;
    it->is_barrier = 0;
    it->next = 0;

    int base_limit = pool_base_limit();
    int spawn_worker = 0, spawn_watchdog = 0, wake_watchdog = 0;

    pthread_mutex_lock(&pool_lock);
    if (pool_tail) pool_tail->next = it; else pool_head = it;
    pool_tail = it;
    pool_len++;
    if (pool_len > pool_idle || pool_threads == 0) {
        if (pool_threads < base_limit || pool_threads == 0) {
            pool_threads++;
            spawn_worker = 1;
        } else if (!watchdog_on) {
            watchdog_on = 1;
            spawn_watchdog = 1;
        } else {
            wake_watchdog = 1;
        }
    }
    pthread_cond_signal(&pool_cv);
    if (wake_watchdog) pthread_cond_signal(&watchdog_cv);
    pthread_mutex_unlock(&pool_lock);

    if (spawn_worker) {
        if (dispatch_spawn_detached(worker, 0) == 0) {
            __atomic_store_n(&g_pool_needs_worker, 0, __ATOMIC_RELEASE);
        } else {
            /* Never drain queued items inline on the calling thread (violates dispatch_async and
             * can deadlock callers holding locks or waiting on async return). Perform bounded
             * retries if no worker exists at all; otherwise keep items queued for the next push. */
            int ok = 0;
            for (int attempt = 0; attempt < 2 && !ok; attempt++) {
                pthread_mutex_lock(&pool_lock);
                int need_retry = (pool_threads == 1 && pool_head != 0); /* our reserved slot is the only one */
                pthread_mutex_unlock(&pool_lock);
                if (!need_retry) break;
                usleep(1000);
                if (dispatch_spawn_detached(worker, 0) == 0) ok = 1;
            }
            if (ok) {
                __atomic_store_n(&g_pool_needs_worker, 0, __ATOMIC_RELEASE);
            } else {
                pthread_mutex_lock(&pool_lock);
                pool_threads--;
                int empty_pool = (pool_threads == 0 && pool_head != 0);
                if (empty_pool) __atomic_store_n(&g_pool_needs_worker, 1, __ATOMIC_RELEASE);
                pthread_mutex_unlock(&pool_lock);
                if (empty_pool && !__atomic_exchange_n(&g_pool_warned, 1, __ATOMIC_ACQ_REL)) {
                    static const char msg[] = "[scion] dispatch: worker creation failed; queued work deferred until next retry\n";
                    (void)write(2, msg, sizeof(msg) - 1);
                }
            }
        }
    } else if (spawn_watchdog) {
        if (dispatch_spawn_detached(watchdog, 0) != 0) {
            pthread_mutex_lock(&pool_lock);
            watchdog_on = 0;
            pthread_mutex_unlock(&pool_lock);
        }
    }
}

static void pool_kick_deferred(void) {
    if (!__atomic_load_n(&g_pool_needs_worker, __ATOMIC_ACQUIRE)) return;
    pthread_mutex_lock(&pool_lock);
    if (pool_threads > 0 || !pool_head) {
        __atomic_store_n(&g_pool_needs_worker, 0, __ATOMIC_RELEASE);
        pthread_mutex_unlock(&pool_lock);
        return;
    }
    pool_threads++;
    pthread_mutex_unlock(&pool_lock);

    if (dispatch_spawn_detached(worker, 0) == 0) {
        __atomic_store_n(&g_pool_needs_worker, 0, __ATOMIC_RELEASE);
        pthread_mutex_lock(&pool_lock);
        pthread_cond_broadcast(&pool_cv);
        pthread_mutex_unlock(&pool_lock);
    } else {
        pthread_mutex_lock(&pool_lock);
        pool_threads--;
        pthread_mutex_unlock(&pool_lock);
    }
}

void _scion_dispatch_stats(int *threads, int *idle, int *watchdog_active, int64_t *live_objs) {
    pthread_mutex_lock(&pool_lock);
    if (threads) *threads = pool_threads;
    if (idle) *idle = pool_idle;
    if (watchdog_active) *watchdog_active = watchdog_on;
    pthread_mutex_unlock(&pool_lock);
    if (live_objs) *live_objs = __atomic_load_n(&g_live_dispatch_objs, __ATOMIC_RELAXED);
}

/* ===================================================================== Queue execution */
struct global_job {
    struct dqueue *q;
    dfunc fn;
    void *ctx;
};
static void global_job_run(void *p) {
    struct global_job *j = p;
    struct dqueue_frame f;
    cur_frame_push(&f, j->q, 0);
    j->fn(j->ctx);
    cur_frame_pop(&f);
    free(j);
}

/* Custom concurrent queue execution with FIFO reader/writer barrier semantics */
struct conc_job {
    struct dqueue *q;
    dfunc fn;
    void *ctx;
    int is_barrier;
};
static void conc_job_run(void *p);

static void conc_dispatch_item(struct dqueue *q, struct ditem *it, int is_barrier) {
    struct conc_job *j = malloc(sizeof *j);
    if (!j) {
        free(it);
        pthread_mutex_lock(&q->lock);
        if (is_barrier) q->barrier_running = 0;
        else if (q->active > 0) q->active--;
        pthread_mutex_unlock(&q->lock);
        dispatch_release(q);
        return;
    }
    j->q = q;
    j->fn = it->fn;
    j->ctx = it->ctx;
    j->is_barrier = is_barrier;
    free(it);
    pool_push(conc_job_run, j);
}

static void concurrent_advance(struct dqueue *q, int was_barrier) {
    struct ditem *to_run_head = 0, *to_run_tail = 0;
    struct ditem *barrier_to_run = 0;

    pthread_mutex_lock(&q->lock);
    if (was_barrier) q->barrier_running = 0;
    else q->active--;

    if (!q->barrier_running && q->head) {
        if (q->head->is_barrier) {
            if (q->active == 0) {
                barrier_to_run = q->head;
                q->head = barrier_to_run->next;
                if (!q->head) q->tail = 0;
                barrier_to_run->next = 0;
                q->barrier_running = 1;
            }
        } else {
            while (q->head && !q->head->is_barrier) {
                struct ditem *it = q->head;
                q->head = it->next;
                if (!q->head) q->tail = 0;
                it->next = 0;
                q->active++;
                if (to_run_tail) to_run_tail->next = it; else to_run_head = it;
                to_run_tail = it;
            }
        }
    }
    pthread_mutex_unlock(&q->lock);

    if (barrier_to_run) {
        conc_dispatch_item(q, barrier_to_run, 1);
    } else {
        while (to_run_head) {
            struct ditem *it = to_run_head;
            to_run_head = it->next;
            it->next = 0;
            conc_dispatch_item(q, it, 0);
        }
    }
    dispatch_release(q);
}

static void conc_job_run(void *p) {
    struct conc_job *j = p;
    struct dqueue *q = j->q;
    dfunc fn = j->fn;
    void *ctx = j->ctx;
    int is_barrier = j->is_barrier;
    free(j);

    struct dqueue_frame f;
    cur_frame_push(&f, q, is_barrier);
    fn(ctx);
    cur_frame_pop(&f);

    concurrent_advance(q, is_barrier);
}

static void concurrent_enqueue(struct dqueue *q, void *ctx, dfunc fn, int is_barrier) {
    dispatch_retain(q);
    pthread_mutex_lock(&q->lock);
    int run_now = 0;
    if (!q->barrier_running && !q->head) {
        if (is_barrier) {
            if (q->active == 0) {
                q->barrier_running = 1;
                run_now = 1;
            }
        } else {
            q->active++;
            run_now = 1;
        }
    }
    if (run_now) {
        pthread_mutex_unlock(&q->lock);
        struct conc_job *j = malloc(sizeof *j);
        if (!j) {
            concurrent_advance(q, is_barrier);
            return;
        }
        j->q = q;
        j->fn = fn;
        j->ctx = ctx;
        j->is_barrier = is_barrier;
        pool_push(conc_job_run, j);
        return;
    }
    struct ditem *it = malloc(sizeof *it);
    if (!it) {
        pthread_mutex_unlock(&q->lock);
        dispatch_release(q);
        return;
    }
    it->fn = fn;
    it->ctx = ctx;
    it->is_barrier = is_barrier;
    it->next = 0;
    if (q->tail) q->tail->next = it; else q->head = it;
    q->tail = it;
    pthread_mutex_unlock(&q->lock);
}

/* Serial queue drain: holds a reference to `q` while running. */
static void drain(void *qp) {
    struct dqueue *q = qp;
    struct dqueue_frame f;
    cur_frame_push(&f, q, 1);
    for (;;) {
        pthread_mutex_lock(&q->lock);
        struct ditem *it = q->head;
        if (!it) {
            q->running = 0;
            pthread_mutex_unlock(&q->lock);
            cur_frame_pop(&f);
            dispatch_release(q);
            return;
        }
        q->head = it->next;
        if (!q->head) q->tail = 0;
        pthread_mutex_unlock(&q->lock);

        it->fn(it->ctx);
        free(it);
    }
}

void dispatch_async_f(struct dqueue *q, void *ctx, dfunc fn) {
    if (!q || !fn) return;
    if (q->is_global) {
        struct global_job *j = malloc(sizeof *j);
        if (!j) return;
        j->q = q; j->fn = fn; j->ctx = ctx;
        pool_push(global_job_run, j);
        return;
    }
    if (!q->serial) {
        concurrent_enqueue(q, ctx, fn, 0);
        return;
    }
    struct ditem *it = malloc(sizeof *it);
    if (!it) return;
    it->fn = fn; it->ctx = ctx; it->is_barrier = 0; it->next = 0;

    pthread_mutex_lock(&q->lock);
    if (q->tail) q->tail->next = it; else q->head = it;
    q->tail = it;
    int start = !q->running && !q->is_main;
    struct dqueue *target = 0;
    if (start) {
        q->running = 1;
        dispatch_retain(q); /* released when drain() finishes */
        target = q->target;
        if (target && !target->is_global) dispatch_retain(target);
        else target = 0;
    }
    pthread_mutex_unlock(&q->lock);

    if (start) {
        if (target) {
            dispatch_async_f(target, q, drain);
            dispatch_release(target);
        } else {
            pool_push(drain, q);
        }
    } else if (!q->is_main) {
        pool_kick_deferred();
    }
    if (q->is_main) {
        pthread_mutex_lock(&q->lock);
        pthread_cond_broadcast(&main_cv);
        pthread_mutex_unlock(&q->lock);
        if (_scion_main_rl_wake) _scion_main_rl_wake();
        if (_scion_main_wake) _scion_main_wake();
    }
}

void dispatch_barrier_async_f(struct dqueue *q, void *ctx, dfunc fn) {
    if (!q || !fn) return;
    if (!q->serial && !q->is_global) {
        concurrent_enqueue(q, ctx, fn, 1);
        return;
    }
    /* Per GCD spec: on serial queues and global concurrent queues, barrier_async == async. */
    dispatch_async_f(q, ctx, fn);
}

static void run_and_release(void *b) { call_block(b); _Block_release(b); }
void dispatch_async(struct dqueue *q, void *block) { dispatch_async_f(q, _Block_copy(block), run_and_release); }
void dispatch_barrier_async(struct dqueue *q, void *block) { dispatch_barrier_async_f(q, _Block_copy(block), run_and_release); }

/* main queue: drained by whoever runs the main run loop (dispatch_main, CFRunLoopRun, NSApplication) */
int _scion_dispatch_drain_main(void) {
    int n = 0;
    for (;;) {
        pthread_mutex_lock(&_dispatch_main_q.lock);
        struct ditem *it = _dispatch_main_q.head;
        if (it) {
            _dispatch_main_q.head = it->next;
            if (!_dispatch_main_q.head) _dispatch_main_q.tail = 0;
        }
        pthread_mutex_unlock(&_dispatch_main_q.lock);
        if (!it) return n;
        struct dqueue_frame f;
        cur_frame_push(&f, &_dispatch_main_q, 1);
        it->fn(it->ctx);
        cur_frame_pop(&f);
        free(it);
        n++;
    }
}
void dispatch_main(void) {
    for (;;) {
        _scion_dispatch_drain_main();
        pthread_mutex_lock(&_dispatch_main_q.lock);
        while (!_dispatch_main_q.head) pthread_cond_wait(&main_cv, &_dispatch_main_q.lock);
        pthread_mutex_unlock(&_dispatch_main_q.lock);
    }
}

struct sync_ctx { dfunc fn; void *ctx; pthread_mutex_t m; pthread_cond_t cv; int done; };
static void sync_tramp(void *p) {
    struct sync_ctx *s = p;
    s->fn(s->ctx);
    pthread_mutex_lock(&s->m);
    s->done = 1;
    pthread_cond_signal(&s->cv);
    pthread_mutex_unlock(&s->m);
}

static void dispatch_sync_impl(struct dqueue *q, void *ctx, dfunc fn, int is_barrier) {
    if (!q || !fn) return;
    if (q->is_global) {
        struct dqueue_frame f;
        cur_frame_push(&f, q, 0);
        fn(ctx);
        cur_frame_pop(&f);
        return;
    }
    if (!q->serial) {
        /* Custom concurrent queue: run on caller thread if no barrier/queue blocks us, else enqueue in FIFO order */
        dispatch_retain(q);
        pthread_mutex_lock(&q->lock);
        int run_now = 0;
        if (!q->barrier_running && !q->head) {
            if (is_barrier) {
                if (q->active == 0) { q->barrier_running = 1; run_now = 1; }
            } else {
                q->active++; run_now = 1;
            }
        }
        pthread_mutex_unlock(&q->lock);
        if (run_now) {
            struct dqueue_frame f;
            cur_frame_push(&f, q, is_barrier);
            fn(ctx);
            cur_frame_pop(&f);
            concurrent_advance(q, is_barrier); /* also releases `q` */
            return;
        }
        struct sync_ctx s = { fn, ctx, {0}, {0}, 0 };
        concurrent_enqueue(q, &s, sync_tramp, is_barrier);
        pthread_mutex_lock(&s.m);
        while (!s.done) pthread_cond_wait(&s.cv, &s.m);
        pthread_mutex_unlock(&s.m);
        dispatch_release(q);
        return;
    }
    /* Serial queue */
    dispatch_retain(q);
    if (!q->is_main) {
        pthread_mutex_lock(&q->lock);
        struct dqueue *target = q->target;
        int can_inline = !q->running && !q->head && (!target || target->is_global);
        if (can_inline) {
            q->running = 1;
            pthread_mutex_unlock(&q->lock);
            struct dqueue_frame f;
            cur_frame_push(&f, q, 1);
            fn(ctx);
            cur_frame_pop(&f);
            pthread_mutex_lock(&q->lock);
            int more = q->head != 0;
            if (more) dispatch_retain(q); /* for drain() */
            else q->running = 0;
            pthread_mutex_unlock(&q->lock);
            if (more) pool_push(drain, q);
            dispatch_release(q);
            return;
        }
        pthread_mutex_unlock(&q->lock);
    }
    struct sync_ctx s = { fn, ctx, {0}, {0}, 0 };
    dispatch_async_f(q, &s, sync_tramp);
    pthread_mutex_lock(&s.m);
    while (!s.done) pthread_cond_wait(&s.cv, &s.m);
    pthread_mutex_unlock(&s.m);
    dispatch_release(q);
}

void dispatch_sync_f(struct dqueue *q, void *ctx, dfunc fn) { dispatch_sync_impl(q, ctx, fn, 0); }
void dispatch_sync(struct dqueue *q, void *block) { dispatch_sync_impl(q, block, call_block, 0); }
void dispatch_barrier_sync_f(struct dqueue *q, void *ctx, dfunc fn) { dispatch_sync_impl(q, ctx, fn, 1); }
void dispatch_barrier_sync(struct dqueue *q, void *block) { dispatch_sync_impl(q, block, call_block, 1); }

struct dqueue *dispatch_get_global_queue(long id, unsigned long flags) {
    (void)flags;
    switch (id) {
    case 0x21: return &global_q[1];
    case 0x19: case 2: return &global_q[2];
    case 0x11: case -2: return &global_q[3];
    case 0x09: case (long)-32768: return &global_q[4];
    default: return &global_q[0];
    }
}

static int qos_to_idx(unsigned qos) {
    switch (qos) {
    case 0x21: return 1;
    case 0x19: return 2;
    case 0x11: return 3;
    case 0x09: return 4;
    case 0x00: return 5;
    default:   return 0;
    }
}

struct dqueue *dispatch_queue_create_with_target(const char *label, struct dqueue_attr *attr, struct dqueue *target) {
    struct dqueue *q = calloc(1, sizeof *q);
    if (!q) return 0;
    dobj_init(&q->hdr, DK_QUEUE);
    if (label) {
        size_t len = strlen(label) + 1;
        q->label_owned = malloc(len);
        if (q->label_owned) { memcpy(q->label_owned, label, len); q->label = q->label_owned; }
        else q->label = label;
    }
    q->serial = !(attr && attr->concurrent);
    q->qos = attr ? attr->qos : 0x15u;
    q->relpri = attr ? attr->relpri : 0;
    if (target && dobj_is_valid(target) && target != q) {
        dispatch_retain(target);
        q->target = target;
    }
    return q;
}
struct dqueue *dispatch_queue_create(const char *label, struct dqueue_attr *attr) {
    return dispatch_queue_create_with_target(label, attr, 0);
}
struct dqueue *mw_queue_create_with_target_v2(const char *l, struct dqueue_attr *a, void *t) __asm__("_dispatch_queue_create_with_target$V2");
struct dqueue *mw_queue_create_with_target_v2(const char *l, struct dqueue_attr *a, void *t) {
    return dispatch_queue_create_with_target(l, a, (struct dqueue *)t);
}
/* ponytail: QoS class is stored and reported by dispatch_queue_get_qos_class/qos_class_self,
 * but OS thread scheduling priorities and relative priority offsets are not yet applied. */
struct dqueue_attr *dispatch_queue_attr_make_with_qos_class(struct dqueue_attr *a, int qos, int prio) {
    (void)prio;
    int conc = (a && a->concurrent) ? 1 : 0;
    return &attr_qos_table[conc][qos_to_idx((unsigned)qos)];
}
struct dqueue_attr *dispatch_queue_attr_make_initially_inactive(struct dqueue_attr *a) { return a; }
struct dqueue_attr *dispatch_queue_attr_make_with_autorelease_frequency(struct dqueue_attr *a, unsigned long f) { (void)f; return a; }
const char *dispatch_queue_get_label(struct dqueue *q) {
    if (!q) {
        struct dqueue_frame *f = cur_frame_get();
        if (f && f->q) return f->q->label ? f->q->label : "";
        return pthread_main_np() ? _dispatch_main_q.label : "";
    }
    return q->label ? q->label : "";
}
struct dqueue *dispatch_get_current_queue(void) {
    struct dqueue_frame *f = cur_frame_get();
    if (f && f->q) return f->q;
    return pthread_main_np() ? &_dispatch_main_q : &global_q[0];
}
unsigned dispatch_queue_get_qos_class(struct dqueue *q, int *relpri) {
    if (relpri) *relpri = q ? q->relpri : 0;
    return q ? q->qos : 0x15u; /* QOS_CLASS_DEFAULT */
}

/* ===================================================================== dispatch_once */
static pthread_mutex_t once_lock;
static pthread_cond_t once_cv;

void dispatch_once_f(volatile long *pred, void *ctx, dfunc fn) {
    if (__atomic_load_n(pred, __ATOMIC_ACQUIRE) == ~0l) return;
    long z = 0;
    if (__atomic_compare_exchange_n(pred, &z, 1, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        fn(ctx);
        pthread_mutex_lock(&once_lock);
        __atomic_store_n(pred, ~0l, __ATOMIC_RELEASE);
        pthread_cond_broadcast(&once_cv);
        pthread_mutex_unlock(&once_lock);
        return;
    }
    pthread_mutex_lock(&once_lock);
    while (__atomic_load_n(pred, __ATOMIC_ACQUIRE) != ~0l) {
        pthread_cond_wait(&once_cv, &once_lock);
    }
    pthread_mutex_unlock(&once_lock);
}
void dispatch_once(volatile long *pred, void *block) { dispatch_once_f(pred, block, call_block); }

/* ===================================================================== Time & dispatch_after */
uint64_t dispatch_time(uint64_t when, int64_t delta) {
    if (when == ~0ull) return when;
    uint64_t base = when ? when : mach_absolute_time();
    if (delta > 0 && base > ~0ull - (uint64_t)delta) return ~0ull;
    if (delta < 0 && (uint64_t)(-delta) > base) return 0;
    return base + (uint64_t)delta;
}
uint64_t dispatch_walltime(const struct timespec *ts, int64_t delta) { (void)ts; return dispatch_time(0, delta); }

struct timer { uint64_t when; struct dqueue *q; void *ctx; dfunc fn; struct timer *next; };
static pthread_mutex_t tlock;
static pthread_cond_t tcv;
static struct timer *timers;
static int timer_started;

static void *timer_thread(void *a) {
    pthread_mutex_lock(&tlock);
    for (;;) {
        if (!timers) { pthread_cond_wait(&tcv, &tlock); continue; }
        uint64_t now = mach_absolute_time();
        if (timers->when <= now) {
            struct timer *t = timers;
            timers = t->next;
            pthread_mutex_unlock(&tlock);
            if (t->q) {
                dispatch_async_f(t->q, t->ctx, t->fn);
                dispatch_release(t->q);
            } else {
                t->fn(t->ctx); /* no queue: internal timer callback on timer thread */
            }
            free(t);
            pthread_mutex_lock(&tlock);
            continue;
        }
        uint64_t d = timers->when - now;
        struct timespec ts = { (int64_t)(d / 1000000000ull), (int64_t)(d % 1000000000ull) };
        pthread_cond_timedwait_relative_np(&tcv, &tlock, &ts);
    }
    return a;
}

void dispatch_after_f(uint64_t when, struct dqueue *q, void *ctx, dfunc fn) {
    if (when == ~0ull || !fn) return;
    if ((int64_t)when < 0) when = mach_absolute_time(); /* ponytail: wall-clock deadlines count from now */
    struct timer *t = malloc(sizeof *t);
    if (!t) return;
    t->when = when; t->q = q; t->ctx = ctx; t->fn = fn;
    if (q) dispatch_retain(q);

    int need_start = 0;
    pthread_mutex_lock(&tlock);
    if (!timer_started) { timer_started = 1; need_start = 1; }
    struct timer **p = &timers;
    while (*p && (*p)->when <= when) p = &(*p)->next;
    t->next = *p;
    *p = t;
    pthread_cond_signal(&tcv);
    pthread_mutex_unlock(&tlock);

    if (need_start) {
        void *th = 0;
        if (pthread_create(&th, 0, timer_thread, 0) != 0) {
            pthread_mutex_lock(&tlock);
            timer_started = 0;
            pthread_mutex_unlock(&tlock);
        } else {
            pthread_detach(th);
        }
    }
}
void dispatch_after(uint64_t when, struct dqueue *q, void *block) {
    dispatch_after_f(when, q, _Block_copy(block), run_and_release);
}

/* ===================================================================== dispatch_apply */
struct apply_state {
    size_t n;
    volatile size_t next_idx;
    int remaining;
    struct dqueue *q;
    void *ctx;
    void (*fn)(void *, size_t);
    pthread_mutex_t m;
    pthread_cond_t cv;
};
static void apply_worker(void *p) {
    struct apply_state *st = p;
    struct dqueue_frame f;
    cur_frame_push(&f, st->q, 0);
    for (;;) {
        size_t i = __atomic_fetch_add(&st->next_idx, 1, __ATOMIC_RELAXED);
        if (i >= st->n) break;
        st->fn(st->ctx, i);
    }
    cur_frame_pop(&f);
    pthread_mutex_lock(&st->m);
    if (--st->remaining == 0)
        pthread_cond_signal(&st->cv);
    pthread_mutex_unlock(&st->m);
}
void dispatch_apply_f(size_t n, struct dqueue *q, void *ctx, void (*fn)(void *, size_t)) {
    if (!n || !fn) return;
    if (!q || q->serial || n == 1) {
        for (size_t i = 0; i < n; i++) fn(ctx, i);
        return;
    }
    long ncpu = sysconf(58);
    if (ncpu < 2) ncpu = 2;
    size_t helpers = (size_t)ncpu - 1;
    if (helpers > n - 1) helpers = n - 1;
    if (helpers > 15) helpers = 15;

    struct apply_state st;
    st.n = n;
    st.next_idx = 0;
    st.remaining = (int)helpers;
    st.q = q;
    st.ctx = ctx;
    st.fn = fn;
    for (int k = 0; k < 8; k++) st.m[k] = 0;
    for (int k = 0; k < 6; k++) st.cv[k] = 0;

    for (size_t h = 0; h < helpers; h++) dispatch_async_f(q, &st, apply_worker);

    /* Calling thread participates directly so dispatch_apply never deadlocks even if the pool is saturated */
    struct dqueue_frame f;
    cur_frame_push(&f, q, 0);
    for (;;) {
        size_t i = __atomic_fetch_add(&st.next_idx, 1, __ATOMIC_RELAXED);
        if (i >= n) break;
        fn(ctx, i);
    }
    cur_frame_pop(&f);

    pthread_mutex_lock(&st.m);
    while (st.remaining > 0) pthread_cond_wait(&st.cv, &st.m);
    pthread_mutex_unlock(&st.m);
}
static void apply_block_tramp(void *b, size_t i) {
    ((void (*)(void *, size_t))((struct Block_layout *)b)->invoke)(b, i);
}
void dispatch_apply(size_t n, struct dqueue *q, void *block) {
    dispatch_apply_f(n, q, block, apply_block_tramp);
}

/* ===================================================================== Groups */
struct dgroup {
    struct dobj_hdr hdr;
    pthread_mutex_t m;
    pthread_cond_t cv;
    long count;
    struct timer *notify;
};

struct dgroup *dispatch_group_create(void) {
    struct dgroup *g = calloc(1, sizeof *g);
    if (!g) return 0;
    dobj_init(&g->hdr, DK_GROUP);
    return g;
}
void dispatch_group_enter(struct dgroup *g) {
    if (!g) return;
    pthread_mutex_lock(&g->m);
    g->count++;
    pthread_mutex_unlock(&g->m);
}
void dispatch_group_leave(struct dgroup *g) {
    if (!g) return;
    pthread_mutex_lock(&g->m);
    struct timer *n = 0;
    if (--g->count == 0) {
        n = g->notify;
        g->notify = 0;
        pthread_cond_broadcast(&g->cv);
    }
    pthread_mutex_unlock(&g->m);
    while (n) {
        struct timer *x = n->next;
        dispatch_async_f(n->q, n->ctx, n->fn);
        dispatch_release(n->q);
        free(n);
        n = x;
    }
}
long dispatch_group_wait(struct dgroup *g, uint64_t timeout) {
    if (!g) return 0;
    pthread_mutex_lock(&g->m);
    while (g->count > 0) {
        if (timeout == 0) { pthread_mutex_unlock(&g->m); return 1; }
        if (timeout == ~0ull) { pthread_cond_wait(&g->cv, &g->m); continue; }
        uint64_t now = mach_absolute_time();
        if (timeout <= now) { pthread_mutex_unlock(&g->m); return 1; }
        uint64_t d = timeout - now;
        struct timespec ts = { (int64_t)(d / 1000000000ull), (int64_t)(d % 1000000000ull) };
        pthread_cond_timedwait_relative_np(&g->cv, &g->m, &ts);
    }
    pthread_mutex_unlock(&g->m);
    return 0;
}
void dispatch_group_notify_f(struct dgroup *g, struct dqueue *q, void *ctx, dfunc fn) {
    if (!g || !q || !fn) return;
    pthread_mutex_lock(&g->m);
    if (g->count == 0) {
        pthread_mutex_unlock(&g->m);
        dispatch_async_f(q, ctx, fn);
        return;
    }
    struct timer *t = malloc(sizeof *t);
    if (!t) { pthread_mutex_unlock(&g->m); return; }
    dispatch_retain(q);
    t->when = 0; t->q = q; t->ctx = ctx; t->fn = fn;
    t->next = g->notify;
    g->notify = t;
    pthread_mutex_unlock(&g->m);
}
void dispatch_group_notify(struct dgroup *g, struct dqueue *q, void *block) {
    dispatch_group_notify_f(g, q, _Block_copy(block), run_and_release);
}
struct group_job { struct dgroup *g; void *ctx; dfunc fn; };
static void group_tramp(void *p) {
    struct group_job *j = p;
    struct dgroup *g = j->g;
    dfunc fn = j->fn;
    void *ctx = j->ctx;
    free(j);
    fn(ctx);
    dispatch_group_leave(g);
    dispatch_release(g);
}
void dispatch_group_async_f(struct dgroup *g, struct dqueue *q, void *ctx, dfunc fn) {
    if (!g || !q || !fn) return;
    struct group_job *j = malloc(sizeof *j);
    if (!j) return;
    dispatch_retain(g);
    j->g = g; j->ctx = ctx; j->fn = fn;
    dispatch_group_enter(g);
    dispatch_async_f(q, j, group_tramp);
}
void dispatch_group_async(struct dgroup *g, struct dqueue *q, void *block) {
    dispatch_group_async_f(g, q, _Block_copy(block), run_and_release);
}

/* ===================================================================== Semaphores */
/* Unified with dobj_hdr (DK_SEMAPHORE) so dispatch_retain/release, os_retain/release, and ARC/MRC
 * share the same atomic refcount lifecycle. Both wait and signal hold an internal reference while
 * executing so an erroneous concurrent release cannot cause a use-after-free. */
struct dsema {
    struct dobj_hdr hdr;
    pthread_mutex_t m;
    pthread_cond_t cv;
    long value;
    long orig;
    long waiters;
};

struct dsema *dispatch_semaphore_create(long v) {
    if (v < 0) return 0;
    struct dsema *s = calloc(1, sizeof *s);
    if (!s) return 0;
    dobj_init(&s->hdr, DK_SEMAPHORE);
    s->value = v;
    s->orig = v;
    return s;
}

long dispatch_semaphore_signal(struct dsema *s) {
    if (!s) return 0;
    dispatch_retain(s);
    pthread_mutex_lock(&s->m);
    s->value++;
    long woke = s->waiters > 0 ? 1 : 0;
    if (woke) pthread_cond_signal(&s->cv);
    pthread_mutex_unlock(&s->m);
    dispatch_release(s);
    return woke;
}

long dispatch_semaphore_wait(struct dsema *s, uint64_t timeout) {
    if (!s) return 0;
    dispatch_retain(s);
    pthread_mutex_lock(&s->m);
    if (s->value > 0) {
        s->value--;
        pthread_mutex_unlock(&s->m);
        dispatch_release(s);
        return 0;
    }
    if (timeout == 0) {
        pthread_mutex_unlock(&s->m);
        dispatch_release(s);
        return 1;
    }
    s->waiters++;
    long timed_out = 0;
    while (s->value <= 0) {
        if (timeout == ~0ull) {
            pthread_cond_wait(&s->cv, &s->m);
            continue;
        }
        uint64_t now = mach_absolute_time();
        if (timeout <= now) { timed_out = 1; break; }
        uint64_t d = timeout - now;
        struct timespec ts = { (int64_t)(d / 1000000000ull), (int64_t)(d % 1000000000ull) };
        pthread_cond_timedwait_relative_np(&s->cv, &s->m, &ts);
    }
    s->waiters--;
    if (!timed_out) s->value--;
    pthread_mutex_unlock(&s->m);
    dispatch_release(s);
    return timed_out;
}

/* ===================================================================== Sources
 * Timers ride the timer thread; data sources merge on the caller; signal sources count in an async-safe handler that
 * a poller (every 10 ms) turns into events. The event handler runs on the target queue, one delivery at a time, with
 * the data coalesced (dispatch_source_get_data). READ and WRITE sources ride a kqueue (below). PROC/VNODE/MACH/
 * MEMORYPRESSURE sources never fire.
 * dispatch_suspend/resume work on sources; on queues they are ignored (ponytail). */
struct dispatch_source_type_s { int kind; };
enum { SRC_ADD = 1, SRC_OR, SRC_REPLACE, SRC_TIMER, SRC_SIGNAL, SRC_INERT, SRC_READ, SRC_WRITE };
const struct dispatch_source_type_s _dispatch_source_type_data_add = {SRC_ADD}, _dispatch_source_type_data_or = {SRC_OR},
    _dispatch_source_type_data_replace = {SRC_REPLACE}, _dispatch_source_type_timer = {SRC_TIMER}, _dispatch_source_type_signal = {SRC_SIGNAL},
    _dispatch_source_type_read = {SRC_READ}, _dispatch_source_type_write = {SRC_WRITE}, _dispatch_source_type_proc = {SRC_INERT},
    _dispatch_source_type_vnode = {SRC_INERT}, _dispatch_source_type_mach_send = {SRC_INERT}, _dispatch_source_type_mach_recv = {SRC_INERT},
    _dispatch_source_type_memorypressure = {SRC_INERT};

struct dsource {
    struct dobj_hdr hdr;
    int kind;
    struct dqueue *q;
    uintptr_t handle;
    unsigned long mask;
    pthread_mutex_t m;
    void *handler, *cancel_handler, *reg_handler;
    int handler_is_f, cancel_is_f, reg_is_f;
    unsigned long data, last;          /* pending data; data seen by the running handler */
    int suspend, pending, canceled, cancel_done, activated;
    uint64_t start, interval;
    unsigned gen;
    struct dsource *next_signal;
    struct dsource *next_fd;
    int fd_registered;
    int always;                        /* READ/WRITE on a descriptor the kqueue cannot watch: always ready */
};

static int is_source(void *o) {
    return dobj_is_valid(o) && ((struct dobj_hdr *)o)->kind == DK_SOURCE;
}
static void src_call(struct dsource *s, void *h, int is_f) {
    if (!h) return;
    if (is_f) ((dfunc)h)(s->hdr.ctx); else call_block(h);
}
static void src_deliver(void *p);
static void fd_rearm(struct dsource *s);
static void src_signal(struct dsource *s) { /* call with s->m held */
    if (!s->data || s->suspend || s->canceled || s->pending || !s->handler) return;
    if (!dobj_try_retain(s)) return;
    s->pending = 1;
    dispatch_async_f(s->q, s, src_deliver);
}
static void src_deliver(void *p) {
    struct dsource *s = p;
    pthread_mutex_lock(&s->m);
    s->last = s->data; s->data = 0;
    void *h = s->handler; int f = s->handler_is_f, skip = s->canceled;
    if (!skip && h && !f) h = _Block_copy(h);
    pthread_mutex_unlock(&s->m);

    if (!skip) {
        src_call(s, h, f);
        if (h && !f) _Block_release(h);
    }

    pthread_mutex_lock(&s->m);
    s->pending = 0;
    src_signal(s);
    int rearm = (s->kind == SRC_READ || s->kind == SRC_WRITE) && !s->canceled;
    pthread_mutex_unlock(&s->m);
    if (rearm) fd_rearm(s);
    dispatch_release(s);
}
static void src_reg_run(void *p) {
    struct dsource *s = p;
    pthread_mutex_lock(&s->m);
    void *h = s->reg_handler; int f = s->reg_is_f;
    if (h && !f) h = _Block_copy(h);
    pthread_mutex_unlock(&s->m);
    src_call(s, h, f);
    if (h && !f) _Block_release(h);
    dispatch_release(s);
}
static void src_cancel_run(void *p) {
    struct dsource *s = p;
    pthread_mutex_lock(&s->m);
    void *h = s->cancel_handler; int f = s->cancel_is_f;
    if (h && !f) h = _Block_copy(h);
    pthread_mutex_unlock(&s->m);
    src_call(s, h, f);
    if (h && !f) _Block_release(h);
    dispatch_release(s);
}
static void src_maybe_cancel(struct dsource *s) { /* with s->m held: the cancel handler runs once, when not suspended */
    if (s->canceled && !s->cancel_done && !s->suspend) {
        s->cancel_done = 1;
        if (s->cancel_handler) {
            dispatch_retain(s);
            dispatch_async_f(s->q, s, src_cancel_run);
        }
    }
}

/* timers */
struct tfire { struct dsource *s; unsigned gen; uint64_t when; };
static void src_timer_fire(void *p);
static void src_timer_arm(struct dsource *s, uint64_t when) { /* with s->m held */
    struct tfire *f = malloc(sizeof *f);
    if (!f) return;
    dispatch_retain(s);
    f->s = s; f->gen = s->gen; f->when = when;
    dispatch_after_f(when, 0, f, src_timer_fire);
}
static void src_timer_fire(void *p) {
    struct tfire *f = p; struct dsource *s = f->s;
    pthread_mutex_lock(&s->m);
    if (f->gen == s->gen && !s->canceled) {
        uint64_t now = mach_absolute_time();
        s->data++;
        if (s->interval && s->interval != ~0ull) {
            uint64_t next = f->when + s->interval;
            if (next <= now) { uint64_t missed = (now - next) / s->interval + 1; s->data += missed; next += missed * s->interval; }
            src_timer_arm(s, next);
        }
        src_signal(s);
    }
    pthread_mutex_unlock(&s->m);
    free(f);
    dispatch_release(s);
}

/* signals: counted by the handler, delivered by a poller */
static volatile long sig_count[32];
static struct dsource *sig_sources;
static pthread_mutex_t sig_lock;
static int sig_poller;
struct dsigaction_ { uint64_t handler; uint32_t mask; int32_t flags; };
int sigaction(int, const struct dsigaction_ *, struct dsigaction_ *);
static void sig_handler(int sig) { if (sig > 0 && sig < 32) __atomic_add_fetch(&sig_count[sig], 1, __ATOMIC_RELAXED); }
static void *sig_poll(void *a) {
    for (;;) {
        usleep(10000);
        for (int sig = 1; sig < 32; sig++) {
            long n = __atomic_exchange_n(&sig_count[sig], 0, __ATOMIC_RELAXED);
            if (!n) continue;
            struct dsource *stack_buf[16];
            struct dsource **matched = stack_buf;
            size_t cap = 16, cnt = 0;
            pthread_mutex_lock(&sig_lock);
            for (struct dsource *s = sig_sources; s; s = s->next_signal) {
                if ((int)s->handle != sig) continue;
                if (cnt == cap) {
                    size_t ncap = cap * 2;
                    struct dsource **nb = (matched == stack_buf)
                        ? malloc(ncap * sizeof(*nb))
                        : realloc(matched, ncap * sizeof(*nb));
                    if (!nb) break;
                    if (matched == stack_buf) memcpy(nb, stack_buf, cnt * sizeof(*nb));
                    matched = nb;
                    cap = ncap;
                }
                if (!dobj_try_retain(s)) continue;
                matched[cnt++] = s;
            }
            pthread_mutex_unlock(&sig_lock);
            for (size_t i = 0; i < cnt; i++) {
                struct dsource *s = matched[i];
                pthread_mutex_lock(&s->m);
                if (!s->canceled) {
                    s->data += (unsigned long)n;
                    src_signal(s);
                }
                pthread_mutex_unlock(&s->m);
                dispatch_release(s);
            }
            if (matched != stack_buf) free(matched);
        }
    }
    return a;
}

/* descriptors: one kqueue for every READ and WRITE source, waited on by a thread. */
struct dkev { uint64_t ident; int16_t filter; uint16_t flags; uint32_t fflags; int64_t data; uint64_t udata; };
int kqueue(void);
int kevent(int, const struct dkev *, int, struct dkev *, int, const struct timespec *);
int close(int);
enum { KF_READ = -1, KF_WRITE = -2, KV_ADD = 1, KV_DELETE = 2, KV_ENABLE = 4, KV_DISPATCH = 0x80, KV_ERROR = 0x4000 };
static int fd_kq = -1;
static struct dsource *fd_sources;
static pthread_mutex_t fd_lock;
static int fd_change(struct dsource *s, int flags) {
    if (fd_kq < 0) return -1;
    struct dkev c = { s->handle, (int16_t)(s->kind == SRC_READ ? KF_READ : KF_WRITE), (uint16_t)flags, 0, 0, (uint64_t)(uintptr_t)s };
    return kevent(fd_kq, &c, 1, 0, 0, 0);
}
static void fd_unlink(struct dsource *s) {
    int release = 0;
    pthread_mutex_lock(&fd_lock);
    for (struct dsource **p = &fd_sources; *p; p = &(*p)->next_fd) {
        if (*p == s) {
            *p = s->next_fd;
            s->next_fd = 0;
            s->fd_registered = 0;
            fd_change(s, KV_DELETE);
            release = 1;
            break;
        }
    }
    pthread_mutex_unlock(&fd_lock);
    if (release) dispatch_release(s);
}
static void *fd_watch(void *a) {
    struct dkev ev[16];
    for (;;) {
        int n = kevent(fd_kq, 0, 0, ev, 16, 0);
        for (int i = 0; i < n; i++) {
            struct dsource *cand = (struct dsource *)(uintptr_t)ev[i].udata;
            if (!cand || (ev[i].flags & KV_ERROR)) continue;
            struct dsource *s = 0;
            pthread_mutex_lock(&fd_lock);
            for (struct dsource *cur = fd_sources; cur; cur = cur->next_fd) {
                if (cur == cand) { s = cur; dispatch_retain(s); break; }
            }
            pthread_mutex_unlock(&fd_lock);
            if (!s) continue;
            pthread_mutex_lock(&s->m);
            if (!s->canceled) { s->data += ev[i].data > 0 ? (unsigned long)ev[i].data : 1; src_signal(s); }
            pthread_mutex_unlock(&s->m);
            dispatch_release(s);
        }
    }
    return a;
}
static void fd_always(void *p) {
    struct dsource *s = p;
    pthread_mutex_lock(&s->m);
    if (!s->canceled) { s->data += 1; src_signal(s); }
    pthread_mutex_unlock(&s->m);
    dispatch_release(s);
}
static void fd_register(struct dsource *s) {
    int ok = 0;
    pthread_mutex_lock(&fd_lock);
    if (fd_kq < 0) {
        int kq = kqueue();
        if (kq >= 0) {
            fd_kq = kq;
            void *t = 0;
            if (pthread_create(&t, 0, fd_watch, 0) != 0) {
                close(fd_kq);
                fd_kq = -1;
            } else {
                pthread_detach(t);
            }
        }
    }
    if (fd_kq >= 0 && fd_change(s, KV_ADD | KV_DISPATCH) >= 0) {
        if (!s->fd_registered) {
            s->next_fd = fd_sources;
            fd_sources = s;
            s->fd_registered = 1;
            dispatch_retain(s);
        }
        ok = 1;
    }
    pthread_mutex_unlock(&fd_lock);
    if (!ok) {
        s->always = 1;
        dispatch_retain(s);
        dispatch_async_f(s->q, s, fd_always);
    }
}
static void fd_rearm(struct dsource *s) {
    if (s->always) {
        dispatch_retain(s);
        dispatch_after_f(dispatch_time(0, 1000000), s->q, s, fd_always);
    } else {
        fd_change(s, KV_ENABLE | KV_DISPATCH);
    }
}

struct dsource *dispatch_source_create(const struct dispatch_source_type_s *type, uintptr_t handle, unsigned long mask, struct dqueue *q) {
    if (!type) return 0;
    struct dsource *s = calloc(1, sizeof *s);
    if (!s) return 0;
    dobj_init(&s->hdr, DK_SOURCE);
    s->kind = type->kind;
    s->q = q ? q : &global_q[0];
    dispatch_retain(s->q);
    s->handle = handle;
    s->mask = mask;
    s->suspend = 1; /* created inactive */
    s->start = ~0ull;
    if (s->kind == SRC_SIGNAL) {
        if (handle == 0 || handle >= 32) { dispatch_release(s); return 0; }
        int need_poller = 0;
        pthread_mutex_lock(&sig_lock);
        s->next_signal = sig_sources;
        sig_sources = s;
        if (!sig_poller) { sig_poller = 1; need_poller = 1; }
        pthread_mutex_unlock(&sig_lock);
        if (need_poller) {
            void *t = 0;
            if (pthread_create(&t, 0, sig_poll, 0) != 0) {
                pthread_mutex_lock(&sig_lock);
                sig_poller = 0;
                pthread_mutex_unlock(&sig_lock);
            } else {
                pthread_detach(t);
            }
        }
        struct dsigaction_ act = { (uint64_t)(uintptr_t)sig_handler, 0, 0x0002 /* SA_RESTART */ };
        sigaction((int)handle, &act, 0);
    }
    return s;
}
static void set_handler(struct dsource *s, void **slot, int *is_f, void *h, int f) {
    if (!s) return;
    pthread_mutex_lock(&s->m);
    void *old = (*slot && !*is_f) ? *slot : 0;
    *slot = h ? (f ? h : _Block_copy(h)) : 0;
    *is_f = f;
    if (slot == &s->handler) src_signal(s);
    pthread_mutex_unlock(&s->m);
    if (old) _Block_release(old);
}
void dispatch_source_set_event_handler(struct dsource *s, void *b) { set_handler(s, &s->handler, &s->handler_is_f, b, 0); }
void dispatch_source_set_event_handler_f(struct dsource *s, dfunc f) { set_handler(s, &s->handler, &s->handler_is_f, (void *)f, 1); }
void dispatch_source_set_cancel_handler(struct dsource *s, void *b) { set_handler(s, &s->cancel_handler, &s->cancel_is_f, b, 0); }
void dispatch_source_set_cancel_handler_f(struct dsource *s, dfunc f) { set_handler(s, &s->cancel_handler, &s->cancel_is_f, (void *)f, 1); }
void dispatch_source_set_registration_handler(struct dsource *s, void *b) { set_handler(s, &s->reg_handler, &s->reg_is_f, b, 0); }
void dispatch_source_set_registration_handler_f(struct dsource *s, dfunc f) { set_handler(s, &s->reg_handler, &s->reg_is_f, (void *)f, 1); }
void dispatch_source_set_timer(struct dsource *s, uint64_t start, uint64_t interval, uint64_t leeway) {
    (void)leeway;
    if (!s || s->kind != SRC_TIMER) return;
    pthread_mutex_lock(&s->m);
    s->gen++; s->data = 0;
    s->start = start == 0 ? mach_absolute_time() : (int64_t)start < 0 && start != ~0ull ? mach_absolute_time() : start;
    s->interval = interval;
    if (s->activated && s->start != ~0ull) src_timer_arm(s, s->start);
    pthread_mutex_unlock(&s->m);
}
void dispatch_source_merge_data(struct dsource *s, unsigned long v) {
    if (!s) return;
    pthread_mutex_lock(&s->m);
    if (s->kind == SRC_OR) s->data |= v; else if (s->kind == SRC_REPLACE) s->data = v; else s->data += v;
    src_signal(s);
    pthread_mutex_unlock(&s->m);
}
static void sig_unlink(struct dsource *s) {
    pthread_mutex_lock(&sig_lock);
    for (struct dsource **p = &sig_sources; *p; p = &(*p)->next_signal) {
        if (*p == s) { *p = s->next_signal; s->next_signal = 0; break; }
    }
    pthread_mutex_unlock(&sig_lock);
}
void dispatch_source_cancel(struct dsource *s) {
    if (!s) return;
    pthread_mutex_lock(&s->m);
    int is_fd = (s->kind == SRC_READ || s->kind == SRC_WRITE);
    if (!s->canceled) { s->canceled = 1; s->gen++; src_maybe_cancel(s); }
    pthread_mutex_unlock(&s->m);
    if (is_fd) fd_unlink(s);
    if (s->kind == SRC_SIGNAL) sig_unlink(s);
}
long dispatch_source_testcancel(struct dsource *s) {
    if (!s) return 0;
    pthread_mutex_lock(&s->m);
    long c = s->canceled;
    pthread_mutex_unlock(&s->m);
    return c;
}
unsigned long dispatch_source_get_data(struct dsource *s) { return s ? s->last : 0; }
uintptr_t dispatch_source_get_handle(struct dsource *s) { return s ? s->handle : 0; }
unsigned long dispatch_source_get_mask(struct dsource *s) { return s ? s->mask : 0; }

/* generic object calls */
static void src_resume_locked(struct dsource *s) {
    if (s->suspend > 0 && --s->suspend == 0) {
        if (!s->activated) {
            s->activated = 1;
            if (s->reg_handler) {
                dispatch_retain(s);
                dispatch_async_f(s->q, s, src_reg_run);
            }
            if (s->kind == SRC_TIMER && s->start != ~0ull && !s->canceled) src_timer_arm(s, s->start);
            if ((s->kind == SRC_READ || s->kind == SRC_WRITE) && !s->canceled) {
                pthread_mutex_unlock(&s->m);
                fd_register(s);
                pthread_mutex_lock(&s->m);
            }
        }
        src_signal(s);
        src_maybe_cancel(s);
    }
}
void dispatch_resume(void *o) {
    if (!is_source(o)) return;
    struct dsource *s = o;
    pthread_mutex_lock(&s->m);
    src_resume_locked(s);
    pthread_mutex_unlock(&s->m);
}
void dispatch_activate(void *o) {
    if (!is_source(o)) return;
    struct dsource *s = o;
    pthread_mutex_lock(&s->m);
    if (!s->activated) src_resume_locked(s);
    pthread_mutex_unlock(&s->m);
}
void dispatch_suspend(void *o) {
    if (!is_source(o)) return;
    struct dsource *s = o;
    pthread_mutex_lock(&s->m);
    s->suspend++;
    pthread_mutex_unlock(&s->m);
}

static struct dqueue *queue_get_target_retained(struct dqueue *q) {
    if (!q || q->is_main || q->is_global) return 0;
    pthread_mutex_lock(&q->lock);
    struct dqueue *t = q->target;
    if (t) dispatch_retain(t);
    pthread_mutex_unlock(&q->lock);
    return t;
}

void dispatch_set_target_queue(void *o, void *q) {
    if (!dobj_is_valid(o)) return;
    struct dobj_hdr *h = (struct dobj_hdr *)o;
    if (__atomic_load_n(&h->refs, __ATOMIC_RELAXED) == DOBJ_IMMORTAL) return; /* global/main queues cannot change target */
    struct dqueue *tq = (q && dobj_is_valid(q) && ((struct dobj_hdr *)q)->kind == DK_QUEUE) ? (struct dqueue *)q : 0;
    if (h->kind == DK_QUEUE) {
        struct dqueue *dq = (struct dqueue *)o;
        if (tq == dq) return;
        /* Prevent target cycles without racing concurrent dispatch_set_target_queue calls */
        if (tq) {
            struct dqueue *c = tq;
            dispatch_retain(c);
            while (c) {
                if (c == dq) { dispatch_release(c); return; }
                struct dqueue *next = queue_get_target_retained(c);
                dispatch_release(c);
                c = next;
            }
        }
        if (tq) dispatch_retain(tq);
        pthread_mutex_lock(&dq->lock);
        struct dqueue *old = dq->target;
        dq->target = tq;
        pthread_mutex_unlock(&dq->lock);
        if (old) dispatch_release(old);
    } else if (h->kind == DK_SOURCE) {
        struct dsource *s = (struct dsource *)o;
        struct dqueue *nq = tq ? tq : &global_q[0];
        dispatch_retain(nq);
        pthread_mutex_lock(&s->m);
        struct dqueue *old = s->q;
        s->q = nq;
        pthread_mutex_unlock(&s->m);
        if (old) dispatch_release(old);
    }
}

void dispatch_set_context(void *o, void *c) {
    if (!dobj_is_valid(o)) return;
    struct dobj_hdr *h = (struct dobj_hdr *)o;
    if (__atomic_load_n(&h->refs, __ATOMIC_RELAXED) == DOBJ_IMMORTAL) return;
    __atomic_store_n(&h->ctx, c, __ATOMIC_RELEASE);
}
void *dispatch_get_context(void *o) {
    if (!dobj_is_valid(o)) return 0;
    return __atomic_load_n(&((struct dobj_hdr *)o)->ctx, __ATOMIC_ACQUIRE);
}
void dispatch_set_finalizer_f(void *o, dfunc f) {
    if (!dobj_is_valid(o)) return;
    struct dobj_hdr *h = (struct dobj_hdr *)o;
    if (__atomic_load_n(&h->refs, __ATOMIC_RELAXED) == DOBJ_IMMORTAL) return;
    __atomic_store_n(&h->finalizer, f, __ATOMIC_RELEASE);
}

/* ======================================================================= dispatch_data */
struct ddata {
    struct dobj_hdr hdr;
    const void *ptr;
    size_t size;
    struct ddata *parent;     /* retained parent for subrange views */
    void *destructor_block;   /* copied block destructor, if any */
    struct dqueue *destructor_q;
    int free_kind;            /* 0 = none, 1 = free(ptr), 2 = munmap(ptr, size), 3 = block */
};
struct ddata _dispatch_data_empty = { STATIC_HDR(DK_DATA), "", 0, 0, 0, 0, 0 };
static char destr_free, destr_munmap, destr_none;
const void *const _dispatch_data_destructor_free = &destr_free,
            *const _dispatch_data_destructor_munmap = &destr_munmap,
            *const _dispatch_data_destructor_none = &destr_none;

struct ddata *dispatch_data_create(const void *buf, size_t size, struct dqueue *q, void *destructor) {
    if (!size) return &_dispatch_data_empty;
    struct ddata *d = calloc(1, sizeof *d);
    if (!d) return &_dispatch_data_empty;
    dobj_init(&d->hdr, DK_DATA);
    d->size = size;
    if (!destructor) {
        void *c = malloc(size);
        if (!c) { dispatch_release(d); return &_dispatch_data_empty; }
        memcpy(c, buf, size);
        d->ptr = c;
        d->free_kind = 1;
    } else if (destructor == _dispatch_data_destructor_free) {
        d->ptr = buf;
        d->free_kind = 1;
    } else if (destructor == _dispatch_data_destructor_munmap) {
        d->ptr = buf;
        d->free_kind = 2;
    } else if (destructor == _dispatch_data_destructor_none) {
        d->ptr = buf;
        d->free_kind = 0;
    } else {
        d->ptr = buf;
        d->destructor_block = _Block_copy(destructor);
        d->destructor_q = q;
        if (q) dispatch_retain(q);
        d->free_kind = 3;
    }
    return d;
}
size_t dispatch_data_get_size(struct ddata *d) { return d ? d->size : 0; }
struct ddata *dispatch_data_create_map(struct ddata *d, const void **ptr, size_t *size) {
    if (ptr) *ptr = d ? d->ptr : 0;
    if (size) *size = d ? d->size : 0;
    if (d) dispatch_retain(d);
    return d ? d : &_dispatch_data_empty;
}
struct ddata *dispatch_data_create_concat(struct ddata *a, struct ddata *b) {
    size_t sa = a ? a->size : 0, sb = b ? b->size : 0;
    size_t n = sa + sb;
    if (!n) return &_dispatch_data_empty;
    char *c = malloc(n);
    if (!c) return &_dispatch_data_empty;
    if (sa) memcpy(c, a->ptr, sa);
    if (sb) memcpy(c + sa, b->ptr, sb);
    return dispatch_data_create(c, n, 0, (void *)_dispatch_data_destructor_free);
}
struct ddata *dispatch_data_create_subrange(struct ddata *d, size_t off, size_t len) {
    if (!d || off >= d->size || !len) return &_dispatch_data_empty;
    if (len > d->size - off) len = d->size - off;
    struct ddata *sub = dispatch_data_create((const char *)d->ptr + off, len, 0, (void *)_dispatch_data_destructor_none);
    if (sub && sub != &_dispatch_data_empty) {
        dispatch_retain(d);
        sub->parent = d;
    }
    return sub;
}
int dispatch_data_apply(struct ddata *d, int (^f)(struct ddata *region, size_t offset, const void *buffer, size_t size)) {
    return (d && d->size) ? f(d, 0, d->ptr, d->size) : 1;
}
struct ddata *dispatch_data_copy_region(struct ddata *d, size_t location, size_t *offset) {
    (void)location;
    if (offset) *offset = 0;
    if (d) dispatch_retain(d);
    return d ? d : &_dispatch_data_empty;
}

/* ======================================================================= Queue-specific data */
struct dspec { struct dqueue *q; const void *key; void *v; dfunc dtor; struct dspec *next; };
static struct dspec *specs;
static pthread_mutex_t spec_lock;

static void specs_cleanup_queue(struct dqueue *q) {
    struct dspec *removed = 0;
    pthread_mutex_lock(&spec_lock);
    struct dspec **p = &specs;
    while (*p) {
        if ((*p)->q == q) {
            struct dspec *x = *p;
            *p = x->next;
            x->next = removed;
            removed = x;
        } else {
            p = &(*p)->next;
        }
    }
    pthread_mutex_unlock(&spec_lock);
    while (removed) {
        struct dspec *x = removed;
        removed = x->next;
        if (x->dtor && x->v) x->dtor(x->v);
        free(x);
    }
}

void dispatch_queue_set_specific(struct dqueue *q, const void *key, void *v, dfunc dtor) {
    if (!q || !key) return;
    dfunc old_dtor = 0;
    void *old_v = 0;
    pthread_mutex_lock(&spec_lock);
    struct dspec *x = specs;
    while (x && !(x->q == q && x->key == key)) x = x->next;
    if (!x) {
        x = calloc(1, sizeof *x);
        if (!x) { pthread_mutex_unlock(&spec_lock); return; }
        x->q = q; x->key = key; x->next = specs; specs = x;
    } else {
        old_dtor = x->dtor;
        old_v = x->v;
    }
    x->v = v;
    x->dtor = dtor;
    pthread_mutex_unlock(&spec_lock);
    if (old_dtor && old_v) old_dtor(old_v);
}
void *dispatch_queue_get_specific(struct dqueue *q, const void *key) {
    if (!q || !key) return 0;
    pthread_mutex_lock(&spec_lock);
    struct dspec *x = specs;
    while (x && !(x->q == q && x->key == key)) x = x->next;
    void *v = x ? x->v : 0;
    pthread_mutex_unlock(&spec_lock);
    return v;
}
void *dispatch_get_specific(const void *key) {
    if (!key) return 0;
    for (struct dqueue_frame *f = cur_frame_get(); f; f = f->prev) {
        struct dqueue *q = f->q;
        if (!q) continue;
        dispatch_retain(q);
        while (q) {
            void *v = dispatch_queue_get_specific(q, key);
            if (v) { dispatch_release(q); return v; }
            struct dqueue *next = queue_get_target_retained(q);
            dispatch_release(q);
            q = next;
        }
    }
    if (pthread_main_np()) return dispatch_queue_get_specific(&_dispatch_main_q, key);
    return 0;
}

/* ======================================================================= Object disposal */
static void dobj_dispose(void *o) {
    struct dobj_hdr *h = (struct dobj_hdr *)o;
    dfunc fin = __atomic_load_n(&h->finalizer, __ATOMIC_ACQUIRE);
    void *ctx = __atomic_load_n(&h->ctx, __ATOMIC_ACQUIRE);
    if (fin) fin(ctx);

    switch (h->kind) {
    case DK_QUEUE: {
        struct dqueue *q = (struct dqueue *)o;
        specs_cleanup_queue(q);
        if (q->target) dispatch_release(q->target);
        if (q->label_owned) free(q->label_owned);
        break;
    }
    case DK_SOURCE: {
        struct dsource *s = (struct dsource *)o;
        if (s->kind == SRC_SIGNAL) sig_unlink(s);
        if (s->kind == SRC_READ || s->kind == SRC_WRITE)
            fd_unlink(s);
        if (s->handler && !s->handler_is_f) _Block_release(s->handler);
        if (s->cancel_handler && !s->cancel_is_f) _Block_release(s->cancel_handler);
        if (s->reg_handler && !s->reg_is_f) _Block_release(s->reg_handler);
        if (s->q) dispatch_release(s->q);
        break;
    }
    case DK_DATA: {
        struct ddata *d = (struct ddata *)o;
        if (d->free_kind == 1 && d->ptr) free((void *)d->ptr);
        else if (d->free_kind == 2 && d->ptr) munmap((void *)d->ptr, d->size);
        else if (d->free_kind == 3 && d->destructor_block) {
            if (d->destructor_q) {
                dispatch_async_f(d->destructor_q, d->destructor_block, run_and_release);
                dispatch_release(d->destructor_q);
            } else {
                call_block(d->destructor_block);
                _Block_release(d->destructor_block);
            }
        }
        if (d->parent) dispatch_release(d->parent);
        break;
    }
    case DK_GROUP:
    case DK_SEMAPHORE:
    case DK_ATTR:
    case DK_IO:
    default:
        break;
    }
    h->magic = 0;
    __atomic_fetch_sub(&g_live_dispatch_objs, 1, __ATOMIC_RELAXED);
    free(o);
}

/* ======================================================================= Objective-C classes */
void _scion_dispatch_set_class(int k, void *cls) {
    if (k < 0 || k >= DK_COUNT) return;
    __atomic_store_n(&dk_class[k], cls, __ATOMIC_RELEASE);
    if (k == DK_QUEUE) {
        _dispatch_main_q.hdr.isa = cls;
        for (int i = 0; i < 6; i++) global_q[i].hdr.isa = cls;
    }
    if (k == DK_ATTR) {
        _dispatch_queue_attr_concurrent.hdr.isa = cls;
        for (int c = 0; c < 2; c++)
            for (int j = 0; j < 6; j++)
                attr_qos_table[c][j].hdr.isa = cls;
    }
    if (k == DK_DATA) _dispatch_data_empty.hdr.isa = cls;
}

/* ======================================================================= Queue context assertions */
static void assert_fail(const char *msg) {
    write(2, msg, strlen(msg));
    abort();
}

static int thread_on_queue(struct dqueue *target, int *out_barrier) {
    if (!target) return 0;
    int found = 0, barrier = 0;
    for (struct dqueue_frame *f = cur_frame_get(); f; f = f->prev) {
        if (f->q == target) {
            found = 1;
            if (f->is_barrier) barrier = 1;
        }
        /* Also check target queue hierarchy with retained snapshots */
        struct dqueue *t = queue_get_target_retained(f->q);
        while (t) {
            if (t == target) {
                found = 1;
                if (t->serial) barrier = 1;
            }
            struct dqueue *next = queue_get_target_retained(t);
            dispatch_release(t);
            t = next;
        }
    }
    if (!found && target == &_dispatch_main_q && pthread_main_np()) {
        found = 1;
        barrier = 1;
    }
    if (out_barrier) *out_barrier = barrier;
    return found;
}

void dispatch_assert_queue(void *q) {
    if (!q) return;
    if (!thread_on_queue((struct dqueue *)q, 0))
        assert_fail("dispatch_assert_queue: current thread is not executing on the expected queue\n");
}
void dispatch_assert_queue_not(void *q) {
    if (!q) return;
    if (thread_on_queue((struct dqueue *)q, 0))
        assert_fail("dispatch_assert_queue_not: current thread is executing on the forbidden queue\n");
}
void dispatch_assert_queue_barrier(void *q) {
    if (!q) return;
    int is_barrier = 0;
    if (!thread_on_queue((struct dqueue *)q, &is_barrier) || !is_barrier)
        assert_fail("dispatch_assert_queue_barrier: current thread is not executing as a barrier on the expected queue\n");
}
void mw_assert_queue_v2(void *q) __asm__("_dispatch_assert_queue$V2");
void mw_assert_queue_v2(void *q) { dispatch_assert_queue(q); }
void mw_assert_queue_not_v2(void *q) __asm__("_dispatch_assert_queue_not$V2");
void mw_assert_queue_not_v2(void *q) { dispatch_assert_queue_not(q); }
void mw_assert_queue_barrier_v2(void *q) __asm__("_dispatch_assert_queue_barrier$V2");
void mw_assert_queue_barrier_v2(void *q) { dispatch_assert_queue_barrier(q); }

/* ======================================================================= dispatch blocks (DispatchWorkItem) */
struct dblock_state { pthread_mutex_t m; pthread_cond_t cv; int cancelled, done; struct timer *notify; };
struct dblock { struct Block_layout h; struct dblock_state *st; void *inner; };
static void dblock_invoke(struct dblock *b) {
    struct dblock_state *st = b->st;
    if (!__atomic_load_n(&st->cancelled, __ATOMIC_ACQUIRE)) call_block(b->inner);
    pthread_mutex_lock(&st->m);
    st->done = 1;
    struct timer *n = st->notify;
    st->notify = 0;
    pthread_cond_broadcast(&st->cv);
    pthread_mutex_unlock(&st->m);
    while (n) {
        struct timer *x = n->next;
        dispatch_async_f(n->q, n->ctx, n->fn);
        dispatch_release(n->q);
        free(n);
        n = x;
    }
}
static void dblock_copy(void *dst, const void *src) { (void)dst; (void)src; }
static void dblock_dispose(const void *p) {
    const struct dblock *b = p;
    _Block_release(b->inner);
    if (b->st) {
        struct timer *n = b->st->notify;
        while (n) {
            struct timer *x = n->next;
            if (n->fn == run_and_release) _Block_release(n->ctx);
            dispatch_release(n->q);
            free(n);
            n = x;
        }
        free(b->st);
    }
}
static struct Block_descriptor dblock_desc = { 0, sizeof(struct dblock), dblock_copy, dblock_dispose };
void *dispatch_block_create(unsigned long flags, void *block) {
    (void)flags;
    struct dblock *b = malloc(sizeof *b);
    if (!b) return 0;
    b->h.isa = _NSConcreteMallocBlock;
    b->h.flags = BLOCK_NEEDS_FREE | BLOCK_HAS_COPY_DISPOSE | 2;
    b->h.reserved = 0;
    b->h.invoke = (void (*)(void *, ...))dblock_invoke;
    b->h.descriptor = &dblock_desc;
    b->st = calloc(1, sizeof *b->st);
    b->inner = _Block_copy(block);
    return b;
}
void *dispatch_block_create_with_qos_class(unsigned long flags, unsigned qos, int relpri, void *block) {
    (void)qos; (void)relpri;
    return dispatch_block_create(flags, block);
}
static struct dblock_state *dblock_of(void *p) {
    struct dblock *b = p;
    return b && b->h.invoke == (void (*)(void *, ...))dblock_invoke ? b->st : 0;
}
void dispatch_block_cancel(void *blk) {
    struct dblock_state *st = dblock_of(blk);
    if (st) __atomic_store_n(&st->cancelled, 1, __ATOMIC_RELEASE);
}
long dispatch_block_testcancel(void *blk) {
    struct dblock_state *st = dblock_of(blk);
    return st && __atomic_load_n(&st->cancelled, __ATOMIC_ACQUIRE);
}
long dispatch_block_wait(void *blk, uint64_t timeout) {
    struct dblock_state *st = dblock_of(blk);
    if (!st) return 0;
    pthread_mutex_lock(&st->m);
    while (!st->done) {
        if (timeout == 0) { pthread_mutex_unlock(&st->m); return 1; }
        if (timeout == ~0ull) { pthread_cond_wait(&st->cv, &st->m); continue; }
        uint64_t now = mach_absolute_time();
        if (timeout <= now) { pthread_mutex_unlock(&st->m); return 1; }
        uint64_t d = timeout - now;
        struct timespec ts = { (int64_t)(d / 1000000000ull), (int64_t)(d % 1000000000ull) };
        pthread_cond_timedwait_relative_np(&st->cv, &st->m, &ts);
    }
    pthread_mutex_unlock(&st->m);
    return 0;
}
void dispatch_block_notify(void *blk, struct dqueue *q, void *nb) {
    struct dblock_state *st = dblock_of(blk);
    void *c = _Block_copy(nb);
    if (!st) { dispatch_async_f(q, c, run_and_release); return; }
    pthread_mutex_lock(&st->m);
    if (st->done) {
        pthread_mutex_unlock(&st->m);
        dispatch_async_f(q, c, run_and_release);
        return;
    }
    struct timer *t = malloc(sizeof *t);
    if (!t) { pthread_mutex_unlock(&st->m); _Block_release(c); return; }
    dispatch_retain(q);
    t->when = 0; t->q = q; t->ctx = c; t->fn = run_and_release;
    t->next = st->notify;
    st->notify = t;
    pthread_mutex_unlock(&st->m);
}
void dispatch_block_perform(unsigned long flags, void *block) { (void)flags; call_block(block); }

/* ======================================================================= file I/O */
/* dispatch_read/dispatch_write: done synchronously on a worker, the handler on the queue.
 * ponytail: I/O channels (dispatch_io_*) are not implemented: they return NULL and do nothing. */
long read(int, void *, size_t);
struct dio_job { int fd; size_t len; struct ddata *data; struct dqueue *q; void *handler; int is_write; };
static void dio_run(void *p) {
    struct dio_job *j = p;
    int err = 0;
    struct ddata *res = &_dispatch_data_empty;
    if (!j->is_write) {
        size_t cap = j->len < 65536 ? j->len : 65536, n = 0;
        char *buf = malloc(cap ? cap : 1);
        while (n < j->len) {
            if (n == cap) {
                cap *= 2;
                if (cap > j->len) cap = j->len;
                char *nb = malloc(cap);
                memcpy(nb, buf, n);
                free(buf);
                buf = nb;
            }
            long r = read(j->fd, buf + n, cap - n);
            if (r < 0) { err = 5; break; } /* EIO */
            if (r == 0) break;
            n += (size_t)r;
        }
        res = n ? dispatch_data_create(buf, n, 0, (void *)_dispatch_data_destructor_free) : &_dispatch_data_empty;
        if (!n) free(buf);
    } else {
        size_t n = 0;
        while (n < j->data->size) {
            long r = write(j->fd, (const char *)j->data->ptr + n, j->data->size - n);
            if (r <= 0) { err = 5; break; }
            n += (size_t)r;
        }
        res = n < j->data->size ? dispatch_data_create_subrange(j->data, n, j->data->size - n) : 0;
    }
    void (^h)(struct ddata *, int) = j->handler;
    struct ddata *r2 = res;
    int e2 = err;
    dispatch_async(j->q, ^{ h(r2, e2); if (r2) dispatch_release(r2); });
    _Block_release(j->handler);
    if (j->data) dispatch_release(j->data);
    dispatch_release(j->q);
    free(j);
}
void dispatch_read(int fd, size_t len, struct dqueue *q, void *handler) {
    struct dio_job *j = calloc(1, sizeof *j);
    if (!j) return;
    j->fd = fd; j->len = len; j->q = q; j->handler = _Block_copy(handler);
    if (q) dispatch_retain(q);
    pool_push(dio_run, j);
}
void dispatch_write(int fd, struct ddata *d, struct dqueue *q, void *handler) {
    struct dio_job *j = calloc(1, sizeof *j);
    if (!j) return;
    j->fd = fd; j->data = d; j->q = q; j->handler = _Block_copy(handler); j->is_write = 1;
    if (d) dispatch_retain(d);
    if (q) dispatch_retain(q);
    pool_push(dio_run, j);
}
void *dispatch_io_create(unsigned long type, int fd, struct dqueue *q, void *cleanup) { (void)type; (void)fd; (void)q; (void)cleanup; return 0; }
void *dispatch_io_create_with_path(unsigned long type, const char *path, int oflag, int mode, struct dqueue *q, void *cleanup) { (void)type; (void)path; (void)oflag; (void)mode; (void)q; (void)cleanup; return 0; }
void *dispatch_io_create_with_io(unsigned long type, void *io, struct dqueue *q, void *cleanup) { (void)type; (void)io; (void)q; (void)cleanup; return 0; }
void dispatch_io_read(void *io, int64_t off, size_t len, struct dqueue *q, void *handler) { (void)io; (void)off; (void)len; (void)q; (void)handler; }
void dispatch_io_write(void *io, int64_t off, struct ddata *d, struct dqueue *q, void *handler) { (void)io; (void)off; (void)d; (void)q; (void)handler; }
void dispatch_io_close(void *io, unsigned long flags) { (void)io; (void)flags; }
void dispatch_io_set_interval(void *io, uint64_t interval, unsigned long flags) { (void)io; (void)interval; (void)flags; }
void dispatch_io_set_high_water(void *io, size_t n) { (void)io; (void)n; }
void dispatch_io_set_low_water(void *io, size_t n) { (void)io; (void)n; }
void dispatch_io_barrier(void *io, void *b) { (void)io; (void)b; }
int dispatch_io_get_descriptor(void *io) { (void)io; return -1; }

/* Swift Concurrency's needs: QoS of the calling thread, and vouchers */
unsigned qos_class_self(void) {
    struct dqueue_frame *f = cur_frame_get();
    if (f && f->q && f->q->qos) return f->q->qos;
    return pthread_main_np() ? 0x21u : 0x15u;
}
unsigned qos_class_main(void) { return 0x21u; }   /* QOS_CLASS_USER_INTERACTIVE */
void *voucher_copy(void) { return 0; }
void *voucher_adopt(void *v) { (void)v; return 0; }
void *os_retain(void *o) { if (dobj_is_valid(o)) dispatch_retain(o); return o; }
void os_release(void *o) { if (dobj_is_valid(o)) dispatch_release(o); }
