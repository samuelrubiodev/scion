/* Independent regression test for global hotkey lifecycle, Cocoa bindings,
 * NSUserDefaultsController (shared + custom instances), NSKeyedUnarchiveFromData
 * transformer, nil/NSNull deletion propagation, immediate disk persistence across
 * restarts, multi-owner coexistence, conflicts, local NSEvent monitors, OEM keys,
 * and concurrent/pending callback safety.
 * Prints "HOTKEY PERSISTENCE OK". ARC. */
#import <Cocoa/Cocoa.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

extern void *GetApplicationEventTarget(void);
extern int InstallEventHandler(void *target, void *fn, unsigned long n, const void *types, void *user, void **out);
extern int RemoveEventHandler(void *ref);
extern int RegisterEventHotKey(uint32_t key, uint32_t mods, uint64_t id, void *target, uint32_t opts, void **out);
extern int UnregisterEventHotKey(void *ref);
extern int GetEventParameter(void *e, uint32_t name, uint32_t type, uint32_t *outType,
                             unsigned long size, unsigned long *outSize, void *out);
extern uint32_t _scion_hotkey_host_id(void *ref);
extern void _scion_drain_hotkeys(void);
extern int64_t _scion_ui(uint64_t op, uint64_t a, uint64_t b, uint64_t c, uint64_t d, uint64_t e);

enum {
    kEvClassKeyboard = 0x6b657962u,
    kEvHotKeyPressed = 5u,
    kEvParamDirectObj = 0x2d2d2d2du,
    kTypeEvHotKeyID = 0x686b6964u,
    kCarbonShift = 0x0200u,
    kCarbonOption = 0x0800u,
    kCarbonControl = 0x1000u,
    kUI_TEST = 25u
};

#if defined(__arm64__)
static const uint32_t kPrimaryMods = kCarbonControl | kCarbonShift;
static const uint32_t kSecondaryMods = kCarbonOption | kCarbonShift;
static const uint32_t kConcKey0 = 0x2Au;
static const uint32_t kConcKey1 = 0x27u;
#else
static const uint32_t kPrimaryMods = kCarbonControl | kCarbonOption;
static const uint32_t kSecondaryMods = kCarbonControl | kCarbonOption | kCarbonShift;
static const uint32_t kConcKey0 = 0x29u;
static const uint32_t kConcKey1 = 0x25u;
#endif

typedef struct { uint32_t eventClass, eventKind; } TestEvSpec;
typedef struct { uint32_t signature, id; } TestHKID;
static inline uint64_t pack_hkid(uint32_t sig, uint32_t id) { return ((uint64_t)id << 32) | (uint64_t)sig; }

static int fails;
#define CHECK(c, ...) do { \
    if (c) { printf("  ok: " __VA_ARGS__); printf("\n"); } \
    else { printf("  FAIL: " __VA_ARGS__); printf("\n"); fails++; } \
    fflush(stdout); \
} while (0)

static int g_fired_count;
static uint32_t g_last_sig, g_last_id;

static int test_hk_handler(void *next, void *ev, void *user) {
    (void)next; (void)user;
    TestHKID hkid = {0, 0};
    if (GetEventParameter(ev, kEvParamDirectObj, kTypeEvHotKeyID, NULL, sizeof(hkid), NULL, &hkid) == 0) {
        g_last_sig = hkid.signature;
        g_last_id = hkid.id;
        g_fired_count++;
    }
    return 0;
}

/* Independent NSCoding model representing a shortcut (not MASShortcut) */
@interface ScionTestCombo : NSObject <NSCoding>
@property (nonatomic) uint32_t keyCode;
@property (nonatomic) uint32_t carbonMods;
@end
@implementation ScionTestCombo
- (instancetype)initWithKey:(uint32_t)k mods:(uint32_t)m {
    if ((self = [super init])) { _keyCode = k; _carbonMods = m; }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
    [c encodeInt32:(int32_t)_keyCode forKey:@"k"];
    [c encodeInt32:(int32_t)_carbonMods forKey:@"m"];
}
static int g_combo_init_coder_calls;
- (instancetype)initWithCoder:(NSCoder *)c {
    g_combo_init_coder_calls++;
    return [self initWithKey:(uint32_t)[c decodeInt32ForKey:@"k"] mods:(uint32_t)[c decodeInt32ForKey:@"m"]];
}
- (BOOL)isEqual:(id)o {
    return [o isKindOfClass:[ScionTestCombo class]] &&
           ((ScionTestCombo *)o).keyCode == _keyCode &&
           ((ScionTestCombo *)o).carbonMods == _carbonMods;
}
@end

/* Independent binder observer mirroring real Cocoa Bindings -> Register/UnregisterEventHotKey */
@interface ScionTestHotkeyOwner : NSObject {
    void *_hkRef;
    uint32_t _sig;
    uint32_t _nextId;
}
@property (nonatomic, strong) ScionTestCombo *combo;
@property (nonatomic, readonly) uint32_t activeHostId;
@property (nonatomic, readonly) int regCount;
@property (nonatomic, readonly) int unregCount;
@property (nonatomic) BOOL hostSupported;
- (instancetype)initWithSignature:(uint32_t)sig;
- (void)cleanup;
@end

@implementation ScionTestHotkeyOwner
- (instancetype)initWithSignature:(uint32_t)sig {
    if ((self = [super init])) { _sig = sig; _nextId = 1; _hostSupported = YES; }
    return self;
}
- (uint32_t)activeHostId { return _hkRef ? _scion_hotkey_host_id(_hkRef) : 0; }
- (void)setCombo:(ScionTestCombo *)c {
    if (_hkRef) {
        UnregisterEventHotKey(_hkRef);
        _hkRef = NULL;
        _unregCount++;
    }
    _combo = c;
    if (c && _hostSupported) {
        int r = RegisterEventHotKey(c.keyCode, c.carbonMods, pack_hkid(_sig, _nextId++),
                                    GetApplicationEventTarget(), 0, &_hkRef);
        if (r == 0) _regCount++;
        else if (r == -4) _hostSupported = NO;
    }
}
- (void)cleanup { self.combo = nil; }
- (void)dealloc { [self cleanup]; }
@end

typedef struct {
    int workerId;
    int supported;
    int failures;
} ConcArgs;

static void *conc_worker(void *p) {
    ConcArgs *a = (ConcArgs *)p;
    uint32_t key = (a->workerId == 0) ? kConcKey0 : kConcKey1;
    uint32_t mods = (a->workerId == 0) ? kPrimaryMods : kSecondaryMods;
    for (int i = 0; i < 15; i++) {
        void *ref = NULL;
        int r = RegisterEventHotKey(key, mods, pack_hkid(0x54484430u + (uint32_t)a->workerId, (uint32_t)(i + 1)),
                                    GetApplicationEventTarget(), 0, &ref);
        if (r == -4) { a->supported = 0; break; }
        if (r != 0 || !ref) { a->failures++; break; }
        uint32_t hid = _scion_hotkey_host_id(ref);
        if (hid == 0) a->failures++;
        /* Trigger a pending event right before unregistering to verify stale fire purge */
        if (i % 3 == 0) (void)_scion_ui(kUI_TEST, 6, hid, 0, 0, 0);
        if (UnregisterEventHotKey(ref) != 0) a->failures++;
    }
    return NULL;
}

typedef struct {
    __unsafe_unretained NSUserDefaults *ud;
    int workerId;
} UdConcArgs;

static void *ud_conc_worker(void *p) {
    @autoreleasepool {
        UdConcArgs *a = (UdConcArgs *)p;
        for (int i = 0; i < 12; i++) {
            NSString *k = [NSString stringWithFormat:@"w%d_k%d", a->workerId, i];
            [a->ud setObject:@(a->workerId * 100 + i) forKey:k];
        }
    }
    return NULL;
}

static int run_child_verify(const char *suite, const char *mode) {
    NSUserDefaults *ud = [[NSUserDefaults alloc] initWithSuiteName:[NSString stringWithUTF8String:suite]];
    id raw = [ud objectForKey:@"ShortcutKey"];
    if (strcmp(mode, "expect-b") == 0) {
        NSValueTransformer *vt = [NSValueTransformer valueTransformerForName:NSKeyedUnarchiveFromDataTransformerName];
        ScionTestCombo *c = [vt transformedValue:raw];
        return (c && c.keyCode == 0x25u && c.carbonMods == kPrimaryMods) ? 0 : 11;
    }
    if (strcmp(mode, "expect-nil") == 0) {
        return (raw == nil) ? 0 : 12;
    }
    return 13;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc >= 4 && strcmp(argv[1], "--verify-persist") == 0) {
            return run_child_verify(argv[2], argv[3]);
        }

        char cwd[1024]; getcwd(cwd, sizeof cwd);
        NSString *selfPath = argv[0][0] == '/' ? [NSString stringWithUTF8String:argv[0]]
            : [[NSString stringWithUTF8String:cwd] stringByAppendingPathComponent:[NSString stringWithUTF8String:argv[0]]];
        [NSApplication sharedApplication];
        void *hRef = NULL;
        TestEvSpec spec = { kEvClassKeyboard, kEvHotKeyPressed };
        CHECK(InstallEventHandler(GetApplicationEventTarget(), (void *)test_hk_handler, 1, &spec, NULL, &hRef) == 0 && hRef != NULL,
              "InstallEventHandler succeeds");

        /* 1. Host-level lifecycle: Register A (OEM 0x29), delete A, re-register A; replace A->B->A; 25x cycles; conflicts; multi-owner */
        void *probeRef = NULL;
        int probeRes = RegisterEventHotKey(0x29u, kPrimaryMods, pack_hkid(0x50524F42u, 1),
                                           GetApplicationEventTarget(), 0, &probeRef);
        BOOL hostHK = (probeRes == 0 && probeRef != NULL);
        if (hostHK) UnregisterEventHotKey(probeRef);

        if (hostHK) {
            void *refA = NULL, *refB = NULL, *refDup = NULL;
            /* 1a. Register A -> trigger -> unregister A -> verify stale trigger rejected -> re-register A */
            CHECK(RegisterEventHotKey(0x29u, kPrimaryMods, pack_hkid(0x41414141u, 1),
                                      GetApplicationEventTarget(), 0, &refA) == 0 && refA != NULL,
                  "Register A (OEM 0x29, Ctrl+Opt) succeeds");
            uint32_t hidA1 = _scion_hotkey_host_id(refA);
            g_fired_count = 0;
            CHECK(_scion_ui(kUI_TEST, 6, hidA1, 0, 0, 0) == 1, "host triggers active A1 (hid=%u)", hidA1);
            _scion_drain_hotkeys();
            CHECK(g_fired_count == 1 && g_last_sig == 0x41414141u && g_last_id == 1, "A1 callback delivered");

            /* Conflict check while A is active */
            CHECK(RegisterEventHotKey(0x29u, kPrimaryMods, pack_hkid(0x41414141u, 99),
                                      GetApplicationEventTarget(), 0, &refDup) == -9878,
                  "duplicate registration of active A returns -9878");

            /* Unregister A and verify host no longer recognizes hidA1 */
            CHECK(UnregisterEventHotKey(refA) == 0, "Unregister A1 succeeds");
            CHECK(UnregisterEventHotKey(refA) == -50, "double Unregister A1 returns -50");
            CHECK(_scion_ui(kUI_TEST, 6, hidA1, 0, 0, 0) == 0, "host rejects trigger for unregistered A1");

            /* Re-register A cleanly */
            refA = NULL;
            CHECK(RegisterEventHotKey(0x29u, kPrimaryMods, pack_hkid(0x41414141u, 2),
                                      GetApplicationEventTarget(), 0, &refA) == 0 && refA != NULL,
                  "Re-register A after delete succeeds");
            uint32_t hidA2 = _scion_hotkey_host_id(refA);
            g_fired_count = 0;
            CHECK(_scion_ui(kUI_TEST, 6, hidA2, 0, 0, 0) == 1, "host triggers re-registered A2");
            _scion_drain_hotkeys();
            CHECK(g_fired_count == 1 && g_last_id == 2, "A2 callback delivered");

            /* 1b. Replace A -> B -> A and verify multi-owner independence */
            void *refOther = NULL;
            CHECK(RegisterEventHotKey(0x0Au, kSecondaryMods, pack_hkid(0x4F544852u, 7),
                                      GetApplicationEventTarget(), 0, &refOther) == 0 && refOther != NULL,
                  "Independent owner 2 registers ISO OEM 0x0A hotkey");
            uint32_t hidOther = _scion_hotkey_host_id(refOther);

            CHECK(UnregisterEventHotKey(refA) == 0, "Unregister A2 before replacing with B");
            CHECK(RegisterEventHotKey(0x25u, kPrimaryMods, pack_hkid(0x41414141u, 3),
                                      GetApplicationEventTarget(), 0, &refB) == 0 && refB != NULL,
                  "Register B (0x25, Ctrl+Opt) succeeds");
            uint32_t hidB = _scion_hotkey_host_id(refB);
            CHECK(_scion_ui(kUI_TEST, 6, hidA2, 0, 0, 0) == 0, "old A2 is gone from host after replace");
            CHECK(_scion_ui(kUI_TEST, 6, hidOther, 0, 0, 0) == 1, "independent owner 2 hotkey stays active");
            _scion_drain_hotkeys();

            /* Replace B back to A */
            CHECK(UnregisterEventHotKey(refB) == 0, "Unregister B before returning to A");
            CHECK(_scion_ui(kUI_TEST, 6, hidB, 0, 0, 0) == 0, "B is gone from host");
            refA = NULL;
            CHECK(RegisterEventHotKey(0x29u, kPrimaryMods, pack_hkid(0x41414141u, 4),
                                      GetApplicationEventTarget(), 0, &refA) == 0 && refA != NULL,
                  "Re-register A after A->B->A succeeds");
            UnregisterEventHotKey(refA);
            UnregisterEventHotKey(refOther);

            /* 1c. 25x repeated register/replace/delete/re-register stress loop */
            int loopOk = 1;
            uint32_t keys[3] = { 0x29u, 0x25u, 0x2Au };
            for (int i = 0; i < 25; i++) {
                void *r1 = NULL;
                if (RegisterEventHotKey(keys[i % 3], kPrimaryMods, pack_hkid(0x4C4F4F50u, (uint32_t)(i + 1)),
                                        GetApplicationEventTarget(), 0, &r1) != 0 || !r1) { loopOk = 0; break; }
                uint32_t h1 = _scion_hotkey_host_id(r1);
                if (UnregisterEventHotKey(r1) != 0) { loopOk = 0; break; }
                if (_scion_ui(kUI_TEST, 6, h1, 0, 0, 0) != 0) { loopOk = 0; break; }
            }
            CHECK(loopOk, "25x repeated register/unregister OEM cycles leave 0 stale host entries");
        } else {
            CHECK(probeRes == -4, "headless/Wayland environment returns honest -4 (got %d)", probeRes);
        }

        /* 2. Local NSEvent monitor coexistence while a global hotkey is active */
        {
            void *gRef = NULL;
            if (hostHK) {
                CHECK(RegisterEventHotKey(0x25u, kPrimaryMods, pack_hkid(0x4D4F4E31u, 1),
                                          GetApplicationEventTarget(), 0, &gRef) == 0,
                      "global hotkey active during local monitor test");
            }
            __block int localCaptured = 0;
            id mon = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) {
                if (e.keyCode == 0x29u) { localCaptured++; return nil; }
                return e;
            }];
            NSEvent *kd = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                      modifierFlags:NSEventModifierFlagControl | NSEventModifierFlagOption
                                          timestamp:1.0 windowNumber:0 context:nil
                                         characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:0x29u];
            [NSApp sendEvent:kd];
            CHECK(localCaptured == 1, "local monitor captures KeyDown (0x29) while another global hotkey is active");
            [NSEvent removeMonitor:mon];
            [NSApp sendEvent:kd];
            CHECK(localCaptured == 1, "removed local monitor no longer intercepts KeyDown");
            if (gRef) UnregisterEventHotKey(gRef);
        }

        /* 3. Cocoa Bindings + NSUserDefaultsController (custom suite + shared) + NSKeyedUnarchiveFromData + nil/NSNull + persistence */
        {
            NSString *suite = [NSString stringWithFormat:@"dev.scion.test.hkpersist.%d", getpid()];
            NSUserDefaults *ud = [[NSUserDefaults alloc] initWithSuiteName:suite];
            [ud removeObjectForKey:@"ShortcutKey"];

            NSValueTransformer *vt = [NSValueTransformer valueTransformerForName:NSKeyedUnarchiveFromDataTransformerName];
            CHECK(vt != nil && [[vt class] allowsReverseTransformation],
                  "NSKeyedUnarchiveFromDataTransformerName is built-in and reversible");

            NSUserDefaultsController *udc = [[NSUserDefaultsController alloc] initWithDefaults:ud initialValues:nil];
            ScionTestHotkeyOwner *owner = [[ScionTestHotkeyOwner alloc] initWithSignature:0x42494E44u];
            NSDictionary *opts = @{ NSValueTransformerNameBindingOption: NSKeyedUnarchiveFromDataTransformerName };
            [owner bind:@"combo" toObject:udc withKeyPath:@"values.ShortcutKey" options:opts];

            ScionTestCombo *comboA = [[ScionTestCombo alloc] initWithKey:0x29u mods:kPrimaryMods];
            ScionTestCombo *comboB = [[ScionTestCombo alloc] initWithKey:0x25u mods:kPrimaryMods];

            /* Set A via controller values (reverse transform -> NSData -> NSUserDefaults -> KVO -> owner) */
            NSData *dataA = [vt reverseTransformedValue:comboA];
            CHECK([dataA isKindOfClass:[NSData class]] && [dataA length] > 0, "reverseTransformedValue archives comboA");
            [udc setValue:dataA forKeyPath:@"values.ShortcutKey"];
            CHECK([owner.combo isEqual:comboA], "custom NSUserDefaultsController binding propagates comboA");
            uint32_t hidA = owner.activeHostId;
            if (hostHK) CHECK(hidA != 0 && _scion_ui(kUI_TEST, 6, hidA, 0, 0, 0) == 1, "bound comboA active on host (hid=%u)", hidA);
            _scion_drain_hotkeys();

            /* Replace A -> B via controller values */
            NSData *dataB = [vt reverseTransformedValue:comboB];
            [udc setValue:dataB forKeyPath:@"values.ShortcutKey"];
            CHECK([owner.combo isEqual:comboB], "binding propagates replacement comboB");
            uint32_t hidB = owner.activeHostId;
            if (hostHK) {
                CHECK(_scion_ui(kUI_TEST, 6, hidA, 0, 0, 0) == 0, "old bound comboA unregistered from host after replace");
                CHECK(hidB != 0 && _scion_ui(kUI_TEST, 6, hidB, 0, 0, 0) == 1, "bound comboB active on host (hid=%u)", hidB);
                _scion_drain_hotkeys();
            }

            /* Child process restart check BEFORE calling synchronize: verifies durable write on setObject:forKey: */
            {
                NSTask *t = [[NSTask alloc] init];
                t.executableURL = [NSURL fileURLWithPath:selfPath];
                t.arguments = @[@"--verify-persist", suite, @"expect-b"];
                NSError *err = nil;
                CHECK([t launchAndReturnError:&err], "spawn child to verify persisted comboB");
                [t waitUntilExit];
                CHECK(t.terminationStatus == 0, "child process sees persisted comboB after restart (rc=%d)", t.terminationStatus);
            }

            /* Delete via [NSNull null] (must normalize to nil, not raise NSInvalidArgumentException) */
            [udc setValue:[NSNull null] forKeyPath:@"values.ShortcutKey"];
            CHECK(owner.combo == nil && [ud objectForKey:@"ShortcutKey"] == nil,
                  "setting [NSNull null] on NSUserDefaultsController clears combo and removes key");
            if (hostHK) CHECK(_scion_ui(kUI_TEST, 6, hidB, 0, 0, 0) == 0, "bound comboB unregistered from host on NSNull delete");

            /* Child process restart check AFTER delete (no manual synchronize): old key must NOT reappear */
            {
                NSTask *t = [[NSTask alloc] init];
                t.executableURL = [NSURL fileURLWithPath:selfPath];
                t.arguments = @[@"--verify-persist", suite, @"expect-nil"];
                NSError *err = nil;
                CHECK([t launchAndReturnError:&err], "spawn child to verify deleted key stays nil");
                [t waitUntilExit];
                CHECK(t.terminationStatus == 0, "child process sees nil after delete + restart (rc=%d)", t.terminationStatus);
            }

            /* Re-register A after delete via binding */
            [udc setValue:dataA forKeyPath:@"values.ShortcutKey"];
            CHECK([owner.combo isEqual:comboA], "re-registering comboA via binding after delete succeeds");
            if (hostHK) CHECK(owner.activeHostId != 0, "re-registered comboA active on host");

            /* Delete via nil */
            [udc setValue:nil forKeyPath:@"values.ShortcutKey"];
            CHECK(owner.combo == nil && [ud objectForKey:@"ShortcutKey"] == nil,
                  "setting nil on NSUserDefaultsController clears combo and removes key");

            [owner unbind:@"combo"];
            [owner cleanup];
            NSString *plistPath = [[[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Preferences"]
                stringByAppendingPathComponent:suite] stringByAppendingPathExtension:@"plist"];
            [[NSFileManager defaultManager] removeItemAtPath:plistPath error:nil];
        }

        /* 4. Concurrency + pending callback purge on unregister */
        if (hostHK) {
            ConcArgs a0 = {0, 1, 0}, a1 = {1, 1, 0};
            pthread_t t0, t1;
            pthread_create(&t0, NULL, conc_worker, &a0);
            pthread_create(&t1, NULL, conc_worker, &a1);
            pthread_join(t0, NULL);
            pthread_join(t1, NULL);
            int beforeDrain = g_fired_count;
            _scion_drain_hotkeys();
            CHECK(a0.failures == 0 && a1.failures == 0, "concurrent hotkey register/unregister/trigger succeeded (f0=%d f1=%d)",
                  a0.failures, a1.failures);
            CHECK(g_fired_count == beforeDrain, "no stale callbacks delivered after concurrent unregister (delta=%d)",
                  g_fired_count - beforeDrain);
        }

        /* 5. NSSecureUnarchiveFromData enforcement (pre-instantiation rejection) & NSUserDefaults concurrency/no-op writes */
        {
            NSValueTransformer *sec = [NSValueTransformer valueTransformerForName:NSSecureUnarchiveFromDataTransformerName];
            CHECK(sec != nil && [[sec class] allowsReverseTransformation],
                  "NSSecureUnarchiveFromDataTransformerName is built-in and reversible");

            /* Allowed secure plist/Foundation graph succeeds */
            NSDictionary *safeObj = @{ @"name": @"shortcut", @"count": @42 };
            NSData *safeData = [sec reverseTransformedValue:safeObj];
            CHECK([safeData isKindOfClass:[NSData class]] && [safeData length] > 0,
                  "NSSecureUnarchiveFromData archives allowed Foundation dictionary");
            id safeOut = [sec transformedValue:safeData];
            CHECK([safeOut isKindOfClass:[NSDictionary class]] && [safeOut[@"count"] isEqual:@42],
                  "NSSecureUnarchiveFromData unarchives allowed Foundation dictionary");

            /* Unallowlisted / non-NSSecureCoding class MUST be rejected BEFORE initWithCoder: runs */
            ScionTestCombo *unsafeObj = [[ScionTestCombo alloc] initWithKey:0x29u mods:kPrimaryMods];
            CHECK([sec reverseTransformedValue:unsafeObj] == nil,
                  "NSSecureUnarchiveFromData rejects non-allowlisted class on reverseTransformedValue");
            NSData *unsafeTop = [NSKeyedArchiver archivedDataWithRootObject:unsafeObj];
            NSData *unsafeNested = [NSKeyedArchiver archivedDataWithRootObject:@[unsafeObj]];
            int beforeCalls = g_combo_init_coder_calls;
            CHECK([sec transformedValue:unsafeTop] == nil,
                  "NSSecureUnarchiveFromData rejects non-allowlisted top-level class");
            CHECK([sec transformedValue:unsafeNested] == nil,
                  "NSSecureUnarchiveFromData rejects non-allowlisted nested class inside NSArray");
            CHECK(g_combo_init_coder_calls == beforeCalls,
                  "NSSecureUnarchiveFromData never invokes initWithCoder: on rejected class (delta=%d)",
                  g_combo_init_coder_calls - beforeCalls);

            /* NSUserDefaults concurrent writes + no-op write avoidance */
            NSString *csuite = [NSString stringWithFormat:@"dev.scion.test.udconc.%d", getpid()];
            NSUserDefaults *cud = [[NSUserDefaults alloc] initWithSuiteName:csuite];
            NSString *cplist = [[[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Preferences"]
                stringByAppendingPathComponent:csuite] stringByAppendingPathExtension:@"plist"];
            [[NSFileManager defaultManager] removeItemAtPath:cplist error:nil];

            /* No-op removal of absent key must not write plist to disk */
            [cud removeObjectForKey:@"NeverExisted"];
            CHECK(![[NSFileManager defaultManager] fileExistsAtPath:cplist],
                  "NSUserDefaults no-op removeObjectForKey on absent key skips disk write");

            /* Write a value, remove file on disk, then set identical value -> must skip redundant disk write */
            [cud setObject:@"same" forKey:@"StableKey"];
            CHECK([[NSFileManager defaultManager] fileExistsAtPath:cplist],
                  "NSUserDefaults actual mutation writes plist to disk");
            [[NSFileManager defaultManager] removeItemAtPath:cplist error:nil];
            [cud setObject:@"same" forKey:@"StableKey"];
            CHECK(![[NSFileManager defaultManager] fileExistsAtPath:cplist],
                  "NSUserDefaults no-op setObject with unchanged value skips disk write");

            /* Two threads writing 12 distinct keys each concurrently -> all 24 keys must survive on disk */
            UdConcArgs u0 = { cud, 0 }, u1 = { cud, 1 };
            pthread_t ut0, ut1;
            pthread_create(&ut0, NULL, ud_conc_worker, &u0);
            pthread_create(&ut1, NULL, ud_conc_worker, &u1);
            pthread_join(ut0, NULL);
            pthread_join(ut1, NULL);
            NSDictionary *disk = [NSDictionary dictionaryWithContentsOfFile:cplist];
            int missing = 0;
            for (int w = 0; w < 2; w++) {
                for (int i = 0; i < 12; i++) {
                    NSString *k = [NSString stringWithFormat:@"w%d_k%d", w, i];
                    if (![disk[k] isEqual:@(w * 100 + i)]) missing++;
                }
            }
            CHECK(missing == 0, "concurrent NSUserDefaults writes preserve all 24 keys on disk (missing=%d)", missing);
            [[NSFileManager defaultManager] removeItemAtPath:cplist error:nil];
        }

        RemoveEventHandler(hRef);
        printf(fails ? "HOTKEY PERSISTENCE FAIL (%d)\n" : "HOTKEY PERSISTENCE OK\n", fails);
        fflush(stdout);
        return fails ? 1 : 0;
    }
}
