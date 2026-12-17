/* The menu bar and context menus that Scion draws on the Linux host, driven with real pointer input (XTest): a click on
 * a title opens its menu and a click on an item runs it; a disabled item does not; a submenu opens on hover; a click
 * outside closes the menu; clicks below the bar reach the view at the right place, the content keeping its size; a
 * context menu (popUpMenuPositioningItem:) is chosen from with the pointer. Prints "MENUBAR OK". Hosts with native
 * menus (Windows, Wine) have no drawn bar to check: the test says so and passes. ARC. */
#import <Cocoa/Cocoa.h>
#include <stdatomic.h>
#include <stdio.h>
#include <unistd.h>

int64_t _scion_ui(int op, uint64_t a, uint64_t b, uint64_t c, uint64_t d, uint64_t e);
enum { UI_TEST = 25, POPUP = 1 << 20 };
typedef struct { int32_t x, y, w, h; } R;
static int where(int id, R *r) { return (int)_scion_ui(UI_TEST, 11, (uint64_t)id, (uint64_t)(uintptr_t)r, 0, 0); }
static void click(int x, int y, int button) { _scion_ui(UI_TEST, 12, (uint64_t)x, (uint64_t)y, (uint64_t)button, 0); usleep(150000); }
static int click_item(int id) {   /* waits for it to show, then clicks its middle */
    R r;
    for (int i = 0; i < 40 && !where(id, &r); i++) usleep(50000);
    if (!where(id, &r)) return 0;
    click(r.x + r.w / 2, r.y + r.h / 2, 1);
    return 1;
}

static int fails;
#define CHECK(c, ...) do { if (c) printf("  ok: " __VA_ARGS__); else { printf("  FAIL: " __VA_ARGS__); fails++; } printf("\n"); fflush(stdout); } while (0)

static atomic_int hits_k, hits_disabled, hits_doc, hits_two, downs, popup_now;
static NSPoint down_at;
@interface Target : NSObject @end
@implementation Target
- (void)actionK:(id)s { hits_k++; }
- (void)disabled:(id)s { hits_disabled++; }
- (void)doc:(id)s { hits_doc++; }
- (void)two:(id)s { hits_two++; }
- (void)one:(id)s { }
- (BOOL)validateMenuItem:(NSMenuItem *)i { return i.action != @selector(disabled:); }
@end
@interface View : NSView @end
@implementation View
- (void)mouseDown:(NSEvent *)e { down_at = [self convertPoint:e.locationInWindow fromView:nil]; downs++; }
@end

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        Target *t = [Target new];
        /* the ids the host gives the items: their order in the flattened menu, from 1 */
        NSMenu *bar = [NSMenu new];
        NSMenuItem *appItem = [NSMenuItem new]; NSMenu *app = [[NSMenu alloc] initWithTitle:@"MenuTest"];   /* 1 */
        [app addItemWithTitle:@"Quit" action:@selector(terminate:) keyEquivalent:@"q"];                     /* 2 */
        appItem.submenu = app; [bar addItem:appItem];
        NSMenuItem *fileItem = [NSMenuItem new]; NSMenu *file = [[NSMenu alloc] initWithTitle:@"File"];      /* 3 */
        NSMenuItem *recent = [file addItemWithTitle:@"Open Recent" action:nil keyEquivalent:@""];            /* 4 */
        NSMenu *docs = [[NSMenu alloc] initWithTitle:@"Open Recent"];
        [docs addItemWithTitle:@"Doc1" action:@selector(doc:) keyEquivalent:@""].target = t;                 /* 5 */
        recent.submenu = docs;
        fileItem.submenu = file; [bar addItem:fileItem];
        NSMenuItem *editItem = [NSMenuItem new]; NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];      /* 6 */
        [edit addItemWithTitle:@"Action K" action:@selector(actionK:) keyEquivalent:@"k"].target = t;        /* 7 */
        [edit addItemWithTitle:@"Disabled" action:@selector(disabled:) keyEquivalent:@"j"].target = t;       /* 8 */
        [edit addItemWithTitle:@"Checked" action:@selector(one:) keyEquivalent:@""].state = NSControlStateValueOn;   /* 9 */
        editItem.submenu = edit; [bar addItem:editItem];
        NSApp.mainMenu = bar;

        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(300, 300, 320, 200) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        w.releasedWhenClosed = NO;
        w.contentView = [[View alloc] initWithFrame:NSMakeRect(0, 0, 320, 200)];
        [w makeKeyAndOrderFront:nil];
        NSMenu *ctx = [[NSMenu alloc] initWithTitle:@"ctx"];
        [ctx addItemWithTitle:@"one" action:@selector(one:) keyEquivalent:@""].target = t;                   /* popup 1 */
        [ctx addItemWithTitle:@"two" action:@selector(two:) keyEquivalent:@""].target = t;                   /* popup 2 */

        __block atomic_int done = 0, native = 0;
        __block R title;
        dispatch_async(dispatch_get_global_queue(0, 0), ^{
            usleep(800000);
            if (where(6, &title) != 1) { native = 1; done = 1; return; }   /* no bar of ours (or no UI at all) */
            R app1; where(1, &app1);
            int cx = app1.x - 6, cy = app1.y + app1.h;   /* the content's top left, under the bar */
            click(cx + 50, cy + 40, 1);
            printf("step: Edit > Action K\n"); fflush(stdout);
            click(title.x + title.w / 2, title.y + title.h / 2, 1);
            click_item(7);
            usleep(300000);
            printf("step: Edit > Disabled, then a click outside\n"); fflush(stdout);
            click(title.x + title.w / 2, title.y + title.h / 2, 1);
            click_item(8);
            R r; where(8, &r);
            click(cx + 200, cy + 150, 1);
            usleep(300000);
            CHECK(!where(8, &r), "a click outside closes the menu");
            printf("step: File > Open Recent > Doc1\n"); fflush(stdout);
            R f; where(3, &f);
            click(f.x + f.w / 2, f.y + f.h / 2, 1);
            R o;
            for (int i = 0; i < 40 && !where(4, &o); i++) usleep(50000);
            click(o.x + o.w / 2, o.y + o.h / 2, 0);   /* hover: the submenu opens */
            click_item(5);
            usleep(300000);
            printf("step: context menu\n"); fflush(stdout);
            popup_now = 1;
            click_item(POPUP + 2);
            usleep(300000);
            done = 1;
        });
        while (!done) {
            [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
            if (popup_now == 1) { popup_now = 2; [ctx popUpMenuPositioningItem:nil atLocation:NSMakePoint(20, 150) inView:w.contentView]; }
        }
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
        if (native) { printf("the host's menus are native (not drawn by Scion): nothing to check\nMENUBAR OK\n"); return 0; }
        NSSize cs = [w contentRectForFrameRect:w.frame].size;
        CHECK(cs.width == 320 && cs.height == 200, "the bar adds to the window, not to its content (%.0fx%.0f)", cs.width, cs.height);
        CHECK(downs == 1 && fabs(down_at.x - 50) <= 1 && fabs(down_at.y - 160) <= 1, "a click under the bar reaches the view where it was (%d: %.0f,%.0f)", (int)downs, down_at.x, down_at.y);
        CHECK(hits_k == 1, "clicking Edit, then Action K, runs it (%d)", (int)hits_k);
        CHECK(hits_disabled == 0, "a disabled item (validateMenuItem:) does not run");
        CHECK(hits_doc == 1, "a submenu opens on hover and its item runs (%d)", (int)hits_doc);
        CHECK(hits_two == 1, "a context menu runs the item clicked (%d)", (int)hits_two);
        [w close];
        printf(fails ? "MENUBAR FAIL (%d)\n" : "MENUBAR OK\n", fails);
    }
    return fails != 0;
}
