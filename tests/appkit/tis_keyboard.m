/* Independent regression tests for Text Input Source Services (TIS), typed CF properties,
 * host-backed UCKeyTranslate (letters, digits, symbols, Shift, CapsLock, invalid parameters,
 * rejection of zeroed/dummy layouts), LMGetKbdType, and Carbon hotkey error handling.
 * Prints "TIS KEYBOARD OK". ARC. */
#import <Cocoa/Cocoa.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>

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
