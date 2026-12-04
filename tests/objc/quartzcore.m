/* quartzcore.m: CALayer (cornerCurve, mask, transform), CATransform3D, CAShapeLayer, NSCountedSet,
 * NSDateComponentsFormatter, NSImageSymbolConfiguration, NSPasteboardItem, NSWindow.accessibilityElement,
 * and NSColor systemFill colors. Prints "QUARTZCORE OK". */
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#include <math.h>
#include <stdio.h>

static int fails;
#define CHECK(...) do { if (__VA_ARGS__) printf("ok   %s\n", #__VA_ARGS__); else { printf("FAIL %s (line %d)\n", #__VA_ARGS__, __LINE__); fails++; } } while (0)

@interface LayerWatcher : NSObject
@property int changes;
@end
@implementation LayerWatcher
- (void)_mwLayerChanged { self.changes++; }
@end

int main(void) {
    @autoreleasepool {
        /* CALayer.cornerCurve */
        CHECK([kCACornerCurveCircular isEqualToString:@"circular"]);
        CHECK([kCACornerCurveContinuous isEqualToString:@"continuous"]);
        CALayer *layer = [CALayer layer];
        LayerWatcher *watcher = [LayerWatcher new];
        layer.delegate = watcher;
        CHECK([layer respondsToSelector:@selector(cornerCurve)] && [layer respondsToSelector:@selector(setCornerCurve:)]);
        CHECK([layer.cornerCurve isEqualToString:kCACornerCurveCircular]);

        layer.cornerCurve = kCACornerCurveContinuous;
        CHECK([layer.cornerCurve isEqualToString:kCACornerCurveContinuous]);
        CHECK(watcher.changes == 1);

        NSMutableString *mut = [NSMutableString stringWithString:@"continuous"];
        layer.cornerCurve = mut;
        [mut setString:@"mutated"];
        CHECK([layer.cornerCurve isEqualToString:@"continuous"]);
        CHECK(watcher.changes == 2);

        layer.cornerCurve = nil;
        CHECK([layer.cornerCurve isEqualToString:kCACornerCurveCircular]);
        CHECK(watcher.changes == 3);

        /* CALayer.mask and CATransform3D */
        CALayer *mask = [CALayer layer];
        layer.mask = mask;
        CHECK(layer.mask == mask && watcher.changes == 4);
        CHECK(CATransform3DIsIdentity(layer.transform));
        CATransform3D tr = CATransform3DMakeTranslation(10, 20, 30);
        CATransform3D sc = CATransform3DMakeScale(2, 3, 4);
        CATransform3D comb = CATransform3DConcat(sc, tr);
        CHECK(fabs(comb.m11 - 2) < 1e-6 && fabs(comb.m22 - 3) < 1e-6 && fabs(comb.m33 - 4) < 1e-6);
        CHECK(fabs(comb.m41 - 10) < 1e-6 && fabs(comb.m42 - 20) < 1e-6 && fabs(comb.m43 - 30) < 1e-6);
        layer.transform = comb;
        CHECK(CATransform3DEqualToTransform(layer.transform, comb) && watcher.changes == 5);

        /* CAShapeLayer */
        CAShapeLayer *shape = [CAShapeLayer layer];
        shape.delegate = watcher;
        CHECK([shape isKindOfClass:[CALayer class]]);
        CHECK(fabs(shape.lineWidth - 1.0) < 1e-6 && fabs(shape.miterLimit - 10.0) < 1e-6 && fabs(shape.strokeEnd - 1.0) < 1e-6);
        CHECK([shape.fillRule isEqualToString:kCAFillRuleNonZero]);
        CHECK([shape.lineCap isEqualToString:kCALineCapButt] && [shape.lineJoin isEqualToString:kCALineJoinMiter]);
        CGMutablePathRef path = CGPathCreateMutable();
        CGPathAddRect(path, NULL, CGRectMake(0, 0, 10, 10));
        shape.path = path;
        CGPathRelease(path);
        shape.fillColor = NSColor.redColor.CGColor;
        shape.strokeColor = NSColor.blueColor.CGColor;
        shape.lineWidth = 2.5;
        CHECK(shape.path != NULL && shape.fillColor != NULL && shape.strokeColor != NULL);
        CHECK(fabs(shape.lineWidth - 2.5) < 1e-6 && watcher.changes == 9);

        /* NSCountedSet */
        NSCountedSet *cs = [[NSCountedSet alloc] initWithArray:@[@"a", @"b", @"a", @"a"]];
        [cs addObject:@"b"];
        [cs addObject:@"c"];
        CHECK(cs.count == 3);
        CHECK([cs countForObject:@"a"] == 3 && [cs countForObject:@"b"] == 2 && [cs countForObject:@"c"] == 1 && [cs countForObject:@"z"] == 0);
        CHECK([[cs member:@"a"] isEqualToString:@"a"]);
        [cs removeObject:@"a"];
        [cs removeObject:@"c"];
        CHECK(cs.count == 2 && [cs countForObject:@"a"] == 2 && [cs countForObject:@"c"] == 0);
        NSCountedSet *csCopy = [cs copy];
        CHECK([csCopy countForObject:@"a"] == 2 && csCopy.count == 2);
        NSUInteger seen = 0;
        for (id obj in csCopy) { (void)obj; seen++; }
        CHECK(seen == 2);

        /* NSDateComponentsFormatter */
        NSDateComponentsFormatter *dcf = [NSDateComponentsFormatter new];
        dcf.unitsStyle = NSDateComponentsFormatterUnitsStyleAbbreviated;
        dcf.allowedUnits = NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond;
        CHECK([[dcf stringFromTimeInterval:3665] isEqualToString:@"1h 1m 5s"]);
        dcf.unitsStyle = NSDateComponentsFormatterUnitsStylePositional;
        CHECK([[dcf stringFromTimeInterval:3665] isEqualToString:@"1:01:05"]);
        dcf.unitsStyle = NSDateComponentsFormatterUnitsStyleFull;
        CHECK([[dcf stringFromTimeInterval:60] isEqualToString:@"1 minute"]);
        NSDate *d0 = [NSDate dateWithTimeIntervalSinceReferenceDate:0];
        NSDate *d1 = [NSDate dateWithTimeIntervalSinceReferenceDate:125];
        dcf.unitsStyle = NSDateComponentsFormatterUnitsStyleShort;
        CHECK([[dcf stringFromDate:d0 toDate:d1] isEqualToString:@"2 min, 5 sec"]);

        /* AppKit additions */
        NSImageSymbolConfiguration *cfg1 = [NSImageSymbolConfiguration configurationWithPointSize:14 weight:NSFontWeightMedium scale:NSImageSymbolScaleSmall];
        NSImageSymbolConfiguration *cfg2 = [NSImageSymbolConfiguration configurationWithHierarchicalColor:NSColor.labelColor];
        NSImageSymbolConfiguration *cfg = [cfg1 configurationByApplyingConfiguration:cfg2];
        CHECK(cfg != nil);
        NSImage *sym = [NSImage imageWithSystemSymbolName:@"calendar" accessibilityDescription:nil];
        CHECK([sym imageWithSymbolConfiguration:cfg] != nil);

        NSPasteboardItem *pbItem = [NSPasteboardItem new];
        CHECK([pbItem setString:@"Itsycal" forType:NSPasteboardTypeString]);
        CHECK([[pbItem stringForType:NSPasteboardTypeString] isEqualToString:@"Itsycal"]);
        CHECK([[pbItem availableTypeFromArray:@[NSPasteboardTypeString]] isEqualToString:NSPasteboardTypeString]);

        [NSApplication sharedApplication];
        NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        win.accessibilityElement = YES;
        CHECK(win.isAccessibilityElement);
        CHECK(NSColor.systemFillColor != nil && NSColor.secondarySystemFillColor != nil);
        CHECK(NSViewNoIntrinsicMetric == -1.0);
        CHECK([NSAccessibilityCheckBoxRole isEqualToString:@"AXCheckBox"] && [NSAccessibilityGroupRole isEqualToString:@"AXGroup"]);
        CHECK([[NSAccessibilityUnignoredChildren(@[@"x"]) firstObject] isEqualToString:@"x"]);

        printf(fails ? "QUARTZCORE FAIL (%d)\n" : "QUARTZCORE OK\n", fails);
    }
    return fails != 0;
}
