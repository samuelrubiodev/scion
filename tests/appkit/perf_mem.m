/* perf_mem.m — Independent AppKit memory, rendering, tracking-area, control lifecycle, and idle test.
 * Exercises 2,000 mouse-move events + 100 renders across 42 tracking-area cells, 25 reusable window
 * show/resize/close cycles, 200 control create/layout/draw/remove cycles, and a hidden-window idle check. */
#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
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
