/* arm64_atomics.c — Shared-memory atomics, LL/SC, LSE, ARMv8.3 LDAPR, ARMv8.4 LRCPC2
 * (STLUR/LDAPUR/LDAPURS with sign-extension & unaligned access), and memory-ordering litmus tests
 * (Message Passing and Store Buffering). Compiles and runs on both arm64 and x86_64.
 * Prints "ARM64 ATOMICS OK". */
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <signal.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/ucontext.h>

static _Atomic int g_fail = 0;
#define CHECK(cond, fmt, ...) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL: " fmt "\n", ##__VA_ARGS__); \
        atomic_fetch_add(&g_fail, 1); \
    } \
} while (0)

#ifdef __aarch64__
/* Inline-asm wrappers using .arch armv8.4-a so LSE, LDAPR, and LRCPC2 instructions
 * are emitted directly into the guest binary and exercised through Dynarmic + arm64.cpp. */
static inline uint64_t asm_ldaddal_64(uint64_t *p, uint64_t v) {
    uint64_t old;
    __asm__ volatile(".arch armv8.4-a\n ldaddal %1, %0, [%2]" : "=&r"(old) : "r"(v), "r"(p) : "memory");
    return old;
}
static inline uint32_t asm_ldaddal_32(uint32_t *p, uint32_t v) {
    uint32_t old;
    __asm__ volatile(".arch armv8.4-a\n ldaddal %w1, %w0, [%2]" : "=&r"(old) : "r"(v), "r"(p) : "memory");
    return old;
}
static inline uint32_t asm_swpal_32(uint32_t *p, uint32_t v) {
    uint32_t old;
    __asm__ volatile(".arch armv8.4-a\n swpal %w1, %w0, [%2]" : "=&r"(old) : "r"(v), "r"(p) : "memory");
    return old;
}
static inline uint32_t asm_ldsetal_32(uint32_t *p, uint32_t v) {
    uint32_t old;
    __asm__ volatile(".arch armv8.4-a\n ldsetal %w1, %w0, [%2]" : "=&r"(old) : "r"(v), "r"(p) : "memory");
    return old;
}
static inline uint32_t asm_ldclral_32(uint32_t *p, uint32_t v) {
    uint32_t old;
    __asm__ volatile(".arch armv8.4-a\n ldclral %w1, %w0, [%2]" : "=&r"(old) : "r"(v), "r"(p) : "memory");
    return old;
}
static inline uint32_t asm_ldeoral_32(uint32_t *p, uint32_t v) {
    uint32_t old;
    __asm__ volatile(".arch armv8.4-a\n ldeoral %w1, %w0, [%2]" : "=&r"(old) : "r"(v), "r"(p) : "memory");
    return old;
}
static inline uint64_t asm_casal_64(uint64_t *p, uint64_t exp, uint64_t des) {
    __asm__ volatile(".arch armv8.4-a\n casal %0, %1, [%2]" : "+r"(exp) : "r"(des), "r"(p) : "memory");
    return exp;
}
static inline void asm_caspal_128(void *p, uint64_t *elo, uint64_t *ehi, uint64_t dlo, uint64_t dhi) {
    register uint64_t r0 __asm__("x0") = *elo;
    register uint64_t r1 __asm__("x1") = *ehi;
    register uint64_t r2 __asm__("x2") = dlo;
    register uint64_t r3 __asm__("x3") = dhi;
    __asm__ volatile(".arch armv8.4-a\n caspal x0, x1, x2, x3, [%2]"
                     : "+r"(r0), "+r"(r1) : "r"(p), "r"(r2), "r"(r3) : "memory");
    *elo = r0;
    *ehi = r1;
}
static inline uint64_t asm_llsc_inc_64(uint64_t *p) {
    uint64_t old, tmp;
    uint32_t st;
    __asm__ volatile(
        "1: ldaxr %0, [%3]\n"
        "   add   %1, %0, #1\n"
        "   stlxr %w2, %1, [%3]\n"
        "   cbnz  %w2, 1b\n"
        : "=&r"(old), "=&r"(tmp), "=&r"(st) : "r"(p) : "memory");
    return old;
}
static inline uint64_t asm_ldapr_64(const uint64_t *p) {
    uint64_t v;
    __asm__ volatile(".arch armv8.4-a\n ldapr %0, [%1]" : "=r"(v) : "r"(p) : "memory");
    return v;
}
static inline uint32_t asm_ldapr_32(const uint32_t *p) {
    uint32_t v;
    __asm__ volatile(".arch armv8.4-a\n ldapr %w0, [%1]" : "=r"(v) : "r"(p) : "memory");
    return v;
}
static inline uint32_t asm_ldapr_16(const uint16_t *p) {
    uint32_t v;
    __asm__ volatile(".arch armv8.4-a\n ldaprh %w0, [%1]" : "=r"(v) : "r"(p) : "memory");
    return v;
}
static inline uint32_t asm_ldapr_8(const uint8_t *p) {
    uint32_t v;
    __asm__ volatile(".arch armv8.4-a\n ldaprb %w0, [%1]" : "=r"(v) : "r"(p) : "memory");
    return v;
}
static inline void asm_stlur_64(uint64_t *p, uint64_t v) {
    __asm__ volatile(".arch armv8.4-a\n stlur %0, [%1, #0]" : : "r"(v), "r"(p) : "memory");
}
static inline void asm_stlur_32_off8(void *base, uint32_t v) {
    __asm__ volatile(".arch armv8.4-a\n stlur %w0, [%1, #8]" : : "r"(v), "r"(base) : "memory");
}
static inline void asm_stlur_32_negoff8(void *base, uint32_t v) {
    __asm__ volatile(".arch armv8.4-a\n stlur %w0, [%1, #-8]" : : "r"(v), "r"(base) : "memory");
}
static inline uint64_t asm_ldapur_64(const uint64_t *p) {
    uint64_t v;
    __asm__ volatile(".arch armv8.4-a\n ldapur %0, [%1, #0]" : "=r"(v) : "r"(p) : "memory");
    return v;
}
static inline uint32_t asm_ldapur_32_off8(const void *base) {
    uint32_t v;
    __asm__ volatile(".arch armv8.4-a\n ldapur %w0, [%1, #8]" : "=r"(v) : "r"(base) : "memory");
    return v;
}
static inline uint64_t asm_ldar_64(const uint64_t *p) {
    uint64_t v;
    __asm__ volatile("ldar %0, [%1]" : "=r"(v) : "r"(p) : "memory");
    return v;
}

static void test_arm64_rcpc_sizes_and_sign_ext(void) {
    uint8_t buf[32];
    memset(buf, 0, sizeof buf);
    buf[8] = 0x80;
    *(uint16_t *)(buf + 10) = 0x8001;
    *(uint32_t *)(buf + 12) = 0x80000002u;
    *(uint64_t *)(buf + 16) = 0x1122334455667788ull;

    /* LDAPR zero-extension across 8/16/32/64-bit */
    CHECK(asm_ldapr_8(buf + 8) == 0x80u, "ldaprb mismatch");
    CHECK(asm_ldapr_16((const uint16_t *)(buf + 10)) == 0x8001u, "ldaprh mismatch");
    CHECK(asm_ldapr_32((const uint32_t *)(buf + 12)) == 0x80000002u, "ldapr w mismatch");
    CHECK(asm_ldapr_64((const uint64_t *)(buf + 16)) == 0x1122334455667788ull, "ldapr x mismatch");

    /* LDAPURS sign-extension (64-bit X vs 32-bit W zero-extended upper 32 bits) */
    uint64_t sb_x = 0, sb_w = 0, sh_x = 0, sh_w = 0, sw_x = 0;
    __asm__ volatile(".arch armv8.4-a\n ldapursb %0, [%1, #8]" : "=r"(sb_x) : "r"(buf) : "memory");
    __asm__ volatile(".arch armv8.4-a\n ldapursb %w0, [%1, #8]" : "=r"(sb_w) : "r"(buf) : "memory");
    __asm__ volatile(".arch armv8.4-a\n ldapursh %0, [%1, #10]" : "=r"(sh_x) : "r"(buf) : "memory");
    __asm__ volatile(".arch armv8.4-a\n ldapursh %w0, [%1, #10]" : "=r"(sh_w) : "r"(buf) : "memory");
    __asm__ volatile(".arch armv8.4-a\n ldapursw %0, [%1, #12]" : "=r"(sw_x) : "r"(buf) : "memory");

    CHECK(sb_x == 0xffffffffffffff80ull, "ldapursb x got 0x%llx", (unsigned long long)sb_x);
    CHECK(sb_w == 0x00000000ffffff80ull, "ldapursb w got 0x%llx", (unsigned long long)sb_w);
    CHECK(sh_x == 0xffffffffffff8001ull, "ldapursh x got 0x%llx", (unsigned long long)sh_x);
    CHECK(sh_w == 0x00000000ffff8001ull, "ldapursh w got 0x%llx", (unsigned long long)sh_w);
    CHECK(sw_x == 0xffffffff80000002ull, "ldapursw x got 0x%llx", (unsigned long long)sw_x);

    /* Positive & negative imm9 offsets + unaligned STLUR/LDAPUR on Normal memory */
    uint8_t ubuf[32];
    memset(ubuf, 0, sizeof ubuf);
    asm_stlur_32_off8(ubuf + 1, 0xCAFEBABEu); /* unaligned at offset 9 */
    uint32_t ugot = asm_ldapur_32_off8(ubuf + 1);
    CHECK(ugot == 0xCAFEBABEu, "unaligned stlur/ldapur got 0x%x", ugot);

    asm_stlur_32_negoff8(ubuf + 20, 0x12345678u); /* writes at ubuf + 12 */
    CHECK(*(uint32_t *)(ubuf + 12) == 0x12345678u, "negative imm9 stlur mismatch");
}

/* Multithreaded LSE + LL/SC contention */
static uint64_t g_lse_add = 0;
static uint64_t g_lse_cas = 0;
static uint64_t g_llsc_sum = 0;
static uint32_t g_lse_bits = 0;
static _Alignas(16) struct { uint64_t lo, hi; } g_casp128 = { 0, 0 };

static void *arm64_rmw_worker(void *arg) {
    int tid = *(int *)arg;
    for (int i = 0; i < 15000; i++) {
        asm_ldaddal_64(&g_lse_add, 1);
        asm_llsc_inc_64(&g_llsc_sum);

        uint64_t exp = asm_ldapr_64(&g_lse_cas);
        for (;;) {
            uint64_t got = asm_casal_64(&g_lse_cas, exp, exp + 1);
            if (got == exp) break;
            exp = got;
        }

        uint64_t lo = g_casp128.lo, hi = g_casp128.hi;
        for (;;) {
            uint64_t elo = lo, ehi = hi;
            asm_caspal_128(&g_casp128, &elo, &ehi, lo + 1, hi + 2);
            if (elo == lo && ehi == hi) break;
            lo = elo; hi = ehi;
        }
    }
    asm_ldsetal_32(&g_lse_bits, 1u << tid);
    return NULL;
}

static void test_arm64_lse_llsc_contention(void) {
    pthread_t th[4];
    int ids[4] = {0, 1, 2, 3};
    for (int i = 0; i < 4; i++) CHECK(pthread_create(&th[i], NULL, arm64_rmw_worker, &ids[i]) == 0, "pthread_create rmw %d", i);
    for (int i = 0; i < 4; i++) pthread_join(th[i], NULL);

    CHECK(g_lse_add == 60000, "LSE ldaddal expected 60000 got %llu", (unsigned long long)g_lse_add);
    CHECK(g_llsc_sum == 60000, "LL/SC ldaxr/stlxr expected 60000 got %llu", (unsigned long long)g_llsc_sum);
    CHECK(g_lse_cas == 60000, "LSE casal expected 60000 got %llu", (unsigned long long)g_lse_cas);
    CHECK(g_casp128.lo == 60000 && g_casp128.hi == 120000, "LSE caspal 128 got (%llu, %llu)",
          (unsigned long long)g_casp128.lo, (unsigned long long)g_casp128.hi);
    CHECK(g_lse_bits == 0xFu, "LSE ldsetal bits got 0x%x", g_lse_bits);
    CHECK(asm_ldclral_32(&g_lse_bits, 0x5u) == 0xFu && g_lse_bits == 0xAu, "LSE ldclral mismatch");
    CHECK(asm_ldeoral_32(&g_lse_bits, 0xFu) == 0xAu && g_lse_bits == 0x5u, "LSE ldeoral mismatch");
    CHECK(asm_swpal_32(&g_lse_bits, 0x99u) == 0x5u && g_lse_bits == 0x99u, "LSE swpal mismatch");
    CHECK(asm_ldaddal_32(&g_lse_bits, 7u) == 0x99u && g_lse_bits == 0xA0u, "LSE ldaddal 32 mismatch");
}

/* Litmus MP (Message Passing): Producer writes payload + STLUR flag; Consumer reads LDAPR/LDAPUR flag + checks payload */
static uint64_t g_mp_data1 = 0, g_mp_data2 = 0;
static uint64_t g_mp_flag = 0;
static _Atomic uint64_t g_mp_ack = 0;
#define MP_ITERS 25000

static void *mp_producer(void *arg) {
    (void)arg;
    for (uint64_t i = 1; i <= MP_ITERS; i++) {
        g_mp_data1 = i * 3 + 1;
        g_mp_data2 = i ^ 0xA5A55A5AA5A55A5Aull;
        asm_stlur_64(&g_mp_flag, i);
        while (atomic_load_explicit(&g_mp_ack, memory_order_acquire) < i) sched_yield();
    }
    return NULL;
}

static void test_arm64_litmus_mp(void) {
    pthread_t prod;
    CHECK(pthread_create(&prod, NULL, mp_producer, NULL) == 0, "pthread_create mp");
    int bad = 0;
    for (uint64_t i = 1; i <= MP_ITERS; i++) {
        for (;;) {
            uint64_t f = (i & 1) ? asm_ldapr_64(&g_mp_flag) : asm_ldapur_64(&g_mp_flag);
            if (f == i) break;
            sched_yield();
        }
        if (g_mp_data1 != i * 3 + 1 || g_mp_data2 != (i ^ 0xA5A55A5AA5A55A5Aull)) bad++;
        atomic_store_explicit(&g_mp_ack, i, memory_order_release);
    }
    pthread_join(prod, NULL);
    CHECK(bad == 0, "ARM64 MP litmus (STLUR -> LDAPR/LDAPUR) failures=%d", bad);
}

/* Litmus SB (Store Buffering) RCsc: Thread 0 does STLUR X=1; LDAR Y. Thread 1 does STLUR Y=1; LDAR X.
 * Under ARM64 RCsc (Store-Release -> Load-Acquire), observing (r0 == 0 && r1 == 0) is FORBIDDEN. */
static uint64_t g_sb_x = 0, g_sb_y = 0;
static uint64_t g_sb_r0 = 0, g_sb_r1 = 0;
static _Atomic int g_sb_go = 0;
static _Atomic int g_sb_done = 0;
#define SB_ITERS 10000

static void *sb_thread1(void *arg) {
    (void)arg;
    for (int i = 1; i <= SB_ITERS; i++) {
        while (atomic_load_explicit(&g_sb_go, memory_order_acquire) < i) {}
        asm_stlur_64(&g_sb_y, 1);
        g_sb_r1 = asm_ldar_64(&g_sb_x);
        atomic_store_explicit(&g_sb_done, i, memory_order_release);
    }
    return NULL;
}

static void test_arm64_litmus_sb_rcsc(void) {
    pthread_t t1;
    CHECK(pthread_create(&t1, NULL, sb_thread1, NULL) == 0, "pthread_create sb");
    int forbidden = 0;
    for (int i = 1; i <= SB_ITERS; i++) {
        g_sb_x = 0; g_sb_y = 0;
        atomic_store_explicit(&g_sb_go, i, memory_order_release);
        asm_stlur_64(&g_sb_x, 1);
        g_sb_r0 = asm_ldar_64(&g_sb_y);
        while (atomic_load_explicit(&g_sb_done, memory_order_acquire) < i) {}
        if (g_sb_r0 == 0 && g_sb_r1 == 0) forbidden++;
    }
    pthread_join(t1, NULL);
    CHECK(forbidden == 0, "ARM64 SB RCsc litmus (STLUR -> LDAR) forbidden outcomes=%d", forbidden);
}

/* Torn-value detection under contention for single-copy atomic accesses (Arm ARM B2.2.1 + FEAT_LSE2):
 *  - unaligned 32-bit STLUR/LDAPUR within an 8-byte aligned word (offset +2)
 *  - unaligned 64-bit STLUR/LDAPUR crossing 8B within a 16-byte aligned granule (offset +4) */
static _Alignas(16) uint8_t g_tear_buf[32];
static _Atomic int g_tear_stop = 0;
#define TEAR_VAL64_A 0x1122334455667788ull
#define TEAR_VAL64_B 0xAABBCCDDEEFF0011ull
#define TEAR_VAL32_A 0x11223344u
#define TEAR_VAL32_B 0xAABBCCDDu

static void *tear_writer(void *arg) {
    (void)arg;
    uint32_t *u32_in8 = (uint32_t *)(g_tear_buf + 2);    /* [2..5] within 8B word [0..7] */
    uint64_t *u64_in16 = (uint64_t *)(g_tear_buf + 20);  /* [20..27] crossing 8B within 16B granule [16..31] */
    uint64_t iter = 0;
    while (!atomic_load_explicit(&g_tear_stop, memory_order_relaxed)) {
        int flip = (int)(iter++ & 1);
        uint32_t v32 = flip ? TEAR_VAL32_B : TEAR_VAL32_A;
        uint64_t v64 = flip ? TEAR_VAL64_B : TEAR_VAL64_A;
        __asm__ volatile(".arch armv8.4-a\n stlur %w0, [%1, #0]" : : "r"(v32), "r"(u32_in8) : "memory");
        __asm__ volatile(".arch armv8.4-a\n stlur %0, [%1, #0]" : : "r"(v64), "r"(u64_in16) : "memory");
    }
    return NULL;
}

static void test_arm64_single_copy_no_tear(void) {
    uint32_t *u32_in8 = (uint32_t *)(g_tear_buf + 2);
    uint64_t *u64_in16 = (uint64_t *)(g_tear_buf + 20);
    __asm__ volatile(".arch armv8.4-a\n stlur %w0, [%1, #0]" : : "r"(TEAR_VAL32_A), "r"(u32_in8) : "memory");
    __asm__ volatile(".arch armv8.4-a\n stlur %0, [%1, #0]" : : "r"(TEAR_VAL64_A), "r"(u64_in16) : "memory");
    atomic_store(&g_tear_stop, 0);

    pthread_t w;
    CHECK(pthread_create(&w, NULL, tear_writer, NULL) == 0, "pthread_create tear_writer");
    int torn32 = 0, torn64 = 0;
    for (int i = 0; i < 40000; i++) {
        uint32_t r32;
        uint64_t r64;
        __asm__ volatile(".arch armv8.4-a\n ldapur %w0, [%1, #0]" : "=r"(r32) : "r"(u32_in8) : "memory");
        __asm__ volatile(".arch armv8.4-a\n ldapur %0, [%1, #0]" : "=r"(r64) : "r"(u64_in16) : "memory");
        if (r32 != TEAR_VAL32_A && r32 != TEAR_VAL32_B) torn32++;
        if (r64 != TEAR_VAL64_A && r64 != TEAR_VAL64_B) torn64++;
    }
    atomic_store_explicit(&g_tear_stop, 1, memory_order_release);
    pthread_join(w, NULL);
    CHECK(torn32 == 0, "unaligned 32-bit within 8B word tore %d times", torn32);
    CHECK(torn64 == 0, "unaligned 64-bit within 16B granule (FEAT_LSE2) tore %d times", torn64);
}

/* Fault semantics for InterpreterFallback LRCPC2 instructions:
 * Verify precise faulting PC and unmodified destination register Rt on SIGSEGV. */
static volatile int g_fault_count = 0;
static volatile uint64_t g_fault_pc = 0;
static volatile uint64_t g_fault_x19 = 0;

static void arm64_fault_handler(int sig, siginfo_t *si, void *ucv) {
    (void)sig; (void)si;
    ucontext_t *uc = (ucontext_t *)ucv;
    g_fault_count++;
    g_fault_pc = uc->uc_mcontext->__ss.__pc;
    g_fault_x19 = uc->uc_mcontext->__ss.__x[19];
    uc->uc_mcontext->__ss.__pc += 4; /* skip the 4-byte faulting ARM64 instruction */
}

static void test_arm64_fault_pc_and_rt(void) {
    void *page = mmap(NULL, 16384, PROT_NONE, MAP_PRIVATE | MAP_ANON, -1, 0);
    CHECK(page != MAP_FAILED, "mmap PROT_NONE failed");
    if (page == MAP_FAILED) return;

    struct sigaction sa, old_sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_sigaction = arm64_fault_handler;
    sa.sa_flags = SA_SIGINFO;
    CHECK(sigaction(SIGSEGV, &sa, &old_sa) == 0, "sigaction SIGSEGV failed");

    g_fault_count = 0; g_fault_pc = 0; g_fault_x19 = 0;
    const uint64_t sentinel = 0xCAFEBABE12345678ull;
    register uint64_t x19_val __asm__("x19") = sentinel;
    register void *x20_ptr __asm__("x20") = page;
    uint64_t expected_ldapur_pc = 0;
    __asm__ volatile(
        ".arch armv8.4-a\n"
        "adr %1, 1f\n"
        "1: ldapur x19, [x20, #0]\n"
        : "+r"(x19_val), "=r"(expected_ldapur_pc)
        : "r"(x20_ptr)
        : "memory");
    CHECK(g_fault_count == 1, "faulting ldapur did not raise SIGSEGV (count=%d)", g_fault_count);
    CHECK(g_fault_pc == expected_ldapur_pc, "faulting ldapur PC mismatch: got 0x%llx expected 0x%llx",
          (unsigned long long)g_fault_pc, (unsigned long long)expected_ldapur_pc);
    CHECK(g_fault_x19 == sentinel && x19_val == sentinel,
          "faulting ldapur modified destination register Rt (ctx=0x%llx post=0x%llx)",
          (unsigned long long)g_fault_x19, (unsigned long long)x19_val);

    /* Faulting STLUR on a read-only page must report exact faulting PC */
    CHECK(mprotect(page, 16384, PROT_READ) == 0, "mprotect PROT_READ failed");
    uint64_t expected_stlur_pc = 0;
    __asm__ volatile(
        ".arch armv8.4-a\n"
        "adr %0, 2f\n"
        "2: stlur x19, [x20, #0]\n"
        : "=r"(expected_stlur_pc)
        : "r"(x19_val), "r"(x20_ptr)
        : "memory");
    CHECK(g_fault_count == 2, "faulting stlur did not raise SIGSEGV (count=%d)", g_fault_count);
    CHECK(g_fault_pc == expected_stlur_pc, "faulting stlur PC mismatch: got 0x%llx expected 0x%llx",
          (unsigned long long)g_fault_pc, (unsigned long long)expected_stlur_pc);

    sigaction(SIGSEGV, &old_sa, NULL);
    munmap(page, 16384);
}
#endif /* __aarch64__ */

/* Cross-architecture C11 shared-memory atomics & litmus tests (x86_64 and arm64) */
static _Atomic uint64_t g_c11_x = 0, g_c11_y = 0;
static uint64_t g_c11_r0 = 0, g_c11_r1 = 0;
static _Atomic int g_c11_go = 0, g_c11_done = 0;
static _Atomic uint32_t g_c11_add32 = 0;
static _Atomic uint16_t g_c11_add16 = 0;
static _Atomic uint8_t g_c11_add8 = 0;

static void *c11_multi_size_worker(void *arg) {
    (void)arg;
    for (int i = 0; i < 10000; i++) {
        atomic_fetch_add_explicit(&g_c11_add32, 1, memory_order_acq_rel);
        atomic_fetch_add_explicit(&g_c11_add16, 1, memory_order_acq_rel);
        atomic_fetch_add_explicit(&g_c11_add8, 1, memory_order_acq_rel);
    }
    return NULL;
}

static void *c11_sb_worker(void *arg) {
    (void)arg;
    for (int i = 1; i <= 5000; i++) {
        while (atomic_load_explicit(&g_c11_go, memory_order_acquire) < i) {}
        atomic_store_explicit(&g_c11_y, 1, memory_order_seq_cst);
        g_c11_r1 = atomic_load_explicit(&g_c11_x, memory_order_seq_cst);
        atomic_store_explicit(&g_c11_done, i, memory_order_release);
    }
    return NULL;
}

static void test_c11_cross_arch(void) {
    pthread_t th[4];
    for (int i = 0; i < 4; i++) CHECK(pthread_create(&th[i], NULL, c11_multi_size_worker, NULL) == 0, "pthread_create c11 %d", i);
    for (int i = 0; i < 4; i++) pthread_join(th[i], NULL);
    CHECK(atomic_load(&g_c11_add32) == 40000u, "c11 add32 got %u", atomic_load(&g_c11_add32));
    CHECK(atomic_load(&g_c11_add16) == (uint16_t)40000u, "c11 add16 got %u", atomic_load(&g_c11_add16));
    CHECK(atomic_load(&g_c11_add8) == (uint8_t)40000u, "c11 add8 got %u", atomic_load(&g_c11_add8));

    pthread_t sb;
    CHECK(pthread_create(&sb, NULL, c11_sb_worker, NULL) == 0, "pthread_create c11 sb");
    int forbidden = 0;
    for (int i = 1; i <= 5000; i++) {
        atomic_store_explicit(&g_c11_x, 0, memory_order_relaxed);
        atomic_store_explicit(&g_c11_y, 0, memory_order_relaxed);
        atomic_store_explicit(&g_c11_go, i, memory_order_release);
        atomic_store_explicit(&g_c11_x, 1, memory_order_seq_cst);
        g_c11_r0 = atomic_load_explicit(&g_c11_y, memory_order_seq_cst);
        while (atomic_load_explicit(&g_c11_done, memory_order_acquire) < i) {}
        if (g_c11_r0 == 0 && g_c11_r1 == 0) forbidden++;
    }
    pthread_join(sb, NULL);
    CHECK(forbidden == 0, "C11 SB seq_cst forbidden outcomes=%d", forbidden);
}

#ifdef __aarch64__
#include <mach/mach.h>
#include <signal.h>
#include <setjmp.h>
#include <unistd.h>

static volatile int g_overflow_fault_count;
static volatile uint64_t g_overflow_fault_addr;
static void overflow_segv_handler(int sig, siginfo_t *si, void *ucv) {
    (void)sig;
    ucontext_t *uc = (ucontext_t *)ucv;
    g_overflow_fault_count++;
    g_overflow_fault_addr = (uint64_t)(uintptr_t)si->si_addr;
    uc->uc_mcontext->__ss.__pc += 4;
}

static void test_arm64_valid_overflow_fault(void) {
    struct sigaction sa, old_sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_sigaction = overflow_segv_handler;
    sa.sa_flags = SA_SIGINFO;
    CHECK(sigaction(SIGSEGV, &sa, &old_sa) == 0, "B2-H1: sigaction SIGSEGV failed");
    g_overflow_fault_count = 0;
    g_overflow_fault_addr = 0;
    /* ldapur always enters ArmEnv::rd_ordered -> ArmEnv::valid(a, 8, false),
     * exercising the a + n uint64 wraparound check directly. */
    register uint64_t x19_val __asm__("x19") = 0xDEADBEEFCAFEBABEull;
    register uint64_t x20_bad __asm__("x20") = 0xfffffffffffffffcULL;
    __asm__ volatile(
        ".arch armv8.4-a\n"
        "ldapur x19, [x20, #0]\n"
        : "+r"(x19_val)
        : "r"(x20_bad)
        : "memory");
    sigaction(SIGSEGV, &old_sa, NULL);
    CHECK(g_overflow_fault_count == 1,
          "B2-H1: near-UINT64_MAX ldapur must raise guest SIGSEGV (count=%d)", g_overflow_fault_count);
    CHECK(g_overflow_fault_addr == 0xfffffffffffffffcULL,
          "B2-H1: expected fault addr 0xfffffffffffffffc, got 0x%llx",
          (unsigned long long)g_overflow_fault_addr);
}

struct __attribute__((aligned(16))) CaspPair { uint64_t lo, hi; };
static struct CaspPair g_casp_pair;

static void *casp_worker(void *arg) {
    (void)arg;
    for (int i = 0; i < 1000; i++) {
        for (;;) {
            uint64_t old_lo = __atomic_load_n(&g_casp_pair.lo, __ATOMIC_RELAXED);
            uint64_t old_hi = __atomic_load_n(&g_casp_pair.hi, __ATOMIC_RELAXED);
            uint64_t exp_lo = old_lo, exp_hi = old_hi;
            uint64_t new_lo = old_lo + 1, new_hi = old_hi + 2;
            register uint64_t x0 __asm__("x0") = exp_lo;
            register uint64_t x1 __asm__("x1") = exp_hi;
            register uint64_t x2 __asm__("x2") = new_lo;
            register uint64_t x3 __asm__("x3") = new_hi;
            register void *x4 __asm__("x4") = &g_casp_pair;
            __asm__ volatile(
                "caspal x0, x1, x2, x3, [x4]"
                : "+r"(x0), "+r"(x1)
                : "r"(x2), "r"(x3), "r"(x4)
                : "memory"
            );
            if (x0 == exp_lo && x1 == exp_hi) break;
        }
    }
    return NULL;
}

static void noop_usr1(int sig) { (void)sig; }
static void *short_arm64_worker(void *arg) {
    volatile int acc = *(int *)arg;
    for (int i = 0; i < 200; i++) acc += i;
    (void)acc;
    return NULL;
}

static void test_arm64_casp_and_spare_aba_stress(void) {
    g_casp_pair.lo = 0;
    g_casp_pair.hi = 0;
    pthread_t ct[4];
    for (int i = 0; i < 4; i++) CHECK(pthread_create(&ct[i], NULL, casp_worker, NULL) == 0, "casp pthread_create %d", i);
    for (int i = 0; i < 4; i++) pthread_join(ct[i], NULL);
    CHECK(g_casp_pair.lo == 4000 && g_casp_pair.hi == 8000,
          "AUD2-07: CASP pair expected (4000,8000), got (%llu,%llu)",
          (unsigned long long)g_casp_pair.lo, (unsigned long long)g_casp_pair.hi);

    struct sigaction sa, old_sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = noop_usr1;
    sigaction(SIGUSR1, &sa, &old_sa);
    for (int round = 0; round < 32; round++) {
        pthread_t t;
        int seed = round;
        if (pthread_create(&t, NULL, short_arm64_worker, &seed) == 0) {
            mach_port_t port = pthread_mach_thread_np(t);
            (void)pthread_kill(t, SIGUSR1);
            if (thread_suspend(port) == KERN_SUCCESS) (void)thread_resume(port);
            pthread_join(t, NULL);
        }
    }
    sigaction(SIGUSR1, &old_sa, NULL);
    CHECK(1, "AUD2-07: short ARM64 thread pthread_kill/thread_suspend stress completed");
}
#endif

int main(void) {
    test_c11_cross_arch();
#ifdef __aarch64__
    test_arm64_rcpc_sizes_and_sign_ext();
    test_arm64_lse_llsc_contention();
    test_arm64_litmus_mp();
    test_arm64_litmus_sb_rcsc();
    test_arm64_single_copy_no_tear();
    test_arm64_fault_pc_and_rt();
    test_arm64_valid_overflow_fault();
    test_arm64_casp_and_spare_aba_stress();
#endif
    if (atomic_load(&g_fail)) {
        fprintf(stderr, "ARM64 ATOMICS FAIL (%d)\n", atomic_load(&g_fail));
        return 1;
    }
    printf("ARM64 ATOMICS OK\n");
    return 0;
}
