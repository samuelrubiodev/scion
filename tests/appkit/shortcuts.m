/* Regression tests for custom NSButtonCell bezel/alignment rendering,
 * TIS keyboard layout + UCKeyTranslate, NSEvent local monitors,
 * NSUserDefaultsController + NSValueTransformer shortcut persistence,
 * and Carbon global hotkeys (including hidden/unfocused window dispatch).
 * Prints "SHORTCUTS OK". ARC. */
#import <Cocoa/Cocoa.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>

/* Host UI bridge & Carbon/TIS declarations (resolved from libSystem.B.dylib) */
int64_t _scion_ui(int op, uint64_t a, uint64_t b, uint64_t c, uint64_t d, uint64_t e);
uint32_t _scion_hotkey_host_id(void *ref);
enum { UI_FREE = 22, UI_TEST = 25 };
typedef struct { uint32_t w, h; void *pixels; } MwTestImg;

typedef struct { uint32_t signature; uint32_t id; } TestHotKeyID;
typedef struct { uint32_t eventClass; uint32_t eventKind; } TestEventTypeSpec;
typedef int (*TestEventHandlerUPP)(void *nextHandler, void *event, void *userData);

extern void *GetEventDispatcherTarget(void);
extern int InstallEventHandler(void *target, TestEventHandlerUPP handler, unsigned long n,
                               const TestEventTypeSpec *types, void *user, void **out);
extern int RemoveEventHandler(void *h);
extern int RegisterEventHotKey(uint32_t key, uint32_t mods, TestHotKeyID id,
                               void *target, uint32_t opts, void **out);
extern int UnregisterEventHotKey(void *ref);
extern uint32_t GetEventClass(void *e);
extern uint32_t GetEventKind(void *e);
extern int GetEventParameter(void *e, uint32_t name, uint32_t type, uint32_t *outType,
                             unsigned long size, unsigned long *outSize, void *out);

extern void *TISCopyCurrentASCIICapableKeyboardLayoutInputSource(void);
extern void *TISGetInputSourceProperty(void *src, const void *key);
extern const void *kTISPropertyUnicodeKeyLayoutData;
extern const uint8_t *CFDataGetBytePtr(const void *data);
extern void CFRelease(const void *cf);
extern int UCKeyTranslate(const void *keyLayoutPtr, uint16_t virtualKeyCode, uint16_t keyAction,
                          uint32_t modifierKeyState, uint32_t keyboardType, uint32_t keyTranslateOptions,
                          uint32_t *deadKeyState, unsigned long maxStringLength,
                          unsigned long *actualStringLength, uint16_t *unicodeString);

static int fails;
static NSMutableArray<NSString *> *fail_msgs;
#define CHECK(c, ...) do { \
    NSString *_m = [NSString stringWithFormat:@__VA_ARGS__]; \
    if (c) printf("  ok: %s\n", _m.UTF8String); \
    else { printf("  FAIL: %s\n", _m.UTF8String); [fail_msgs addObject:_m]; fails++; } \
    fflush(stdout); \
} while (0)

static uint32_t read_pixel(NSWindow *w, NSPoint p) {
    MwTestImg img = {0};
    if (_scion_ui(UI_TEST, 3, (uint64_t)w.windowNumber, (uint64_t)(uintptr_t)&img, 0, 0) != 1) return 0xFFFFFFFFu;
    CGFloat s = w.backingScaleFactor;
    CGFloat h = w.contentView.frame.size.height;
    uint32_t x = (uint32_t)(p.x * s), y = (uint32_t)((h - p.y) * s), v = 0xFFFFFFFFu;
    if (x < img.w && y < img.h) {
        const uint8_t *q = (const uint8_t *)img.pixels + (y * img.w + x) * 4;
        v = ((uint32_t)q[2] << 16) | ((uint32_t)q[1] << 8) | q[0];
    }
    _scion_ui(UI_FREE, (uint64_t)(uintptr_t)img.pixels, 0, 0, 0, 0);
    return v;
}

/* Custom view that draws standalone NSButtonCells directly (as MASShortcutView does) */
@interface CellHostView : NSView
@property (nonatomic, strong) NSButtonCell *borderedCell;
@property (nonatomic, strong) NSButtonCell *unborderedCell;
@end

@implementation CellHostView
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _borderedCell = [[NSButtonCell alloc] init];
        _borderedCell.bezelStyle = NSBezelStyleRoundRect;
        _borderedCell.title = @"Record Shortcut";
        _unborderedCell = [[NSButtonCell alloc] init];
        _unborderedCell.bordered = NO;
        _unborderedCell.title = @"Plain";
    }
    return self;
}
- (void)drawRect:(NSRect)dirtyRect {
    [[NSColor colorWithRed:0.90 green:0.10 blue:0.10 alpha:1.0] setFill];
    NSRectFill(self.bounds);
    [_borderedCell drawWithFrame:NSMakeRect(20, 60, 180, 24) inView:self];
    [_unborderedCell drawWithFrame:NSMakeRect(20, 20, 180, 24) inView:self];
}
@end

/* Shortcut model + NSValueTransformer + bound control */
@interface TestShortcut : NSObject
@property (nonatomic) NSUInteger keyCode;
@property (nonatomic) NSEventModifierFlags modifierFlags;
@end
@implementation TestShortcut
@end

@interface TestShortcutDictTransformer : NSValueTransformer
@end
@implementation TestShortcutDictTransformer
+ (Class)transformedValueClass { return [NSDictionary class]; }
+ (BOOL)allowsReverseTransformation { return YES; }
- (id)transformedValue:(id)value {
    if (![value isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *d = (NSDictionary *)value;
    TestShortcut *s = [[TestShortcut alloc] init];
    s.keyCode = [d[@"keyCode"] unsignedIntegerValue];
    s.modifierFlags = [d[@"modifierFlags"] unsignedIntegerValue];
    return s;
}
- (id)reverseTransformedValue:(id)value {
    if (![value isKindOfClass:[TestShortcut class]]) return nil;
    TestShortcut *s = (TestShortcut *)value;
    return @{ @"keyCode": @(s.keyCode), @"modifierFlags": @(s.modifierFlags) };
}
@end

@interface TestShortcutControl : NSView
@property (nonatomic, strong) TestShortcut *shortcutValue;
@end
@implementation TestShortcutControl
@end

/* Carbon global hotkey callback context */
typedef struct {
    int hits;
    uint32_t last_class;
    uint32_t last_kind;
    TestHotKeyID last_id;
    int param_err;
    __unsafe_unretained NSWindow *window_to_show;
} HotKeyCtx;

static int test_hotkey_handler(void *nextHandler, void *event, void *userData) {
    HotKeyCtx *ctx = (HotKeyCtx *)userData;
    ctx->hits++;
    ctx->last_class = GetEventClass(event);
    ctx->last_kind = GetEventKind(event);
    memset(&ctx->last_id, 0, sizeof(ctx->last_id));
    ctx->param_err = GetEventParameter(event, 0x2D2D2D2Du /* '----' */, 0x686B6964u /* 'hkid' */,
                                       NULL, sizeof(ctx->last_id), NULL, &ctx->last_id);
    if (ctx->window_to_show) {
        [ctx->window_to_show makeKeyAndOrderFront:nil];
    }
    return 0;
}

static NSEvent *mk_key_event(NSEventType type, NSWindow *w, unsigned short keyCode,
                             NSEventModifierFlags mods, NSString *chars) {
    return [NSEvent keyEventWithType:type
                            location:NSMakePoint(10, 10)
                       modifierFlags:mods
                           timestamp:0
                        windowNumber:w.windowNumber
                             context:nil
                          characters:chars ?: @""
         charactersIgnoringModifiers:chars ?: @""
                           isARepeat:NO
                             keyCode:keyCode];
}

static void test_button_cell_rendering(NSWindow *w) {
    printf("[1] NSButtonCell defaults and bezel rendering\n");
    NSButtonCell *def = [[NSButtonCell alloc] init];
    CHECK(def.isBordered == YES, "NSButtonCell.init defaults bordered=YES");
    NSSize sz = [def cellSize];
    CHECK(sz.height >= 21.0, "NSButtonCell default cellSize.height >= 21 (got %.1f)", sz.height);

    CellHostView *host = [[CellHostView alloc] initWithFrame:NSMakeRect(0, 0, 240, 110)];
    w.contentView = host;
    [w makeKeyAndOrderFront:nil];
    [w display];

    uint32_t bg = read_pixel(w, NSMakePoint(5, 5));
    uint32_t bordered_px = read_pixel(w, NSMakePoint(26, 72));
    uint32_t unbordered_px = read_pixel(w, NSMakePoint(26, 32));
    CHECK(bg != 0xFFFFFFFFu && ((bg >> 16) & 0xFF) > 180, "background readback is red (0x%06x)", bg);
    CHECK(bordered_px != bg, "bordered NSButtonCell draws visible bezel over background (0x%06x vs bg 0x%06x)", bordered_px, bg);
    CHECK(unbordered_px == bg, "unbordered NSButtonCell skips bezel (0x%06x == bg 0x%06x)", unbordered_px, bg);

    host.borderedCell.state = NSControlStateValueOn;
    [host setNeedsDisplay:YES];
    [w display];
    uint32_t active_px = read_pixel(w, NSMakePoint(26, 72));
    CHECK(active_px != bg, "highlighted NSButtonCell draws bezel in active state (0x%06x)", active_px);
}

static void test_tis_and_uckeytranslate(void) {
    printf("[2] TIS keyboard layout and UCKeyTranslate\n");
    void *src = TISCopyCurrentASCIICapableKeyboardLayoutInputSource();
    CHECK(src != NULL, "TISCopyCurrentASCIICapableKeyboardLayoutInputSource returns non-NULL");
    void *data = src ? TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) : NULL;
    CHECK(data != NULL, "TISGetInputSourceProperty(kTISPropertyUnicodeKeyLayoutData) returns non-NULL");
    const uint8_t *layout = data ? CFDataGetBytePtr(data) : NULL;
    CHECK(layout != NULL, "CFDataGetBytePtr returns non-NULL layout pointer");

    uint32_t dead = 0;
    unsigned long len = 0;
    uint16_t ch[4] = {0};
    int err = UCKeyTranslate(layout, 0x00 /* A */, 0, 0, 0, 1, &dead, 4, &len, ch);
    CHECK(err == 0 && len == 1 && ch[0] == 'a', "UCKeyTranslate(kVK_ANSI_A) -> 'a' (err=%d len=%lu ch=0x%x)", err, len, ch[0]);

    len = 0; ch[0] = 0;
    err = UCKeyTranslate(layout, 0x22 /* I */, 0, 0x02 /* Shift */, 0, 1, &dead, 4, &len, ch);
    CHECK(err == 0 && len == 1 && ch[0] == 'I', "UCKeyTranslate(kVK_ANSI_I + Shift) -> 'I' (err=%d len=%lu ch=0x%x)", err, len, ch[0]);

    len = 0; ch[0] = 0;
    err = UCKeyTranslate(layout, 0x17 /* 5 */, 0, 0, 0, 1, &dead, 4, &len, ch);
    CHECK(err == 0 && len == 1 && ch[0] == '5', "UCKeyTranslate(kVK_ANSI_5) -> '5' (err=%d len=%lu ch=0x%x)", err, len, ch[0]);

    len = 99;
    err = UCKeyTranslate(layout, 0x3B /* Control modifier */, 0, 0, 0, 1, &dead, 4, &len, ch);
    CHECK(err == 0 && len == 0, "UCKeyTranslate(kVK_Control) produces empty string (len=%lu)", len);

    if (src) CFRelease(src);
    CHECK(1, "CFRelease(TISInputSourceRef) succeeded");
}

static void test_local_monitor_and_bindings(NSWindow *w) {
    printf("[3] NSEvent local monitor recording and NSUserDefaultsController bindings\n");
    [NSValueTransformer setValueTransformer:[[TestShortcutDictTransformer alloc] init]
                                    forName:@"TestShortcutDictTransformer"];

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud removeObjectForKey:@"ScionTestShortcutKey"];

    TestShortcutControl *ctrl = [[TestShortcutControl alloc] initWithFrame:NSMakeRect(0, 0, 100, 24)];
    [ctrl bind:@"shortcutValue"
      toObject:[NSUserDefaultsController sharedUserDefaultsController]
   withKeyPath:@"values.ScionTestShortcutKey"
       options:@{ NSValueTransformerNameBindingOption: @"TestShortcutDictTransformer" }];

    __block BOOL recording = YES;
    __block int flagsSeen = 0;
    __block int cancels = 0;
    __block int clears = 0;

    id mon = [NSEvent addLocalMonitorForEventsMatchingMask:(NSEventMaskKeyDown | NSEventMaskFlagsChanged)
                                                   handler:^NSEvent *(NSEvent *ev) {
        if (!recording) return ev;
        if (ev.type == NSEventTypeFlagsChanged) {
            flagsSeen++;
            return nil;
        }
        if (ev.type == NSEventTypeKeyDown) {
            unsigned short kc = ev.keyCode;
            NSEventModifierFlags mods = ev.modifierFlags & (NSEventModifierFlagControl | NSEventModifierFlagOption |
                                                            NSEventModifierFlagShift | NSEventModifierFlagCommand);
            if (kc == 0x35 /* Escape */) {
                cancels++;
                recording = NO;
                return nil;
            }
            if (kc == 0x33 /* Delete */ && mods == 0) {
                clears++;
                ctrl.shortcutValue = nil;
                [[NSUserDefaultsController sharedUserDefaultsController] setValue:nil forKeyPath:@"values.ScionTestShortcutKey"];
                recording = NO;
                return nil;
            }
            if (mods != 0) {
                TestShortcut *sc = [[TestShortcut alloc] init];
                sc.keyCode = kc;
                sc.modifierFlags = mods;
                ctrl.shortcutValue = sc;
                NSDictionary *dict = [[[NSValueTransformer valueTransformerForName:@"TestShortcutDictTransformer"]
                                       reverseTransformedValue:sc] copy];
                [[NSUserDefaultsController sharedUserDefaultsController] setValue:dict forKeyPath:@"values.ScionTestShortcutKey"];
                recording = NO;
                return nil;
            }
        }
        return ev;
    }];
    CHECK(mon != nil, "addLocalMonitorForEventsMatchingMask returns monitor token");

    NSEventModifierFlags ctrlShift = NSEventModifierFlagControl | NSEventModifierFlagShift;
    [NSApp sendEvent:mk_key_event(NSEventTypeFlagsChanged, w, 0x3B, ctrlShift, @"")];
    CHECK(flagsSeen == 1 && recording == YES, "flagsChanged seen by local monitor without ending recording");

    [NSApp sendEvent:mk_key_event(NSEventTypeKeyDown, w, 0x35 /* Escape */, 0, @"\x1b")];
    CHECK(cancels == 1 && recording == NO && ctrl.shortcutValue == nil, "Escape cancels recording cleanly");

    recording = YES;
    [NSApp sendEvent:mk_key_event(NSEventTypeKeyDown, w, 0x22 /* I */, ctrlShift, @"i")];
    NSDictionary *stored = [ud dictionaryForKey:@"ScionTestShortcutKey"];
    CHECK(recording == NO && ctrl.shortcutValue != nil && ctrl.shortcutValue.keyCode == 0x22,
          "Ctrl+Shift+I recorded via local monitor");
    CHECK(stored != nil && [stored[@"keyCode"] unsignedIntegerValue] == 0x22 &&
          [stored[@"modifierFlags"] unsignedIntegerValue] == ctrlShift,
          "shortcut persisted to NSUserDefaults via transformer");

    recording = YES;
    [NSApp sendEvent:mk_key_event(NSEventTypeKeyDown, w, 0x33 /* Delete */, 0, @"\x7f")];
    CHECK(clears == 1 && ctrl.shortcutValue == nil && [ud objectForKey:@"ScionTestShortcutKey"] == nil,
          "Delete clears recorded shortcut from control and NSUserDefaults");

    [NSEvent removeMonitor:mon];
    [ctrl unbind:@"shortcutValue"];
}

static void test_carbon_global_hotkeys(NSWindow *w) {
    printf("[4] Carbon global hotkeys (register, conflict, hidden window fire, unregister)\n");
    HotKeyCtx ctx = {0};
    ctx.window_to_show = w;

    TestEventTypeSpec spec = { 0x6B657962u /* 'keyb' */, 5u /* kEventHotKeyPressed */ };
    void *handlerRef = NULL;
    int err = InstallEventHandler(GetEventDispatcherTarget(), test_hotkey_handler, 1, &spec, &ctx, &handlerRef);
    CHECK(err == 0 && handlerRef != NULL, "InstallEventHandler succeeds (err=%d)", err);

    /* Use distinct function keys per architecture so concurrent x86_64/arm64 Wine tests do not collide */
#if defined(__aarch64__)
    const uint32_t testKey = 0x6Du; /* kVK_F10 */
#else
    const uint32_t testKey = 0x65u; /* kVK_F9 */
#endif
    uint32_t carbonMods = (1u << 12) | (1u << 9); /* controlKey | shiftKey */
    TestHotKeyID hkid = { 0x54455354u /* 'TEST' */, 42u };
    void *hkRef = NULL;
    err = RegisterEventHotKey(testKey, carbonMods, hkid, GetEventDispatcherTarget(), 0, &hkRef);
    CHECK(err == 0 && hkRef != NULL, "RegisterEventHotKey succeeds (err=%d)", err);

    /* Duplicate registration must be rejected, never faking success */
    void *dupRef = NULL;
    int dupErr = RegisterEventHotKey(testKey, carbonMods, hkid, GetEventDispatcherTarget(), 0, &dupRef);
    CHECK(dupErr == -9878 && dupRef == NULL, "duplicate RegisterEventHotKey rejected with -9878 (got %d)", dupErr);

    /* Hide the window to verify hotkey fires even when app is hidden/unfocused */
    [w orderOut:nil];
    CHECK(!w.isVisible, "window hidden via orderOut: before triggering global hotkey");

    uint32_t hostId = _scion_hotkey_host_id(hkRef);
    CHECK(hostId > 0, "registered hotkey has valid host_id (%u)", hostId);

    int64_t trig = _scion_ui(UI_TEST, 6, (uint64_t)hostId, 0, 0, 0);
    CHECK(trig == 1, "UI_TEST(6) triggered registered hotkey");

    [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    CHECK(ctx.hits == 1, "Carbon hotkey handler invoked once (hits=%d)", ctx.hits);
    CHECK(ctx.last_class == 0x6B657962u && ctx.last_kind == 5u && ctx.param_err == 0 &&
          ctx.last_id.signature == 0x54455354u && ctx.last_id.id == 42u,
          "GetEventClass/Kind/Parameter returned exact EventHotKeyID ('TEST', 42)");
    CHECK(w.isVisible, "hotkey callback reopened hidden window");

    /* Unregister must stop further firing and allow clean re-registration */
    err = UnregisterEventHotKey(hkRef);
    CHECK(err == 0, "UnregisterEventHotKey succeeds (err=%d)", err);
    int64_t trigAfter = _scion_ui(UI_TEST, 6, (uint64_t)hostId, 0, 0, 0);
    [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    CHECK(trigAfter == 0 && ctx.hits == 1, "unregistered hotkey no longer triggers (trig=%lld hits=%d)", (long long)trigAfter, ctx.hits);

    void *hkRef2 = NULL;
    err = RegisterEventHotKey(testKey, carbonMods, hkid, GetEventDispatcherTarget(), 0, &hkRef2);
    CHECK(err == 0 && hkRef2 != NULL, "re-registration succeeds after unregister (err=%d)", err);
    if (hkRef2) UnregisterEventHotKey(hkRef2);

    err = RemoveEventHandler(handlerRef);
    CHECK(err == 0, "RemoveEventHandler succeeds (err=%d)", err);
}

int main(void) {
    @autoreleasepool {
        fail_msgs = [NSMutableArray array];
        [NSApplication sharedApplication];
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 240, 110)
                                                  styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
        w.releasedWhenClosed = NO;
        test_button_cell_rendering(w);
        test_tis_and_uckeytranslate();
        test_local_monitor_and_bindings(w);
        test_carbon_global_hotkeys(w);
        [w close];
        if (fails == 0) {
            printf("SHORTCUTS OK\n");
            fflush(stdout);
            return 0;
        }
        printf("FAIL SUMMARY:\n");
        for (NSString *m in fail_msgs) printf("  - %s\n", m.UTF8String);
        printf("SHORTCUTS FAILED (%d)\n", fails);
        fflush(stdout);
        return 1;
    }
}
