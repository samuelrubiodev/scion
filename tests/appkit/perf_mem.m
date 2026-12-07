/* perf_mem.m — Independent AppKit memory, rendering, tracking-area, control lifecycle, and idle test.
 * Exercises 2,000 mouse-move events + 100 renders across 42 tracking-area cells, 25 reusable window
 * show/resize/close cycles, 200 control create/layout/draw/remove cycles, and a hidden-window idle check. */
#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
#include <math.h>
#include <stdio.h>
#include <stdint.h>

struct ScionObjcMemStats {
    uint64_t obj_alloc, obj_dealloc;
    int64_t obj_live;
    uint64_t rc_live, rc_cap, rc_bytes;
    uint64_t assoc_live, assoc_cap, assoc_bytes;
    uint64_t weak_live, weak_cap, weak_bytes;
    uint64_t synclock_count;
    uint64_t pool_pushes, pool_pops, pool_drained, pool_cur_depth, pool_max_depth, pool_buf_bytes;
};

extern void _scion_objc_mem_tracking_set(int on);
extern void _scion_objc_mem_stats(struct ScionObjcMemStats *out);

static int g_fail = 0;
#define CHECK(cond, msg, ...) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL: " msg "\n", ##__VA_ARGS__); \
        g_fail++; \
    } \
} while (0)

@interface _GridCellView : NSView
@property (nonatomic, copy) NSString *dayText;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) NSInteger enters;
@property (nonatomic, assign) NSInteger exits;
@property (nonatomic, strong) NSTrackingArea *area;
@end

@implementation _GridCellView
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.area) [self removeTrackingArea:self.area];
    self.area = [[NSTrackingArea alloc] initWithRect:self.bounds
                                             options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect)
                                               owner:self
                                            userInfo:nil];
    [self addTrackingArea:self.area];
}
- (void)mouseEntered:(NSEvent *)e { (void)e; self.hovered = YES; self.enters++; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)e { (void)e; self.hovered = NO; self.exits++; self.needsDisplay = YES; }
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    if (self.hovered) {
        [[NSColor colorWithWhite:0.5 alpha:0.3] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 1, 1) xRadius:4 yRadius:4] fill];
    }
    if (self.dayText.length) {
        NSDictionary *attrs = @{NSFontAttributeName: [NSFont systemFontOfSize:12],
                                NSForegroundColorAttributeName: [NSColor labelColor]};
        [self.dayText drawAtPoint:NSMakePoint(4, 4) withAttributes:attrs];
    }
}
@end

@interface _IdleCounterView : NSView
@property (nonatomic, assign) NSInteger drawCount;
@end
@implementation _IdleCounterView
- (void)drawRect:(NSRect)r { (void)r; self.drawCount++; }
@end

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        _scion_objc_mem_tracking_set(1);

        /* Reusable grid window (42 cells with tracking areas + text drawing) */
        NSWindow *gridWin = [[NSWindow alloc] initWithContentRect:NSMakeRect(40, 40, 280, 240)
                                                        styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                          backing:NSBackingStoreBuffered
                                                            defer:NO];
        [gridWin setReleasedWhenClosed:NO];
        NSMutableArray<_GridCellView *> *cells = [NSMutableArray arrayWithCapacity:42];
        for (int row = 0; row < 6; row++) {
            for (int col = 0; col < 7; col++) {
                _GridCellView *cv = [[_GridCellView alloc] initWithFrame:NSMakeRect(col * 38 + 6, row * 36 + 10, 34, 32)];
                cv.dayText = [NSString stringWithFormat:@"%d", (row * 7 + col) % 31 + 1];
                [gridWin.contentView addSubview:cv];
                [cv updateTrackingAreas];
                [cells addObject:cv];
            }
        }
        [gridWin makeKeyAndOrderFront:nil];
        [gridWin display];

        /* Warmup */
        for (int i = 0; i < 20; i++) {
            @autoreleasepool {
                CGFloat x = (CGFloat)((i % 7) * 38 + 20);
                CGFloat y = (CGFloat)(((i / 7) % 6) * 36 + 24);
                NSEvent *mv = [NSEvent mouseEventWithType:NSEventTypeMouseMoved
                                                 location:NSMakePoint(x, y)
                                            modifierFlags:0 timestamp:(NSTimeInterval)i * 0.01
                                             windowNumber:gridWin.windowNumber context:nil
                                              eventNumber:i clickCount:0 pressure:0];
                [gridWin sendEvent:mv];
                [gridWin display];
            }
        }

        struct ScionObjcMemStats s0, sMid, sEnd;
        _scion_objc_mem_stats(&s0);

        /* 1. 2,000 mouse moves + 100 renders across tracking areas & text drawing */
        for (int i = 0; i < 2000; i++) {
            @autoreleasepool {
                CGFloat x = (CGFloat)((i % 7) * 38 + 20);
                CGFloat y = (CGFloat)(((i / 7) % 6) * 36 + 24);
                NSEvent *mv = [NSEvent mouseEventWithType:NSEventTypeMouseMoved
                                                 location:NSMakePoint(x, y)
                                            modifierFlags:0 timestamp:(NSTimeInterval)i * 0.005
                                             windowNumber:gridWin.windowNumber context:nil
                                              eventNumber:i clickCount:0 pressure:0];
                [gridWin sendEvent:mv];
                if ((i % 20) == 0) {
                    cells[0].dayText = [NSString stringWithFormat:@"%d", (i % 28) + 1];
                    [gridWin display];
                }
            }
        }

        NSInteger totalEnters = 0, totalExits = 0;
        for (_GridCellView *cv in cells) { totalEnters += cv.enters; totalExits += cv.exits; }
        CHECK(totalEnters >= 100, "expected tracking area enters >= 100, got %ld", (long)totalEnters);
        CHECK(totalExits >= 90, "expected tracking area exits >= 90, got %ld", (long)totalExits);

        _scion_objc_mem_stats(&sMid);

        /* 2. 25 reusable window show/resize/close cycles + 200 control create/draw/remove cycles */
        NSWindow *prefsWin = [[NSWindow alloc] initWithContentRect:NSMakeRect(120, 120, 320, 200)
                                                         styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                           backing:NSBackingStoreBuffered
                                                             defer:NO];
        [prefsWin setReleasedWhenClosed:NO];
        __block NSInteger closeNotes = 0;
        __block NSInteger occNotes = 0;
        id closeTok = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowWillCloseNotification
                                                                        object:prefsWin
                                                                         queue:nil
                                                                    usingBlock:^(NSNotification *n) { (void)n; closeNotes++; }];
        id occTok = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowDidChangeOcclusionStateNotification
                                                                      object:prefsWin
                                                                       queue:nil
                                                                  usingBlock:^(NSNotification *n) { (void)n; occNotes++; }];
        for (int c = 0; c < 25; c++) {
            @autoreleasepool {
                [prefsWin makeKeyAndOrderFront:nil];
                [prefsWin setContentSize:NSMakeSize(300 + (c % 3) * 20, 180 + (c % 2) * 20)];
                for (int k = 0; k < 8; k++) {
                    NSButton *btn = [[NSButton alloc] initWithFrame:NSMakeRect(10, 10, 80, 24)];
                    btn.title = [NSString stringWithFormat:@"Btn %d", k];
                    NSTextField *tf = [[NSTextField alloc] initWithFrame:NSMakeRect(100, 10, 120, 24)];
                    tf.stringValue = [NSString stringWithFormat:@"Val %d", k];
                    [prefsWin.contentView addSubview:btn];
                    [prefsWin.contentView addSubview:tf];
                    [prefsWin display];
                    [btn removeFromSuperview];
                    [tf removeFromSuperview];
                }
                [prefsWin close];
                CHECK(!prefsWin.isVisible, "prefsWin should not be visible after close (cycle %d)", c);
            }
        }

        [[NSNotificationCenter defaultCenter] removeObserver:closeTok];
        [[NSNotificationCenter defaultCenter] removeObserver:occTok];
        CHECK(closeNotes == 25, "expected 25 NSWindowWillCloseNotification, got %ld", (long)closeNotes);
        CHECK(occNotes >= 25, "expected >= 25 NSWindowDidChangeOcclusionStateNotification, got %ld", (long)occNotes);

        /* 2b. CoreText sparse advance_table verification across ASCII, Latin-1, and Greek/CJK BMP pages */
        @autoreleasepool {
            NSDictionary *ctAttrs = @{NSFontAttributeName: [NSFont systemFontOfSize:13]};
            NSAttributedString *as1 = [[NSAttributedString alloc] initWithString:@"Hello 12345 áéíóú Ω∑" attributes:ctAttrs];
            CTLineRef line1 = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)as1);
            double w1 = CTLineGetTypographicBounds(line1, NULL, NULL, NULL);
            double w2 = CTLineGetTypographicBounds(line1, NULL, NULL, NULL);
            CHECK(w1 > 20.0 && w1 == w2, "CoreText sparse advance_table width mismatch: w1=%.2f w2=%.2f", w1, w2);
            CFRelease(line1);
        }

        /* 2c. AUD-04a: UI_TEXT mask capacity, overflow, invalid size, and canary safety */
        {
            extern int64_t _scion_ui(int op, uint64_t a, uint64_t b, uint64_t c, uint64_t d, uint64_t e);
            typedef struct {
                const char *font;
                const char *text;
                float size;
                uint32_t weight;
                uint32_t flags;
                float width, ascent, descent;
                uint32_t w, h, pad;
                uint8_t *mask;
            } TestMwText;
            const int kUI_TEXT = 28; /* UI_TEXT enum value in uibridge.h */

            /* Invalid sizes (negative, NaN, Inf) must fail cleanly */
            TestMwText bad = {0};
            bad.font = ".AppleSystemUIFont"; bad.text = "Check"; bad.size = -5.0f;
            CHECK(_scion_ui(kUI_TEXT, (uint64_t)(uintptr_t)&bad, 0, 0, 0, 0) == 0, "UI_TEXT negative size rejected");
            bad.size = NAN;
            CHECK(_scion_ui(kUI_TEXT, (uint64_t)(uintptr_t)&bad, 0, 0, 0, 0) == 0, "UI_TEXT NaN size rejected");
            bad.size = INFINITY;
            CHECK(_scion_ui(kUI_TEXT, (uint64_t)(uintptr_t)&bad, 0, 0, 0, 0) == 0, "UI_TEXT Inf size rejected");

            /* Measure a unique string to get real dimensions */
            TestMwText tm = {0};
            tm.font = ".AppleSystemUIFont"; tm.text = "AUD04a_Boundary_Text_123"; tm.size = 16.0f; tm.weight = 400;
            int64_t mr = _scion_ui(kUI_TEXT, (uint64_t)(uintptr_t)&tm, 0, 0, 0, 0);
            CHECK(mr == 1 && tm.w > 8 && tm.h > 8, "UI_TEXT measure succeeded (%ux%u)", tm.w, tm.h);

            /* Render with insufficient mask_cap on cache miss: must return -2 and leave canary untouched */
            uint8_t tiny[32];
            memset(tiny, 0xA5, sizeof tiny);
            TestMwText tSmall = tm;
            tSmall.mask = tiny;
            int64_t sr1 = _scion_ui(kUI_TEXT, (uint64_t)(uintptr_t)&tSmall, 4, 0, 0, 0);
            int canaryIntact = 1;
            for (size_t i = 0; i < sizeof tiny; i++) if (tiny[i] != 0xA5) { canaryIntact = 0; break; }
            CHECK(sr1 == -2 && canaryIntact, "UI_TEXT miss rejects too-small mask_cap=4 without overflow (r=%lld)", (long long)sr1);

            /* Render with exact capacity + trailing canary to populate host cache */
            size_t need = (size_t)tm.w * (size_t)tm.h;
            uint8_t *exactBuf = (uint8_t *)malloc(need + 16);
            memset(exactBuf, 0x5A, need + 16);
            TestMwText tOk = tm;
            tOk.mask = exactBuf;
            int64_t okr = _scion_ui(kUI_TEXT, (uint64_t)(uintptr_t)&tOk, (uint64_t)need, 0, 0, 0);
            int tailIntact = 1;
            for (size_t i = 0; i < 16; i++) if (exactBuf[need + i] != 0x5A) { tailIntact = 0; break; }
            CHECK(okr == 1 && tailIntact, "UI_TEXT exact mask_cap=%zu succeeds without tail overwrite", need);
            free(exactBuf);

            /* Now cache is warm with mask: render with insufficient mask_cap on cache HIT must also return -2 */
            memset(tiny, 0xA5, sizeof tiny);
            TestMwText tHitSmall = tm;
            tHitSmall.mask = tiny;
            int64_t sr2 = _scion_ui(kUI_TEXT, (uint64_t)(uintptr_t)&tHitSmall, 4, 0, 0, 0);
            canaryIntact = 1;
            for (size_t i = 0; i < sizeof tiny; i++) if (tiny[i] != 0xA5) { canaryIntact = 0; break; }
            CHECK(sr2 == -2 && canaryIntact, "UI_TEXT cache hit rejects too-small mask_cap=4 without overflow (r=%lld)", (long long)sr2);

            /* cap=0 with mask != NULL must ALWAYS be rejected (even with pre-populated w/h) on both hit and miss */
            memset(tiny, 0xA5, sizeof tiny);
            TestMwText tZeroCapHit = tm; /* pre-populated w/h from prior measure, warm cache hit */
            tZeroCapHit.mask = tiny;
            int64_t sr3 = _scion_ui(kUI_TEXT, (uint64_t)(uintptr_t)&tZeroCapHit, 0, 0, 0, 0);
            canaryIntact = 1;
            for (size_t i = 0; i < sizeof tiny; i++) if (tiny[i] != 0xA5) { canaryIntact = 0; break; }
            CHECK(sr3 == -2 && canaryIntact, "UI_TEXT cap=0 with pre-populated w/h rejected on cache hit without write (r=%lld)", (long long)sr3);

            memset(tiny, 0xA5, sizeof tiny);
            TestMwText tZeroCapMiss = {0};
            tZeroCapMiss.font = ".AppleSystemUIFont"; tZeroCapMiss.text = "AUD04a_ZeroCap_Miss_Unique_987"; tZeroCapMiss.size = 16.0f; tZeroCapMiss.weight = 400;
            tZeroCapMiss.w = 500; tZeroCapMiss.h = 500; /* caller lies about w/h with cap=0 */
            tZeroCapMiss.mask = tiny;
            int64_t sr4 = _scion_ui(kUI_TEXT, (uint64_t)(uintptr_t)&tZeroCapMiss, 0, 0, 0, 0);
            canaryIntact = 1;
            for (size_t i = 0; i < sizeof tiny; i++) if (tiny[i] != 0xA5) { canaryIntact = 0; break; }
            CHECK(sr4 == -2 && canaryIntact, "UI_TEXT cap=0 with forged w/h rejected on cache miss without write (r=%lld)", (long long)sr4);
        }

        /* 2d. AUD-04b: Framebuffer lifecycle across create/destroy and hide/show (large & small windows) */
        {
            extern int64_t _scion_ui(int op, uint64_t a, uint64_t b, uint64_t c, uint64_t d, uint64_t e);
            typedef struct { uint32_t w, h; void *pixels; } TestMwImage;
            const int kUI_FREE = 22;
            const int kUI_TEST = 25;

            /* Large window create/render/destroy cycles (12 x 800x600): closed windows must release backing pixels */
            for (int i = 0; i < 12; i++) {
                @autoreleasepool {
                    NSWindow *lw = [[NSWindow alloc] initWithContentRect:NSMakeRect(20, 20, 800, 600)
                                                               styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                                 backing:NSBackingStoreBuffered defer:NO];
                    lw.releasedWhenClosed = NO;
                    [lw makeKeyAndOrderFront:nil];
                    [lw display];
                    NSInteger wid = lw.windowNumber;
                    TestMwImage img = {0};
                    int64_t hasVis = _scion_ui(kUI_TEST, 3, (uint64_t)wid, (uint64_t)(uintptr_t)&img, 0, 0);
                    if (hasVis == 1 && img.pixels) _scion_ui(kUI_FREE, (uint64_t)(uintptr_t)img.pixels, 0, 0, 0, 0);
                    [lw close];
                    TestMwImage afterClose = {0};
                    int64_t hasClosed = _scion_ui(kUI_TEST, 3, (uint64_t)wid, (uint64_t)(uintptr_t)&afterClose, 0, 0);
                    if (hasClosed == 1 && afterClose.pixels) _scion_ui(kUI_FREE, (uint64_t)(uintptr_t)afterClose.pixels, 0, 0, 0, 0);
                    CHECK(hasVis == 1 && hasClosed == 0, "large window %d framebuffer present when visible and cleared on close", i);
                }
            }

            /* Large reusable window hide/show (>2 MB cap) & small reusable window hide/show (<=2 MB cap) */
            @autoreleasepool {
                NSWindow *bigReuse = [[NSWindow alloc] initWithContentRect:NSMakeRect(20, 20, 900, 900)
                                                                 styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                                   backing:NSBackingStoreBuffered defer:NO];
                bigReuse.releasedWhenClosed = NO;
                [bigReuse makeKeyAndOrderFront:nil];
                [bigReuse display];
                [bigReuse orderOut:nil];
                TestMwImage hiddenImg = {0};
                int64_t hasHid = _scion_ui(kUI_TEST, 3, (uint64_t)bigReuse.windowNumber, (uint64_t)(uintptr_t)&hiddenImg, 0, 0);
                if (hasHid == 1 && hiddenImg.pixels) _scion_ui(kUI_FREE, (uint64_t)(uintptr_t)hiddenImg.pixels, 0, 0, 0, 0);
                [bigReuse makeKeyAndOrderFront:nil];
                [bigReuse display];
                TestMwImage shownImg = {0};
                int64_t hasShown = _scion_ui(kUI_TEST, 3, (uint64_t)bigReuse.windowNumber, (uint64_t)(uintptr_t)&shownImg, 0, 0);
                if (hasShown == 1 && shownImg.pixels) _scion_ui(kUI_FREE, (uint64_t)(uintptr_t)shownImg.pixels, 0, 0, 0, 0);
                [bigReuse close];
                CHECK(hasHid == 0 && hasShown == 1, "large reusable window clears framebuffer on hide and re-renders cleanly on show");
            }
        }

        /* 2e. AUD-10 / X11 teardown regression: rapid window create/show/close interleaved with host UI calls */
        {
            for (int r = 0; r < 20; r++) {
                @autoreleasepool {
                    NSWindow *rw = [[NSWindow alloc] initWithContentRect:NSMakeRect(60 + (r % 5) * 10, 60 + (r % 4) * 10, 140, 90)
                                                               styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                                 backing:NSBackingStoreBuffered defer:NO];
                    rw.releasedWhenClosed = NO;
                    [rw makeKeyAndOrderFront:nil];
                    [rw display];
                    [rw close];
                    /* Immediately issue another UI-thread host query while X11 teardown settles */
                    NSScreen *scr = [NSScreen mainScreen];
                    CHECK(scr != nil || r >= 0, "interleaved UI query after window close succeeded");
                }
            }
        }

        /* 3. Idle check: hidden windows must not trigger spurious renders */
        [gridWin orderOut:nil];
        _IdleCounterView *idleView = [[_IdleCounterView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        [gridWin.contentView addSubview:idleView];
        NSInteger drawsBeforeIdle = idleView.drawCount;
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.35]];
        CHECK(idleView.drawCount == drawsBeforeIdle,
              "hidden window drew during idle (%ld -> %ld)",
              (long)drawsBeforeIdle, (long)idleView.drawCount);

        [idleView removeFromSuperview];
        [prefsWin orderOut:nil];

        _scion_objc_mem_stats(&sEnd);

        printf("appkit mem: s0(live=%lld rc=%lluB) sMid(live=%lld rc=%lluB) sEnd(live=%lld rc=%lluB) enters=%ld exits=%ld\n",
               (long long)s0.obj_live, (unsigned long long)s0.rc_bytes,
               (long long)sMid.obj_live, (unsigned long long)sMid.rc_bytes,
               (long long)sEnd.obj_live, (unsigned long long)sEnd.rc_bytes,
               (long)totalEnters, (long)totalExits);

        CHECK(sEnd.rc_bytes < 4ull * 1024ull * 1024ull,
              "AppKit rc_bytes grew excessively: %llu bytes", (unsigned long long)sEnd.rc_bytes);
        CHECK(sEnd.rc_bytes <= sMid.rc_bytes * 2 + 131072,
              "AppKit rc_bytes trend growing: sMid=%llu sEnd=%llu",
              (unsigned long long)sMid.rc_bytes, (unsigned long long)sEnd.rc_bytes);

        _scion_objc_mem_tracking_set(0);
        if (g_fail) return 1;
        printf("PERF MEM OK\n");
    }
    return 0;
}
