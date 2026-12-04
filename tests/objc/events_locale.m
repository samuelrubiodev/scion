/* events_locale.m: regression tests for mouse forwarding in NSTextField/NSImageView,
 * NSTrackingArea mouseMoved: on firstResponder, NSWindow.ignoresMouseEvents,
 * NSLocale.preferredLanguages, and NSBundle localization fallback/selection. Prints "EVENTS LOCALE OK". */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>

static int fails;
#define CHECK(...) do { if (__VA_ARGS__) printf("ok   %s\n", #__VA_ARGS__); else { printf("FAIL %s (line %d)\n", #__VA_ARGS__, __LINE__); fails++; } } while (0)

@interface ForwardingParentView : NSView
@property int downs, drags, ups;
@end
@implementation ForwardingParentView
- (void)mouseDown:(NSEvent *)e { self.downs++; }
- (void)mouseDragged:(NSEvent *)e { self.drags++; }
- (void)mouseUp:(NSEvent *)e { self.ups++; }
@end

@interface TrackingFirstResponderView : NSView
@property int moves;
@end
@implementation TrackingFirstResponderView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)mouseMoved:(NSEvent *)e { self.moves++; }
@end

static NSEvent *make_mouse(NSEventType type, NSPoint pt, NSInteger winNum) {
    return [NSEvent mouseEventWithType:type location:pt modifierFlags:0 timestamp:1.0 windowNumber:winNum context:nil eventNumber:1 clickCount:1 pressure:1.0f];
}

static NSString *create_test_bundle(NSString *name) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"scion_loc_%@_%d.bundle", name, getpid()]];
    [fm removeItemAtPath:root error:nil];
    NSString *contents = [root stringByAppendingPathComponent:@"Contents"];
    NSString *res = [contents stringByAppendingPathComponent:@"Resources"];
    [fm createDirectoryAtPath:res withIntermediateDirectories:YES attributes:nil error:nil];

    NSString *plist =
        @"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        @"<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
        @"<plist version=\"1.0\"><dict>\n"
        @"<key>CFBundleIdentifier</key><string>dev.scion.test.locale</string>\n"
        @"<key>CFBundleDevelopmentRegion</key><string>en</string>\n"
        @"</dict></plist>\n";
    [plist writeToFile:[contents stringByAppendingPathComponent:@"Info.plist"] atomically:YES encoding:NSUTF8StringEncoding error:nil];

    NSDictionary<NSString *, NSString *> *strings = @{
        @"cs": @"\"Today\" = \"Dnes\";\n",
        @"de": @"\"Today\" = \"Heute\";\n",
        @"es": @"\"Today\" = \"Hoy\";\n",
        @"zh-Hans": @"\"Today\" = \"今天\";\n",
    };
    for (NSString *lang in strings) {
        NSString *lproj = [res stringByAppendingPathComponent:[lang stringByAppendingPathExtension:@"lproj"]];
        [fm createDirectoryAtPath:lproj withIntermediateDirectories:YES attributes:nil error:nil];
        [strings[lang] writeToFile:[lproj stringByAppendingPathComponent:@"Localizable.strings"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    return root;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];

        /* 1. Mouse forwarding from non-editable/non-selectable NSTextField & NSImageView */
        NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 240, 160)
                                                    styleMask:NSWindowStyleMaskBorderless
                                                      backing:NSBackingStoreBuffered
                                                        defer:NO];
        ForwardingParentView *parent = [[ForwardingParentView alloc] initWithFrame:NSMakeRect(0, 0, 240, 160)];
        win.contentView = parent;

        NSTextField *label = [NSTextField labelWithString:@"15"];
        label.frame = NSMakeRect(20, 20, 40, 24);
        [parent addSubview:label];

        NSImageView *imgView = [[NSImageView alloc] initWithFrame:NSMakeRect(80, 20, 40, 24)];
        [parent addSubview:imgView];

        NSTextField *editableField = [[NSTextField alloc] initWithFrame:NSMakeRect(140, 20, 60, 24)];
        editableField.editable = YES;
        [parent addSubview:editableField];

        NSInteger wn = win.windowNumber;
        [win sendEvent:make_mouse(NSEventTypeLeftMouseDown, NSMakePoint(30, 30), wn)];
        [win sendEvent:make_mouse(NSEventTypeLeftMouseDragged, NSMakePoint(32, 30), wn)];
        [win sendEvent:make_mouse(NSEventTypeLeftMouseUp, NSMakePoint(32, 30), wn)];
        CHECK(parent.downs == 1 && parent.drags == 1 && parent.ups == 1);

        [win sendEvent:make_mouse(NSEventTypeLeftMouseDown, NSMakePoint(95, 30), wn)];
        [win sendEvent:make_mouse(NSEventTypeLeftMouseDragged, NSMakePoint(96, 30), wn)];
        [win sendEvent:make_mouse(NSEventTypeLeftMouseUp, NSMakePoint(96, 30), wn)];
        CHECK(parent.downs == 2 && parent.drags == 2 && parent.ups == 2);

        [win sendEvent:make_mouse(NSEventTypeLeftMouseDown, NSMakePoint(160, 30), wn)];
        [win sendEvent:make_mouse(NSEventTypeLeftMouseUp, NSMakePoint(160, 30), wn)];
        CHECK(win.firstResponder == editableField && parent.downs == 2);

        /* 2. NSTrackingArea mouseMoved: delivered when owner is firstResponder and acceptsMouseMovedEvents == NO */
        TrackingFirstResponderView *trkView = [[TrackingFirstResponderView alloc] initWithFrame:NSMakeRect(0, 80, 120, 60)];
        NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                          options:NSTrackingMouseMoved | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                            owner:trkView
                                                         userInfo:nil];
        [trkView addTrackingArea:ta];
        [parent addSubview:trkView];
        CHECK([win makeFirstResponder:trkView] && win.firstResponder == trkView);

        win.acceptsMouseMovedEvents = NO;
        [win sendEvent:make_mouse(NSEventTypeMouseMoved, NSMakePoint(40, 100), wn)];
        CHECK(trkView.moves == 1);

        win.acceptsMouseMovedEvents = YES;
        [win sendEvent:make_mouse(NSEventTypeMouseMoved, NSMakePoint(45, 100), wn)];
        CHECK(trkView.moves == 2);

        /* 3. NSWindow.ignoresMouseEvents */
        CHECK(!win.ignoresMouseEvents);
        win.ignoresMouseEvents = YES;
        CHECK(win.ignoresMouseEvents);
        win.ignoresMouseEvents = NO;
        CHECK(!win.ignoresMouseEvents);

        /* 4. NSLocale & NSBundle localization selection (bundle without en.lproj or Base.lproj) */
        NSString *bpathEs = create_test_bundle(@"es");
        NSString *bpathEn = create_test_bundle(@"en");
        NSBundle *bEs = [NSBundle bundleWithPath:bpathEs];
        NSBundle *bEn = [NSBundle bundleWithPath:bpathEn];
        NSArray *locs = [bEs localizations];
        CHECK([locs containsObject:@"en"] && [locs containsObject:@"es"] && [locs containsObject:@"cs"]);

        CHECK([[[NSBundle preferredLocalizationsFromArray:locs forPreferences:@[@"es-ES", @"en-US"]] firstObject] isEqualToString:@"es"]);
        CHECK([[[NSBundle preferredLocalizationsFromArray:locs forPreferences:@[@"en-US"]] firstObject] isEqualToString:@"en"]);
        CHECK([[[NSBundle preferredLocalizationsFromArray:locs forPreferences:@[@"ja-JP"]] firstObject] isEqualToString:@"en"]);
        CHECK([[[NSBundle preferredLocalizationsFromArray:locs forPreferences:@[@"zh-Hans-CN"]] firstObject] isEqualToString:@"zh-Hans"]);

        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        id prevLangs = [ud objectForKey:@"AppleLanguages"];

        [ud setObject:@[@"es_ES", @"en-US"] forKey:@"AppleLanguages"];
        NSArray *pref = [NSLocale preferredLanguages];
        CHECK(pref.count >= 2 && [pref[0] isEqualToString:@"es-ES"] && [pref[1] isEqualToString:@"en-US"]);
        CHECK([[bEs localizedStringForKey:@"Today" value:@"Today" table:nil] isEqualToString:@"Hoy"]);

        [ud setObject:@[@"en-US"] forKey:@"AppleLanguages"];
        NSString *enStr = [bEn localizedStringForKey:@"Today" value:@"Today" table:nil];
        CHECK([enStr isEqualToString:@"Today"] && ![enStr isEqualToString:@"Dnes"]);

        if (prevLangs) [ud setObject:prevLangs forKey:@"AppleLanguages"];
        else [ud removeObjectForKey:@"AppleLanguages"];

        [[NSFileManager defaultManager] removeItemAtPath:bpathEs error:nil];
        [[NSFileManager defaultManager] removeItemAtPath:bpathEn error:nil];

        printf(fails ? "EVENTS LOCALE FAIL (%d)\n" : "EVENTS LOCALE OK\n", fails);
    }
    return fails != 0;
}
