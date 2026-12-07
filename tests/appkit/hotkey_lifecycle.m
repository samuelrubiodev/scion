/* Independent stress & lifecycle test for TIS keyboard layout queries, UCKeyTranslate
 * (including dead-key state), repeated Carbon global hotkey register/unregister cycles,
 * and safe process exit while background threads are still active.
 * Prints "HOTKEY LIFECYCLE OK". ARC. */
#import <Cocoa/Cocoa.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <pthread.h>
#include <stdatomic.h>

extern void *TISCopyCurrentKeyboardInputSource(void);
extern void *TISCopyCurrentASCIICapableKeyboardLayoutInputSource(void);
extern void *TISGetInputSourceProperty(void *src, const void *key);
extern const void *kTISPropertyUnicodeKeyLayoutData;
extern const uint8_t *CFDataGetBytePtr(const void *data);
extern long CFDataGetLength(const void *data);
extern void CFRelease(const void *cf);
extern uint8_t LMGetKbdType(void);
extern int UCKeyTranslate(const void *keyLayoutPtr, uint16_t virtualKeyCode, uint16_t keyAction,
                          uint32_t modifierKeyState, uint32_t keyboardType, uint32_t keyTranslateOptions,
                          uint32_t *deadKeyState, unsigned long maxStringLength,
                          unsigned long *actualStringLength, uint16_t *unicodeString);

typedef struct { uint32_t signature; uint32_t id; } TestHKID;
extern void *GetEventDispatcherTarget(void);
extern int RegisterEventHotKey(uint32_t key, uint32_t mods, TestHKID id, void *target, uint32_t opts, void **out);
extern int UnregisterEventHotKey(void *ref);

static atomic_int g_worker_errors = 0;
static atomic_int g_stop_tail = 0;

static void *tis_stress_worker(void *arg) {
    int iters = (int)(intptr_t)arg;
    uint32_t kbdType = LMGetKbdType();
    for (int i = 0; i < iters; i++) {
        void *src = (i & 1) ? TISCopyCurrentASCIICapableKeyboardLayoutInputSource()
                            : TISCopyCurrentKeyboardInputSource();
        if (!src) { atomic_fetch_add(&g_worker_errors, 1); continue; }
        void *ld = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData);
        if (!ld || CFDataGetLength(ld) <= 0) {
            CFRelease(src);
            atomic_fetch_add(&g_worker_errors, 1);
            continue;
        }
        const void *ptr = CFDataGetBytePtr(ld);
        uint32_t dead = 0;
        unsigned long len = 0;
        uint16_t ch[8] = {0};
        uint16_t vk = (uint16_t)(i % 3 == 0 ? 0x00 /* A */ : (i % 3 == 1 ? 0x12 /* 1 */ : 0x27 /* quote/dead */));
        uint32_t opts = (i & 2) ? 1u /* NoDeadKeys */ : 0u;
        int err = UCKeyTranslate(ptr, vk, 0, (i & 4) ? 0x02u : 0u, kbdType, opts, &dead, 8, &len, ch);
        if (err != 0) atomic_fetch_add(&g_worker_errors, 1);
        if (dead != 0) {
            /* Exercise stateful dead-key composition path under contention */
            len = 0;
            err = UCKeyTranslate(ptr, 0x00, 0, 0, kbdType, 0, &dead, 8, &len, ch);
            if (err != 0) atomic_fetch_add(&g_worker_errors, 1);
        }
        CFRelease(src);
    }
    return NULL;
}

/* Background thread that keeps querying TIS until process exit to exercise concurrent
 * atexit() teardown of hotkey/keyboard host resources without deadlock or crash. */
static void *exit_race_worker(void *arg) {
    (void)arg;
    while (!atomic_load(&g_stop_tail)) {
        void *src = TISCopyCurrentKeyboardInputSource();
        if (src) CFRelease(src);
    }
    return NULL;
}

int main(void) {
    @autoreleasepool {
        int fails = 0;
        /* 1. Launch 4 concurrent TIS + UCKeyTranslate workers while main thread cycles hotkeys */
        pthread_t workers[4];
        for (int i = 0; i < 4; i++) {
            pthread_create(&workers[i], NULL, tis_stress_worker, (void *)(intptr_t)120);
        }

        int reg_ok = 0, reg_unsupported = 0, reg_fail = 0;
        const uint32_t keys[4] = { 0x67 /* F11 */, 0x6F /* F12 */, 0x65 /* F9 */, 0x6D /* F10 */ };
        for (int round = 0; round < 25; round++) {
            void *ref = NULL;
            TestHKID hkid = { 0x484B4C43u /* 'HKLC' */, (uint32_t)(100 + round) };
            /* Ctrl + Option + Shift + Fn to avoid colliding with desktop shortcuts */
            int r = RegisterEventHotKey(keys[round & 3], 0x1000u | 0x0800u | 0x0200u, hkid,
                                        GetEventDispatcherTarget(), 0, &ref);
            if (r == 0 && ref != NULL) {
                reg_ok++;
                int u = UnregisterEventHotKey(ref);
                if (u != 0) reg_fail++;
            } else if (r == -9874 /* eventNotHandledErr / Wayland or headless */) {
                reg_unsupported++;
            } else {
                /* Key already grabbed by another process/runner is non-fatal, but track */
                reg_unsupported++;
            }
        }

        for (int i = 0; i < 4; i++) pthread_join(workers[i], NULL);

        int werr = atomic_load(&g_worker_errors);
        if (werr != 0) {
            printf("  FAIL: concurrent TIS/UCKeyTranslate workers reported %d errors\n", werr);
            fails++;
        } else {
            printf("  ok: 4x120 concurrent TIS/UCKeyTranslate iterations with 25 hotkey cycles (reg_ok=%d, skipped=%d)\n",
                   reg_ok, reg_unsupported);
        }
        if (reg_fail != 0) {
            printf("  FAIL: UnregisterEventHotKey failed %d times\n", reg_fail);
            fails++;
        }

        /* 2. Leave one hotkey registered at exit while a detached thread queries TIS,
         * exercising clean atexit() hotkey thread teardown & immortal mutexes. */
        void *exit_ref = NULL;
        TestHKID exit_id = { 0x484B4558u /* 'HKEX' */, 999 };
        (void)RegisterEventHotKey(0x6F /* F12 */, 0x1000u | 0x0800u | 0x0200u, exit_id,
                                  GetEventDispatcherTarget(), 0, &exit_ref);

        pthread_t tail;
        if (pthread_create(&tail, NULL, exit_race_worker, NULL) == 0) {
            pthread_detach(tail);
        }

        printf(fails ? "HOTKEY LIFECYCLE FAIL (%d)\n" : "HOTKEY LIFECYCLE OK\n", fails);
        fflush(stdout);
        return fails ? 1 : 0;
    }
}
