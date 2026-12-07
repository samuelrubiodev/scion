/* Regression tests for non-activating layer-backed window hide/show cycles,
 * NSViewController viewWillLayout/viewDidLayout + preferredContentSize Auto Layout,
 * bidirectional horizontal/vertical Auto Layout window resizing, and
 * NSTrackingArea geometry updates / cell hover tracking without redundant redraws.
 * Prints "PERF LIFECYCLE OK". ARC. */
#import <Cocoa/Cocoa.h>
#import <QuartzCore/CAMetalDisplayLink.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

@interface NSWindow (MWPerfTestDecl)
@property BOOL viewsNeedDisplay;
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

/* Zero-rect-initialized subview grid + parent tracking view (mirrors Itsycal 0.15.15 MoCalendar + MoCalGrid) */
@interface ZeroRectGridView : NSView
@property (nonatomic) CGFloat cellSize;
@property (nonatomic) NSInteger cols, rows;
@end
@implementation ZeroRectGridView
- (instancetype)init {
    if ((self = [super initWithFrame:NSZeroRect])) {
        _cellSize = 23.0;
        _cols = 7;
        _rows = 6;
        [self setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
    }
    return self;
}
- (NSSize)intrinsicContentSize {
    return NSMakeSize(_cellSize * _cols + 12.0, _cellSize * _rows + 12.0);
}
- (NSRect)cellsRect {
    return NSInsetRect(self.bounds, 6.0, 6.0);
}
- (NSInteger)cellIndexAtPoint:(NSPoint)p {
    NSInteger col = (NSInteger)floor((p.x - 6.0) / _cellSize);
    NSInteger row = (NSInteger)floor((p.y - 6.0) / _cellSize);
    if (col < 0 || row < 0 || col >= _cols || row >= _rows) return -1;
    return row * _cols + col;
}
@end

@interface TrackingCalendarView : NSView
@property (nonatomic, strong) ZeroRectGridView *grid;
@property (nonatomic) NSInteger hoveredIndex;
@property (nonatomic) NSInteger updateTrackingCalls;
@property (nonatomic) NSInteger layoutCalls;
@property (nonatomic) NSInteger hoverInvalidations;
@property (nonatomic) NSInteger mouseMovedCalls;
@property (nonatomic) NSInteger mouseExitCalls;
@property (nonatomic) NSRect lastTrackingRect;
@end
@implementation TrackingCalendarView
- (instancetype)init {
    if ((self = [super initWithFrame:NSZeroRect])) {
        _hoveredIndex = -1;
        _grid = [[ZeroRectGridView alloc] init];
        _grid.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_grid];
        [NSLayoutConstraint activateConstraints:@[
            [_grid.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:2],
            [_grid.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-2],
            [_grid.topAnchor constraintEqualToAnchor:self.topAnchor constant:20],
            [_grid.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-6],
        ]];
    }
    return self;
}
- (void)layout {
    [super layout];
    _layoutCalls++;
}
- (void)updateTrackingAreas {
    _updateTrackingCalls++;
    for (NSTrackingArea *a in [self.trackingAreas copy]) {
        [self removeTrackingArea:a];
    }
    NSRect cellsRect = [self convertRect:[_grid cellsRect] fromView:_grid];
    _lastTrackingRect = cellsRect;
    NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:cellsRect
                                                      options:(NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways)
                                                        owner:self userInfo:@{@"area": @"grid"}];
    [self addTrackingArea:ta];
    [super updateTrackingAreas];
}
- (void)mouseMoved:(NSEvent *)e {
    _mouseMovedCalls++;
    NSPoint p = [_grid convertPoint:e.locationInWindow fromView:nil];
    NSInteger idx = [_grid cellIndexAtPoint:p];
    if (idx >= 0 && idx != _hoveredIndex) {
        _hoveredIndex = idx;
        _hoverInvalidations++;
        [self setNeedsDisplay:YES];
    }
}
- (void)mouseExited:(NSEvent *)e {
    _mouseExitCalls++;
    if (_hoveredIndex != -1) {
        _hoveredIndex = -1;
        _hoverInvalidations++;
        [self setNeedsDisplay:YES];
    }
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


/* ---- AUD-02: Reentrant & mutating NSTrackingArea test views ---- */
@interface MutatingTrackingView : NSView
@property (nonatomic, copy) void (^onEnter)(MutatingTrackingView *v, NSEvent *e);
@property (nonatomic, copy) void (^onMove)(MutatingTrackingView *v, NSEvent *e);
@property (nonatomic, copy) void (^onExit)(MutatingTrackingView *v, NSEvent *e);
@property (nonatomic) NSInteger enters, moves, exits;
@end
@implementation MutatingTrackingView
- (void)mouseEntered:(NSEvent *)e { _enters++; if (_onEnter) _onEnter(self, e); }
- (void)mouseMoved:(NSEvent *)e { _moves++; if (_onMove) _onMove(self, e); }
- (void)mouseExited:(NSEvent *)e { _exits++; if (_onExit) _onExit(self, e); }
@end

@interface _AUD13CloseDelegate : NSObject <NSWindowDelegate>
@property (nonatomic) NSInteger willCloseCalls;
@property (nonatomic) BOOL reenterClose;
@property (nonatomic) BOOL wasVisibleDuringCallback;
@end
@implementation _AUD13CloseDelegate
- (void)windowWillClose:(NSNotification *)n {
    _willCloseCalls++;
    NSWindow *w = (NSWindow *)n.object;
    _wasVisibleDuringCallback = w.isVisible;
    if (_reenterClose) {
        [w close]; /* reentrant close must be a no-op, never double-notifying */
    }
}
@end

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

        /* Part 4: NSTrackingArea geometry updates from NSZeroRect, cell hover, same-cell no-op, hide/reopen, resize */
        printf("step: NSTrackingArea post-layout updates, cell hover, and zero redundant redraws\n");
        {
            NSWindow *tw = [[NSWindow alloc] initWithContentRect:NSMakeRect(90, 90, 1, 1)
                                                       styleMask:NSWindowStyleMaskNonactivatingPanel
                                                         backing:NSBackingStoreBuffered defer:NO];
            tw.releasedWhenClosed = NO;
            tw.acceptsMouseMovedEvents = NO;

            TrackingCalendarView *cal = [[TrackingCalendarView alloc] init];
            cal.translatesAutoresizingMaskIntoConstraints = NO;
            [tw.contentView addSubview:cal];
            [NSLayoutConstraint activateConstraints:@[
                [cal.leadingAnchor constraintEqualToAnchor:tw.contentView.leadingAnchor],
                [cal.trailingAnchor constraintEqualToAnchor:tw.contentView.trailingAnchor],
                [cal.topAnchor constraintEqualToAnchor:tw.contentView.topAnchor],
                [cal.bottomAnchor constraintEqualToAnchor:tw.contentView.bottomAnchor],
            ]];

            /* Before layout: _mwSetWindow called updateTrackingAreas with NSZeroRect (not the real 161x138 cellsRect) */
            CHECK(!near_sz(cal.lastTrackingRect.size, 161, 138) && cal.lastTrackingRect.size.width < 20,
                  "tracking area created before initial layout has stale pre-layout rect (%.0fx%.0f)",
                  cal.lastTrackingRect.size.width, cal.lastTrackingRect.size.height);

            [tw orderFront:nil];
            settle_layout(tw);
            [tw displayIfNeeded];

            /* After layout: updateTrackingAreas ran automatically with real post-layout cellsRect (161x138) */
            CHECK(near_sz(cal.lastTrackingRect.size, 161, 138),
                  "updateTrackingAreas updates automatically after initial Auto Layout (%.0fx%.0f)",
                  cal.lastTrackingRect.size.width, cal.lastTrackingRect.size.height);

            /* Hover into cell (0,0), then move 10 times inside the SAME cell -> 0 extra tracking updates/layouts/invalidations */
            NSPoint cell0Pt = [cal.grid convertPoint:NSMakePoint(16, 16) toView:nil];
            [tw sendEvent:mk_move(tw, cell0Pt)];
            [tw displayIfNeeded];
            NSInteger updAfterEnter = cal.updateTrackingCalls;
            NSInteger layAfterEnter = cal.layoutCalls;
            NSInteger invAfterEnter = cal.hoverInvalidations;
            BOOL firstHovered = (cal.hoveredIndex == 0);

            for (int k = 1; k <= 10; k++) {
                NSPoint sameCell = [cal.grid convertPoint:NSMakePoint(10 + (k % 10), 10 + (k % 10)) toView:nil];
                [tw sendEvent:mk_move(tw, sameCell)];
                [tw layoutIfNeeded];
                [tw displayIfNeeded];
            }
            CHECK(firstHovered && cal.hoveredIndex == 0 &&
                  cal.updateTrackingCalls == updAfterEnter &&
                  cal.layoutCalls == layAfterEnter &&
                  cal.hoverInvalidations == invAfterEnter,
                  "moving 10x inside same cell triggers 0 extra tracking/layout/redraw invalidations (idx=%ld upd=%ld->%ld lay=%ld->%ld inv=%ld->%ld)",
                  (long)cal.hoveredIndex, (long)updAfterEnter, (long)cal.updateTrackingCalls,
                  (long)layAfterEnter, (long)cal.layoutCalls, (long)invAfterEnter, (long)cal.hoverInvalidations);

            /* Move to a different cell (col 2, row 1 -> index 9) */
            NSPoint cell9Pt = [cal.grid convertPoint:NSMakePoint(6 + 2 * 23 + 10, 6 + 1 * 23 + 10) toView:nil];
            [tw sendEvent:mk_move(tw, cell9Pt)];
            CHECK(cal.hoveredIndex == 9 && cal.hoverInvalidations == invAfterEnter + 1,
                  "moving to another cell updates hovered cell once (idx=%ld inv=%ld)",
                  (long)cal.hoveredIndex, (long)cal.hoverInvalidations);

            /* Leave calendar tracking area (move into top header outside cellsRect) -> mouseExited clears hover */
            NSPoint headerPt = [cal convertPoint:NSMakePoint(20, cal.bounds.size.height - 4) toView:nil];
            [tw sendEvent:mk_move(tw, headerPt)];
            CHECK(cal.hoveredIndex == -1 && cal.mouseExitCalls >= 1,
                  "leaving tracking area fires mouseExited: and clears hover (idx=%ld exits=%ld)",
                  (long)cal.hoveredIndex, (long)cal.mouseExitCalls);

            /* Re-enter cell, hide window, reopen window -> hide clears hover, reopen highlights again */
            [tw sendEvent:mk_move(tw, cell0Pt)];
            BOOL enteredBeforeHide = (cal.hoveredIndex == 0);
            [tw orderOut:nil];
            BOOL clearedOnHide = (cal.hoveredIndex == -1);
            [tw orderFront:nil];
            [tw sendEvent:mk_move(tw, cell9Pt)];
            CHECK(enteredBeforeHide && clearedOnHide && cal.hoveredIndex == 9,
                  "hide clears hover and reopen restores cell hover tracking (idx=%ld)", (long)cal.hoveredIndex);

            /* Resize calendar to Large (cellSize=32 -> cellsRect=224x192): hover far cell (col 6, row 5 -> idx 41) */
            cal.grid.cellSize = 32.0;
            [cal.grid invalidateIntrinsicContentSize];
            settle_layout(tw);
            NSPoint farCellPt = [cal.grid convertPoint:NSMakePoint(6 + 6 * 32 + 12, 6 + 5 * 32 + 12) toView:nil];
            [tw sendEvent:mk_move(tw, farCellPt)];
            CHECK(near_sz(cal.lastTrackingRect.size, 224, 192) && cal.hoveredIndex == 41,
                  "after resize to Large, tracking area expands and far corner cell hovers (rect=%.0fx%.0f idx=%ld)",
                  cal.lastTrackingRect.size.width, cal.lastTrackingRect.size.height, (long)cal.hoveredIndex);

            /* Resize back to Small (cellSize=23 -> cellsRect=161x138): hover still works cleanly */
            cal.grid.cellSize = 23.0;
            [cal.grid invalidateIntrinsicContentSize];
            settle_layout(tw);
            NSPoint smallCellPt = [cal.grid convertPoint:NSMakePoint(6 + 1 * 23 + 10, 6 + 2 * 23 + 10) toView:nil];
            [tw sendEvent:mk_move(tw, smallCellPt)];
            CHECK(near_sz(cal.lastTrackingRect.size, 161, 138) && cal.hoveredIndex == 15,
                  "after shrink back to Small, tracking area shrinks and cell hover works (rect=%.0fx%.0f idx=%ld)",
                  cal.lastTrackingRect.size.width, cal.lastTrackingRect.size.height, (long)cal.hoveredIndex);

            [tw close];
        }

        /* ---- AUD-02: Tracking area callback mutation, reentrancy, deep tree, >128 areas ---- */
        {
            NSWindow *rw = [[NSWindow alloc] initWithContentRect:NSMakeRect(40, 40, 200, 200)
                                                       styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                         backing:NSBackingStoreBuffered defer:NO];
            rw.releasedWhenClosed = NO;
            [rw orderFront:nil];

            /* 1. Callback removes its own tracking area: must not fire mouseMoved/mouseExited or UAF */
            MutatingTrackingView *selfRem = [[MutatingTrackingView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
            NSTrackingArea *selfTA = [[NSTrackingArea alloc] initWithRect:selfRem.bounds
                                                                  options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveAlways
                                                                    owner:selfRem userInfo:nil];
            [selfRem addTrackingArea:selfTA];
            __weak NSTrackingArea *weakSelfTA = selfTA;
            selfRem.onEnter = ^(MutatingTrackingView *v, NSEvent *ev) {
                (void)ev;
                NSTrackingArea *ta = weakSelfTA;
                if (ta) [v removeTrackingArea:ta];
            };
            [rw.contentView addSubview:selfRem];
            selfTA = nil; /* owned only by selfRem._areas */

            @autoreleasepool {
                [rw sendEvent:mk_move(rw, NSMakePoint(50, 50))];
                [rw sendEvent:mk_move(rw, NSMakePoint(150, 150))];
                [rw orderOut:nil];
            }
            CHECK(selfRem.enters == 1 && selfRem.moves == 0 && selfRem.exits == 0 && weakSelfTA == nil,
                  "self-removing tracking area does not fire move/exit or leak (en=%ld mv=%ld ex=%ld alive=%d)",
                  (long)selfRem.enters, (long)selfRem.moves, (long)selfRem.exits, weakSelfTA != nil);
            [selfRem removeFromSuperview];
            [rw orderFront:nil];

            /* 2. Callback removes & destroys sibling view + adds a new tracking area + mutates geometry */
            MutatingTrackingView *vA = [[MutatingTrackingView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
            MutatingTrackingView *vB = [[MutatingTrackingView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
            NSTrackingArea *taA = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                               options:NSTrackingMouseEnteredAndExited | NSTrackingInVisibleRect | NSTrackingActiveAlways
                                                                 owner:vA userInfo:nil];
            NSTrackingArea *taB = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                               options:NSTrackingMouseEnteredAndExited | NSTrackingInVisibleRect | NSTrackingActiveAlways
                                                                 owner:vB userInfo:nil];
            [vA addTrackingArea:taA];
            [vB addTrackingArea:taB];
            [rw.contentView addSubview:vA];
            [rw.contentView addSubview:vB];
            __weak MutatingTrackingView *weakB = vB;
            vA.onEnter = ^(MutatingTrackingView *v, NSEvent *ev) {
                (void)ev;
                MutatingTrackingView *b = weakB;
                if (b) [b removeFromSuperview];
                /* Add a new tracking area & mutate geometry during callback */
                NSTrackingArea *extra = [[NSTrackingArea alloc] initWithRect:NSMakeRect(0, 0, 10, 10)
                                                                     options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways
                                                                       owner:v userInfo:nil];
                [v addTrackingArea:extra];
                v.frame = NSMakeRect(0, 0, 120, 120);
            };
            vB = nil;
            taB = nil;
            @autoreleasepool {
                [rw sendEvent:mk_move(rw, NSMakePoint(50, 50))];
            }
            CHECK(vA.enters == 1 && weakB == nil && [vA.trackingAreas count] == 2,
                  "callback destroying sibling + adding area + changing frame is safe (en=%ld weakB=%d areas=%lu)",
                  (long)vA.enters, weakB != nil, (unsigned long)[vA.trackingAreas count]);
            [vA removeFromSuperview];

            /* 3. Callback hides window + reentrant mouseMoved */
            MutatingTrackingView *vHide = [[MutatingTrackingView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
            NSTrackingArea *taHide = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                                  options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingInVisibleRect | NSTrackingActiveAlways
                                                                    owner:vHide userInfo:nil];
            [vHide addTrackingArea:taHide];
            [rw.contentView addSubview:vHide];
            __block BOOL didReenter = NO;
            vHide.onEnter = ^(MutatingTrackingView *v, NSEvent *ev) {
                (void)ev;
                if (!didReenter) {
                    didReenter = YES;
                    [v.window sendEvent:mk_move(v.window, NSMakePoint(180, 180))]; /* reentrant move outside */
                    [v.window orderOut:nil]; /* hide window inside callback */
                }
            };
            [rw sendEvent:mk_move(rw, NSMakePoint(50, 50))];
            CHECK(vHide.enters == 1 && vHide.exits == 1 && vHide.moves == 0,
                  "reentrant move + orderOut inside mouseEntered: delivers single exit, no stale move (en=%ld ex=%ld mv=%ld)",
                  (long)vHide.enters, (long)vHide.exits, (long)vHide.moves);
            [vHide removeFromSuperview];
            [rw orderFront:nil];

            /* 4. Deep hierarchy (>64 levels) and >128 tracking areas (exceeds both stack buffers) */
            NSView *cur = rw.contentView;
            for (int d = 0; d < 72; d++) {
                NSView *child = [[NSView alloc] initWithFrame:cur.bounds];
                [cur addSubview:child];
                cur = child;
            }
            NSMutableArray *manyViews = [NSMutableArray array];
            for (int k = 0; k < 150; k++) {
                MutatingTrackingView *mv = [[MutatingTrackingView alloc] initWithFrame:NSMakeRect(0, 0, 80, 80)];
                NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                                  options:NSTrackingMouseEnteredAndExited | NSTrackingInVisibleRect | NSTrackingActiveAlways
                                                                    owner:mv userInfo:nil];
                [mv addTrackingArea:ta];
                [cur addSubview:mv];
                [manyViews addObject:mv];
            }
            [rw sendEvent:mk_move(rw, NSMakePoint(40, 40))];
            NSInteger enteredCount = 0;
            for (MutatingTrackingView *mv in manyViews) if (mv.enters == 1) enteredCount++;
            [rw sendEvent:mk_move(rw, NSMakePoint(150, 150))];
            NSInteger exitedCount = 0;
            for (MutatingTrackingView *mv in manyViews) if (mv.exits == 1) exitedCount++;
            CHECK(enteredCount == 150 && exitedCount == 150,
                  "deep hierarchy (72) + 150 tracking areas (>128 stack buf) enter/exit cleanly (%ld/%ld)",
                  (long)enteredCount, (long)exitedCount);

            [rw close];
        }

        /* ---- AUD-13: NSWindow close lifecycle (delegate single call, reentrant close, reuse) ---- */
        {
            NSWindow *cw = [[NSWindow alloc] initWithContentRect:NSMakeRect(50, 50, 180, 120)
                                                       styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                         backing:NSBackingStoreBuffered defer:NO];
            cw.releasedWhenClosed = NO;
            _AUD13CloseDelegate *cdel = [[_AUD13CloseDelegate alloc] init];
            cdel.reenterClose = YES;
            cw.delegate = cdel;
            __block NSInteger noteCount = 0;
            id obsTok = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowWillCloseNotification
                                                                          object:cw
                                                                           queue:nil
                                                                      usingBlock:^(NSNotification *n) { (void)n; noteCount++; }];
            [cw makeKeyAndOrderFront:nil];
            [cw close];
            [cw close]; /* duplicate close must be a no-op */
            CHECK(cdel.willCloseCalls == 1 && noteCount == 1 && cdel.wasVisibleDuringCallback && !cw.isVisible,
                  "AUD-13: reentrant & duplicate close notifies delegate and observers exactly once (del=%ld note=%ld visDuring=%d visAfter=%d)",
                  (long)cdel.willCloseCalls, (long)noteCount, cdel.wasVisibleDuringCallback, cw.isVisible);

            /* Reusable window: reopen and close again fires exactly once more */
            [cw makeKeyAndOrderFront:nil];
            [cw close];
            CHECK(cdel.willCloseCalls == 2 && noteCount == 2 && !cw.isVisible,
                  "AUD-13: reopened reusable window fires close notification once on second close (del=%ld note=%ld)",
                  (long)cdel.willCloseCalls, (long)noteCount);

            [[NSNotificationCenter defaultCenter] removeObserver:obsTok];
            cw.delegate = nil;
        }

        printf(fails ? "PERF LIFECYCLE FAIL (%d)\n" : "PERF LIFECYCLE OK\n", fails);
    }
    return fails != 0;
}
