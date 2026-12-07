/* framework_integration.m — Independent regression test for AUD-06 framework integration.
 * Verifies external subclasses + super dispatch, exact invocation counts (no double-firing),
 * guest-app method swizzling (method_exchangeImplementations & method_setImplementation),
 * KVO/bindings, and ABI compatibility on both x86_64 and arm64. */
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>

static int g_fails = 0;
#define CHECK(cond, fmt, ...) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL [%s:%d]: " fmt "\n", __FILE__, __LINE__, ##__VA_ARGS__); \
        g_fails++; \
    } \
} while (0)

/* ======================================================================= External subclasses */
@interface FIWindow : NSWindow
@property int sendEventCount;
@property int closeCount;
@property int setContentSizeCount;
@end

@implementation FIWindow
- (void)sendEvent:(NSEvent *)e {
    self.sendEventCount++;
    [super sendEvent:e];
}
- (void)close {
    self.closeCount++;
    [super close];
}
- (void)setContentSize:(NSSize)s {
    self.setContentSizeCount++;
    [super setContentSize:s];
}
@end

@interface FIView : NSView
@property int setHiddenCount;
@property int setFrameSizeCount;
@property int setToolTipCount;
@property int layoutCount;
@end

@implementation FIView
- (void)setHidden:(BOOL)h {
    self.setHiddenCount++;
    [super setHidden:h];
}
- (void)setFrameSize:(NSSize)s {
    self.setFrameSizeCount++;
    [super setFrameSize:s];
}
- (void)setToolTip:(NSString *)t {
    self.setToolTipCount++;
    [super setToolTip:t];
}
- (void)layout {
    self.layoutCount++;
    [super layout];
}
@end

@interface FIViewController : NSViewController
@property int willAppearCount, didAppearCount, willDisappearCount, didDisappearCount;
@property int willLayoutCount, didLayoutCount;
@end

@implementation FIViewController
- (void)loadView {
    self.view = [[FIView alloc] initWithFrame:NSMakeRect(0, 0, 240, 160)];
}
- (void)viewWillAppear { self.willAppearCount++; [super viewWillAppear]; }
- (void)viewDidAppear { self.didAppearCount++; [super viewDidAppear]; }
- (void)viewWillDisappear { self.willDisappearCount++; [super viewWillDisappear]; }
- (void)viewDidDisappear { self.didDisappearCount++; [super viewDidDisappear]; }
- (void)viewWillLayout { self.willLayoutCount++; [super viewWillLayout]; }
- (void)viewDidLayout { self.didLayoutCount++; [super viewDidLayout]; }
@end

@interface FIButton : NSButton
@property int performClickCount;
@end
@implementation FIButton
- (void)performClick:(id)sender {
    self.performClickCount++;
    [super performClick:sender];
}
@end

@interface FIPopUpButton : NSPopUpButton
@property int selectIndexCount;
@end
@implementation FIPopUpButton
- (void)selectItemAtIndex:(NSInteger)i {
    self.selectIndexCount++;
    [super selectItemAtIndex:i];
}
@end

@interface FISegmentedControl : NSSegmentedControl
@property int setSelectedCount;
@end
@implementation FISegmentedControl
- (void)setSelectedSegment:(NSInteger)s {
    self.setSelectedCount++;
    [super setSelectedSegment:s];
}
@end

@interface FIModel : NSObject
@property BOOL flagA;
@property BOOL flagB;
@property BOOL checked;
@property NSInteger choice;
@property double sliderVal;
@end
@implementation FIModel
@end

/* ======================================================================= Guest-app swizzle probes */
static int g_guest_win_send_swz = 0;
static int g_guest_win_close_swz = 0;
static int g_guest_view_hidden_swz = 0;
static int g_guest_btn_click_swz = 0;
static int g_guest_popup_sel_swz = 0;
static int g_guest_seg_sel_swz = 0;
static int g_guest_tooltip_imp_hits = 0;
static void (*g_orig_set_tooltip)(id, SEL, NSString *) = NULL;

static void guest_set_tooltip_imp(id self, SEL _cmd, NSString *tip) {
    g_guest_tooltip_imp_hits++;
    if (g_orig_set_tooltip) g_orig_set_tooltip(self, _cmd, tip);
}

@implementation NSWindow (FIGuestSwizzle)
- (void)_fiGuestSendEvent:(NSEvent *)e {
    g_guest_win_send_swz++;
    [self _fiGuestSendEvent:e];
}
- (void)_fiGuestClose {
    g_guest_win_close_swz++;
    [self _fiGuestClose];
}
@end

@implementation NSView (FIGuestSwizzle)
- (void)_fiGuestSetHidden:(BOOL)h {
    g_guest_view_hidden_swz++;
    [self _fiGuestSetHidden:h];
}
@end

@implementation NSButton (FIGuestSwizzle)
- (void)_fiGuestPerformClick:(id)sender {
    g_guest_btn_click_swz++;
    [self _fiGuestPerformClick:sender];
}
@end

@implementation NSPopUpButton (FIGuestSwizzle)
- (void)_fiGuestSelectItemAtIndex:(NSInteger)i {
    g_guest_popup_sel_swz++;
    [self _fiGuestSelectItemAtIndex:i];
}
@end

@implementation NSSegmentedControl (FIGuestSwizzle)
- (void)_fiGuestSetSelectedSegment:(NSInteger)s {
    g_guest_seg_sel_swz++;
    [self _fiGuestSetSelectedSegment:s];
}
@end

static void test_subclasses_and_lifecycle(void) {
    __block int willCloseNotes = 0;
    __block int occlusionNotes = 0;

    FIWindow *win = [[FIWindow alloc] initWithContentRect:NSMakeRect(40, 40, 260, 180)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.releasedWhenClosed = NO;

    id closeObs = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowWillCloseNotification
                                                                    object:win
                                                                     queue:nil
                                                                usingBlock:^(NSNotification *n) {
        (void)n;
        willCloseNotes++;
    }];
    id occObs = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowDidChangeOcclusionStateNotification
                                                                  object:win
                                                                   queue:nil
                                                              usingBlock:^(NSNotification *n) {
        (void)n;
        occlusionNotes++;
    }];

    FIViewController *rootVC = [[FIViewController alloc] init];
    FIViewController *childVC = [[FIViewController alloc] init];
    [rootVC addChildViewController:childVC];
    CHECK(rootVC.childViewControllers.count == 1, "childViewControllers count == 1");
    CHECK(childVC.parentViewController == rootVC, "parentViewController == rootVC");

    win.contentViewController = rootVC;
    CHECK(rootVC.view.viewController == rootVC, "view.viewController points to rootVC");
    [rootVC.view addSubview:childVC.view];

    [win orderFront:nil];
    CHECK(win.isVisible, "window visible after orderFront:");
    CHECK(rootVC.willAppearCount == 1 && rootVC.didAppearCount == 1,
          "rootVC appear counts 1/1 (got %d/%d)", rootVC.willAppearCount, rootVC.didAppearCount);
    CHECK(childVC.willAppearCount == 1 && childVC.didAppearCount == 1,
          "childVC appear counts 1/1 (got %d/%d)", childVC.willAppearCount, childVC.didAppearCount);
    CHECK(occlusionNotes == 1, "occlusion notification fired once on show (got %d)", occlusionNotes);

    FIView *rv = (FIView *)rootVC.view;
    rv.needsLayout = YES;
    [rv layoutSubtreeIfNeeded];
    CHECK(rootVC.willLayoutCount >= 1 && rootVC.didLayoutCount == rootVC.willLayoutCount,
          "VC layout callbacks balanced (%d/%d)", rootVC.willLayoutCount, rootVC.didLayoutCount);
    CHECK(rv.layoutCount == rootVC.willLayoutCount,
          "subclass -layout matched VC layout count (%d vs %d)", rv.layoutCount, rootVC.willLayoutCount);

    /* Dirty check: second layoutSubtreeIfNeeded with no dirty flags must skip */
    int prevLayouts = rv.layoutCount;
    [rv layoutSubtreeIfNeeded];
    CHECK(rv.layoutCount == prevLayouts, "clean layoutSubtreeIfNeeded skipped (%d vs %d)", rv.layoutCount, prevLayouts);

    /* Close and verify exact counts + reusable reopen */
    [win close];
    CHECK(!win.isVisible, "window hidden after close");
    CHECK(win.closeCount == 1, "subclass closeCount == 1 (got %d)", win.closeCount);
    CHECK(willCloseNotes == 1, "NSWindowWillCloseNotification fired once (got %d)", willCloseNotes);
    CHECK(occlusionNotes == 2, "occlusion notification fired once on close (got %d)", occlusionNotes);
    CHECK(rootVC.willDisappearCount == 1 && rootVC.didDisappearCount == 1,
          "rootVC disappear counts 1/1 (got %d/%d)", rootVC.willDisappearCount, rootVC.didDisappearCount);

    /* Reopen reusable window */
    [win orderFront:nil];
    CHECK(win.isVisible, "reusable window visible after second orderFront:");
    CHECK(rootVC.willAppearCount == 2 && rootVC.didAppearCount == 2,
          "rootVC re-appear counts 2/2 (got %d/%d)", rootVC.willAppearCount, rootVC.didAppearCount);
    [win close];

    [[NSNotificationCenter defaultCenter] removeObserver:closeObs];
    [[NSNotificationCenter defaultCenter] removeObserver:occObs];
}

static void test_guest_swizzling(void) {
    Method mWinSend1 = class_getInstanceMethod([NSWindow class], @selector(sendEvent:));
    Method mWinSend2 = class_getInstanceMethod([NSWindow class], @selector(_fiGuestSendEvent:));
    Method mWinClose1 = class_getInstanceMethod([NSWindow class], @selector(close));
    Method mWinClose2 = class_getInstanceMethod([NSWindow class], @selector(_fiGuestClose));
    Method mViewHid1 = class_getInstanceMethod([NSView class], @selector(setHidden:));
    Method mViewHid2 = class_getInstanceMethod([NSView class], @selector(_fiGuestSetHidden:));
    Method mBtnClk1 = class_getInstanceMethod([NSButton class], @selector(performClick:));
    Method mBtnClk2 = class_getInstanceMethod([NSButton class], @selector(_fiGuestPerformClick:));
    Method mPopSel1 = class_getInstanceMethod([NSPopUpButton class], @selector(selectItemAtIndex:));
    Method mPopSel2 = class_getInstanceMethod([NSPopUpButton class], @selector(_fiGuestSelectItemAtIndex:));
    Method mSegSel1 = class_getInstanceMethod([NSSegmentedControl class], @selector(setSelectedSegment:));
    Method mSegSel2 = class_getInstanceMethod([NSSegmentedControl class], @selector(_fiGuestSetSelectedSegment:));
    Method mTip = class_getInstanceMethod([NSView class], @selector(setToolTip:));

    CHECK(mWinSend1 && mWinSend2 && mWinClose1 && mWinClose2 && mViewHid1 && mViewHid2 &&
          mBtnClk1 && mBtnClk2 && mPopSel1 && mPopSel2 && mSegSel1 && mSegSel2 && mTip,
          "all target methods resolvable for guest swizzling");

    method_exchangeImplementations(mWinSend1, mWinSend2);
    method_exchangeImplementations(mWinClose1, mWinClose2);
    method_exchangeImplementations(mViewHid1, mViewHid2);
    method_exchangeImplementations(mBtnClk1, mBtnClk2);
    method_exchangeImplementations(mPopSel1, mPopSel2);
    method_exchangeImplementations(mSegSel1, mSegSel2);
    g_orig_set_tooltip = (void (*)(id, SEL, NSString *))method_setImplementation(mTip, (IMP)guest_set_tooltip_imp);

    FIWindow *win = [[FIWindow alloc] initWithContentRect:NSMakeRect(60, 60, 220, 140)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.releasedWhenClosed = NO;

    FIView *v = [[FIView alloc] initWithFrame:NSMakeRect(0, 0, 100, 40)];
    v.hidden = YES;
    v.toolTip = @"Guest tip";
    CHECK(v.isHidden && v.setHiddenCount == 1 && g_guest_view_hidden_swz == 1,
          "NSView.setHidden: subclass + guest swizzle both ran once (%d/%d)", v.setHiddenCount, g_guest_view_hidden_swz);
    CHECK([v.toolTip isEqualToString:@"Guest tip"] && v.setToolTipCount == 1 && g_guest_tooltip_imp_hits == 1,
          "NSView.setToolTip: subclass + guest method_setImplementation both ran once (%d/%d)", v.setToolTipCount, g_guest_tooltip_imp_hits);

    FIButton *btn = [FIButton checkboxWithTitle:@"Opt" target:nil action:NULL];
    btn.state = NSControlStateValueOff;
    [btn performClick:nil];
    CHECK(btn.state == NSControlStateValueOn && btn.performClickCount == 1 && g_guest_btn_click_swz == 1,
          "NSButton.performClick: subclass + guest swizzle + state toggle (%ld, %d, %d)",
          (long)btn.state, btn.performClickCount, g_guest_btn_click_swz);

    FIPopUpButton *pop = [[FIPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 120, 24) pullsDown:NO];
    [pop addItemsWithTitles:@[@"One", @"Two"]];
    int prevPopSub = pop.selectIndexCount, prevPopSwz = g_guest_popup_sel_swz;
    [pop selectItemAtIndex:1];
    CHECK(pop.indexOfSelectedItem == 1 && pop.selectIndexCount == prevPopSub + 1 && g_guest_popup_sel_swz == prevPopSwz + 1,
          "NSPopUpButton.selectItemAtIndex: subclass + guest swizzle both ran once");

    FISegmentedControl *seg = [FISegmentedControl segmentedControlWithLabels:@[@"A", @"B"]
                                                                trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                      target:nil
                                                                      action:NULL];
    [seg setSelectedSegment:1];
    CHECK(seg.selectedSegment == 1 && seg.setSelectedCount == 1 && g_guest_seg_sel_swz == 1,
          "NSSegmentedControl.setSelectedSegment: subclass + guest swizzle both ran once (%d/%d)",
          seg.setSelectedCount, g_guest_seg_sel_swz);

    NSEvent *ev = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                     location:NSZeroPoint
                                modifierFlags:0
                                    timestamp:0
                                 windowNumber:win.windowNumber
                                      context:(id)nil
                                      subtype:0
                                        data1:0
                                        data2:0];
    [win sendEvent:ev];
    CHECK(win.sendEventCount == 1 && g_guest_win_send_swz == 1,
          "NSWindow.sendEvent: subclass + guest swizzle both ran once (%d/%d)", win.sendEventCount, g_guest_win_send_swz);

    [win close];
    CHECK(win.closeCount == 1 && g_guest_win_close_swz == 1,
          "NSWindow.close: subclass + guest swizzle both ran once (%d/%d)", win.closeCount, g_guest_win_close_swz);

    /* Cleanly restore all guest swizzles */
    method_setImplementation(mTip, (IMP)g_orig_set_tooltip);
    method_exchangeImplementations(mSegSel1, mSegSel2);
    method_exchangeImplementations(mPopSel1, mPopSel2);
    method_exchangeImplementations(mBtnClk1, mBtnClk2);
    method_exchangeImplementations(mViewHid1, mViewHid2);
    method_exchangeImplementations(mWinClose1, mWinClose2);
    method_exchangeImplementations(mWinSend1, mWinSend2);

    /* Verify restoration: counters must not increment after restore */
    int beforeSend = g_guest_win_send_swz;
    [win sendEvent:ev];
    CHECK(g_guest_win_send_swz == beforeSend && win.sendEventCount == 2,
          "restored NSWindow.sendEvent: no longer calls guest swizzle");
}

static void test_bindings_and_controls(void) {
    FIModel *m = [[FIModel alloc] init];
    m.flagA = YES;
    m.flagB = NO;
    m.checked = NO;
    m.choice = 0;
    m.sliderVal = 25.0;

    NSButton *chk = [NSButton checkboxWithTitle:@"Check" target:nil action:NULL];
    [chk bind:NSEnabledBinding toObject:m withKeyPath:@"flagA" options:nil];
    [chk bind:@"enabled2" toObject:m withKeyPath:@"flagB" options:nil];
    CHECK(!chk.isEnabled, "multi-predicate enabled AND false when flagB=NO");
    m.flagB = YES;
    CHECK(chk.isEnabled, "multi-predicate enabled AND true when flagA=YES && flagB=YES");

    [chk bind:NSValueBinding toObject:m withKeyPath:@"checked" options:nil];
    [chk performClick:nil];
    CHECK(m.checked == YES, "NSButton bidirectional NSValueBinding push updated model");

    NSPopUpButton *pop = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 100, 24) pullsDown:NO];
    [pop addItemsWithTitles:@[@"Alpha", @"Beta", @"Gamma"]];
    [pop bind:@"selectedIndex" toObject:m withKeyPath:@"choice" options:nil];
    [pop selectItemAtIndex:2];
    CHECK(m.choice == 2, "NSPopUpButton bidirectional selectedIndex push updated model (got %ld)", (long)m.choice);

    NSSlider *sl = [NSSlider sliderWithValue:0 minValue:0 maxValue:100 target:nil action:NULL];
    sl.numberOfTickMarks = 5;
    sl.allowsTickMarkValuesOnly = YES;
    sl.doubleValue = 23.0;
    CHECK(fabs(sl.doubleValue - 25.0) < 1e-6, "NSSlider tick snapping works (got %g)", sl.doubleValue);
    CHECK([sl.cell isKindOfClass:[NSSliderCell class]], "NSSlider lazy cell is NSSliderCell");

    [chk unbind:NSEnabledBinding];
    [chk unbind:@"enabled2"];
    [chk unbind:NSValueBinding];
    [pop unbind:@"selectedIndex"];
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        test_subclasses_and_lifecycle();
        test_guest_swizzling();
        test_bindings_and_controls();
    }
    if (g_fails) {
        fprintf(stderr, "FRAMEWORK INTEGRATION FAIL (%d)\n", g_fails);
        return 1;
    }
    printf("FRAMEWORK INTEGRATION OK\n");
    return 0;
}
