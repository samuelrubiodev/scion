/* Independent regression tests for Text Input Source Services (TIS), typed CF properties,
 * host-backed UCKeyTranslate (letters, digits, symbols, Shift, CapsLock, invalid parameters,
 * rejection of zeroed/dummy layouts), LMGetKbdType, and Carbon hotkey error handling.
 * Prints "TIS KEYBOARD OK". ARC. */
#import <Cocoa/Cocoa.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <pthread.h>

extern void *TISCopyCurrentKeyboardInputSource(void);
extern void *TISCopyCurrentKeyboardLayoutInputSource(void);
extern void *TISCopyCurrentASCIICapableKeyboardLayoutInputSource(void);
extern void *TISGetInputSourceProperty(void *src, const void *key);
extern const void *kTISPropertyUnicodeKeyLayoutData;
extern const void *kTISPropertyInputSourceID;
extern const void *kTISPropertyLocalizedName;
extern const void *kTISPropertyInputSourceCategory;
extern const void *kTISPropertyInputSourceType;
extern const void *kTISPropertyInputSourceIsASCIICapable;
extern const void *kTISPropertyInputSourceIsEnabled;
extern const void *kTISPropertyInputSourceIsSelected;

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

static int fails;
static NSMutableArray<NSString *> *fail_msgs;
#define CHECK(c, ...) do { \
    NSString *_m = [NSString stringWithFormat:@__VA_ARGS__]; \
    if (c) printf("  ok: %s\n", _m.UTF8String); \
    else { printf("  FAIL: %s\n", _m.UTF8String); [fail_msgs addObject:_m]; fails++; } \
    fflush(stdout); \
} while (0)

typedef struct { uint32_t eventClass; uint32_t eventKind; } TestETS;
typedef int (*TestHandlerFn)(void *next, void *ev, void *user);
extern int InstallEventHandler(void *target, TestHandlerFn handler, unsigned long n, const TestETS *types, void *user, void **out);
extern int RemoveEventHandler(void *h);
extern int GetEventParameter(void *e, uint32_t name, uint32_t type, uint32_t *outType, unsigned long size, unsigned long *outSize, void *out);
extern uint32_t _scion_hotkey_host_id(void *ref);
extern void _scion_dispatch_hotkey(uint32_t host_id);

typedef struct {
    void *handler_ref;
    void *hk_ref;
    int hits;
    int param_null_err;
    int param_bad_name_err;
    int param_bad_type_err;
    int param_query_err;
    unsigned long param_query_size;
    int param_small_err;
    int param_small_canary_ok;
    int unreg_in_cb_err;
    int rem_in_cb_err;
} ReentrantHKCtx;

static int reentrant_hk_cb(void *next, void *ev, void *user) {
    (void)next;
    ReentrantHKCtx *ctx = (ReentrantHKCtx *)user;
    ctx->hits++;
    ctx->param_null_err = GetEventParameter(NULL, 0x2D2D2D2Du, 0x686B6964u, NULL, 8, NULL, NULL);
    ctx->param_bad_name_err = GetEventParameter(ev, 0x58585858u, 0x686B6964u, NULL, 8, NULL, NULL);
    ctx->param_bad_type_err = GetEventParameter(ev, 0x2D2D2D2Du, 0x58585858u, NULL, 8, NULL, NULL);
    unsigned long qsz = 0;
    ctx->param_query_err = GetEventParameter(ev, 0x2D2D2D2Du, 0x686B6964u, NULL, 0, &qsz, NULL);
    ctx->param_query_size = qsz;

    uint8_t tiny[8];
    memset(tiny, 0xC3, sizeof(tiny));
    ctx->param_small_err = GetEventParameter(ev, 0x2D2D2D2Du, 0x686B6964u, NULL, 2, &qsz, tiny);
    ctx->param_small_canary_ok = 1;
    for (int i = 0; i < 8; i++) if (tiny[i] != 0xC3) ctx->param_small_canary_ok = 0;

    /* Reentrant unregister + remove handler inside callback must NOT deadlock */
    if (ctx->hk_ref) { ctx->unreg_in_cb_err = UnregisterEventHotKey(ctx->hk_ref); ctx->hk_ref = NULL; }
    if (ctx->handler_ref) { ctx->rem_in_cb_err = RemoveEventHandler(ctx->handler_ref); ctx->handler_ref = NULL; }
    return 0;
}

static void *tis_mt_worker(void *arg) {
    int *ok = (int *)arg;
    *ok = 1;
    for (int i = 0; i < 80; i++) {
        void *s1 = TISCopyCurrentKeyboardInputSource();
        void *s2 = TISCopyCurrentASCIICapableKeyboardLayoutInputSource();
        if (!s1 || !s2) { *ok = 0; if (s1) CFRelease(s1); if (s2) CFRelease(s2); break; }
        void *d2 = TISGetInputSourceProperty(s2, kTISPropertyUnicodeKeyLayoutData);
        const uint8_t *ptr = d2 ? CFDataGetBytePtr(d2) : NULL;
        if (!ptr) { *ok = 0; CFRelease(s1); CFRelease(s2); break; }
        uint32_t dead = 0; unsigned long len = 0; uint16_t out[4] = {0};
        if (UCKeyTranslate(ptr, 0x00, 0, 0, 0, 1, &dead, 4, &len, out) != 0 || len != 1) *ok = 0;
        CFRelease(s1);
        CFRelease(s2);
        if (!*ok) break;
    }
    return NULL;
}

int main(void) {
    @autoreleasepool {
        fail_msgs = [NSMutableArray array];
        [NSApplication sharedApplication];

        printf("[1] TIS input sources and typed properties\n");
        void *s0 = TISCopyCurrentKeyboardInputSource();
        void *s1 = TISCopyCurrentKeyboardLayoutInputSource();
        void *s2 = TISCopyCurrentASCIICapableKeyboardLayoutInputSource();
        CHECK(s0 != NULL && s1 != NULL && s2 != NULL, "all three TISCopyCurrent* functions return non-NULL");

        void *data = TISGetInputSourceProperty(s2, kTISPropertyUnicodeKeyLayoutData);
        CHECK(data != NULL && [(__bridge id)data isKindOfClass:[NSData class]],
              "kTISPropertyUnicodeKeyLayoutData returns NSData/CFDataRef");
        long dlen = data ? CFDataGetLength(data) : 0;
        const uint8_t *bytes = data ? CFDataGetBytePtr(data) : NULL;
        int nonzero = 0;
        for (long i = 0; i < dlen && bytes; i++) if (bytes[i] != 0) { nonzero = 1; break; }
        uint16_t fmt = (bytes && dlen >= 2) ? (uint16_t)(bytes[0] | (bytes[1] << 8)) : 0;
        CHECK(bytes != NULL && dlen >= 16 && nonzero && fmt == 0x0002u,
              "layout data is structured (not all-zero dummy), len=%ld fmt=0x%04x", dlen, (unsigned)fmt);

        void *srcId = TISGetInputSourceProperty(s2, kTISPropertyInputSourceID);
        void *locName = TISGetInputSourceProperty(s2, kTISPropertyLocalizedName);
        void *cat = TISGetInputSourceProperty(s2, kTISPropertyInputSourceCategory);
        void *typ = TISGetInputSourceProperty(s2, kTISPropertyInputSourceType);
        void *asciiCap = TISGetInputSourceProperty(s2, kTISPropertyInputSourceIsASCIICapable);
        void *enabled = TISGetInputSourceProperty(s2, kTISPropertyInputSourceIsEnabled);
        void *selected = TISGetInputSourceProperty(s2, kTISPropertyInputSourceIsSelected);

        CHECK(srcId != NULL && [(__bridge id)srcId isKindOfClass:[NSString class]] && [(__bridge NSString *)srcId length] > 0,
              "kTISPropertyInputSourceID returns non-empty CFString (%@)", (__bridge id)srcId);
        CHECK(locName != NULL && [(__bridge id)locName isKindOfClass:[NSString class]] && [(__bridge NSString *)locName length] > 0,
              "kTISPropertyLocalizedName returns non-empty CFString (%@)", (__bridge id)locName);
        CHECK(cat != NULL && [(__bridge id)cat isKindOfClass:[NSString class]], "kTISPropertyInputSourceCategory returns CFString");
        CHECK(typ != NULL && [(__bridge id)typ isKindOfClass:[NSString class]], "kTISPropertyInputSourceType returns CFString");
        CHECK(asciiCap != NULL && enabled != NULL && selected != NULL, "boolean TIS properties return non-NULL CFBoolean");

        printf("[2] TIS negative and invalid parameter checks\n");
        CHECK(TISGetInputSourceProperty(s2, (__bridge const void *)@"TISPropertyUnknownKey") == NULL,
              "unknown TIS property returns NULL");
        CHECK(TISGetInputSourceProperty(NULL, kTISPropertyInputSourceID) == NULL,
              "NULL source returns NULL");
        CHECK(TISGetInputSourceProperty(s2, NULL) == NULL,
              "NULL property key returns NULL");
        CHECK(TISGetInputSourceProperty((__bridge void *)@"not-a-source", kTISPropertyInputSourceID) == NULL,
              "invalid non-TIS object returns NULL");

        printf("[3] UCKeyTranslate negative validation (NULL, dummy zeroed buffer, bad action)\n");
        uint32_t dead = 0;
        unsigned long len = 99;
        uint16_t ch[8] = {0};
        CHECK(UCKeyTranslate(NULL, 0x00, 0, 0, 0, 1, &dead, 8, &len, ch) == -50,
              "UCKeyTranslate rejects NULL layout with paramErr (-50)");

        uint8_t dummyZeros[64] = {0};
        CHECK(UCKeyTranslate(dummyZeros, 0x00, 0, 0, 0, 1, &dead, 8, &len, ch) == -50,
              "UCKeyTranslate rejects all-zero dummy layout with paramErr (-50)");

        CHECK(UCKeyTranslate(bytes, 0x00, 99, 0, 0, 1, &dead, 8, &len, ch) == -50,
              "UCKeyTranslate rejects invalid keyAction with paramErr (-50)");

        CHECK(UCKeyTranslate(bytes, 0x00, 0, 0, 0, 1, &dead, 8, &len, NULL) == -50,
              "UCKeyTranslate rejects NULL output buffer when max > 0 with paramErr (-50)");

        printf("[4] Host-backed UCKeyTranslate (letters, digits, Space, Shift, CapsLock, modifiers)\n");
        uint8_t kbdType = LMGetKbdType();
        CHECK(kbdType == 40 || kbdType == 41 || kbdType == 42, "LMGetKbdType returns valid macOS geometry (%u)", (unsigned)kbdType);

        int err = UCKeyTranslate(bytes, 0x00 /* physical A */, 0, 0, kbdType, 1, &dead, 8, &len, ch);
        CHECK(err == 0 && len == 1 && ((ch[0] >= 'a' && ch[0] <= 'z') || ch[0] >= 0x80),
              "physical key 0x00 produces lowercase/layout char (err=%d len=%lu ch=0x%x)", err, len, ch[0]);
        uint16_t lowerA = ch[0];

        err = UCKeyTranslate(bytes, 0x00, 0, 0x02 /* Shift */, kbdType, 1, &dead, 8, &len, ch);
        CHECK(err == 0 && len == 1 && ch[0] != lowerA,
              "Shift modifier changes case/output of physical key 0x00 (0x%x -> 0x%x)", lowerA, ch[0]);
        uint16_t upperA = ch[0];

        err = UCKeyTranslate(bytes, 0x00, 0, 0x04 /* CapsLock */, kbdType, 1, &dead, 8, &len, ch);
        CHECK(err == 0 && len == 1 && ch[0] == upperA,
              "CapsLock uppercases alphabetic key 0x00 (0x%x == 0x%x)", ch[0], upperA);

        err = UCKeyTranslate(bytes, 0x00, 0, 0x06 /* Shift+CapsLock */, kbdType, 1, &dead, 8, &len, ch);
        CHECK(err == 0 && len == 1 && ch[0] == lowerA,
              "Shift+CapsLock inverts back to lowercase (0x%x == 0x%x)", ch[0], lowerA);

        err = UCKeyTranslate(bytes, 0x31 /* Space */, 0, 0, kbdType, 1, &dead, 8, &len, ch);
        CHECK(err == 0 && len == 1 && ch[0] == ' ', "Space translates to ' ' (0x%x)", ch[0]);

        err = UCKeyTranslate(bytes, 0x3B /* Control modifier */, 0, 0, kbdType, 1, &dead, 8, &len, ch);
        CHECK(err == 0 && len == 0, "modifier-only key 0x3B produces empty string (len=%lu)", len);

        /* AUD-05: kUCKeyActionDisplay / kUCKeyTranslateNoDeadKeysMask must never return literal space for non-Space keys
         * and must not pollute host dead-key state; if active host layout has dead keys, verify both spacing and composition. */
        {
            const uint16_t probeKeys[] = { 0x27 /* Quote/Acute */, 0x21 /* LBracket/Grave */, 0x32 /* Grave/Tilde */, 0x18 /* Equal */ };
            int foundDead = 0;
            for (size_t k = 0; k < sizeof(probeKeys) / sizeof(probeKeys[0]); k++) {
                uint16_t kc = probeKeys[k];
                uint32_t dDisp = 0; unsigned long lDisp = 0; uint16_t cDisp[8] = {0};
                int eDisp = UCKeyTranslate(bytes, kc, 3 /* kUCKeyActionDisplay */, 0, kbdType, 1 /* NoDeadKeys */, &dDisp, 8, &lDisp, cDisp);
                CHECK(eDisp == 0 && dDisp == 0 && !(lDisp == 1 && cDisp[0] == ' '),
                      "display/no_dead on key 0x%02x does not return literal space (err=%d len=%lu ch=0x%x)",
                      kc, eDisp, lDisp, lDisp ? cDisp[0] : 0);

                uint32_t dState = 0; unsigned long lState = 0; uint16_t cState[8] = {0};
                int eState = UCKeyTranslate(bytes, kc, 0 /* Down */, 0, kbdType, 0 /* allow dead */, &dState, 8, &lState, cState);
                if (eState == 0 && lState == 0 && dState != 0) {
                    foundDead++;
                    /* NoDeadKeys on this real dead key must return non-space spacing diacritic */
                    uint32_t dNo = 0; unsigned long lNo = 0; uint16_t cNo[8] = {0};
                    int eNo = UCKeyTranslate(bytes, kc, 0, 0, kbdType, 1, &dNo, 8, &lNo, cNo);
                    CHECK(eNo == 0 && dNo == 0 && lNo >= 1 && cNo[0] != ' ',
                          "dead key 0x%02x with NoDeadKeys returns spacing diacritic (len=%lu ch=0x%x)",
                          kc, lNo, lNo ? cNo[0] : 0);
                    /* Composing dead key with physical A (0x00) must reset dead_state and emit >=1 char */
                    unsigned long lComp = 0; uint16_t cComp[8] = {0};
                    int eComp = UCKeyTranslate(bytes, 0x00, 0, 0, kbdType, 0, &dState, 8, &lComp, cComp);
                    CHECK(eComp == 0 && dState == 0 && lComp >= 1,
                          "dead key 0x%02x + A composes cleanly (len=%lu ch=0x%x)", kc, lComp, lComp ? cComp[0] : 0);
                }
            }
            /* Verify normal key translation is unpolluted after dead/display queries */
            uint32_t dAfter = 0; unsigned long lAfter = 0; uint16_t cAfter[8] = {0};
            int eAfter = UCKeyTranslate(bytes, 0x00, 0, 0, kbdType, 0, &dAfter, 8, &lAfter, cAfter);
            CHECK(eAfter == 0 && dAfter == 0 && lAfter == 1 && cAfter[0] == lowerA,
                  "key 0x00 translation remains unpolluted after display/dead queries (ch=0x%x deadKeysProbed=%d)",
                  lAfter ? cAfter[0] : 0, foundDead);
        }

        printf("[5] TIS reference lifecycle and cache stability\n");
        for (int i = 0; i < 50; i++) {
            void *tmp = TISCopyCurrentKeyboardLayoutInputSource();
            if (!tmp) { CHECK(0, "iteration %d returned NULL", i); break; }
            CFRelease(tmp);
        }
        CFRelease(s0);
        CFRelease(s1);
        CFRelease(s2);
        CHECK(1, "50 repeated TISCopy/CFRelease cycles completed cleanly");

        printf("[6] Global hotkey invalid key rejection and register/unregister\n");
        void *badRef = NULL;
        TestHKID hk = { 0x54495331u /* 'TIS1' */, 1u };
        int badErr = RegisterEventHotKey(0xFFFFu, (1u << 12) | (1u << 11), hk, GetEventDispatcherTarget(), 0, &badRef);
        CHECK(badErr == -50 && badRef == NULL, "invalid keyCode 0xFFFF rejected with -50 (got %d)", badErr);

#if defined(__aarch64__)
        const uint32_t hkKey = 0x6Fu; /* kVK_F12 */
#else
        const uint32_t hkKey = 0x67u; /* kVK_F11 */
#endif
        void *hkRef = NULL;
        int regErr = RegisterEventHotKey(hkKey, (1u << 12) | (1u << 11), hk, GetEventDispatcherTarget(), 0, &hkRef);
        CHECK(regErr == 0 && hkRef != NULL, "RegisterEventHotKey(Ctrl+Opt+F11/F12) succeeded (err=%d)", regErr);
        if (hkRef) {
            int unregErr = UnregisterEventHotKey(hkRef);
            CHECK(unregErr == 0, "UnregisterEventHotKey succeeded (err=%d)", unregErr);
        }

        /* AUD-09: Concurrent 4-thread TIS + UCKeyTranslate stress */
        {
            pthread_t th[4];
            int wok[4] = {0, 0, 0, 0};
            for (int i = 0; i < 4; i++) pthread_create(&th[i], NULL, tis_mt_worker, &wok[i]);
            for (int i = 0; i < 4; i++) pthread_join(th[i], NULL);
            CHECK(wok[0] && wok[1] && wok[2] && wok[3],
                  "AUD-09: 4-thread concurrent TIS + UCKeyTranslate completed cleanly (%d,%d,%d,%d)",
                  wok[0], wok[1], wok[2], wok[3]);
        }

        /* AUD-09: Carbon HotKey reentrant callback + GetEventParameter boundary & negative checks */
        {
            ReentrantHKCtx rctx;
            memset(&rctx, 0, sizeof(rctx));
            rctx.unreg_in_cb_err = -1;
            rctx.rem_in_cb_err = -1;
            TestETS spec = { 0x6B657962u /* 'keyb' */, 5u };
            int ierr = InstallEventHandler(GetEventDispatcherTarget(), reentrant_hk_cb, 1, &spec, &rctx, &rctx.handler_ref);
            CHECK(ierr == 0 && rctx.handler_ref != NULL, "AUD-09: InstallEventHandler succeeded");
#if defined(__aarch64__)
            const uint32_t reKey = 0x67u; /* F11 */
#else
            const uint32_t reKey = 0x6Fu; /* F12 */
#endif
            TestHKID rhkid = { 0x41554439u /* 'AUD9' */, 9u };
            int rerr = RegisterEventHotKey(reKey, (1u << 12) | (1u << 9), rhkid, GetEventDispatcherTarget(), 0, &rctx.hk_ref);
            if (rerr == 0 && rctx.hk_ref) {
                uint32_t hid = _scion_hotkey_host_id(rctx.hk_ref);
                _scion_dispatch_hotkey(hid);
                CHECK(rctx.hits == 1 && rctx.unreg_in_cb_err == 0 && rctx.rem_in_cb_err == 0,
                      "AUD-09: reentrant UnregisterEventHotKey & RemoveEventHandler inside callback succeeded without deadlock");
                CHECK(rctx.param_null_err == -50 && rctx.param_bad_name_err == -9870 && rctx.param_bad_type_err == -9870,
                      "AUD-09: GetEventParameter rejects NULL/invalid name/invalid type (%d,%d,%d)",
                      rctx.param_null_err, rctx.param_bad_name_err, rctx.param_bad_type_err);
                CHECK(rctx.param_query_err == 0 && rctx.param_query_size == sizeof(TestHKID),
                      "AUD-09: GetEventParameter size query returns 0 and exact size (%lu)", rctx.param_query_size);
                CHECK(rctx.param_small_err == -50 && rctx.param_small_canary_ok,
                      "AUD-09: GetEventParameter rejects insufficient buffer without writing canary (err=%d ok=%d)",
                      rctx.param_small_err, rctx.param_small_canary_ok);
            } else {
                if (rctx.handler_ref) RemoveEventHandler(rctx.handler_ref);
                CHECK(0, "AUD-09: RegisterEventHotKey for reentrancy test failed (err=%d)", rerr);
            }
        }

        if (fails == 0) {
            printf("TIS KEYBOARD OK\n");
            fflush(stdout);
            return 0;
        }
        printf("FAIL SUMMARY:\n");
        for (NSString *m in fail_msgs) printf("  - %s\n", m.UTF8String);
        printf("TIS KEYBOARD FAILED (%d)\n", fails);
        fflush(stdout);
        return 1;
    }
}
