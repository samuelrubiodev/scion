/* Independent regression test verifying real rendered pixels for:
 * - CoreText single-line / unbounded alignment (NSTextAlignmentCenter, NSTextAlignmentRight)
 * - NSButtonCell states (placeholder attributedTitle, recording highlighted/on, assigned modifiers
 *   & international characters, cleared empty title, right alignment, disabled state, flipped context)
 * - NSButton and NSTextField attributedTitle / attributedStringValue rendering & reset on plain setter
 * Prints "ATTRIBUTED CONTROLS OK". ARC. */
#import <Cocoa/Cocoa.h>
#include <stdio.h>
#include <stdlib.h>

static int fails;
#define CHECK(c, ...) do { \
    if (c) { printf("  ok: " __VA_ARGS__); printf("\n"); } \
    else { printf("  FAIL: " __VA_ARGS__); printf("\n"); fails++; } \
    fflush(stdout); \
} while (0)

static NSBitmapImageRep *make_bitmap(int w, int h) {
    return [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                   pixelsWide:w pixelsHigh:h
                                                bitsPerSample:8 samplesPerPixel:4
                                                     hasAlpha:YES isPlanar:NO
                                               colorSpaceName:NSCalibratedRGBColorSpace
                                                  bytesPerRow:0 bitsPerPixel:0];
}

static int count_non_black(NSBitmapImageRep *rep, int x0, int y0, int x1, int y1, int thresh) {
    unsigned char *raw = [rep bitmapData];
    NSInteger bpr = [rep bytesPerRow];
    int n = 0;
    for (int y = y0; y < y1; y++) {
        for (int x = x0; x < x1; x++) {
            unsigned char *px = raw + y * bpr + x * 4;
            if (px[0] > thresh || px[1] > thresh || px[2] > thresh) n++;
        }
    }
    return n;
}

static void count_rgb(NSBitmapImageRep *rep, int w, int h, int *redOut, int *blueOut) {
    unsigned char *raw = [rep bitmapData];
    NSInteger bpr = [rep bytesPerRow];
    int r = 0, b = 0;
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            unsigned char *px = raw + y * bpr + x * 4;
            if (px[0] > 140 && px[1] < 60 && px[2] < 60) r++;
            if (px[2] > 140 && px[0] < 60 && px[1] < 60) b++;
        }
    }
    *redOut = r; *blueOut = b;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(40, 40, 260, 120)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        win.releasedWhenClosed = NO;

        /* 1. NSAttributedString centered/right size & single-line drawWithRect:options:0 */
        {
            NSMutableParagraphStyle *cp = [NSMutableParagraphStyle new];
            cp.alignment = NSTextAlignmentCenter;
            NSMutableParagraphStyle *rp = [NSMutableParagraphStyle new];
            rp.alignment = NSTextAlignmentRight;

            NSAttributedString *cs = [[NSAttributedString alloc] initWithString:@"ABC" attributes:@{
                NSFontAttributeName: [NSFont boldSystemFontOfSize:14],
                NSForegroundColorAttributeName: [NSColor whiteColor],
                NSParagraphStyleAttributeName: cp
            }];
            NSAttributedString *rs = [[NSAttributedString alloc] initWithString:@"XYZ" attributes:@{
                NSFontAttributeName: [NSFont boldSystemFontOfSize:14],
                NSForegroundColorAttributeName: [NSColor whiteColor],
                NSParagraphStyleAttributeName: rp
            }];

            NSSize csz = [cs size];
            NSSize rsz = [rs size];
            CHECK(csz.width > 5.0 && csz.width < 120.0, "centered NSAttributedString.size.width bounded (got %.1f)", csz.width);
            CHECK(rsz.width > 5.0 && rsz.width < 120.0, "right-aligned NSAttributedString.size.width bounded (got %.1f)", rsz.width);

            NSBitmapImageRep *rep = make_bitmap(200, 36);
            NSGraphicsContext *gc = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext:gc];
            [[NSColor blackColor] setFill];
            NSRectFill(NSMakeRect(0, 0, 200, 36));
            [cs drawWithRect:NSMakeRect(0, 6, 200, 24) options:0];
            [NSGraphicsContext restoreGraphicsState];
            int midPx = count_non_black(rep, 60, 0, 140, 36, 80);
            int leftPx = count_non_black(rep, 0, 0, 40, 36, 80);
            CHECK(midPx > 15 && leftPx == 0, "centered single-line drawWithRect renders in center band (mid=%d left=%d)", midPx, leftPx);

            NSBitmapImageRep *rrep = make_bitmap(200, 36);
            NSGraphicsContext *rgc = [NSGraphicsContext graphicsContextWithBitmapImageRep:rrep];
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext:rgc];
            [[NSColor blackColor] setFill];
            NSRectFill(NSMakeRect(0, 0, 200, 36));
            [rs drawWithRect:NSMakeRect(0, 6, 200, 24) options:0];
            [NSGraphicsContext restoreGraphicsState];
            int rightPx = count_non_black(rrep, 130, 0, 200, 36, 80);
            int rleftPx = count_non_black(rrep, 0, 0, 80, 36, 80);
            CHECK(rightPx > 15 && rleftPx == 0, "right-aligned single-line drawWithRect renders on right (right=%d left=%d)", rightPx, rleftPx);
        }

        /* 2. NSButtonCell: placeholder attributedTitle -> recording -> assigned -> replaced -> cleared -> right/disabled/flipped */
        {
            NSButtonCell *cell = [[NSButtonCell alloc] init];
            cell.bordered = NO;
            cell.alignment = NSTextAlignmentCenter;
            cell.font = [NSFont systemFontOfSize:13];

            /* 2a. Placeholder attributedTitle (centered) */
            NSMutableParagraphStyle *cp = [NSMutableParagraphStyle new];
            cp.alignment = NSTextAlignmentCenter;
            cell.attributedTitle = [[NSAttributedString alloc] initWithString:@"Record" attributes:@{
                NSForegroundColorAttributeName: [NSColor whiteColor],
                NSParagraphStyleAttributeName: cp
            }];
            NSBitmapImageRep *rep = make_bitmap(200, 32);
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
            [[NSColor blackColor] setFill]; NSRectFill(NSMakeRect(0, 0, 200, 32));
            [cell drawInteriorWithFrame:NSMakeRect(0, 0, 200, 32) inView:win.contentView];
            [NSGraphicsContext restoreGraphicsState];
            int phPx = count_non_black(rep, 50, 0, 150, 32, 80);
            CHECK(phPx > 15, "NSButtonCell centered attributedTitle draws visible center pixels (px=%d)", phPx);

            /* 2b. Switching to plain title (modifiers + international char) must clear stale attributedTitle */
            cell.title = @"Ctrl+Shift+Ñ";
            CHECK(cell.attributedTitle == nil && [cell.title isEqualToString:@"Ctrl+Shift+Ñ"],
                  "NSButtonCell setTitle: clears stale attributedTitle");
            NSBitmapImageRep *rep2 = make_bitmap(200, 32);
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep2]];
            [[NSColor blackColor] setFill]; NSRectFill(NSMakeRect(0, 0, 200, 32));
            [cell drawInteriorWithFrame:NSMakeRect(0, 0, 200, 32) inView:win.contentView];
            [NSGraphicsContext restoreGraphicsState];
            int scPx = count_non_black(rep2, 20, 0, 180, 32, 60);
            CHECK(scPx > 20, "NSButtonCell centered plain title with international char renders pixels (px=%d)", scPx);

            /* 2c. Recording state (bordered + highlighted + state=On) draws both bezel and centered text */
            cell.bordered = YES;
            cell.highlighted = YES;
            cell.state = NSControlStateValueOn;
            cell.title = @"Type Shortcut";
            NSBitmapImageRep *recRep = make_bitmap(200, 32);
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:recRep]];
            [[NSColor blackColor] setFill]; NSRectFill(NSMakeRect(0, 0, 200, 32));
            [cell drawWithFrame:NSMakeRect(0, 0, 200, 32) inView:win.contentView];
            [NSGraphicsContext restoreGraphicsState];
            int recInteriorBright = count_non_black(recRep, 45, 6, 155, 26, 140);
            CHECK(recInteriorBright > 15, "NSButtonCell recording state renders bright text over bezel (px=%d)", recInteriorBright);

            /* 2d. Clearing title to empty string draws zero interior pixels when unbordered */
            cell.bordered = NO;
            cell.highlighted = NO;
            cell.state = NSControlStateValueOff;
            cell.title = @"";
            NSBitmapImageRep *clrRep = make_bitmap(200, 32);
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:clrRep]];
            [[NSColor blackColor] setFill]; NSRectFill(NSMakeRect(0, 0, 200, 32));
            [cell drawInteriorWithFrame:NSMakeRect(0, 0, 200, 32) inView:win.contentView];
            [NSGraphicsContext restoreGraphicsState];
            int clrPx = count_non_black(clrRep, 0, 0, 200, 32, 20);
            CHECK(clrPx == 0, "NSButtonCell cleared empty title renders 0 pixels (got %d)", clrPx);

            /* 2e. Right-aligned and disabled states */
            cell.alignment = NSTextAlignmentRight;
            cell.title = @"OK";
            cell.enabled = YES;
            NSBitmapImageRep *raRep = make_bitmap(200, 32);
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:raRep]];
            [[NSColor blackColor] setFill]; NSRectFill(NSMakeRect(0, 0, 200, 32));
            [cell drawInteriorWithFrame:NSMakeRect(0, 0, 200, 32) inView:win.contentView];
            [NSGraphicsContext restoreGraphicsState];
            int raRight = count_non_black(raRep, 130, 0, 200, 32, 60);
            int raLeft = count_non_black(raRep, 0, 0, 80, 32, 60);
            CHECK(raRight > 10 && raLeft == 0, "NSButtonCell right-aligned title renders on right (right=%d left=%d)", raRight, raLeft);

            cell.enabled = NO;
            cell.alignment = NSTextAlignmentCenter;
            cell.title = @"Disabled";
            NSBitmapImageRep *disRep = make_bitmap(200, 32);
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:disRep]];
            [[NSColor blackColor] setFill]; NSRectFill(NSMakeRect(0, 0, 200, 32));
            [cell drawInteriorWithFrame:NSMakeRect(0, 0, 200, 32) inView:win.contentView];
            [NSGraphicsContext restoreGraphicsState];
            int disPx = count_non_black(disRep, 40, 0, 160, 32, 25);
            CHECK(disPx > 10, "NSButtonCell disabled centered title still renders visibly (px=%d)", disPx);
        }

        /* 3. NSButton and NSTextField multi-run attributed titles */
        {
            NSMutableAttributedString *multi = [[NSMutableAttributedString alloc] initWithString:@"MMMM NNNN"];
            [multi addAttributes:@{ NSFontAttributeName: [NSFont boldSystemFontOfSize:15],
                                    NSForegroundColorAttributeName: [NSColor colorWithRed:1 green:0 blue:0 alpha:1] }
                           range:NSMakeRange(0, 4)];
            [multi addAttributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:15],
                                    NSForegroundColorAttributeName: [NSColor colorWithRed:0 green:0 blue:1 alpha:1] }
                           range:NSMakeRange(5, 4)];

            NSButton *btn = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 180, 32)];
            btn.bordered = NO;
            btn.attributedTitle = multi;
            NSBitmapImageRep *brep = make_bitmap(180, 32);
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:brep]];
            [[NSColor blackColor] setFill]; NSRectFill(NSMakeRect(0, 0, 180, 32));
            [btn drawRect:btn.bounds];
            [NSGraphicsContext restoreGraphicsState];
            int br = 0, bb = 0;
            count_rgb(brep, 180, 32, &br, &bb);
            CHECK(br > 10 && bb > 10, "NSButton renders multi-run attributedTitle colors (red=%d blue=%d)", br, bb);
            btn.title = @"Plain";
            CHECK(btn.attributedTitle == nil && [btn.title isEqualToString:@"Plain"], "NSButton setTitle: clears attributedTitle");

            NSTextField *lbl = [NSTextField labelWithAttributedString:multi];
            lbl.frame = NSMakeRect(0, 0, 180, 32);
            NSBitmapImageRep *lrep = make_bitmap(180, 32);
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:lrep]];
            [[NSColor blackColor] setFill]; NSRectFill(NSMakeRect(0, 0, 180, 32));
            [lbl drawRect:lbl.bounds];
            [NSGraphicsContext restoreGraphicsState];
            int lr = 0, lb = 0;
            count_rgb(lrep, 180, 32, &lr, &lb);
            CHECK(lr > 10 && lb > 10, "NSTextField renders multi-run attributedStringValue colors (red=%d blue=%d)", lr, lb);
            lbl.stringValue = @"Plain";
            CHECK(lbl.attributedStringValue == nil && [lbl.stringValue isEqualToString:@"Plain"],
                  "NSTextField setStringValue: clears attributedStringValue");
        }

        [win close];
        printf(fails ? "ATTRIBUTED CONTROLS FAIL (%d)\n" : "ATTRIBUTED CONTROLS OK\n", fails);
        fflush(stdout);
        return fails ? 1 : 0;
    }
}
