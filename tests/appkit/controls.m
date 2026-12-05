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
            CHECK([ud integerForKey:szKey] == 2 && obs.sizePref == 2 && obs.sizeChanges >= 2,
                  "sizePicker click persists to NSUserDefaults (%ld) and notifies KVO observer (%ld)",
                  (long)[ud integerForKey:szKey], (long)obs.sizePref);

            NSBitmapImageRep *after = [sizePicker bitmapImageRepForCachingDisplayInRect:sizePicker.bounds];
            [sizePicker cacheDisplayInRect:sizePicker.bounds toBitmapImageRep:after];
            unsigned long seg0After = region_luma_sum(after, NSMakeRect(2, 2, 30, 20));
            unsigned long seg2After = region_luma_sum(after, NSMakeRect(66, 2, 30, 20));
            CHECK(seg2After > seg0After, "visual selection pill moved to segment 2 (%lu vs %lu)", seg2After, seg0After);

            [sizePicker unbind:@"selectedIndex"];
            [obs unbind:@"sizePref"];
        }

        [win close];
        printf(fails ? "CONTROLS FAIL (%d)\n" : "CONTROLS OK\n", fails);
    }
    return fails != 0;
}
