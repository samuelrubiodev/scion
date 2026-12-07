/* Independent regression tests for NSView tooltip regions, NSToolTipOwner dynamic queries,
 * userData propagation, flipped coordinates, view-level toolTip fallback, lifecycle/memory safety
 * (weak owner, no retain cycle), and timer/redraw performance discipline.
 * Prints "TOOLTIPS OK". ARC. */
#import <Cocoa/Cocoa.h>
#include <stdio.h>
#include <unistd.h>
#include <stdlib.h>
#include <stdint.h>

typedef NSInteger NSToolTipTag;
@interface NSView (ToolTipTestDecl)
- (NSToolTipTag)addToolTipRect:(NSRect)rect owner:(id)userObject userData:(void *)data;
- (void)removeToolTip:(NSToolTipTag)tag;
- (void)removeAllToolTips;
@end

extern void _scion_tooltip_set_delay(double seconds);
extern NSString *_scion_tooltip_active_text(void);
extern BOOL _scion_tooltip_is_visible(void);
extern NSInteger _scion_tooltip_timer_schedule_count(void);
extern BOOL _scion_tooltip_has_pending_timer(void);

static int fails;
static NSMutableArray<NSString *> *fail_msgs;
#define CHECK(c, ...) do { \
    NSString *_m = [NSString stringWithFormat:@__VA_ARGS__]; \
    if (c) printf("  ok: %s\n", _m.UTF8String); \
    else { printf("  FAIL: %s\n", _m.UTF8String); [fail_msgs addObject:_m]; fails++; } \
    fflush(stdout); \
} while (0)

static void pump(NSTimeInterval sec) {
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:sec];
    while ([until timeIntervalSinceNow] > 0) {
        [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:until];
    }
}

static NSEvent *mk_mouse(NSEventType t, NSWindow *w, NSPoint p) {
    return [NSEvent mouseEventWithType:t location:p modifierFlags:0 timestamp:0
                          windowNumber:w.windowNumber context:nil eventNumber:1 clickCount:1 pressure:0];
}

static NSEvent *mk_key(NSWindow *w, unsigned short kc) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSMakePoint(10, 10)
                       modifierFlags:0 timestamp:0 windowNumber:w.windowNumber context:nil
                          characters:@"a" charactersIgnoringModifiers:@"a" isARepeat:NO keyCode:kc];
}

/* Independent dynamic tooltip owner */
@interface DynamicTipOwner : NSObject
@property (nonatomic) NSInteger queries;
@property (nonatomic) NSToolTipTag lastTag;
@property (nonatomic) NSPoint lastPoint;
@property (nonatomic) void *lastUserData;
@property (nonatomic, copy) NSString *prefix;
@end

@implementation DynamicTipOwner
- (NSString *)view:(NSView *)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)point userData:(void *)data {
    _queries++;
    _lastTag = tag;
    _lastPoint = point;
    _lastUserData = data;
    const char *label = data ? (const char *)data : "none";
    return [NSString stringWithFormat:@"%@:%s", _prefix ?: @"tip", label];
}
@end

/* View that counts drawRect: calls to ensure hover/tooltips do not trigger redundant redraws */
@interface CountingView : NSView
@property (nonatomic) NSInteger draws;
@property (nonatomic) BOOL flippedMode;
@end

@implementation CountingView
- (BOOL)isFlipped { return _flippedMode; }
- (void)drawRect:(NSRect)dirtyRect { _draws++; }
@end

/* Lifecycle test helpers: weak external owner and self-owned view */
static int g_temp_owner_deallocs;
@interface TempTipOwner : NSObject @end
@implementation TempTipOwner
- (NSString *)view:(NSView *)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)point userData:(void *)data {
    return @"Should never appear after dealloc";
}
- (void)dealloc { g_temp_owner_deallocs++; }
@end

static int g_self_view_deallocs;
@interface SelfOwnedTipView : NSView
@property (nonatomic) NSToolTipTag tipTag;
@end
@implementation SelfOwnedTipView
- (NSString *)view:(NSView *)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)point userData:(void *)data {
    return @"Self-owned tooltip";
}
- (void)dealloc { g_self_view_deallocs++; }
@end

int main(void) {
    @autoreleasepool {
        fail_msgs = [NSMutableArray array];
        [NSApplication sharedApplication];
        _scion_tooltip_set_delay(0.02);

        /* Preventive audit check: NSApplication.servicesMenu responds cleanly */
        NSMenu *svc = [NSApp servicesMenu];
        CHECK(svc == nil || [svc isKindOfClass:[NSMenu class]], "NSApp.servicesMenu responds safely");

        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 320, 200)
                                                  styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
        CountingView *root = [[CountingView alloc] initWithFrame:NSMakeRect(0, 0, 320, 200)];
        w.contentView = root;
        w.releasedWhenClosed = NO;
        [w makeKeyAndOrderFront:nil];
        [w display];

        /* [1] Registration, distinct IDs, and negative/boundary cases */
        printf("[1] Registration, boundary validation, and distinct tags\n");
        DynamicTipOwner *owner = [[DynamicTipOwner alloc] init];
        owner.prefix = @"dyn";
        static char dataA[] = "regionA";
        static char dataB[] = "regionB";

        CHECK([root addToolTipRect:NSZeroRect owner:owner userData:dataA] == 0, "empty rect rejected with tag 0");
        CHECK([root addToolTipRect:NSMakeRect(0, 0, -10, 20) owner:owner userData:dataA] == 0, "negative width rect rejected with tag 0");
        CHECK([root addToolTipRect:NSMakeRect(10, 10, 40, 20) owner:nil userData:dataA] == 0, "nil owner rejected with tag 0");

        NSToolTipTag tagA = [root addToolTipRect:NSMakeRect(10, 20, 100, 40) owner:owner userData:dataA];
        NSToolTipTag tagB = [root addToolTipRect:NSMakeRect(140, 20, 100, 40) owner:owner userData:dataB];
        CHECK(tagA > 0 && tagB > 0 && tagA != tagB, "distinct positive NSToolTipTags (%ld, %ld)", (long)tagA, (long)tagB);

        /* [2] Dynamic query, userData propagation, movement between regions, no timer/redraw churn */
        printf("[2] Dynamic query, userData, region switching, and performance discipline\n");
        NSInteger drawsBefore = root.draws;
        NSInteger schedBefore = _scion_tooltip_timer_schedule_count();

        [w sendEvent:mk_mouse(NSEventTypeMouseMoved, w, NSMakePoint(40, 35))];
        CHECK(_scion_tooltip_has_pending_timer(), "hover over region A schedules single timer");
        pump(0.05);
        CHECK(_scion_tooltip_is_visible() && [_scion_tooltip_active_text() isEqualToString:@"dyn:regionA"],
              "region A tooltip displayed with dynamic text (%@)", _scion_tooltip_active_text());
        CHECK(owner.queries == 1 && owner.lastTag == tagA && owner.lastUserData == dataA &&
              owner.lastPoint.x == 40.0 && owner.lastPoint.y == 35.0,
              "owner received exact tag, point, and userData for region A");

        /* Moving inside the same region must NOT reschedule timers, re-query, or redraw root */
        NSInteger schedAfterA = _scion_tooltip_timer_schedule_count();
        for (int i = 0; i < 5; i++) {
            [w sendEvent:mk_mouse(NSEventTypeMouseMoved, w, NSMakePoint(45 + i * 5, 38))];
        }
        CHECK(_scion_tooltip_timer_schedule_count() == schedAfterA && owner.queries == 1 && root.draws == drawsBefore,
              "moving within same region causes zero extra timers, queries, or redraws (sched=%ld queries=%ld draws=%ld)",
              (long)(_scion_tooltip_timer_schedule_count() - schedBefore), (long)owner.queries, (long)(root.draws - drawsBefore));

        /* Move to region B -> hides A immediately, then shows B */
        [w sendEvent:mk_mouse(NSEventTypeMouseMoved, w, NSMakePoint(180, 35))];
        CHECK(!_scion_tooltip_is_visible(), "moving to region B hides region A tooltip immediately");
        pump(0.05);
        CHECK(_scion_tooltip_is_visible() && [_scion_tooltip_active_text() isEqualToString:@"dyn:regionB"] &&
              owner.lastTag == tagB && owner.lastUserData == dataB,
              "region B tooltip displayed with dynamic text and userData (%@)", _scion_tooltip_active_text());

        /* Move outside all regions -> hides and cancels pending timer */
        [w sendEvent:mk_mouse(NSEventTypeMouseMoved, w, NSMakePoint(300, 180))];
        CHECK(!_scion_tooltip_is_visible() && !_scion_tooltip_has_pending_timer(),
              "moving outside regions hides tooltip and leaves no pending timer");

        /* [3] Flipped subview coordinates + static NSString owner + view.toolTip fallback */
        printf("[3] Flipped subview, NSString owner, and view.toolTip fallback\n");
        CountingView *flipped = [[CountingView alloc] initWithFrame:NSMakeRect(10, 90, 120, 80)];
        flipped.flippedMode = YES;
        [root addSubview:flipped];
        /* In flipped coords, y=5..35 is near the TOP of flipped (window y = 90 + 80 - 20 = 150) */
        NSToolTipTag tagFlip = [flipped addToolTipRect:NSMakeRect(5, 5, 100, 30) owner:@"Static Flipped Tip" userData:NULL];
        flipped.toolTip = @"Fallback Whole View";
        CHECK(tagFlip > 0, "flipped subview registered static NSString tooltip tag (%ld)", (long)tagFlip);

        [w sendEvent:mk_mouse(NSEventTypeMouseMoved, w, NSMakePoint(40, 150))];
        pump(0.05);
        CHECK(_scion_tooltip_is_visible() && [_scion_tooltip_active_text() isEqualToString:@"Static Flipped Tip"],
              "flipped top rect matched and resolved static NSString owner (%@)", _scion_tooltip_active_text());

        /* Lower half of flipped subview (window y = 105 -> flipped y = 65) falls back to view.toolTip */
        [w sendEvent:mk_mouse(NSEventTypeMouseMoved, w, NSMakePoint(40, 105))];
        pump(0.05);
        CHECK(_scion_tooltip_is_visible() && [_scion_tooltip_active_text() isEqualToString:@"Fallback Whole View"],
              "outside explicit rect falls back to view.toolTip (%@)", _scion_tooltip_active_text());

        flipped.toolTip = nil;
        CHECK(!_scion_tooltip_is_visible(), "clearing view.toolTip hides active fallback tooltip");

        /* [4] Removal (individual + all + invalid tags) */
        printf("[4] Removal of individual and all tooltip regions\n");
        [w sendEvent:mk_mouse(NSEventTypeMouseMoved, w, NSMakePoint(40, 35))];
        pump(0.05);
        CHECK(_scion_tooltip_is_visible(), "region A visible before removeToolTip:");
        [root removeToolTip:tagA];
        CHECK(!_scion_tooltip_is_visible(), "removeToolTip: hides active tooltip immediately");
        [root removeToolTip:0];
        [root removeToolTip:999999];

        [w sendEvent:mk_mouse(NSEventTypeMouseMoved, w, NSMakePoint(40, 35))];
        pump(0.05);
        CHECK(!_scion_tooltip_is_visible(), "removed region A no longer triggers tooltip");

        [w sendEvent:mk_mouse(NSEventTypeMouseMoved, w, NSMakePoint(180, 35))];
        pump(0.05);
        CHECK(_scion_tooltip_is_visible(), "region B still triggers after removing region A");

        [root removeAllToolTips];
        CHECK(!_scion_tooltip_is_visible(), "removeAllToolTips hides active tooltip immediately");
        [w sendEvent:mk_mouse(NSEventTypeMouseMoved, w, NSMakePoint(180, 35))];
        pump(0.05);
        CHECK(!_scion_tooltip_is_visible(), "removeAllToolTips cleared region B");

        /* [5] Lifecycle: hide view, hide window, keyDown, resize, weak owner dealloc, no retain cycle */
        printf("[5] Lifecycle invalidation and weak-owner memory safety\n");
        NSToolTipTag tagC = [flipped addToolTipRect:NSMakeRect(5, 5, 100, 30) owner:owner userData:dataA];
        [w sendEvent:mk_mouse(NSEventTypeMouseMoved, w, NSMakePoint(40, 150))];
        pump(0.05);
        CHECK(_scion_tooltip_is_visible(), "tooltip visible before setHidden:YES");
        flipped.hidden = YES;
        CHECK(!_scion_tooltip_is_visible() && !_scion_tooltip_has_pending_timer(), "setHidden:YES hides tooltip and cancels timer");
        flipped.hidden = NO;

        [w sendEvent:mk_mouse(NSEventTypeMouseMoved, w, NSMakePoint(40, 150))];
        pump(0.05);
        [w sendEvent:mk_key(w, 0x00)];
        CHECK(!_scion_tooltip_is_visible(), "keyDown dismisses active tooltip");

        [w sendEvent:mk_mouse(NSEventTypeMouseMoved, w, NSMakePoint(40, 150))];
        pump(0.05);
        [flipped setFrameSize:NSMakeSize(125, 80)];
        CHECK(!_scion_tooltip_is_visible(), "setFrameSize: invalidates active tooltip");

        [w sendEvent:mk_mouse(NSEventTypeMouseMoved, w, NSMakePoint(40, 150))];
        CHECK(_scion_tooltip_has_pending_timer(), "timer pending before orderOut:");
        [w orderOut:nil];
        CHECK(!_scion_tooltip_has_pending_timer() && !_scion_tooltip_is_visible(), "orderOut: cancels pending timer and hides tooltip");
        [w makeKeyAndOrderFront:nil];
        [flipped removeToolTip:tagC];

        /* Weak external owner: deallocating owner before hover must NOT crash */
        NSToolTipTag tagWeak = 0;
        @autoreleasepool {
            TempTipOwner *tmpOwner = [[TempTipOwner alloc] init];
            tagWeak = [root addToolTipRect:NSMakeRect(10, 10, 60, 40) owner:tmpOwner userData:NULL];
            tmpOwner = nil;
        }
        CHECK(g_temp_owner_deallocs == 1 && tagWeak > 0, "external tooltip owner deallocated cleanly (weak ref)");
        [w sendEvent:mk_mouse(NSEventTypeMouseMoved, w, NSMakePoint(30, 25))];
        pump(0.05);
        CHECK(!_scion_tooltip_is_visible(), "deallocated weak owner safely produces no tooltip and no crash");
        [root removeToolTip:tagWeak];

        /* Self-owned view (owner:self): must NOT create a retain cycle */
        @autoreleasepool {
            SelfOwnedTipView *sv = [[SelfOwnedTipView alloc] initWithFrame:NSMakeRect(160, 90, 100, 60)];
            sv.tipTag = [sv addToolTipRect:sv.bounds owner:sv userData:NULL];
            [root addSubview:sv];
            [w sendEvent:mk_mouse(NSEventTypeMouseMoved, w, NSMakePoint(200, 120))];
            [sv removeFromSuperview];
            sv = nil;
        }
        pump(0.05);
        CHECK(g_self_view_deallocs == 1 && !_scion_tooltip_is_visible(),
              "self-owned tooltip view deallocated with zero retain cycle and no stale tooltip");

        /* AUD-13: View dealloc while tooltip popup is VISIBLE and while timer is PENDING (must clean up without retaining in dealloc) */
        {
            @autoreleasepool {
                NSWindow *tw2 = [[NSWindow alloc] initWithContentRect:NSMakeRect(60, 60, 200, 120)
                                                            styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                              backing:NSBackingStoreBuffered defer:NO];
                tw2.releasedWhenClosed = NO;
                NSView *tv = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 120)];
                tv.toolTip = @"Visible tooltip before view dealloc";
                tw2.contentView = tv;
                [tw2 makeKeyAndOrderFront:nil];
                [tw2 sendEvent:mk_mouse(NSEventTypeMouseMoved, tw2, NSMakePoint(50, 50))];
                pump(0.05);
                CHECK(_scion_tooltip_is_visible(), "AUD-13: tooltip popup visible before window/view dealloc");
                /* Replace contentView and drop tv so tv deallocates directly while popup is visible */
                tw2.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 120)];
                tv = nil;
                [tw2 close];
            }
            CHECK(!_scion_tooltip_is_visible() && !_scion_tooltip_has_pending_timer(),
                  "AUD-13: visible tooltip and timer cleared cleanly on view dealloc");

            /* Pending timer when view deallocates (window closed & deallocated before timer fires) */
            _scion_tooltip_set_delay(0.10);
            @autoreleasepool {
                NSWindow *tw3 = [[NSWindow alloc] initWithContentRect:NSMakeRect(60, 60, 200, 120)
                                                            styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                              backing:NSBackingStoreBuffered defer:NO];
                tw3.releasedWhenClosed = NO;
                NSView *tv3 = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 120)];
                tv3.toolTip = @"Pending tooltip before dealloc";
                tw3.contentView = tv3;
                [tw3 makeKeyAndOrderFront:nil];
                [tw3 sendEvent:mk_mouse(NSEventTypeMouseMoved, tw3, NSMakePoint(50, 50))];
                CHECK(_scion_tooltip_has_pending_timer(), "AUD-13: tooltip timer pending before dealloc");
                [tw3 close];
                tv3 = nil;
                tw3 = nil;
            }
            CHECK(!_scion_tooltip_has_pending_timer() && !_scion_tooltip_is_visible(),
                  "AUD-13: pending timer cancelled immediately on close/dealloc");
            pump(0.14);
            CHECK(!_scion_tooltip_is_visible(), "AUD-13: no stale tooltip appears after delay");
            _scion_tooltip_set_delay(0.02);
        }

        /* AUD-07: Real X11 ignoresMouseEvents (XShape ShapeInput) integration test on Linux host */
        {
            extern int64_t _scion_ui(int op, uint64_t a, uint64_t b, uint64_t c, uint64_t d, uint64_t e);
            const int kUI_TEST = 25;
            /* Place overlay/underlay pair away from screen center and verify both real XShape ShapeInput
             * server rectangles (UI_TEST 8) and real X11 XWarpPointer+XQueryPointer hit-testing (UI_TEST 7). */
            CGFloat bx = 140.0, by = 140.0;
            NSWindow *underWin = [[NSWindow alloc] initWithContentRect:NSMakeRect(bx, by, 220, 180)
                                                             styleMask:NSWindowStyleMaskBorderless
                                                               backing:NSBackingStoreBuffered defer:NO];
            underWin.releasedWhenClosed = NO;
            [underWin makeKeyAndOrderFront:nil];
            [underWin display];

            NSWindow *overWin = [[NSWindow alloc] initWithContentRect:NSMakeRect(bx, by, 220, 180)
                                                            styleMask:NSWindowStyleMaskBorderless
                                                              backing:NSBackingStoreBuffered defer:NO];
            overWin.releasedWhenClosed = NO;
            overWin.opaque = NO;
            overWin.backgroundColor = [NSColor clearColor];
            overWin.ignoresMouseEvents = NO;
            [overWin makeKeyAndOrderFront:nil];
            [overWin display];
            pump(0.03);

            /* Compute host screen center of the overlapping windows */
            NSScreen *scr = [NSScreen mainScreen];
            CGFloat scrH = scr ? scr.frame.size.height : 768.0;
            NSRect f = underWin.frame;
            int sx = (int)(NSMidX(f));
            int sy = (int)(scrH - NSMidY(f));

            int64_t rectsBefore = _scion_ui(kUI_TEST, 8, (uint64_t)overWin.windowNumber, 0, 0, 0);
            [underWin orderFront:nil];
            [overWin orderFront:nil];
            int64_t hitBefore = _scion_ui(kUI_TEST, 7, (uint64_t)sx, (uint64_t)sy, 0, 0);
            if (hitBefore != -2 && rectsBefore != -2) {
                /* Real X11 host (Linux native): verify XShape ShapeInput region + pointer routing */
                CHECK(rectsBefore >= 1 && hitBefore == (int64_t)overWin.windowNumber,
                      "AUD-07 X11: overlay captures pointer when ignoresMouseEvents=NO (rects=%lld hit=%lld over=%ld under=%ld)",
                      (long long)rectsBefore, (long long)hitBefore, (long)overWin.windowNumber, (long)underWin.windowNumber);

                overWin.ignoresMouseEvents = YES;
                int64_t rectsEmpty = _scion_ui(kUI_TEST, 8, (uint64_t)overWin.windowNumber, 0, 0, 0);
                [underWin orderFront:nil];
                [overWin orderFront:nil];
                int64_t hitThrough = _scion_ui(kUI_TEST, 7, (uint64_t)sx, (uint64_t)sy, 0, 0);
                CHECK(rectsEmpty == 0 && hitThrough == (int64_t)underWin.windowNumber,
                      "AUD-07 X11: empty ShapeInput passes pointer through overlay when ignoresMouseEvents=YES (rects=%lld hit=%lld under=%ld)",
                      (long long)rectsEmpty, (long long)hitThrough, (long)underWin.windowNumber);

                /* Resize + hide/show reuse must preserve ignoresMouseEvents=YES */
                [overWin setFrame:NSMakeRect(bx - 10, by - 10, 240, 200) display:YES];
                [overWin orderOut:nil];
                [underWin orderFront:nil];
                [overWin orderFront:nil];
                int64_t rectsReuse = _scion_ui(kUI_TEST, 8, (uint64_t)overWin.windowNumber, 0, 0, 0);
                int64_t hitAfterResizeReuse = _scion_ui(kUI_TEST, 7, (uint64_t)sx, (uint64_t)sy, 0, 0);
                CHECK(rectsReuse == 0 && hitAfterResizeReuse == (int64_t)underWin.windowNumber,
                      "AUD-07 X11: ShapeInput stays empty and passes through after resize & hide/show reuse (rects=%lld hit=%lld under=%ld)",
                      (long long)rectsReuse, (long long)hitAfterResizeReuse, (long)underWin.windowNumber);

                /* Disable ignoresMouseEvents: input region must be restored cleanly */
                overWin.ignoresMouseEvents = NO;
                int64_t rectsRestored = _scion_ui(kUI_TEST, 8, (uint64_t)overWin.windowNumber, 0, 0, 0);
                [underWin orderFront:nil];
                [overWin orderFront:nil];
                int64_t hitRestored = _scion_ui(kUI_TEST, 7, (uint64_t)sx, (uint64_t)sy, 0, 0);
                CHECK(rectsRestored >= 1 && hitRestored == (int64_t)overWin.windowNumber,
                      "AUD-07 X11: input region restored when ignoresMouseEvents=NO (rects=%lld hit=%lld over=%ld)",
                      (long long)rectsRestored, (long long)hitRestored, (long)overWin.windowNumber);
            } else {
                /* Non-X11 host (Windows/Wine): verify property toggle stays coherent */
                overWin.ignoresMouseEvents = YES;
                CHECK(overWin.ignoresMouseEvents == YES, "AUD-07 non-X11: ignoresMouseEvents=YES stored");
                overWin.ignoresMouseEvents = NO;
                CHECK(overWin.ignoresMouseEvents == NO, "AUD-07 non-X11: ignoresMouseEvents=NO stored");
            }
            [overWin close];
            [underWin close];
        }

        [w close];
        if (fails == 0) {
            printf("TOOLTIPS OK\n");
            fflush(stdout);
            return 0;
        }
        printf("FAIL SUMMARY:\n");
        for (NSString *m in fail_msgs) printf("  - %s\n", m.UTF8String);
        printf("TOOLTIPS FAILED (%d)\n", fails);
        fflush(stdout);
        return 1;
    }
}
