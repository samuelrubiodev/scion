/* Regression tests for non-activating layer-backed window hide/show cycles:
 * NSWindowDidChangeOcclusionStateNotification, NSTrackingArea mouseExited: on non-key hide,
 * CADisplayLink cleanup on hide, clean layoutSubtreeIfNeeded skip, and setHidden: relayout.
 * Prints "PERF LIFECYCLE OK". ARC. */
#import <Cocoa/Cocoa.h>
#import <QuartzCore/CAMetalDisplayLink.h>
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

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];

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

        /* Verify setHidden: still triggers superview layout when visibility actually changes */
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
        printf(fails ? "PERF LIFECYCLE FAIL (%d)\n" : "PERF LIFECYCLE OK\n", fails);
    }
    return fails != 0;
}
