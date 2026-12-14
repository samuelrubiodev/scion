/* atomics.c: every atomic read-modify-write at 1, 2, 4 and 8 bytes (on arm64: the ARMv8.1 LSE instructions CAS,
 * LDADD, LDCLR, LDEOR, LDSET, LDSMAX/LDSMIN, LDUMAX/LDUMIN, SWP and the LDAPR load), single-threaded with known results,
 * then four threads hammering one counter and one CAS lock. Prints ATOMICS OK. */
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>

static int fails;
#define CHECK(c) do { if (!(c)) { printf("FAIL line %d: %s\n", __LINE__, #c); fails++; } } while (0)

#define RMW(T, name) static void name(void) { \
    volatile T m = (T)0x55; T old; \
    old = __atomic_fetch_add(&m, (T)3, __ATOMIC_SEQ_CST); CHECK(old == (T)0x55 && m == (T)0x58); \
    old = __atomic_fetch_and(&m, (T)0x0f, __ATOMIC_ACQUIRE); CHECK(old == (T)0x58 && m == (T)0x08); \
    old = __atomic_fetch_or(&m, (T)0x70, __ATOMIC_RELEASE); CHECK(old == (T)0x08 && m == (T)0x78); \
    old = __atomic_fetch_xor(&m, (T)0xff, __ATOMIC_RELAXED); CHECK(old == (T)0x78 && m == (T)0x87); \
    old = __atomic_exchange_n(&m, (T)-2, __ATOMIC_ACQ_REL); CHECK(old == (T)0x87 && m == (T)-2); \
    old = __atomic_fetch_max(&m, (T)5, __ATOMIC_SEQ_CST); CHECK(old == (T)-2 && m == ((T)-2 > (T)5 ? (T)-2 : (T)5)); \
    m = (T)-2; old = __atomic_fetch_min(&m, (T)5, __ATOMIC_SEQ_CST); CHECK(old == (T)-2 && m == ((T)-2 < (T)5 ? (T)-2 : (T)5)); \
    T e = (T)9; CHECK(!__atomic_compare_exchange_n(&m, &e, (T)1, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)); \
    CHECK(e == m); \
    CHECK(__atomic_compare_exchange_n(&m, &e, (T)42, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST) && m == (T)42); \
    CHECK(__atomic_load_n(&m, __ATOMIC_ACQUIRE) == (T)42); \
}
RMW(int8_t, s8) RMW(uint8_t, u8) RMW(int16_t, s16) RMW(uint16_t, u16)
RMW(int32_t, s32) RMW(uint32_t, u32) RMW(int64_t, s64) RMW(uint64_t, u64)

static volatile uint64_t counter; static volatile uint32_t lock, counter32; static uint64_t plain;
static void *worker(void *a) {
    for (int i = 0; i < 200000; i++) {
        __atomic_fetch_add(&counter, 1, __ATOMIC_RELAXED);
        uint32_t z = 0;
        while (!__atomic_compare_exchange_n(&lock, &z, 1, 0, __ATOMIC_ACQUIRE, __ATOMIC_RELAXED)) z = 0;
        plain++;
        __atomic_store_n(&lock, 0, __ATOMIC_RELEASE);
#ifdef __aarch64__
        /* the result register is also the address: a store that loses the race must leave it whole for the retry */
        uint64_t p = (uint64_t)&counter32; uint32_t one = 1;
        __asm__ volatile("ldaddal %w1, %w0, [%0]" : "+r"(p) : "r"(one) : "memory");
#else
        __atomic_fetch_add(&counter32, 1, __ATOMIC_SEQ_CST);
#endif
    }
    return a;
}

int main(void) {
    s8(); u8(); s16(); u16(); s32(); u32(); s64(); u64();
    pthread_t t[4];
    for (int i = 0; i < 4; i++) pthread_create(&t[i], 0, worker, 0);
    for (int i = 0; i < 4; i++) pthread_join(t[i], 0);
    CHECK(counter == 800000);
    CHECK(plain == 800000);
    CHECK(counter32 == 800000);
    printf(fails ? "ATOMICS FAIL\n" : "ATOMICS OK\n");
    return fails;
}
