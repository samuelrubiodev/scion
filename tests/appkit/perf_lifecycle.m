/* Regression tests for non-activating layer-backed window hide/show cycles,
 * NSViewController viewWillLayout/viewDidLayout + preferredContentSize Auto Layout,
 * and bidirectional horizontal/vertical Auto Layout window resizing.
 * Prints "PERF LIFECYCLE OK". ARC. */
#import <Cocoa/Cocoa.h>
#import <QuartzCore/CAMetalDisplayLink.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

@interface NSWindow (MWPerfTestDecl)
- (void)layoutIfNeeded;
- (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)selector;
@end

static int fails;
#define CHECK(c, ...) do { if (c) printf("  ok: " __VA_ARGS__); else { printf("  FAIL: " __VA_ARGS__); fails++; } printf("\n"); fflush(stdout); } while (0)

static NSEvent *mk_move(NSWindow *w, NSPoint p) {
    return [NSEvent mouseEventWithType:NSEventTypeMouseMoved location:p modifierFlags:0 timestamp:0
                          windowNumber:w.windowNumber context:nil eventNumber:1 clickCount:0 pressure:0.0f];
}

@interface HoverLayerCellView : NSView
@property (nonatomic) NSInteger updateLayerCalls;
@property (nonatomic) NSInteger layoutCalls;
@property (nonatomic) NSInteger mouseEnterCalls;
@property (nonatomic) NSInteger mouseExitCalls;
@property (nonatomic) NSInteger occlusionVisibleCalls;
@property (nonatomic) NSInteger occlusionHiddenCalls;
@property (nonatomic) NSInteger displayLinkTicks;
@property (nonatomic) BOOL hovered;
@property (nonatomic, strong) CADisplayLink *displayLink;
- (void)startDisplayLink;
- (void)occlusionChanged:(NSNotification *)n;
@end

@implementation HoverLayerCellView
- (instancetype)initWithFrame:(NSRect)r {
    if ((self = [super initWithFrame:r])) {
        self.wantsLayer = YES;
        NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                          options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved |
                                                                  NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                            owner:self userInfo:nil];
        [self addTrackingArea:ta];
    }
    return self;
}
- (BOOL)wantsUpdateLayer { return YES; }
- (void)layout {
    [super layout];
    _layoutCalls++;
}
- (void)updateLayer {
    _updateLayerCalls++;
    self.layer.backgroundColor = _hovered ? NSColor.selectedControlColor.CGColor : NSColor.clearColor.CGColor;
}
- (void)mouseEntered:(NSEvent *)e {
    _mouseEnterCalls++;
    _hovered = YES;
    self.needsDisplay = YES;
}
- (void)mouseExited:(NSEvent *)e {
    _mouseExitCalls++;
    _hovered = NO;
    self.needsDisplay = YES;
}
- (void)startDisplayLink {
    if (!_displayLink && self.window) {
        _displayLink = [self.window displayLinkWithTarget:self selector:@selector(onTick:)];
        [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
}
- (void)onTick:(CADisplayLink *)dl { _displayLinkTicks++; }
- (void)occlusionChanged:(NSNotification *)n {
    NSWindow *w = (NSWindow *)n.object;
    if (w.occlusionState & NSWindowOcclusionStateVisible) {
        _occlusionVisibleCalls++;
    } else {
        _occlusionHiddenCalls++;
        _hovered = NO;
        if (_displayLink) {
            [_displayLink invalidate];
            _displayLink = nil;
        }
    }
}
@end

/* Dynamic intrinsic-size view (mirrors calendar grid with high horizontal & vertical hugging) */
@interface DynamicGridView : NSView
@property (nonatomic) NSInteger sizeTier; /* 0=small(173x227), 1=medium(208x261), 2=large(236x296) */
@end
@implementation DynamicGridView
- (instancetype)initWithFrame:(NSRect)r {
    if ((self = [super initWithFrame:r])) {
        [self setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
    }
    return self;
}
- (NSSize)intrinsicContentSize {
    if (_sizeTier == 2) return NSMakeSize(236, 296);
    if (_sizeTier == 1) return NSMakeSize(208, 261);
    return NSMakeSize(173, 227);
}
- (void)applyTier:(NSInteger)tier {
    _sizeTier = tier;
    [self invalidateIntrinsicContentSize];
}
@end

/* Embedded child NSViewController setting preferredContentSize in viewDidLayout (mirrors AgendaViewController) */
@interface EmbeddedListVC : NSViewController
@property (nonatomic) CGFloat desiredHeight;
@property (nonatomic) NSInteger willLayoutCalls;
@property (nonatomic) NSInteger didLayoutCalls;
@end
@implementation EmbeddedListVC
- (void)loadView {
    NSView *v = [[NSView alloc] initWithFrame:NSZeroRect];
    NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    sv.translatesAutoresizingMaskIntoConstraints = NO;
    [v addSubview:sv];
    [NSLayoutConstraint activateConstraints:@[
        [sv.leadingAnchor constraintEqualToAnchor:v.leadingAnchor],
        [sv.trailingAnchor constraintEqualToAnchor:v.trailingAnchor],
        [sv.topAnchor constraintEqualToAnchor:v.topAnchor],
        [sv.bottomAnchor constraintEqualToAnchor:v.bottomAnchor],
    ]];
    self.view = v;
}
- (void)viewWillLayout { _willLayoutCalls++; }
- (void)viewDidLayout {
    _didLayoutCalls++;
    CGFloat h = _desiredHeight > 0 ? _desiredHeight : 0.001;
    self.preferredContentSize = NSMakeSize(NSWidth(self.view.frame), h);
}
@end

static BOOL near_sz(NSSize a, CGFloat w, CGFloat h) {
    return fabs(a.width - w) <= 2.0 && fabs(a.height - h) <= 2.0;
}

static void settle_layout(NSWindow *w) {
    for (int i = 0; i < 3; i++) {
        [w layoutIfNeeded];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];

        /* Part 1: Hide/show cycles, occlusion, tracking, CADisplayLink, and clean layout skip */
        printf("step: hide/show cycle occlusion, tracking, displayLink, and clean layout skip\n");
        {
            NSWindow *panel = [[NSWindow alloc] initWithContentRect:NSMakeRect(60, 60, 180, 140)
                                                          styleMask:NSWindowStyleMaskNonactivatingPanel
                                                            backing:NSBackingStoreBuffered defer:NO];
            panel.releasedWhenClosed = NO;
            panel.opaque = NO;
            panel.backgroundColor = [NSColor clearColor];

            HoverLayerCellView *cell = [[HoverLayerCellView alloc] initWithFrame:NSZeroRect];
            cell.translatesAutoresizingMaskIntoConstraints = NO;
            [panel.contentView addSubview:cell];

            NSView *badge = [[NSView alloc] initWithFrame:NSZeroRect];
            badge.translatesAutoresizingMaskIntoConstraints = NO;
            [cell addSubview:badge];

            [NSLayoutConstraint activateConstraints:@[
                [cell.leadingAnchor constraintEqualToAnchor:panel.contentView.leadingAnchor],
                [cell.trailingAnchor constraintEqualToAnchor:panel.contentView.trailingAnchor],
                [cell.topAnchor constraintEqualToAnchor:panel.contentView.topAnchor],
                [cell.bottomAnchor constraintEqualToAnchor:panel.contentView.bottomAnchor],
                [badge.widthAnchor constraintEqualToConstant:24],
                [badge.heightAnchor constraintEqualToConstant:24],
                [badge.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:8],
                [badge.topAnchor constraintEqualToAnchor:cell.topAnchor constant:8],
            ]];

            [[NSNotificationCenter defaultCenter] addObserver:cell
                                                     selector:@selector(occlusionChanged:)
                                                         name:NSWindowDidChangeOcclusionStateNotification
                                                       object:panel];

            NSInteger cleanHoverExtraLayouts = 0;
            BOOL allVisOk = YES;
            for (int cycle = 0; cycle < 5; cycle++) {
                [panel orderFront:nil];
                [panel layoutIfNeeded];
                [panel displayIfNeeded];
                if ((panel.occlusionState & NSWindowOcclusionStateVisible) == 0) allVisOk = NO;

                NSInteger layoutBeforeHover = cell.layoutCalls;
                [panel sendEvent:mk_move(panel, NSMakePoint(40, 40))];
                [cell startDisplayLink];
                for (int r = 0; r < 3; r++) {
                    cell.needsDisplay = YES;
                    [panel layoutIfNeeded];
                    [panel displayIfNeeded];
                }
                cleanHoverExtraLayouts += (cell.layoutCalls - layoutBeforeHover);

                [panel orderOut:nil];
                if (panel.occlusionState != 0) allVisOk = NO;
            }

            NSInteger ticksAfterHide = cell.displayLinkTicks;
            [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.06]];
            NSInteger ticksLater = cell.displayLinkTicks;

            CHECK(allVisOk && cell.occlusionVisibleCalls == 5 && cell.occlusionHiddenCalls == 5,
                  "occlusion state and notification fire on every show/hide cycle (vis=%ld hid=%ld)",
                  (long)cell.occlusionVisibleCalls, (long)cell.occlusionHiddenCalls);
            CHECK(cell.mouseEnterCalls == 5 && cell.mouseExitCalls == 5 && !cell.hovered,
                  "non-activating hide always delivers mouseExited: and clears hover (in=%ld out=%ld)",
                  (long)cell.mouseEnterCalls, (long)cell.mouseExitCalls);
            CHECK(cell.displayLink == nil && ticksLater == ticksAfterHide,
                  "CADisplayLink invalidates on hide and stops ticking (ticks=%ld->%ld)",
                  (long)ticksAfterHide, (long)ticksLater);
            CHECK(cleanHoverExtraLayouts == 0,
                  "clean hover/display redraws skip redundant Auto Layout solves (extra=%ld)",
                  (long)cleanHoverExtraLayouts);
            CHECK(cell.updateLayerCalls > 0 && cell.updateLayerCalls <= 25,
                  "updateLayer calls remain bounded across 5 hide/show cycles (calls=%ld)",
                  (long)cell.updateLayerCalls);

            [panel orderFront:nil];
            [panel layoutIfNeeded];
            NSInteger layoutBeforeHideToggle = cell.layoutCalls;
            badge.hidden = YES;
            [panel layoutIfNeeded];
            CHECK(cell.layoutCalls > layoutBeforeHideToggle,
                  "toggling subview hidden marks superview for layout (%ld->%ld)",
                  (long)layoutBeforeHideToggle, (long)cell.layoutCalls);

            [[NSNotificationCenter defaultCenter] removeObserver:cell];
            [panel close];
        }

        /* Part 2: Bidirectional horizontal & vertical resizing with embedded NSViewController preferredContentSize */
        printf("step: bidirectional horizontal and vertical Auto Layout resize\n");
        {
            NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(80, 80, 177, 255)
                                                      styleMask:NSWindowStyleMaskNonactivatingPanel
                                                        backing:NSBackingStoreBuffered defer:NO];
            w.releasedWhenClosed = NO;

            NSView *root = w.contentView;
            DynamicGridView *grid = [[DynamicGridView alloc] initWithFrame:NSZeroRect];
            grid.translatesAutoresizingMaskIntoConstraints = NO;
            NSView *bar = [[NSView alloc] initWithFrame:NSZeroRect];
            bar.translatesAutoresizingMaskIntoConstraints = NO;
            EmbeddedListVC *listVC = [EmbeddedListVC new];
            listVC.desiredHeight = 0;
            NSView *listView = listVC.view;
            listView.translatesAutoresizingMaskIntoConstraints = NO;

            [root addSubview:grid];
            [root addSubview:bar];
            [root addSubview:listView];

            /* H:|-2-[grid]-2-|, H:|[list]|, V:|[grid]-6-[bar(22)]-1-[list]-(-1)-| -> +4 width, +28 height */
            [NSLayoutConstraint activateConstraints:@[
                [grid.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:2],
                [grid.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-2],
                [listView.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
                [listView.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
                [bar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
                [bar.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
                [bar.heightAnchor constraintEqualToConstant:22],
                [grid.topAnchor constraintEqualToAnchor:root.topAnchor],
                [bar.topAnchor constraintEqualToAnchor:grid.bottomAnchor constant:6],
                [listView.topAnchor constraintEqualToAnchor:bar.bottomAnchor constant:1],
                [listView.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:1],
            ]];

            [w orderFront:nil];
            settle_layout(w);

            NSSize s0 = [w contentRectForFrameRect:w.frame].size;
            CHECK(near_sz(s0, 177, 255) && near_sz(root.frame.size, 177, 255) && listVC.didLayoutCalls > 0,
                  "initial small size is 177x255 and child VC viewDidLayout ran (win=%.0fx%.0f content=%.0fx%.0f didLayout=%ld)",
                  s0.width, s0.height, root.frame.size.width, root.frame.size.height, (long)listVC.didLayoutCalls);

            /* Sequence while visible: small -> medium -> large -> medium -> small */
            [grid applyTier:1];
            settle_layout(w);
            NSSize sMed1 = [w contentRectForFrameRect:w.frame].size;

            [grid applyTier:2];
            settle_layout(w);
            NSSize sLarge = [w contentRectForFrameRect:w.frame].size;

            [grid applyTier:1];
            settle_layout(w);
            NSSize sMed2 = [w contentRectForFrameRect:w.frame].size;

            [grid applyTier:0];
            settle_layout(w);
            NSSize sSmall2 = [w contentRectForFrameRect:w.frame].size;

            CHECK(near_sz(sMed1, 212, 289) && near_sz(sLarge, 240, 324) &&
                  near_sz(sMed2, 212, 289) && near_sz(sSmall2, 177, 255) &&
                  near_sz(root.frame.size, 177, 255),
                  "visible small->med->large->med->small restores both width and height (m1=%.0fx%.0f l=%.0fx%.0f m2=%.0fx%.0f s2=%.0fx%.0f)",
                  sMed1.width, sMed1.height, sLarge.width, sLarge.height,
                  sMed2.width, sMed2.height, sSmall2.width, sSmall2.height);

            /* Size changes while hidden, then reopened */
            [w orderOut:nil];
            [grid applyTier:2];
            [w orderFront:nil];
            settle_layout(w);
            NSSize sHidLarge = [w contentRectForFrameRect:w.frame].size;

            [w orderOut:nil];
            [grid applyTier:0];
            [w orderFront:nil];
            settle_layout(w);
            NSSize sHidSmall = [w contentRectForFrameRect:w.frame].size;

            CHECK(near_sz(sHidLarge, 240, 324) && near_sz(sHidSmall, 177, 255),
                  "hidden resize->reopen updates both width and height (large=%.0fx%.0f small=%.0fx%.0f)",
                  sHidLarge.width, sHidLarge.height, sHidSmall.width, sHidSmall.height);

            /* Embedded list grows to 60pt then shrinks back to 0.001pt */
            listVC.desiredHeight = 60;
            listView.needsLayout = YES;
            settle_layout(w);
            NSSize sWithList = [w contentRectForFrameRect:w.frame].size;

            listVC.desiredHeight = 0;
            listView.needsLayout = YES;
            settle_layout(w);
            NSSize sNoList = [w contentRectForFrameRect:w.frame].size;

            CHECK(near_sz(sWithList, 177, 315) && near_sz(sNoList, 177, 255),
                  "embedded child VC preferredContentSize grows and shrinks window vertically (list=%.0fx%.0f empty=%.0fx%.0f)",
                  sWithList.width, sWithList.height, sNoList.width, sNoList.height);

            /* 10 repeated full cycles: verify zero cumulative drift in width or height */
            for (int c = 0; c < 10; c++) {
                [grid applyTier:2];
                settle_layout(w);
                [grid applyTier:1];
                settle_layout(w);
                [grid applyTier:0];
                settle_layout(w);
            }
            NSSize sAfter10 = [w contentRectForFrameRect:w.frame].size;
            CHECK(near_sz(sAfter10, 177, 255) && near_sz(root.frame.size, 177, 255),
                  "10 repeated resize cycles produce zero cumulative growth (final=%.0fx%.0f)",
                  sAfter10.width, sAfter10.height);

            [w close];
        }

        /* Part 3: Resizable window preserves manual user size */
        printf("step: resizable window preserves manual size\n");
        {
            NSWindow *rw = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 420, 340)
                                                       styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                         backing:NSBackingStoreBuffered defer:NO];
            rw.releasedWhenClosed = NO;

            NSView *box = [[NSView alloc] initWithFrame:NSZeroRect];
            box.translatesAutoresizingMaskIntoConstraints = NO;
            [rw.contentView addSubview:box];
            [NSLayoutConstraint activateConstraints:@[
                [box.leadingAnchor constraintEqualToAnchor:rw.contentView.leadingAnchor constant:12],
                [box.trailingAnchor constraintEqualToAnchor:rw.contentView.trailingAnchor constant:-12],
                [box.topAnchor constraintEqualToAnchor:rw.contentView.topAnchor constant:12],
                [box.bottomAnchor constraintEqualToAnchor:rw.contentView.bottomAnchor constant:-12],
                [box.widthAnchor constraintGreaterThanOrEqualToConstant:120],
                [box.heightAnchor constraintGreaterThanOrEqualToConstant:80],
            ]];

            [rw orderFront:nil];
            settle_layout(rw);
            NSSize rsz = [rw contentRectForFrameRect:rw.frame].size;
            CHECK(near_sz(rsz, 420, 340),
                  "manually sized resizable window keeps its 420x340 size (actual=%.0fx%.0f)",
                  rsz.width, rsz.height);
            [rw close];
        }

        printf(fails ? "PERF LIFECYCLE FAIL (%d)\n" : "PERF LIFECYCLE OK\n", fails);
    }
    return fails != 0;
}
