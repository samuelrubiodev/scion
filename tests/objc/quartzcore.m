/* quartzcore.m: CALayer (cornerCurve, mask, transform), CATransform3D, CAShapeLayer, NSCountedSet,
 * NSDateComponentsFormatter, NSImageSymbolConfiguration, NSPasteboardItem, NSWindow.accessibilityElement,
 * and NSColor systemFill colors. Prints "QUARTZCORE OK". */
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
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

@interface NSWindow (TestWindowExtras)
- (BOOL)viewsNeedDisplay;
- (void)layoutIfNeeded;
@end
@interface NSViewController (TestChildControllers)
- (void)setChildViewControllers:(NSArray<NSViewController *> *)childViewControllers;
- (void)insertChildViewController:(NSViewController *)c atIndex:(NSInteger)i;
- (void)removeChildViewControllerAtIndex:(NSInteger)i;
@end
@interface NSView (TestDisplayLink)
- (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)selector;
@end
@interface NSBezierPath (TestRelativeCurve)
- (void)relativeCurveToPoint:(NSPoint)p controlPoint1:(NSPoint)a controlPoint2:(NSPoint)b;
@end
@interface NSMenuItem (TestImageVisibility)
@property NSInteger preferredImageVisibility;
@end

@interface ReentrantBindingTransformer : NSValueTransformer
@end
@implementation ReentrantBindingTransformer
+ (Class)transformedValueClass { return [NSString class]; }
+ (BOOL)allowsReverseTransformation { return YES; }
- (id)transformedValue:(id)value { return value ? [NSString stringWithFormat:@"v:%@", value] : nil; }
- (id)reverseTransformedValue:(id)value {
    if ([value isKindOfClass:[NSString class]] && [value hasPrefix:@"v:"]) return [value substringFromIndex:2];
    return value;
}
@end

@interface PropagatingBindView : NSView
@property (nonatomic, copy) NSString *shortcutValue;
@property (nonatomic, assign) int setCalls;
@end
@implementation PropagatingBindView
- (void)setShortcutValue:(NSString *)v {
    _setCalls++;
    _shortcutValue = [v copy];
    NSDictionary *info = [self infoForBinding:@"shortcutValue"];
    id obs = info[NSObservedObjectKey];
    NSString *kp = info[NSObservedKeyPathKey];
    NSDictionary *opts = info[NSOptionsKey];
    if (obs && kp) {
        id out = v;
        NSValueTransformer *t = opts[NSValueTransformerBindingOption];
        if (!t && opts[NSValueTransformerNameBindingOption])
            t = [NSValueTransformer valueTransformerForName:opts[NSValueTransformerNameBindingOption]];
        if (t && [[t class] allowsReverseTransformation]) out = [t reverseTransformedValue:out];
        [obs setValue:out forKeyPath:kp];
    }
}
@end

@interface PeerBindObserver : NSObject
@property (nonatomic, copy) NSString *observedShortcut;
@property (nonatomic, assign) int setCalls;
@end
@implementation PeerBindObserver
- (void)setObservedShortcut:(NSString *)v {
    _setCalls++;
    _observedShortcut = [v copy];
}
@end

@interface PrefsChildTestVC : NSViewController
@property (nonatomic, strong) PropagatingBindView *shortcutView;
@end
@implementation PrefsChildTestVC
- (void)loadView {
    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    PropagatingBindView *sv = [[PropagatingBindView alloc] initWithFrame:NSMakeRect(10, 10, 120, 24)];
    [v addSubview:sv];
    self.shortcutView = sv;
    [sv bind:@"shortcutValue"
    toObject:[NSUserDefaultsController sharedUserDefaultsController]
 withKeyPath:@"values.ScionReentrantBindKey"
     options:@{NSValueTransformerNameBindingOption: @"ReentrantBindingTransformer"}];
    self.view = v;
}
@end

@interface ContainerTestVC : NSViewController
@property int setCalls;
@end
@implementation ContainerTestVC
- (void)setChildViewControllers:(NSArray<NSViewController *> *)childViewControllers {
    self.setCalls++;
    [super setChildViewControllers:childViewControllers];
}
@end

@interface UpdateLayerTestView : NSView
@property int updateCalls;
@end
@implementation UpdateLayerTestView
- (instancetype)initWithFrame:(NSRect)r {
    if ((self = [super initWithFrame:r])) {
        self.wantsLayer = YES;
    }
    return self;
}
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
    self.updateCalls++;
    /* Must not re-dirty the window during a display pass */
    self.layer.backgroundColor = [NSColor colorWithRed:0.2 green:0.4 blue:0.8 alpha:1.0].CGColor;
}
@end

@interface DisplayLinkCounter : NSObject
@property int ticks;
@end
@implementation DisplayLinkCounter
- (void)step:(CADisplayLink *)link {
    self.ticks++;
    if (self.ticks >= 2) [link invalidate];
}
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

        /* NSViewController child hierarchy + NSWindow layoutIfNeeded */
        ContainerTestVC *parentVC = [ContainerTestVC new];
        NSViewController *c1 = [NSViewController new];
        NSViewController *c2 = [NSViewController new];
        NSViewController *c3 = [NSViewController new];
        [parentVC setChildViewControllers:@[c1, c2]];
        CHECK(parentVC.setCalls == 1 && parentVC.childViewControllers.count == 2);
        CHECK(c1.parentViewController == parentVC && c2.parentViewController == parentVC);
        [parentVC insertChildViewController:c3 atIndex:1];
        CHECK(parentVC.childViewControllers.count == 3 && parentVC.childViewControllers[1] == c3 && c3.parentViewController == parentVC);
        [c2 removeFromParentViewController];
        CHECK(parentVC.childViewControllers.count == 2 && c2.parentViewController == nil);
        [parentVC removeChildViewControllerAtIndex:0];
        CHECK(parentVC.childViewControllers.count == 1 && c1.parentViewController == nil && parentVC.childViewControllers[0] == c3);
        [win layoutIfNeeded];

        /* Parent NSViewController deallocation clears child's parentViewController */
        NSViewController *survivingChild = [NSViewController new];
        @autoreleasepool {
            NSViewController *tempParent = [NSViewController new];
            [tempParent addChildViewController:survivingChild];
            CHECK(survivingChild.parentViewController == tempParent);
        }
        CHECK(survivingChild.parentViewController == nil);

        /* Re-entrant Cocoa Binding via NSUserDefaultsController (MASShortcutView pattern) */
        [NSValueTransformer setValueTransformer:[ReentrantBindingTransformer new] forName:@"ReentrantBindingTransformer"];
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"ScionReentrantBindKey"];
        PeerBindObserver *peerObs = [PeerBindObserver new];
        [peerObs bind:@"observedShortcut"
             toObject:[NSUserDefaultsController sharedUserDefaultsController]
          withKeyPath:@"values.ScionReentrantBindKey"
              options:@{NSValueTransformerNameBindingOption: @"ReentrantBindingTransformer"}];
        ContainerTestVC *prefsRoot = [ContainerTestVC new];
        PrefsChildTestVC *prefsChild = [PrefsChildTestVC new];
        [prefsRoot setChildViewControllers:@[prefsChild]];
        NSView *loadedPrefsView = prefsChild.view;
        CHECK(loadedPrefsView != nil && prefsChild.shortcutView != nil);
        CHECK(prefsChild.shortcutView.setCalls == 1);
        [[NSUserDefaults standardUserDefaults] setObject:@"Cmd+Shift+C" forKey:@"ScionReentrantBindKey"];
        CHECK([prefsChild.shortcutView.shortcutValue isEqualToString:@"v:Cmd+Shift+C"]);
        CHECK([peerObs.observedShortcut isEqualToString:@"v:Cmd+Shift+C"]);
        CHECK(prefsChild.shortcutView.setCalls == 2);
        [prefsChild.shortcutView unbind:@"shortcutValue"];
        [peerObs unbind:@"observedShortcut"];
        [[NSUserDefaults standardUserDefaults] setObject:@"AfterUnbind" forKey:@"ScionReentrantBindKey"];
        CHECK([prefsChild.shortcutView.shortcutValue isEqualToString:@"v:Cmd+Shift+C"]);
        CHECK([peerObs.observedShortcut isEqualToString:@"v:Cmd+Shift+C"]);
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"ScionReentrantBindKey"];

        /* NSMenuItem.preferredImageVisibility */
        NSMenuItem *mi = [[NSMenuItem alloc] initWithTitle:@"Item" action:NULL keyEquivalent:@""];
        CHECK(mi.preferredImageVisibility == 0);
        mi.preferredImageVisibility = 2;
        CHECK(mi.preferredImageVisibility == 2);
        NSMenuItem *miCopy = [mi copy];
        CHECK(miCopy.preferredImageVisibility == 2);

        /* wantsUpdateLayer + updateLayer must not re-dirty window during display */
        UpdateLayerTestView *ulv = [[UpdateLayerTestView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        win.backgroundColor = NSColor.clearColor;
        win.opaque = NO;
        win.contentView = ulv;
        [win orderFront:nil];
        [win display];
        CHECK(ulv.updateCalls >= 1);
        CHECK(![win viewsNeedDisplay]);

        /* CALayer.mask (rounded body + CAShapeLayer arrow using relativeCurveToPoint:) */
        CALayer *bodyMask = [CALayer layer];
        bodyMask.frame = NSMakeRect(0, 0, 100, 90);
        bodyMask.backgroundColor = NSColor.blackColor.CGColor;
        bodyMask.cornerRadius = 16;
        bodyMask.cornerCurve = kCACornerCurveContinuous;
        CAShapeLayer *arrowMask = [CAShapeLayer layer];
        arrowMask.fillColor = NSColor.blackColor.CGColor;
        NSBezierPath *ap = [NSBezierPath bezierPath];
        [ap moveToPoint:NSMakePoint(40, 90)];
        [ap relativeCurveToPoint:NSMakePoint(10, 10) controlPoint1:NSMakePoint(4, 0) controlPoint2:NSMakePoint(8, 10)];
        [ap relativeCurveToPoint:NSMakePoint(10, -10) controlPoint1:NSMakePoint(2, 0) controlPoint2:NSMakePoint(6, -10)];
        [ap relativeLineToPoint:NSMakePoint(0, -1)];
        [ap lineToPoint:NSMakePoint(40, 89)];
        [ap closePath];
        arrowMask.path = ap.CGPath;
        [bodyMask addSublayer:arrowMask];
        ulv.layer.mask = bodyMask;
        NSBitmapImageRep *rep = [ulv bitmapImageRepForCachingDisplayInRect:ulv.bounds];
        [ulv cacheDisplayInRect:ulv.bounds toBitmapImageRep:rep];
        NSColor *cornerPx = [rep colorAtX:1 y:98]; /* bottom-left corner: outside 16pt radius */
        NSColor *topLeftPx = [rep colorAtX:1 y:1]; /* top-left arrow strip: outside arrow */
        NSColor *centerPx = [rep colorAtX:50 y:50]; /* body center: inside mask */
        NSColor *arrowPx = [rep colorAtX:50 y:5];   /* arrow interior near top: inside CAShapeLayer */
        CHECK(cornerPx.alphaComponent < 0.05);
        CHECK(topLeftPx.alphaComponent < 0.05);
        CHECK(centerPx.alphaComponent > 0.95);
        CHECK(arrowPx.alphaComponent > 0.5);

        /* Synthetic masked-layer render timing (20 frames) */
        CFTimeInterval benchStart = CACurrentMediaTime();
        for (int i = 0; i < 20; i++) [ulv cacheDisplayInRect:ulv.bounds toBitmapImageRep:rep];
        double benchMs = (CACurrentMediaTime() - benchStart) * 1000.0;
        printf("bench masked_layer_20x100x100: %.2f ms (%.2f ms/frame)\n", benchMs, benchMs / 20.0);

        /* CADisplayLink via NSView */
        DisplayLinkCounter *dlc = [DisplayLinkCounter new];
        CADisplayLink *dl = [ulv displayLinkWithTarget:dlc selector:@selector(step:)];
        CHECK(dl != nil);
        [dl addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]];
        CHECK(dlc.ticks == 2);

        /* AUD-03: Canonical Uniform Type Identifiers (UTTypeGIF, UTTypeBMP, conformance & extensions) */
        CHECK([UTTypePNG.identifier isEqualToString:@"public.png"]);
        CHECK([UTTypeJPEG.identifier isEqualToString:@"public.jpeg"]);
        CHECK([UTTypeTIFF.identifier isEqualToString:@"public.tiff"]);
        CHECK([UTTypeGIF.identifier isEqualToString:@"com.compuserve.gif"]);
        CHECK([UTTypeBMP.identifier isEqualToString:@"com.microsoft.bmp"]);
        CHECK([UTTypeImage.identifier isEqualToString:@"public.image"]);
        CHECK([UTTypeData.identifier isEqualToString:@"public.data"]);
        CHECK([UTTypeGIF.preferredFilenameExtension isEqualToString:@"gif"]);
        CHECK([UTTypeBMP.preferredFilenameExtension isEqualToString:@"bmp"]);
        CHECK([UTTypeGIF isEqual:[UTType typeWithFilenameExtension:@"gif"]]);
        CHECK([UTTypeBMP isEqual:[UTType typeWithFilenameExtension:@"bmp"]]);
        CHECK(![UTTypeGIF isEqual:[UTType typeWithIdentifier:@"public.gif"]]);
        CHECK(![UTTypeBMP isEqual:[UTType typeWithIdentifier:@"public.bmp"]]);
        CHECK([UTTypeGIF conformsToType:UTTypeImage] && [UTTypeGIF conformsToType:UTTypeData]);
        CHECK([UTTypeBMP conformsToType:UTTypeImage] && [UTTypeBMP conformsToType:UTTypeData]);
        CHECK(![UTTypeGIF conformsToType:UTTypePNG]);
        {
            extern Boolean UTTypeConformsTo(CFStringRef, CFStringRef);
            extern CFStringRef UTTypeCreatePreferredIdentifierForTag(CFStringRef, CFStringRef, CFStringRef);
            CHECK(UTTypeConformsTo((CFStringRef)@"com.compuserve.gif", (CFStringRef)@"public.image"));
            CHECK(UTTypeConformsTo((CFStringRef)@"com.microsoft.bmp", (CFStringRef)@"public.image"));
            CFStringRef gifTag = UTTypeCreatePreferredIdentifierForTag(CFSTR("public.filename-extension"), CFSTR("gif"), NULL);
            CFStringRef bmpTag = UTTypeCreatePreferredIdentifierForTag(CFSTR("public.filename-extension"), CFSTR("bmp"), NULL);
            CHECK([(NSString *)CFBridgingRelease(gifTag) isEqualToString:@"com.compuserve.gif"]);
            CHECK([(NSString *)CFBridgingRelease(bmpTag) isEqualToString:@"com.microsoft.bmp"]);
        }

        printf(fails ? "QUARTZCORE FAIL (%d)\n" : "QUARTZCORE OK\n", fails);
    }
    return fails != 0;
}
