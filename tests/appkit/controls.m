/* Regression tests for NSPopUpButton, NSMenu validation/target resolution,
 * NSSegmentedControl / NSSegmentedCell tracking, bindings, and template rendering.
 * Prints "CONTROLS OK". ARC. */
#import <Cocoa/Cocoa.h>
#include <stdio.h>
#include <stdlib.h>

@interface NSSegmentedControl (MWTestDecl)
@property(readonly) NSInteger selectedTag;
@end
@interface NSSegmentedCell (MWTestDecl)
@property NSInteger segmentCount, selectedSegment;
@end
@interface NSObject (MWTestToolbarDecl)
- (instancetype)initWithItemIdentifier:(NSString *)i;
- (instancetype)initWithIdentifier:(NSString *)i;
@end
@interface NSWindow (MWTestLayoutDecl)
@property BOOL viewsNeedDisplay;
- (void)layoutIfNeeded;
@end

int64_t _scion_ui(int op, uint64_t a, uint64_t b, uint64_t c, uint64_t d, uint64_t e);
enum { UI_TEST = 25 };
static void answer_popup(int id) { _scion_ui(UI_TEST, 2, (uint64_t)id, 0, 0, 0); }

static int fails;
#define CHECK(c, ...) do { if (c) printf("  ok: " __VA_ARGS__); else { printf("  FAIL: " __VA_ARGS__); fails++; } printf("\n"); fflush(stdout); } while (0)

static NSEvent *mk_mouse(NSEventType t, NSWindow *w, NSPoint p) {
    return [NSEvent mouseEventWithType:t location:p modifierFlags:0 timestamp:0
                          windowNumber:w.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1.0f];
}

static void click_in(NSWindow *w, NSPoint p) {
    [w sendEvent:mk_mouse(NSEventTypeLeftMouseDown, w, p)];
    [w sendEvent:mk_mouse(NSEventTypeLeftMouseUp, w, p)];
}

@interface MenuValidatorTarget : NSObject
@property NSMutableArray<NSString *> *log;
@property NSInteger disabledTag;
@end
@implementation MenuValidatorTarget
- (instancetype)init { if ((self = [super init])) { _log = [NSMutableArray array]; _disabledTag = -1; } return self; }
- (void)popupChanged:(id)sender {
    NSPopUpButton *pb = (NSPopUpButton *)sender;
    [_log addObject:[NSString stringWithFormat:@"popup:%ld:%@", (long)pb.selectedTag, pb.titleOfSelectedItem ?: @""]];
}
- (void)itemAction:(id)sender {
    NSMenuItem *mi = (NSMenuItem *)sender;
    [_log addObject:[NSString stringWithFormat:@"item:%@", mi.title ?: @""]];
}
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    return menuItem.tag != _disabledTag;
}
@end

@interface UIValidatorTarget : NSObject <NSUserInterfaceValidations>
@property BOOL allow;
@property NSInteger hits;
@end
@implementation UIValidatorTarget
- (void)uiAction:(id)sender { _hits++; }
- (BOOL)validateUserInterfaceItem:(id)item { return _allow; }
@end

@interface ResponderView : NSView
@property NSInteger implicitHits;
@end
@implementation ResponderView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)implicitPopupAction:(id)sender { _implicitHits++; }
@end

@interface SegTarget : NSObject
@property NSMutableArray<NSNumber *> *clicks;
@property NSMutableArray<NSNumber *> *selectedStates;
@end
@implementation SegTarget
- (instancetype)init {
    if ((self = [super init])) { _clicks = [NSMutableArray array]; _selectedStates = [NSMutableArray array]; }
    return self;
}
- (void)segChanged:(NSSegmentedControl *)sender {
    [_clicks addObject:@(sender.selectedSegment)];
    [_selectedStates addObject:@([sender isSelectedForSegment:sender.selectedSegment])];
}
@end

@interface PrefObserver : NSObject
@property (nonatomic) NSInteger sizePref;
@property (nonatomic) NSInteger posPref;
@property (nonatomic) NSInteger sizeChanges;
@property (nonatomic) NSInteger posChanges;
@end
@implementation PrefObserver
- (void)setSizePref:(NSInteger)v { _sizePref = v; _sizeChanges++; }
- (void)setPosPref:(NSInteger)v { _posPref = v; _posChanges++; }
@end

static NSImage *make_aa_template_image(CGFloat fontSize, CGFloat h) {
    NSDictionary *attrs = @{NSFontAttributeName: [NSFont systemFontOfSize:fontSize]};
    NSSize ts = [@"Aa" sizeWithAttributes:attrs];
    NSImage *img = [NSImage imageWithSize:NSMakeSize(ceil(ts.width), h) flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
        [@"Aa" drawAtPoint:NSMakePoint(0, 1 + [attrs[NSFontAttributeName] descender]) withAttributes:attrs];
        return YES;
    }];
    img.template = YES;
    return img;
}

static unsigned long region_luma_sum(NSBitmapImageRep *rep, NSRect r) {
    unsigned long sum = 0;
    NSInteger w = rep.pixelsWide, h = rep.pixelsHigh;
    const uint8_t *px = rep.bitmapData;
    NSInteger bpr = rep.bytesPerRow, bpp = rep.bitsPerPixel / 8;
    if (!px || bpp < 4) return 0;
    NSInteger x0 = (NSInteger)fmax(0, floor(r.origin.x));
    NSInteger x1 = (NSInteger)fmin(w, ceil(NSMaxX(r)));
    NSInteger y0 = (NSInteger)fmax(0, floor(r.origin.y));
    NSInteger y1 = (NSInteger)fmin(h, ceil(NSMaxY(r)));
    for (NSInteger y = y0; y < y1; y++) {
        for (NSInteger x = x0; x < x1; x++) {
            const uint8_t *p = px + y * bpr + x * bpp;
            sum += (unsigned long)p[0] + p[1] + p[2];
        }
    }
    return sum;
}

@interface DrawCountingView : NSView
@property NSInteger draws;
@property BOOL dirtyDuringDraw;
@end
@implementation DrawCountingView
- (void)drawRect:(NSRect)r {
    _draws++;
    if (_dirtyDuringDraw) self.needsDisplay = YES;
}
@end

@interface TestToolbarDelegate : NSObject
@end
@implementation TestToolbarDelegate
- (NSArray *)toolbarDefaultItemIdentifiers:(id)toolbar {
    return @[@"General", @"Appearance"];
}
- (NSArray *)toolbarAllowedItemIdentifiers:(id)toolbar {
    return @[@"General", @"Appearance"];
}
- (NSArray *)toolbarSelectableItemIdentifiers:(id)toolbar {
    return @[@"General", @"Appearance"];
}
- (id)toolbar:(id)toolbar itemForItemIdentifier:(NSString *)ident willBeInsertedIntoToolbar:(BOOL)flag {
    Class itemCls = NSClassFromString(@"NSToolbarItem");
    id it = [[itemCls alloc] initWithItemIdentifier:ident];
    [it setValue:ident forKey:@"label"];
    return it;
}
@end

static NSString *const kTestSizeChangedNotif = @"ScionTestSizeChangedNotif";

@interface SizerSim : NSObject
@property (nonatomic) NSInteger sizePreference;
@property (nonatomic) NSInteger changes;
@end
@implementation SizerSim
- (void)setSizePreference:(NSInteger)v {
    _sizePreference = v;
    _changes++;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:kTestSizeChangedNotif object:self];
    });
}
@end

@interface SizeableBoxView : NSView
@property (nonatomic) NSInteger sizePref;
@property (nonatomic) NSInteger notifications;
@end
@implementation SizeableBoxView
- (NSSize)intrinsicContentSize {
    if (_sizePref == 2) return NSMakeSize(240, 160);
    if (_sizePref == 1) return NSMakeSize(200, 130);
    return NSMakeSize(160, 100);
}
- (void)sizeChanged:(NSNotification *)n {
    SizerSim *sim = (SizerSim *)n.object;
    _sizePref = sim.sizePreference;
    _notifications++;
    [self invalidateIntrinsicContentSize];
    self.needsDisplay = YES;
}
@end

@interface CustomTestPopover : NSPopover
@end
@implementation CustomTestPopover
@end

@interface TestPopoverDelegate : NSObject <NSPopoverDelegate>
@property (nonatomic) NSInteger willShows, didShows, willCloses, didCloses;
@end
@implementation TestPopoverDelegate
- (void)popoverWillShow:(NSNotification *)n { (void)n; _willShows++; }
- (void)popoverDidShow:(NSNotification *)n { (void)n; _didShows++; }
- (void)popoverWillClose:(NSNotification *)n { (void)n; _willCloses++; }
- (void)popoverDidClose:(NSNotification *)n { (void)n; _didCloses++; }
@end

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 420, 320)
                                                    styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                      backing:NSBackingStoreBuffered defer:NO];
        win.releasedWhenClosed = NO;
        ResponderView *root = [[ResponderView alloc] initWithFrame:NSMakeRect(0, 0, 420, 320)];
        win.contentView = root;
        [win makeKeyAndOrderFront:nil];
        [win makeFirstResponder:root];

        /* 1. Regular NSMenu: autoenablesItems, separator, sectionHeader, validateUserInterfaceItem:, missing selector */
        printf("step: menu validation\n");
        {
            NSMenu *m = [[NSMenu alloc] initWithTitle:@"Main"];
            NSMenuItem *noAction = [m addItemWithTitle:@"NoAction" action:NULL keyEquivalent:@""];
            NSMenuItem *sep = [NSMenuItem separatorItem];
            [m addItem:sep];
            NSMenuItem *hdr = [NSMenuItem sectionHeaderWithTitle:@"Section"];
            [m addItem:hdr];
            UIValidatorTarget *uv = [UIValidatorTarget new];
            uv.allow = NO;
            NSMenuItem *uiItem = [m addItemWithTitle:@"UIValidated" action:@selector(uiAction:) keyEquivalent:@""];
            uiItem.target = uv;
            NSMenuItem *missingSel = [m addItemWithTitle:@"Missing" action:@selector(nonExistentSelectorXYZ:) keyEquivalent:@""];
            missingSel.target = uv;
            NSMenuItem *implicitItem = [m addItemWithTitle:@"Implicit" action:@selector(implicitPopupAction:) keyEquivalent:@""];

            [m update];
            CHECK(!noAction.enabled, "regular NSMenu disables item with NULL action when autoenablesItems=YES");
            CHECK(!sep.enabled, "separator remains disabled");
            CHECK(!hdr.enabled, "section header remains disabled");
            CHECK(!uiItem.enabled, "validateUserInterfaceItem: returning NO disables item");
            CHECK(!missingSel.enabled, "unimplemented selector on target disables item");
            CHECK(implicitItem.enabled, "implicit nil target resolves via keyWindow firstResponder");

            uv.allow = YES;
            [m update];
            CHECK(uiItem.enabled, "validateUserInterfaceItem: returning YES enables item");

            m.autoenablesItems = NO;
            noAction.enabled = YES;
            uiItem.enabled = NO;
            [m update];
            CHECK(noAction.enabled && !uiItem.enabled, "autoenablesItems=NO preserves manual enabled state");
        }

        /* 2. NSPopUpButton with Cocoa Bindings (no explicit target/action — Itsycal preferences pattern) */
        printf("step: popup bindings\n");
        {
            NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
            NSString *posKey = @"ScionTestWindowPosition";
            [ud setInteger:10 forKey:posKey];

            PrefObserver *obs = [PrefObserver new];
            [obs bind:@"posPref" toObject:[NSUserDefaultsController sharedUserDefaultsController]
                 withKeyPath:[@"values." stringByAppendingString:posKey]
                 options:@{NSContinuouslyUpdatesValueBindingOption: @YES}];

            NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(20, 260, 200, 24) pullsDown:NO];
            [popup addItemsWithTitles:@[@"Below menu bar icon", @"Top right of screen"]];
            [popup itemAtIndex:0].tag = 10;
            [popup itemAtIndex:1].tag = 20;
            [root addSubview:popup];
            [popup bind:@"selectedTag" toObject:[NSUserDefaultsController sharedUserDefaultsController]
                   withKeyPath:[@"values." stringByAppendingString:posKey]
                   options:@{NSContinuouslyUpdatesValueBindingOption: @YES}];

            CHECK(popup.indexOfSelectedItem == 0 && popup.selectedTag == 10, "popup initialized from binding");
            CHECK([popup.cell isKindOfClass:[NSPopUpButtonCell class]], "NSPopUpButton cell is NSPopUpButtonCell");

            [popup.menu update];
            CHECK([popup itemAtIndex:0].enabled && [popup itemAtIndex:1].enabled,
                  "NSPopUpButton items remain enabled after menu update with nil target/action");

            answer_popup(2);
            click_in(win, NSMakePoint(60, 272));
            CHECK(popup.indexOfSelectedItem == 1 && popup.selectedTag == 20 &&
                  [popup.titleOfSelectedItem isEqualToString:@"Top right of screen"],
                  "selecting popup option updates index (%ld), tag (%ld), and title",
                  (long)popup.indexOfSelectedItem, (long)popup.selectedTag);
            CHECK([popup itemAtIndex:0].state == NSControlStateValueOff && [popup itemAtIndex:1].state == NSControlStateValueOn,
                  "popup item states reflect new selection");
            CHECK([ud integerForKey:posKey] == 20 && obs.posPref == 20,
                  "popup selection persists to NSUserDefaults (%ld) and notifies bound observer (%ld)",
                  (long)[ud integerForKey:posKey], (long)obs.posPref);

            [popup unbind:@"selectedTag"];
            [obs unbind:@"posPref"];
        }

        /* 3. NSPopUpButton with explicit target/action + validateMenuItem: + manual autoenablesItems=NO */
        printf("step: popup validation and actions\n");
        {
            MenuValidatorTarget *vt = [MenuValidatorTarget new];
            vt.disabledTag = 2;
            NSPopUpButton *pb = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(20, 220, 200, 24) pullsDown:NO];
            [pb addItemsWithTitles:@[@"First", @"Second", @"Third"]];
            [pb itemAtIndex:0].tag = 1;
            [pb itemAtIndex:1].tag = 2;
            [pb itemAtIndex:2].tag = 3;
            pb.target = vt;
            pb.action = @selector(popupChanged:);
            [root addSubview:pb];

            [pb.menu update];
            CHECK([pb itemAtIndex:0].enabled && ![pb itemAtIndex:1].enabled && [pb itemAtIndex:2].enabled,
                  "validateMenuItem: disables only tag=2 item in NSPopUpButton");

            answer_popup(2); /* disabled item */
            click_in(win, NSMakePoint(60, 232));
            CHECK(pb.indexOfSelectedItem == 0 && vt.log.count == 0,
                  "disabled popup item cannot be selected and does not fire action");

            answer_popup(3); /* enabled item */
            click_in(win, NSMakePoint(60, 232));
            CHECK(pb.indexOfSelectedItem == 2 && vt.log.count == 1 && [vt.log[0] isEqualToString:@"popup:3:Third"],
                  "enabled popup item updates selection and executes target/action");

            /* Manual autoenablesItems = NO sync between popup and menu */
            pb.autoenablesItems = NO;
            CHECK(!pb.menu.autoenablesItems && !pb.autoenablesItems, "popup.autoenablesItems syncs with popup.menu.autoenablesItems");
            [pb itemAtIndex:0].enabled = NO;
            [pb itemAtIndex:1].enabled = YES;
            [pb.menu update];
            CHECK(![pb itemAtIndex:0].enabled && [pb itemAtIndex:1].enabled,
                  "manual enabled states preserved when autoenablesItems=NO");

            /* Implicit target resolution on NSPopUpButton */
            NSPopUpButton *imp = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(20, 180, 160, 24) pullsDown:NO];
            [imp addItemsWithTitles:@[@"One", @"Two"]];
            imp.target = nil;
            imp.action = @selector(implicitPopupAction:);
            [root addSubview:imp];
            [imp.menu update];
            CHECK([imp itemAtIndex:0].enabled && [imp itemAtIndex:1].enabled,
                  "implicit popup action resolves via responder chain");
            answer_popup(2);
            click_in(win, NSMakePoint(60, 192));
            CHECK(imp.indexOfSelectedItem == 1 && root.implicitHits == 1,
                  "implicit popup action executes on responder (%ld)", (long)root.implicitHits);

            imp.action = @selector(totallyMissingPopupActionXYZ:);
            [imp.menu update];
            CHECK(![imp itemAtIndex:0].enabled && ![imp itemAtIndex:1].enabled,
                  "unresolvable implicit popup action disables items");
        }

        /* 4. NSSegmentedControl: SelectOne, SelectAny, Momentary, hit-testing, drag-cancel, NSSegmentedCell */
        printf("step: segmented control\n");
        {
            SegTarget *st = [SegTarget new];
            NSSegmentedControl *seg = [NSSegmentedControl segmentedControlWithLabels:@[@"S", @"M", @"L"]
                                                                        trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                              target:st action:@selector(segChanged:)];
            for (NSInteger i = 0; i < 3; i++) { [seg setWidth:32 forSegment:i]; [seg setTag:(i + 1) * 10 forSegment:i]; }
            seg.frame = NSMakeRect(20, 120, 98, 24);
            seg.selectedSegment = 0;
            [root addSubview:seg];

            CHECK([seg.cell isKindOfClass:[NSSegmentedCell class]], "NSSegmentedControl cell is NSSegmentedCell");
            CHECK([(NSSegmentedCell *)seg.cell selectedSegment] == 0 && [(NSSegmentedCell *)seg.cell segmentCount] == 3,
                  "NSSegmentedCell forwards segmentCount and selectedSegment");

            /* Click segment 2 */
            click_in(win, NSMakePoint(20 + 1 + 64 + 16, 132));
            CHECK(seg.selectedSegment == 2 && seg.selectedTag == 30 && st.clicks.count == 1 && [st.clicks[0] integerValue] == 2,
                  "SelectOne mouse click selects segment 2 and fires action");

            /* Drag outside before mouseUp cancels selection */
            [win sendEvent:mk_mouse(NSEventTypeLeftMouseDown, win, NSMakePoint(20 + 1 + 32 + 16, 132))];
            [win sendEvent:mk_mouse(NSEventTypeLeftMouseDragged, win, NSMakePoint(20 + 1 + 32 + 16, 200))];
            [win sendEvent:mk_mouse(NSEventTypeLeftMouseUp, win, NSMakePoint(20 + 1 + 32 + 16, 200))];
            CHECK(seg.selectedSegment == 2 && st.clicks.count == 1,
                  "dragging outside vertically before mouseUp does not change selection");

            /* Disabled segment cannot be selected */
            [seg setEnabled:NO forSegment:1];
            click_in(win, NSMakePoint(20 + 1 + 32 + 16, 132));
            CHECK(seg.selectedSegment == 2 && st.clicks.count == 1,
                  "disabled segment ignores mouse click");
            [seg setEnabled:YES forSegment:1];

            /* SelectAny mode */
            seg.trackingMode = NSSegmentSwitchTrackingSelectAny;
            [seg setSelected:NO forSegment:2];
            [st.clicks removeAllObjects]; [st.selectedStates removeAllObjects];
            click_in(win, NSMakePoint(20 + 1 + 16, 132));      /* toggle 0 ON */
            click_in(win, NSMakePoint(20 + 1 + 64 + 16, 132)); /* toggle 2 ON */
            click_in(win, NSMakePoint(20 + 1 + 16, 132));      /* toggle 0 OFF */
            CHECK(![seg isSelectedForSegment:0] && [seg isSelectedForSegment:2],
                  "SelectAny toggles segments independently");
            CHECK(st.clicks.count == 3 && [st.clicks[2] integerValue] == 0 && ![st.selectedStates[2] boolValue],
                  "SelectAny reports clicked segment even when toggling off");

            /* Momentary mode */
            seg.trackingMode = NSSegmentSwitchTrackingMomentary;
            [st.clicks removeAllObjects];
            click_in(win, NSMakePoint(20 + 1 + 32 + 16, 132));
            CHECK(st.clicks.count == 1 && [st.clicks[0] integerValue] == 1 && seg.selectedSegment == -1,
                  "Momentary sends clicked segment in action and resets selection");
        }

        /* 5. NSSegmentedControl with template drawingHandler images + NSUserDefaultsController binding (Itsycal 0.29.0 pattern) */
        printf("step: segmented bindings and visual update\n");
        {
            NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
            NSString *szKey = @"ScionTestSizePreference";
            [ud setInteger:0 forKey:szKey];

            PrefObserver *obs = [PrefObserver new];
            [obs bind:@"sizePref" toObject:[NSUserDefaultsController sharedUserDefaultsController]
                 withKeyPath:[@"values." stringByAppendingString:szKey]
                 options:@{NSContinuouslyUpdatesValueBindingOption: @YES}];

            CGFloat h = ceil([NSFont systemFontOfSize:16].capHeight) + 2;
            NSArray<NSImage *> *imgs = @[make_aa_template_image(11, h), make_aa_template_image(13, h), make_aa_template_image(16, h)];
            NSSegmentedControl *sizePicker = [NSSegmentedControl segmentedControlWithImages:imgs
                                                                               trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                                     target:nil action:nil];
            for (NSInteger i = 0; i < 3; i++) [sizePicker setWidth:32 forSegment:i];
            sizePicker.frame = NSMakeRect(20, 60, 98, 24);
            [root addSubview:sizePicker];
            [sizePicker bind:@"selectedIndex" toObject:[NSUserDefaultsController sharedUserDefaultsController]
                        withKeyPath:[@"values." stringByAppendingString:szKey]
                        options:@{NSContinuouslyUpdatesValueBindingOption: @YES}];

            CHECK(sizePicker.selectedSegment == 0, "sizePicker initialized to segment 0 from binding");

            NSBitmapImageRep *before = [sizePicker bitmapImageRepForCachingDisplayInRect:sizePicker.bounds];
            [sizePicker cacheDisplayInRect:sizePicker.bounds toBitmapImageRep:before];
            unsigned long seg0Before = region_luma_sum(before, NSMakeRect(2, 2, 30, 20));
            unsigned long seg2Before = region_luma_sum(before, NSMakeRect(66, 2, 30, 20));
            CHECK(seg0Before > seg2Before, "segment 0 initially has higher brightness than unselected segment 2 (%lu vs %lu)", seg0Before, seg2Before);

            /* Click segment 2 (Large) */
            click_in(win, NSMakePoint(20 + 1 + 64 + 16, 72));
            CHECK(sizePicker.selectedSegment == 2, "clicking segment 2 updates sizePicker.selectedSegment (%ld)", (long)sizePicker.selectedSegment);
            CHECK([ud integerForKey:szKey] == 2 && obs.sizePref == 2 && obs.sizeChanges == 2,
                  "sizePicker click persists to NSUserDefaults (%ld) and notifies KVO observer once (%ld, changes=%ld)",
                  (long)[ud integerForKey:szKey], (long)obs.sizePref, (long)obs.sizeChanges);

            NSBitmapImageRep *after = [sizePicker bitmapImageRepForCachingDisplayInRect:sizePicker.bounds];
            [sizePicker cacheDisplayInRect:sizePicker.bounds toBitmapImageRep:after];
            unsigned long seg0After = region_luma_sum(after, NSMakeRect(2, 2, 30, 20));
            unsigned long seg2After = region_luma_sum(after, NSMakeRect(66, 2, 30, 20));
            CHECK(seg2After > seg0After, "visual selection pill moved to segment 2 (%lu vs %lu)", seg2After, seg0After);

            [sizePicker unbind:@"selectedIndex"];
            [obs unbind:@"sizePref"];
        }

        /* 6. Idle redraw & in-render invalidation prevention on NSToolbar window (Phase 3.1) */
        printf("step: toolbar idle redraw and in-render invalidation\n");
        {
            NSWindow *tbWin = [[NSWindow alloc] initWithContentRect:NSMakeRect(160, 160, 360, 220)
                                                          styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                            backing:NSBackingStoreBuffered defer:NO];
            tbWin.releasedWhenClosed = NO;
            TestToolbarDelegate *tbd = [TestToolbarDelegate new];
            Class tbCls = NSClassFromString(@"NSToolbar");
            id tb = [[tbCls alloc] initWithIdentifier:@"TestPrefsToolbar"];
            [tb performSelector:@selector(setDelegate:) withObject:tbd];
            tbWin.toolbar = tb;

            DrawCountingView *dcv = [[DrawCountingView alloc] initWithFrame:NSMakeRect(0, 0, 360, 220)];
            dcv.dirtyDuringDraw = YES;
            [tbWin.contentView addSubview:dcv];
            [tbWin makeKeyAndOrderFront:nil];
            [tbWin display];
            NSInteger drawsAfterFirst = dcv.draws;
            CHECK(drawsAfterFirst >= 1 && !tbWin.viewsNeedDisplay,
                  "in-render needsDisplay is suppressed and window is clean after display (draws=%ld, dirty=%d)",
                  (long)drawsAfterFirst, (int)tbWin.viewsNeedDisplay);

            dcv.dirtyDuringDraw = NO;
            for (int k = 0; k < 5; k++) {
                [tbWin layoutIfNeeded];
                [tbWin displayIfNeeded];
            }
            CHECK(dcv.draws == drawsAfterFirst && !tbWin.viewsNeedDisplay,
                  "idle toolbar window performs 0 extra redraws across 5 layout/displayIfNeeded passes (draws=%ld->%ld)",
                  (long)drawsAfterFirst, (long)dcv.draws);

            /* 7. Template drawingHandler rasterization cache */
            printf("step: template drawingHandler cache\n");
            NSMutableArray<NSNumber *> *dhCounts = [NSMutableArray arrayWithObjects:@0, @0, @0, nil];
            CGFloat fh = ceil([NSFont systemFontOfSize:16].capHeight) + 2;
            CGFloat sizes[3] = {11, 13, 16};
            NSMutableArray<NSImage *> *cachedImgs = [NSMutableArray array];
            for (NSInteger i = 0; i < 3; i++) {
                NSDictionary *attrs = @{NSFontAttributeName: [NSFont systemFontOfSize:sizes[i]]};
                NSSize ts = [@"Aa" sizeWithAttributes:attrs];
                NSImage *img = [NSImage imageWithSize:NSMakeSize(ceil(ts.width), fh) flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
                    dhCounts[(NSUInteger)i] = @([dhCounts[(NSUInteger)i] integerValue] + 1);
                    [@"Aa" drawAtPoint:NSMakePoint(0, 1 + [attrs[NSFontAttributeName] descender]) withAttributes:attrs];
                    return YES;
                }];
                img.template = YES;
                [cachedImgs addObject:img];
            }
            NSSegmentedControl *tbSizePicker = [NSSegmentedControl segmentedControlWithImages:cachedImgs
                                                                                 trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                                       target:nil action:nil];
            for (NSInteger i = 0; i < 3; i++) [tbSizePicker setWidth:32 forSegment:i];
            tbSizePicker.frame = NSMakeRect(220, 160, 98, 24);
            [tbWin.contentView addSubview:tbSizePicker];

            for (int r = 0; r < 8; r++) {
                NSBitmapImageRep *rep = [tbSizePicker bitmapImageRepForCachingDisplayInRect:tbSizePicker.bounds];
                [tbSizePicker cacheDisplayInRect:tbSizePicker.bounds toBitmapImageRep:rep];
            }
            CHECK([dhCounts[0] integerValue] == 1 && [dhCounts[1] integerValue] == 1 && [dhCounts[2] integerValue] == 1,
                  "template drawingHandler rasterizes once and hits cache across 8 draws (%ld,%ld,%ld)",
                  (long)[dhCounts[0] integerValue], (long)[dhCounts[1] integerValue], (long)[dhCounts[2] integerValue]);

            /* 8. Full 10-step toolbar segmented click -> NSUserDefaultsController -> KVO -> Sizer -> non-resizable Auto Layout resize */
            printf("step: full toolbar segmented binding and non-resizable window resize\n");
            NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
            NSString *key31 = @"ScionTestSizePref31";
            [ud setInteger:0 forKey:key31];

            SizerSim *sizer = [SizerSim new];
            [sizer bind:@"sizePreference" toObject:[NSUserDefaultsController sharedUserDefaultsController]
                   withKeyPath:[@"values." stringByAppendingString:key31]
                   options:@{NSContinuouslyUpdatesValueBindingOption: @YES}];
            [tbSizePicker bind:@"selectedIndex" toObject:[NSUserDefaultsController sharedUserDefaultsController]
                          withKeyPath:[@"values." stringByAppendingString:key31]
                          options:@{NSContinuouslyUpdatesValueBindingOption: @YES}];
            CHECK(tbSizePicker.selectedSegment == 0 && sizer.sizePreference == 0 && sizer.changes == 1,
                  "initial binding sets segment=0 and sizer=0 once (changes=%ld)", (long)sizer.changes);

            NSWindow *calWin = [[NSWindow alloc] initWithContentRect:NSMakeRect(40, 40, 160, 100)
                                                           styleMask:NSWindowStyleMaskTitled
                                                             backing:NSBackingStoreBuffered defer:NO];
            calWin.releasedWhenClosed = NO;
            SizeableBoxView *box = [[SizeableBoxView alloc] initWithFrame:NSZeroRect];
            box.translatesAutoresizingMaskIntoConstraints = NO;
            [calWin.contentView addSubview:box];
            [NSLayoutConstraint activateConstraints:@[
                [box.leadingAnchor constraintEqualToAnchor:calWin.contentView.leadingAnchor],
                [box.trailingAnchor constraintEqualToAnchor:calWin.contentView.trailingAnchor],
                [box.topAnchor constraintEqualToAnchor:calWin.contentView.topAnchor],
                [box.bottomAnchor constraintEqualToAnchor:calWin.contentView.bottomAnchor],
            ]];
            [[NSNotificationCenter defaultCenter] addObserver:box selector:@selector(sizeChanged:) name:kTestSizeChangedNotif object:sizer];
            [calWin makeKeyAndOrderFront:nil];
            [calWin layoutIfNeeded];

            /* Click segment 2 (Large) in toolbar window (host coordinates before +52 toolbar adjustment) */
            NSPoint seg2Pt = NSMakePoint(220 + 1 + 64 + 16, 172 - 52);
            click_in(tbWin, seg2Pt);
            [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
            [calWin layoutIfNeeded];
            CGFloat wLarge = [calWin contentRectForFrameRect:calWin.frame].size.width;
            CHECK(tbSizePicker.selectedSegment == 2 && [ud integerForKey:key31] == 2 &&
                  sizer.sizePreference == 2 && sizer.changes == 2,
                  "clicking segment 2 updates defaults and notifies Sizer exactly once (seg=%ld ud=%ld sizer=%ld changes=%ld)",
                  (long)tbSizePicker.selectedSegment, (long)[ud integerForKey:key31],
                  (long)sizer.sizePreference, (long)sizer.changes);
            CHECK(box.sizePref == 2 && wLarge >= 235.0,
                  "non-resizable Auto Layout window grows on Large size (box=%ld w=%.1f)", (long)box.sizePref, wLarge);

            /* Click segment 0 (Small) in toolbar window -> window must shrink back */
            NSPoint seg0Pt = NSMakePoint(220 + 1 + 16, 172 - 52);
            click_in(tbWin, seg0Pt);
            [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
            [calWin layoutIfNeeded];
            CGFloat wSmall = [calWin contentRectForFrameRect:calWin.frame].size.width;
            CHECK(tbSizePicker.selectedSegment == 0 && [ud integerForKey:key31] == 0 &&
                  sizer.sizePreference == 0 && sizer.changes == 3,
                  "clicking segment 0 updates defaults and notifies Sizer once (seg=%ld ud=%ld sizer=%ld changes=%ld)",
                  (long)tbSizePicker.selectedSegment, (long)[ud integerForKey:key31],
                  (long)sizer.sizePreference, (long)sizer.changes);
            CHECK(box.sizePref == 0 && wSmall <= 165.0,
                  "non-resizable Auto Layout window shrinks back on Small size (box=%ld w=%.1f)", (long)box.sizePref, wSmall);

            [[NSNotificationCenter defaultCenter] removeObserver:box];
            [tbSizePicker unbind:@"selectedIndex"];
            [sizer unbind:@"sizePreference"];
            [calWin close];
            [tbWin close];
        }

        /* 13. NSPopover.hasFullSizeContent (macOS 14.0+ public API) on NSPopover and custom subclass */
        {
            CustomTestPopover *pop = [[CustomTestPopover alloc] init];
            TestPopoverDelegate *pdel = [[TestPopoverDelegate alloc] init];
            pop.delegate = pdel;
            CHECK(pop.hasFullSizeContent == NO, "NSPopover.hasFullSizeContent defaults to NO");
            pop.hasFullSizeContent = YES;
            CHECK(pop.hasFullSizeContent == YES, "NSPopover.hasFullSizeContent setter/getter works on subclass");
            [pop setValue:@NO forKey:@"hasFullSizeContent"];
            CHECK(pop.hasFullSizeContent == NO, "NSPopover.hasFullSizeContent supports KVC");

            NSViewController *pvc = [[NSViewController alloc] init];
            pvc.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 140, 90)];
            pop.contentViewController = pvc;
            pop.contentSize = NSMakeSize(140, 90);
            [pop showRelativeToRect:NSMakeRect(10, 10, 20, 20) ofView:win.contentView preferredEdge:NSMinYEdge];
            CHECK(pop.isShown && pdel.willShows == 1 && pdel.didShows == 1,
                  "NSPopover shows and notifies delegate (shown=%d will=%ld did=%ld)",
                  pop.isShown, (long)pdel.willShows, (long)pdel.didShows);
            CHECK((pvc.view.window.styleMask & NSWindowStyleMaskFullSizeContentView) == 0,
                  "NSPopover panel omits NSWindowStyleMaskFullSizeContentView when hasFullSizeContent=NO");
            pop.hasFullSizeContent = YES;
            CHECK(pop.isShown && pop.hasFullSizeContent == YES &&
                  (pvc.view.window.styleMask & NSWindowStyleMaskFullSizeContentView) != 0,
                  "toggling hasFullSizeContent=YES applies NSWindowStyleMaskFullSizeContentView on backing panel");
            pop.hasFullSizeContent = NO;
            CHECK((pvc.view.window.styleMask & NSWindowStyleMaskFullSizeContentView) == 0,
                  "toggling hasFullSizeContent=NO clears NSWindowStyleMaskFullSizeContentView on backing panel");
            [pop close];
            CHECK(!pop.isShown && pdel.willCloses == 1 && pdel.didCloses == 1,
                  "NSPopover closes and notifies delegate (shown=%d will=%ld did=%ld)",
                  pop.isShown, (long)pdel.willCloses, (long)pdel.didCloses);
        }

        /* 14. AUD-14: NSButtonCell attributedTitle multi-run rendering & NSImage drawingHandler cache invalidation */
        {
            /* 14a. NSButtonCell attributed title preserves per-run foreground colors & styles */
            NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                            pixelsWide:160 pixelsHigh:40
                                                                         bitsPerSample:8 samplesPerPixel:4
                                                                              hasAlpha:YES isPlanar:NO
                                                                        colorSpaceName:NSCalibratedRGBColorSpace
                                                                           bytesPerRow:0 bitsPerPixel:0];
            NSGraphicsContext *gc = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext:gc];
            [[NSColor blackColor] setFill];
            NSRectFill(NSMakeRect(0, 0, 160, 40));

            NSMutableAttributedString *at = [[NSMutableAttributedString alloc] initWithString:@"MMMM NNNN"];
            [at addAttributes:@{ NSFontAttributeName: [NSFont boldSystemFontOfSize:16],
                                 NSForegroundColorAttributeName: [NSColor colorWithRed:1.0 green:0.0 blue:0.0 alpha:1.0],
                                 NSUnderlineStyleAttributeName: @(NSUnderlineStyleSingle) }
                        range:NSMakeRange(0, 4)];
            [at addAttributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:16],
                                 NSForegroundColorAttributeName: [NSColor colorWithRed:0.0 green:0.0 blue:1.0 alpha:1.0] }
                        range:NSMakeRange(5, 4)];

            NSButtonCell *bc = [[NSButtonCell alloc] init];
            bc.bordered = NO;
            bc.attributedTitle = at;
            [bc drawInteriorWithFrame:NSMakeRect(0, 0, 160, 40) inView:win.contentView];
            [NSGraphicsContext restoreGraphicsState];

            int redPx = 0, bluePx = 0;
            unsigned char *raw = [rep bitmapData];
            NSInteger bpr = [rep bytesPerRow];
            for (int y = 0; y < 40; y++) {
                for (int x = 0; x < 160; x++) {
                    unsigned char *px = raw + y * bpr + x * 4;
                    if (px[0] > 140 && px[1] < 60 && px[2] < 60) redPx++;
                    if (px[2] > 140 && px[0] < 60 && px[1] < 60) bluePx++;
                }
            }
            CHECK(redPx > 10 && bluePx > 10,
                  "AUD-14: NSButtonCell renders multi-run attributedTitle colors (redPx=%d bluePx=%d)", redPx, bluePx);

            /* 14b. NSSegmentedControl + NSImage drawingHandler cache: hits on static, invalidates on recache/size/appearance/CacheNever */
            __block int staticCalls = 0;
            NSImage *staticImg = [NSImage imageWithSize:NSMakeSize(14, 14) flipped:NO drawingHandler:^BOOL(NSRect dst) {
                staticCalls++;
                [[NSColor whiteColor] setFill];
                NSRectFill(dst);
                return YES;
            }];
            staticImg.template = YES;

            __block int dynCalls = 0;
            NSImage *dynImg = [NSImage imageWithSize:NSMakeSize(14, 14) flipped:NO drawingHandler:^BOOL(NSRect dst) {
                dynCalls++;
                [[NSColor whiteColor] setFill];
                NSRectFill(dst);
                return YES;
            }];
            dynImg.template = YES;
            dynImg.cacheMode = NSImageCacheNever;

            NSSegmentedControl *scTest = [[NSSegmentedControl alloc] initWithFrame:NSMakeRect(10, 10, 100, 26)];
            scTest.segmentCount = 2;
            [scTest setImage:staticImg forSegment:0];
            [scTest setImage:dynImg forSegment:1];
            [win.contentView addSubview:scTest];

            for (int d = 0; d < 3; d++) {
                scTest.needsDisplay = YES;
                [win display];
            }
            CHECK(staticCalls == 1, "AUD-14: static template drawingHandler cached across 3 draws (calls=%d)", staticCalls);
            CHECK(dynCalls == 3, "AUD-14: NSImageCacheNever drawingHandler re-rasterizes every draw (calls=%d)", dynCalls);

            [staticImg recache];
            scTest.needsDisplay = YES;
            [win display];
            CHECK(staticCalls == 2, "AUD-14: [NSImage recache] invalidates drawingHandler cache (calls=%d)", staticCalls);

            staticImg.size = NSMakeSize(16, 16);
            scTest.needsDisplay = YES;
            [win display];
            CHECK(staticCalls == 3, "AUD-14: changing NSImage.size invalidates drawingHandler cache (calls=%d)", staticCalls);

            scTest.appearance = [NSAppearance appearanceNamed:NSAppearanceNameVibrantDark];
            scTest.needsDisplay = YES;
            [win display];
            CHECK(staticCalls == 4, "AUD-14: changing appearance invalidates drawingHandler cache (calls=%d)", staticCalls);

            [scTest removeFromSuperview];
        }

        [win close];
        printf(fails ? "CONTROLS FAIL (%d)\n" : "CONTROLS OK\n", fails);
    }
    return fails != 0;
}
