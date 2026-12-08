/* Independent regression test for NSWindow logical keyWindow/mainWindow state machine,
 * NSPanel key-without-main semantics, app activation/deactivation, zero duplicate focus
 * notifications across repeated makeKeyAndOrderFront:/setFrame:, hide/close/reuse, and
 * keyboard event / responder chain delivery. Prints "WINDOW FOCUS OK". ARC. */
#import <Cocoa/Cocoa.h>
#include <stdio.h>
#include <stdlib.h>

static int fails;
#define CHECK(c, ...) do { \
    if (c) { printf("  ok: " __VA_ARGS__); printf("\n"); } \
    else { printf("  FAIL: " __VA_ARGS__); printf("\n"); fails++; } \
    fflush(stdout); \
} while (0)

@interface FocusDelegate : NSObject <NSWindowDelegate>
@property (nonatomic) int becameKey, resignedKey, becameMain, resignedMain, willClose;
@end
@implementation FocusDelegate
- (void)windowDidBecomeKey:(NSNotification *)n { _becameKey++; }
- (void)windowDidResignKey:(NSNotification *)n { _resignedKey++; }
- (void)windowDidBecomeMain:(NSNotification *)n { _becameMain++; }
- (void)windowDidResignMain:(NSNotification *)n { _resignedMain++; }
- (void)windowWillClose:(NSNotification *)n { _willClose++; }
@end

@interface KeyCaptureView : NSView
@property (nonatomic) int keyDownCount;
@property (nonatomic) int actionCount;
@property (nonatomic, copy) NSString *lastChars;
@end
@implementation KeyCaptureView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)e { _keyDownCount++; self.lastChars = e.characters; }
- (void)customWindowAction:(id)sender { _actionCount++; }
@end

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable;

        NSWindow *w1 = [[NSWindow alloc] initWithContentRect:NSMakeRect(60, 60, 320, 200)
            styleMask:style backing:NSBackingStoreBuffered defer:NO];
        w1.releasedWhenClosed = NO;
        w1.title = @"W1";
        FocusDelegate *d1 = [FocusDelegate new];
        w1.delegate = d1;

        NSWindow *w2 = [[NSWindow alloc] initWithContentRect:NSMakeRect(120, 120, 320, 200)
            styleMask:style backing:NSBackingStoreBuffered defer:NO];
        w2.releasedWhenClosed = NO;
        w2.title = @"W2";
        FocusDelegate *d2 = [FocusDelegate new];
        w2.delegate = d2;

        KeyCaptureView *kv = [[KeyCaptureView alloc] initWithFrame:NSMakeRect(0, 0, 320, 200)];
        [w2.contentView addSubview:kv];
        [w2 makeFirstResponder:kv];

        NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(200, 200, 240, 140)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        panel.releasedWhenClosed = NO;
        panel.title = @"Inspector";
        FocusDelegate *dp = [FocusDelegate new];
        panel.delegate = dp;

        __block int noteBecomeKey = 0, noteResignKey = 0, noteBecomeMain = 0, noteResignMain = 0;
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        id o1 = [nc addObserverForName:NSWindowDidBecomeKeyNotification object:w1 queue:nil usingBlock:^(NSNotification *n){ noteBecomeKey++; }];
        id o2 = [nc addObserverForName:NSWindowDidResignKeyNotification object:w1 queue:nil usingBlock:^(NSNotification *n){ noteResignKey++; }];
        id o3 = [nc addObserverForName:NSWindowDidBecomeMainNotification object:w1 queue:nil usingBlock:^(NSNotification *n){ noteBecomeMain++; }];
        id o4 = [nc addObserverForName:NSWindowDidResignMainNotification object:w1 queue:nil usingBlock:^(NSNotification *n){ noteResignMain++; }];

        /* 1. Initial makeKeyAndOrderFront: on regular NSWindow */
        [w1 makeKeyAndOrderFront:nil];
        CHECK(w1.isKeyWindow && w1.isMainWindow, "w1 becomes both key and main");
        CHECK([NSApp keyWindow] == w1 && [NSApp mainWindow] == w1, "NSApp keyWindow and mainWindow are w1");
        CHECK([NSApp isActive], "NSApp isActive after makeKeyAndOrderFront:");
        CHECK(d1.becameKey == 1 && d1.becameMain == 1, "w1 delegate becameKey=1 becameMain=1 (got %d/%d)", d1.becameKey, d1.becameMain);
        CHECK(noteBecomeKey == 1 && noteBecomeMain == 1, "w1 notifications becameKey=1 becameMain=1 (got %d/%d)", noteBecomeKey, noteBecomeMain);

        /* 2. Repeated makeKeyAndOrderFront: and geometry refresh must not clobber or duplicate */
        [w1 makeKeyAndOrderFront:nil];
        [w1 setFrame:NSMakeRect(80, 80, 360, 220) display:YES];
        CHECK(w1.isKeyWindow && w1.isMainWindow, "w1 stays key and main after setFrame:/_mwRefresh");
        CHECK(d1.becameKey == 1 && d1.resignedKey == 0 && d1.becameMain == 1 && d1.resignedMain == 0,
              "no duplicate callbacks after repeated makeKeyAndOrderFront:/setFrame: (%d/%d/%d/%d)",
              d1.becameKey, d1.resignedKey, d1.becameMain, d1.resignedMain);

        /* 3. NSPanel becomes keyWindow without stealing mainWindow */
        CHECK(panel.canBecomeKeyWindow && !panel.canBecomeMainWindow, "NSPanel canBecomeKeyWindow=YES, canBecomeMainWindow=NO");
        [panel makeKeyAndOrderFront:nil];
        CHECK(panel.isKeyWindow && !panel.isMainWindow, "panel is key but not main");
        CHECK([NSApp keyWindow] == panel && [NSApp mainWindow] == w1, "NSApp keyWindow=panel while mainWindow remains w1");
        CHECK(!w1.isKeyWindow && w1.isMainWindow, "w1 resigned key while staying main");
        CHECK(d1.resignedKey == 1 && d1.resignedMain == 0 && dp.becameKey == 1 && dp.becameMain == 0,
              "panel transition callbacks exact (w1 resign=%d/%d, panel become=%d/%d)",
              d1.resignedKey, d1.resignedMain, dp.becameKey, dp.becameMain);

        /* 4. Second NSWindow takes both key and main */
        [w2 makeKeyAndOrderFront:nil];
        CHECK([NSApp keyWindow] == w2 && [NSApp mainWindow] == w2, "w2 is now both key and main");
        CHECK(!panel.isKeyWindow && !w1.isMainWindow, "panel resigned key and w1 resigned main");
        CHECK(dp.resignedKey == 1 && d1.resignedMain == 1 && d2.becameKey == 1 && d2.becameMain == 1,
              "w2 transition callbacks exact (dp resignKey=%d, d1 resignMain=%d, d2 become=%d/%d)",
              dp.resignedKey, d1.resignedMain, d2.becameKey, d2.becameMain);

        /* 5. Responder chain action resolution & keyboard event delivery on w2 */
        id resolved = [NSApp targetForAction:@selector(customWindowAction:) to:nil from:nil];
        CHECK(resolved == kv, "targetForAction: resolves through keyWindow firstResponder");
        CHECK([NSApp sendAction:@selector(customWindowAction:) to:nil from:nil] && kv.actionCount == 1,
              "sendAction: delivers to keyWindow firstResponder");
        NSEvent *ke = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0
            timestamp:0 windowNumber:w2.windowNumber context:nil characters:@"a" charactersIgnoringModifiers:@"a"
            isARepeat:NO keyCode:0];
        [w2 sendEvent:ke];
        CHECK(kv.keyDownCount == 1 && [kv.lastChars isEqualToString:@"a"],
              "keyDown: delivered to w2 firstResponder (count=%d chars=%s)", kv.keyDownCount, kv.lastChars.UTF8String);

        /* 6. orderOut: resigns key and main */
        [w2 orderOut:nil];
        CHECK(!w2.isVisible && !w2.isKeyWindow && !w2.isMainWindow, "orderOut: clears visible/key/main on w2");
        CHECK([NSApp keyWindow] == nil && [NSApp mainWindow] == nil, "no key/main window after w2 orderOut:");
        CHECK(d2.resignedKey == 1 && d2.resignedMain == 1, "w2 resigned key/main once on orderOut:");

        /* 7. App deactivation resigns active, key, and main cleanly */
        [w1 makeKeyAndOrderFront:nil];
        CHECK(w1.isKeyWindow && w1.isMainWindow && [NSApp isActive], "w1 re-acquired key/main");
        [NSApp deactivate];
        CHECK(![NSApp isActive] && !w1.isKeyWindow && !w1.isMainWindow, "deactivate clears app active and w1 key/main");
        CHECK([NSApp keyWindow] == nil && [NSApp mainWindow] == nil, "NSApp key/main nil when inactive");
        CHECK(d1.resignedKey == 2 && d1.resignedMain == 2, "w1 resign counts after deactivate (%d/%d)", d1.resignedKey, d1.resignedMain);

        /* 8. close and reuse */
        [w1 makeKeyAndOrderFront:nil];
        CHECK(w1.isKeyWindow && w1.isMainWindow && [NSApp isActive], "w1 active before close");
        [w1 close];
        CHECK(!w1.isVisible && !w1.isKeyWindow && !w1.isMainWindow && d1.willClose == 1,
              "close clears key/main/visible and fires windowWillClose once");
        [w1 makeKeyAndOrderFront:nil];
        CHECK(w1.isVisible && w1.isKeyWindow && w1.isMainWindow, "reusable window regains key/main on reopen");

        [nc removeObserver:o1]; [nc removeObserver:o2]; [nc removeObserver:o3]; [nc removeObserver:o4];
        [panel close]; [w2 close]; [w1 close];

        printf(fails ? "WINDOW FOCUS FAIL (%d)\n" : "WINDOW FOCUS OK\n", fails);
        fflush(stdout);
        return fails ? 1 : 0;
    }
}
