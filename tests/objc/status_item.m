/* status_item.m: an NSStatusItem (icon in the notification area) with a title, an image and a menu.
   SCION_TEST_GUI reports the icons; SCION_TEST_CLICK clicks the first one, whose action opens a borderless window.
   "status_item tray": on Linux, the item as a tray sees it on the session bus (a StatusNotifierItem): its icon, and a
   click (Activate) that runs its action -> TRAY OK; hosts with their own notification area (Windows) only say so.
   "status_item traymenu": the item's menu as the tray reads it (com.canonical.dbusmenu): brought up to date by the
   menu's delegate when it is about to open, then a click on an item of its submenu runs that item's action. */
#import <AppKit/AppKit.h>
#include <stdlib.h>
#include <unistd.h>
int64_t _scion_ui(int op, uint64_t a, uint64_t b, uint64_t c, uint64_t d, uint64_t e);
static int g_tray, g_traymenu; static int64_t g_icon;
static const char *EXPECTED = "1 First (updated)\n2 -\n3 [x] Second\n4 Disabled (off)\n5 More>\n  6 Deep\n";
@interface Del : NSObject <NSApplicationDelegate, NSMenuDelegate> { NSStatusItem *_item; NSWindow *_pop; } @end
@implementation Del
- (void)menuNeedsUpdate:(NSMenu *)m { [m itemAtIndex:0].title = @"First (updated)"; }
- (void)nothing:(id)s { }
- (void)deep:(id)s { printf("TRAY MENU OK\n"); fflush(stdout); exit(0); }
- (void)traymenu {
    NSMenu *m = [[NSMenu alloc] initWithTitle:@""], *sub = [[NSMenu alloc] initWithTitle:@"More"];
    m.autoenablesItems = NO; m.delegate = self;
    [m addItemWithTitle:@"First" action:@selector(nothing:) keyEquivalent:@""].target = self;
    [m addItem:[NSMenuItem separatorItem]];
    NSMenuItem *i = [m addItemWithTitle:@"Second" action:@selector(nothing:) keyEquivalent:@""];
    i.target = self; i.state = NSControlStateValueOn;
    [m addItemWithTitle:@"Disabled" action:@selector(nothing:) keyEquivalent:@""].enabled = NO;
    [sub addItemWithTitle:@"Deep" action:@selector(deep:) keyEquivalent:@""].target = self;
    [m addItemWithTitle:@"More" action:NULL keyEquivalent:@""].submenu = sub;
    _item.menu = m;
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        usleep(300000);
        char layout[512] = "";
        int64_t r = _scion_ui(25 /* UI_TEST */, 13, 1, 3 /* the menu */, (uint64_t)layout, sizeof layout);
        if (!r) { printf("TRAY MENU OK (the host's own notification area)\n"); exit(0); }
        if (r < 0 || strcmp(layout, EXPECTED)) { printf("TRAY MENU FAIL: %s\n", r < 0 ? "not on the session bus" : layout); exit(1); }
        if (_scion_ui(25, 13, 1, 4 /* click */, 0, 6 /* Deep */) != 1) { printf("TRAY MENU FAIL: Event\n"); exit(1); }
        sleep(10);
        printf("TRAY MENU FAIL: the click did not reach the item\n"); exit(1);
    });
}
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    _item = [[[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength] retain];
    NSImage *img = [NSImage imageWithSize:NSMakeSize(18, 16) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [[NSColor blackColor] set];
        NSFrameRectWithWidth(NSInsetRect(r, 1, 1), 2);
        [@"6" drawAtPoint:NSMakePoint(5, 1) withAttributes:@{NSFontAttributeName: [NSFont boldSystemFontOfSize:11]}];
        return YES;
    }];
    img.template = YES;
    _item.button.image = img;
    _item.button.toolTip = @"NSStatusItem test";
    _item.button.target = self;
    _item.button.action = @selector(click:);
    [_item.button sendActionOn:NSEventMaskLeftMouseDown];
    printf("STATUS: thickness %.0f, button %s\n", [NSStatusBar systemStatusBar].thickness, _item.button ? "yes" : "no");
    fflush(stdout);
    if (g_traymenu) [self traymenu];
    if (g_tray) dispatch_async(dispatch_get_global_queue(0, 0), ^{
        usleep(300000);
        g_icon = _scion_ui(25 /* UI_TEST */, 13, 1 /* the first item */, 0, 0, 0);
        if (!g_icon) { printf("TRAY OK (the host's own notification area)\n"); exit(0); }
        if (g_icon < 0) { printf("TRAY FAIL: not on the session bus\n"); exit(1); }
        if (_scion_ui(25, 13, 1, 1 /* Activate */, 0, 0) != 1) { printf("TRAY FAIL: Activate\n"); exit(1); }
        sleep(10);
        printf("TRAY FAIL: Activate did not click\n"); exit(1);
    });
}
- (void)click:(id)s {
    NSRect r = _item.button.window.frame;
    _pop = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 150) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    _pop.title = @"popover";
    [_pop setFrameTopLeftPoint:NSMakePoint(NSMidX(r) - 100, NSMinY(r) - 2)];   /* under the icon, as on a Mac */
    [_pop orderFront:nil];
    BOOL onScreen = NSContainsRect([NSScreen mainScreen].frame, _pop.frame)
                 && (_item.button.window.occlusionState & NSWindowOcclusionStateVisible);   /* the item's window counts as shown */
    _pop.title = onScreen ? @"popover inside" : @"popover OUTSIDE";   /* SCION_TEST_GUI reports the titles */
    printf("STATUS: click, window %s\n", onScreen ? "on screen" : "OFF screen");
    if (g_tray) { printf(g_icon & 0xFFFF && g_icon >> 16 ? "TRAY OK (a %dx%d icon)\n" : "TRAY FAIL: no icon (%dx%d)\n", (int)(g_icon & 0xFFFF), (int)(g_icon >> 16)); fflush(stdout); exit(!(g_icon & 0xFFFF)); }
    if (!onScreen) printf("  icon %s, window %s, screen %s\n", [NSStringFromRect(r) UTF8String], [NSStringFromRect(_pop.frame) UTF8String], [NSStringFromRect([NSScreen mainScreen].frame) UTF8String]);
    fflush(stdout);
}
@end
int main(int argc, const char **argv) {
    @autoreleasepool {
        g_tray = argc > 1 && !strcmp(argv[1], "tray");
        g_traymenu = argc > 1 && !strcmp(argv[1], "traymenu");
        [NSApplication sharedApplication];
        Del *d = [[Del alloc] init];
        NSApp.delegate = d;
        [NSApp run];
    }
    return 0;
}
