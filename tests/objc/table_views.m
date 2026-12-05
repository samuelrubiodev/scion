/* table_views.m: view-based NSTableView (cell views from the delegate, row views, group rows, reuse, selection) */
#import <AppKit/AppKit.h>
#include <math.h>
@interface NSScrollView (MWScrollerStyleTest)
@property NSScrollerStyle scrollerStyle;
@property NSScrollerKnobStyle scrollerKnobStyle;
+ (NSSize)frameSizeForContentSize:(NSSize)s horizontalScrollerClass:(Class)hc verticalScrollerClass:(Class)vc borderType:(NSBorderType)b controlSize:(NSControlSize)cs scrollerStyle:(NSScrollerStyle)st;
+ (NSSize)contentSizeForFrameSize:(NSSize)s horizontalScrollerClass:(Class)hc verticalScrollerClass:(Class)vc borderType:(NSBorderType)b controlSize:(NSControlSize)cs scrollerStyle:(NSScrollerStyle)st;
@end
@interface NSView (MWAccessibilityTest)
@property(copy) NSString *accessibilityRole;
@property(assign) id accessibilityTitleUIElement;
- (BOOL)isAccessibilitySelectorAllowed:(SEL)selector;
@end
@interface NSCell (MWAccessibilityTest)
@property(copy) NSString *accessibilityLabel;
@property(assign) id accessibilityTitleUIElement;
@property(getter=isAccessibilityElement) BOOL accessibilityElement;
- (BOOL)isAccessibilitySelectorAllowed:(SEL)selector;
@end
static int fails;
#define CHECK(c) do { if (!(c)) { printf("FAIL %s (line %d)\n", #c, __LINE__); fails++; } } while (0)
@interface TestScrollEvent : NSEvent { @public NSPoint loc; CGFloat dx, dy; BOOL precise; } @end
@implementation TestScrollEvent
- (NSEventType)type { return NSEventTypeScrollWheel; }
- (NSPoint)locationInWindow { return loc; }
- (BOOL)hasPreciseScrollingDeltas { return precise; }
- (CGFloat)scrollingDeltaX { return dx; }
- (CGFloat)scrollingDeltaY { return dy; }
@end
@interface CountingScrollView : NSScrollView { @public int scrollCalls; } @end
@implementation CountingScrollView
- (void)scrollWheel:(NSEvent *)e { scrollCalls++; [super scrollWheel:e]; }
@end
@interface CountingHostView : NSView { @public int scrollCalls; } @end
@implementation CountingHostView
- (void)scrollWheel:(NSEvent *)e { scrollCalls++; [super scrollWheel:e]; }
@end
static TestScrollEvent *make_scroll_event(NSPoint loc, CGFloat dx, CGFloat dy, BOOL precise) {
    TestScrollEvent *e = [[[TestScrollEvent alloc] init] autorelease];
    e->loc = loc; e->dx = dx; e->dy = dy; e->precise = precise;
    return e;
}
@interface Row : NSTableRowView @end
@implementation Row @end
@interface Dat : NSObject <NSTableViewDataSource, NSTableViewDelegate> { @public NSArray *items; int made, rows; } @end
@implementation Dat
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { return (NSInteger)items.count; }
- (BOOL)tableView:(NSTableView *)t isGroupRow:(NSInteger)r { return [items[(NSUInteger)r] hasPrefix:@"#"]; }
- (CGFloat)tableView:(NSTableView *)t heightOfRow:(NSInteger)r { return [self tableView:t isGroupRow:r] ? 18 : 24; }
- (NSTableRowView *)tableView:(NSTableView *)t rowViewForRow:(NSInteger)r {
    Row *f = [t makeViewWithIdentifier:@"row" owner:self];
    if (!f) { f = [[[Row alloc] initWithFrame:NSZeroRect] autorelease]; f.identifier = @"row"; rows++; }
    return f;
}
- (NSView *)tableView:(NSTableView *)t viewForTableColumn:(NSTableColumn *)c row:(NSInteger)r {
    NSTableCellView *v = [t makeViewWithIdentifier:@"cell" owner:self];
    if (!v) {
        v = [[[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)] autorelease];
        v.identifier = @"cell";
        NSTextField *f = [NSTextField labelWithString:@""];
        [v addSubview:f]; v.textField = f;
        made++;
    }
    v.textField.stringValue = items[(NSUInteger)r];
    return v;
}
@end
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 300, 200) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
        NSTableView *t = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
        NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"c"]; col.width = 280;
        [t addTableColumn:col];
        Dat *d = [[Dat alloc] init];
        d->items = @[@"# Today", @"Dinner", @"Movie", @"# Tomorrow", @"Gym"];
        t.dataSource = d; t.delegate = d;
        sv.documentView = t;
        [w.contentView addSubview:sv];
        [t reloadData];
        CHECK(d->made == 5 && d->rows == 5);
        NSTableCellView *c2 = [t viewAtColumn:0 row:2 makeIfNecessary:NO];
        CHECK([c2.textField.stringValue isEqualToString:@"Movie"]);
        CHECK([t rowForView:c2.textField] == 2);
        CHECK([t columnForView:c2] == 0);
        CHECK([[t rowViewAtRow:0 makeIfNecessary:NO] isGroupRowStyle] && ![[t rowViewAtRow:1 makeIfNecessary:NO] isGroupRowStyle]);
        CHECK(((NSView *)[t rowViewAtRow:3 makeIfNecessary:NO]).frame.origin.y == 18 + 24 + 24 + 3 * t.intercellSpacing.height);
        [t selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
        CHECK([[t rowViewAtRow:2 makeIfNecessary:NO] isSelected] && ![[t rowViewAtRow:1 makeIfNecessary:NO] isSelected]);
        CHECK([[t rowViewAtRow:1 makeIfNecessary:NO] isNextRowSelected]);
        d->items = @[@"One", @"Two"];
        [t reloadData];
        CHECK(d->made == 5 && d->rows == 5);   /* reused */
        CHECK([[[t viewAtColumn:0 row:1 makeIfNecessary:NO] textField].stringValue isEqualToString:@"Two"]);
        __block int n = 0; [t enumerateAvailableRowViewsUsingBlock:^(id rv, NSInteger r) { n++; }];
        CHECK(n == 2 && [t rowViewAtRow:2 makeIfNecessary:NO] == nil);

        /* NSScrollView / NSScroller style, propagation, tiling, knobStyle, and reflection */
        CHECK([NSScroller preferredScrollerStyle] == NSScrollerStyleLegacy);
        NSScrollView *psv = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 200, 170)];
        CHECK(psv.scrollerStyle == NSScrollerStyleLegacy);
        CHECK(psv.scrollerKnobStyle == NSScrollerKnobStyleDefault);
        psv.borderType = NSLineBorder;
        psv.hasVerticalScroller = YES;
        psv.hasHorizontalScroller = YES;
        CHECK(psv.verticalScroller != nil && psv.horizontalScroller != nil);
        CHECK(psv.verticalScroller.scrollerStyle == NSScrollerStyleLegacy);
        CHECK(psv.horizontalScroller.scrollerStyle == NSScrollerStyleLegacy);
        CHECK(psv.verticalScroller.knobStyle == NSScrollerKnobStyleDefault);
        /* Legacy style reserves 15pt for each scroller inside the 1pt border */
        CHECK(fabs(psv.contentSize.width - (200 - 2 - 15)) < 0.5);
        CHECK(fabs(psv.contentSize.height - (170 - 2 - 15)) < 0.5);
        CHECK(fabs(psv.verticalScroller.frame.size.width - 15) < 0.5);
        CHECK(fabs(psv.horizontalScroller.frame.size.height - 15) < 0.5);

        /* Switching to overlay propagates to scrollers, expands contentSize, and invalidates display */
        psv.needsDisplay = NO;
        psv.verticalScroller.needsDisplay = NO;
        psv.scrollerStyle = NSScrollerStyleOverlay;
        CHECK(psv.scrollerStyle == NSScrollerStyleOverlay);
        CHECK(psv.verticalScroller.scrollerStyle == NSScrollerStyleOverlay);
        CHECK(psv.horizontalScroller.scrollerStyle == NSScrollerStyleOverlay);
        CHECK(fabs(psv.contentSize.width - (200 - 2)) < 0.5);
        CHECK(fabs(psv.contentSize.height - (170 - 2)) < 0.5);
        CHECK(fabs(psv.verticalScroller.frame.size.width - 11) < 0.5);
        CHECK(fabs(psv.horizontalScroller.frame.size.height - 11) < 0.5);
        CHECK(psv.needsDisplay && psv.verticalScroller.needsDisplay);

        /* Re-setting the same style must not trigger redundant invalidation */
        psv.needsDisplay = NO;
        psv.verticalScroller.needsDisplay = NO;
        psv.scrollerStyle = NSScrollerStyleOverlay;
        CHECK(!psv.needsDisplay && !psv.verticalScroller.needsDisplay);

        /* Knob style propagates and invalidates scrollers */
        psv.scrollerKnobStyle = NSScrollerKnobStyleDark;
        CHECK(psv.scrollerKnobStyle == NSScrollerKnobStyleDark);
        CHECK(psv.verticalScroller.knobStyle == NSScrollerKnobStyleDark);
        CHECK(psv.horizontalScroller.knobStyle == NSScrollerKnobStyleDark);
        CHECK(psv.verticalScroller.needsDisplay);

        /* Replacing a scroller propagates existing scroll view styles */
        NSScroller *customV = [[NSScroller alloc] initWithFrame:NSZeroRect];
        psv.verticalScroller = customV;
        CHECK(customV.scrollerStyle == NSScrollerStyleOverlay);
        CHECK(customV.knobStyle == NSScrollerKnobStyleDark);

        /* Switching back to legacy restores reserved scroller gutters */
        psv.scrollerStyle = NSScrollerStyleLegacy;
        CHECK(customV.scrollerStyle == NSScrollerStyleLegacy);
        CHECK(psv.horizontalScroller.scrollerStyle == NSScrollerStyleLegacy);
        CHECK(fabs(psv.contentSize.width - (200 - 2 - 15)) < 0.5);

        /* Document scrolling updates knobProportion, usableParts, doubleValue, and autohidesScrollers */
        NSView *doc = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 600)];
        psv.documentView = doc;
        CHECK(psv.verticalScroller.isEnabled && psv.verticalScroller.usableParts == NSAllScrollerParts);
        CHECK(psv.verticalScroller.knobProportion > 0.2 && psv.verticalScroller.knobProportion < 0.35);
        CHECK(!psv.horizontalScroller.isEnabled && psv.horizontalScroller.usableParts == NSNoScrollerParts);
        psv.autohidesScrollers = YES;
        CHECK(!psv.verticalScroller.isHidden && psv.horizontalScroller.isHidden);
        [psv.contentView scrollToPoint:NSMakePoint(0, 200)];
        CHECK(psv.verticalScroller.doubleValue > 0.4 && psv.verticalScroller.doubleValue < 0.55);

        /* Style-aware size helpers */
        NSSize legF = [NSScrollView frameSizeForContentSize:NSMakeSize(100, 100) horizontalScrollerClass:[NSScroller class] verticalScrollerClass:[NSScroller class] borderType:NSLineBorder controlSize:NSControlSizeRegular scrollerStyle:NSScrollerStyleLegacy];
        NSSize ovlF = [NSScrollView frameSizeForContentSize:NSMakeSize(100, 100) horizontalScrollerClass:[NSScroller class] verticalScrollerClass:[NSScroller class] borderType:NSLineBorder controlSize:NSControlSizeRegular scrollerStyle:NSScrollerStyleOverlay];
        CHECK(fabs(legF.width - 117) < 0.5 && fabs(legF.height - 117) < 0.5);
        CHECK(fabs(ovlF.width - 102) < 0.5 && fabs(ovlF.height - 102) < 0.5);

        /* Accessibility properties on NSView and NSCell used by preference controls */
        NSView *axView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 40, 20)];
        NSCell *axCell = [[NSCell alloc] initTextCell:@"Label"];
        axView.accessibilityElement = YES;
        axView.accessibilityRole = NSAccessibilityGroupRole;
        axView.accessibilityTitleUIElement = axCell;
        axCell.accessibilityLabel = @"Title";
        axCell.accessibilityTitleUIElement = axView;
        axCell.accessibilityElement = NO;
        CHECK(axView.isAccessibilityElement && [axView.accessibilityRole isEqualToString:NSAccessibilityGroupRole]);
        CHECK(axView.accessibilityTitleUIElement == axCell);
        CHECK([axCell.accessibilityLabel isEqualToString:@"Title"] && !axCell.isAccessibilityElement);
        CHECK([axView isAccessibilitySelectorAllowed:@selector(accessibilityRole)] && [axCell isAccessibilitySelectorAllowed:@selector(accessibilityLabel)]);
        [axView release];
        [axCell release];
        [customV release];
        [doc release];
        [psv release];

        /* scrollWheel: propagation, empty table, non-overflowing content, nested scroll views, no recursion */
        {
            NSWindow *sw = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 260, 220) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
            CountingHostView *host = [[CountingHostView alloc] initWithFrame:NSMakeRect(0, 0, 260, 220)];
            [sw.contentView addSubview:host];

            /* 1. Empty NSTableView inside NSScrollView must not recurse or crash */
            CountingScrollView *emptySV = [[CountingScrollView alloc] initWithFrame:NSMakeRect(10, 10, 200, 120)];
            emptySV.hasVerticalScroller = YES;
            NSTableView *emptyTV = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 200, 120)];
            NSTableColumn *ec = [[NSTableColumn alloc] initWithIdentifier:@"ec"];
            [emptyTV addTableColumn:ec];
            emptySV.documentView = emptyTV;
            [host addSubview:emptySV];
            [emptyTV reloadData];

            TestScrollEvent *wheelDown = make_scroll_event(NSMakePoint(50, 50), 0, -3, NO);
            [emptyTV scrollWheel:wheelDown];
            CHECK(emptySV->scrollCalls == 1);
            CHECK(host->scrollCalls == 1);
            CHECK(emptySV.contentView.bounds.origin.y == 0);

            /* Dispatch via NSWindow sendEvent (hitTest -> NSTableView -> NSClipView -> NSScrollView -> host) */
            [sw sendEvent:wheelDown];
            CHECK(emptySV->scrollCalls == 2);
            CHECK(host->scrollCalls == 2);

            /* 2. Content smaller than viewport (no overflow) propagates once without recursion */
            NSView *smallDoc = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 60)];
            emptySV.documentView = smallDoc;
            [smallDoc scrollWheel:wheelDown];
            CHECK(emptySV->scrollCalls == 3);
            CHECK(host->scrollCalls == 3);
            CHECK(emptySV.contentView.bounds.origin.y == 0);

            /* nil documentView also terminates cleanly */
            emptySV.documentView = nil;
            [emptySV.contentView scrollWheel:wheelDown];
            CHECK(emptySV->scrollCalls == 4);
            CHECK(host->scrollCalls == 4);

            /* 3. Scrollable NSTableView consumes scrollWheel: and updates bounds + scroller */
            CountingScrollView *fullSV = [[CountingScrollView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
            fullSV.hasVerticalScroller = YES;
            NSTableView *fullTV = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
            NSTableColumn *fc = [[NSTableColumn alloc] initWithIdentifier:@"fc"]; fc.width = 180;
            [fullTV addTableColumn:fc];
            Dat *fd = [[Dat alloc] init];
            fd->items = @[@"R0", @"R1", @"R2", @"R3", @"R4", @"R5", @"R6", @"R7", @"R8", @"R9"];
            fullTV.dataSource = fd; fullTV.delegate = fd;
            fullSV.documentView = fullTV;
            [host addSubview:fullSV];
            [fullTV reloadData];
            int hostBefore = host->scrollCalls;
            TestScrollEvent *preciseDown = make_scroll_event(NSMakePoint(40, 40), 0, -40, YES);
            [fullTV scrollWheel:preciseDown];
            CHECK(fullSV->scrollCalls == 1);
            CHECK(host->scrollCalls == hostBefore);
            CHECK(fullSV.contentView.bounds.origin.y > 0);
            CHECK(fullSV.verticalScroller.doubleValue > 0);

            /* 4. Standalone NSClipView (without NSScrollView) scrolls its overflowing document */
            NSClipView *soloClip = [[NSClipView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
            NSView *soloDoc = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 300)];
            soloClip.documentView = soloDoc;
            [soloClip scrollWheel:make_scroll_event(NSZeroPoint, 0, -30, YES)];
            CHECK(fabs(soloClip.bounds.origin.y - 30) < 0.5);

            /* 5. Nested NSScrollViews: non-overflowing inner forwards to overflowing outer without recursion */
            CountingScrollView *outerSV = [[CountingScrollView alloc] initWithFrame:NSMakeRect(0, 0, 220, 120)];
            outerSV.hasVerticalScroller = YES;
            NSView *outerDoc = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 220, 400)];
            outerSV.documentView = outerDoc;
            CountingScrollView *innerSV = [[CountingScrollView alloc] initWithFrame:NSMakeRect(10, 10, 180, 80)];
            NSView *innerDoc = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 180, 40)];
            innerSV.documentView = innerDoc;
            [outerDoc addSubview:innerSV];
            [host addSubview:outerSV];

            int hostNestedBefore = host->scrollCalls;
            [innerDoc scrollWheel:make_scroll_event(NSZeroPoint, 0, -50, YES)];
            CHECK(innerSV->scrollCalls == 1);
            CHECK(outerSV->scrollCalls == 1);
            CHECK(host->scrollCalls == hostNestedBefore);
            CHECK(fabs(outerSV.contentView.bounds.origin.y - 50) < 0.5);
            CHECK(innerSV.contentView.bounds.origin.y == 0);

            /* Overflowing inner consumes the scroll without scrolling outer */
            innerDoc.frame = NSMakeRect(0, 0, 180, 240);
            CGFloat outerYBefore = outerSV.contentView.bounds.origin.y;
            [innerDoc scrollWheel:make_scroll_event(NSZeroPoint, 0, -25, YES)];
            CHECK(innerSV->scrollCalls == 2);
            CHECK(outerSV->scrollCalls == 1);
            CHECK(fabs(innerSV.contentView.bounds.origin.y - 25) < 0.5);
            CHECK(fabs(outerSV.contentView.bounds.origin.y - outerYBefore) < 0.5);

            [innerDoc release];
            [innerSV release];
            [outerDoc release];
            [outerSV release];
            [soloDoc release];
            [soloClip release];
            [fd release];
            [fc release];
            [fullTV release];
            [fullSV release];
            [smallDoc release];
            [ec release];
            [emptyTV release];
            [emptySV release];
            [host release];
            [sw release];
        }

        printf(fails ? "TABLES FAIL\n" : "TABLES OK\n");
    }
    return fails;
}
