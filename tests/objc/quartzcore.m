/* quartzcore.m: CALayer (cornerCurve, mask, transform), CATransform3D, CAShapeLayer, NSCountedSet,
 * NSDateComponentsFormatter, NSImageSymbolConfiguration, NSPasteboardItem, NSWindow.accessibilityElement,
 * and NSColor systemFill colors. Prints "QUARTZCORE OK". */
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <math.h>
#include <stdio.h>

static int fails;
static NSMutableArray<NSString *> *g_fail_msgs;
#define CHECK(...) do { \
    if (__VA_ARGS__) printf("ok   %s\n", #__VA_ARGS__); \
    else { \
        NSString *_fm = [NSString stringWithFormat:@"%s (line %d)", #__VA_ARGS__, __LINE__]; \
        printf("FAIL %s\n", _fm.UTF8String); \
        [g_fail_msgs addObject:_fm]; \
        fails++; \
    } \
} while (0)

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

@interface _AUD11DLTarget : NSObject
@property (nonatomic) int ticks;
@property (nonatomic) CFTimeInterval lastTs, lastDur, lastTargetTs;
@property (nonatomic, copy) void (^onTick)(CADisplayLink *dl);
- (void)step:(CADisplayLink *)dl;
@end
@implementation _AUD11DLTarget
- (void)step:(CADisplayLink *)dl {
    _ticks++;
    _lastTs = dl.timestamp;
    _lastDur = dl.duration;
    _lastTargetTs = dl.targetTimestamp;
    if (_onTick) _onTick(dl);
}
@end

int main(void) {
    @autoreleasepool {
        g_fail_msgs = [NSMutableArray array];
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
        /* Close the AppKit test window and drain residual X11 events so _scion_ui_pump()
         * cannot deliver unrelated window events during the AUD-11 RunLoop-wakeup checks. */
        [win close];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]];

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

        /* AUD-12: CATransform3D numeric IEEE-754 equality (+0.0/-0.0, rotations, scales, NaN, Inf, exact) */
        {
            CHECK(CATransform3DIsIdentity(CATransform3DIdentity));
            CHECK(CATransform3DEqualToTransform(CATransform3DIdentity, CATransform3DIdentity));

            /* Negative zeros in every off-diagonal slot must compare equal to +0.0 / identity */
            CATransform3D negZeroId = CATransform3DIdentity;
            negZeroId.m12 = -0.0; negZeroId.m13 = -0.0; negZeroId.m14 = -0.0;
            negZeroId.m21 = -0.0; negZeroId.m23 = -0.0; negZeroId.m24 = -0.0;
            negZeroId.m31 = -0.0; negZeroId.m32 = -0.0; negZeroId.m34 = -0.0;
            negZeroId.m41 = -0.0; negZeroId.m42 = -0.0; negZeroId.m43 = -0.0;
            CHECK(CATransform3DIsIdentity(negZeroId));
            CHECK(CATransform3DEqualToTransform(negZeroId, CATransform3DIdentity));
            CHECK(CATransform3DEqualToTransform(CATransform3DIdentity, negZeroId));

            /* Translation, scale, rotation matrices and inverse concatenation */
            CATransform3D tr = CATransform3DMakeTranslation(10.0, -20.0, 5.0);
            CATransform3D trNeg = CATransform3DMakeTranslation(-10.0, 20.0, -5.0);
            CHECK(!CATransform3DIsIdentity(tr));
            CHECK(CATransform3DEqualToTransform(tr, CATransform3DMakeTranslation(10.0, -20.0, 5.0)));
            CHECK(!CATransform3DEqualToTransform(tr, trNeg));
            CHECK(CATransform3DIsIdentity(CATransform3DConcat(tr, trNeg)));

            CATransform3D sc = CATransform3DMakeScale(2.0, 4.0, 0.5);
            CATransform3D scInv = CATransform3DMakeScale(0.5, 0.25, 2.0);
            CHECK(!CATransform3DIsIdentity(sc));
            CHECK(CATransform3DIsIdentity(CATransform3DConcat(sc, scInv)));

            /* 90-degree Z rotation (exact 0/1/-1) composed with -90-degree Z rotation -> identity (with -0.0) */
            CATransform3D rot90 = CATransform3DIdentity;
            rot90.m11 = 0.0; rot90.m12 = 1.0; rot90.m21 = -1.0; rot90.m22 = 0.0;
            CATransform3D rotM90 = CATransform3DIdentity;
            rotM90.m11 = 0.0; rotM90.m12 = -1.0; rotM90.m21 = 1.0; rotM90.m22 = 0.0;
            CHECK(!CATransform3DIsIdentity(rot90));
            CHECK(!CATransform3DEqualToTransform(rot90, rotM90));
            CHECK(CATransform3DIsIdentity(CATransform3DConcat(rot90, rotM90)));

            /* Exact equality: tiny non-zero delta must NOT be treated as equal (no epsilon) */
            CATransform3D tiny = CATransform3DIdentity;
            tiny.m41 = 1e-12;
            CHECK(!CATransform3DIsIdentity(tiny));
            CHECK(!CATransform3DEqualToTransform(tiny, CATransform3DIdentity));

            /* IEEE-754 special values: NaN != NaN, +Inf == +Inf, +Inf != -Inf */
            CATransform3D nanT = CATransform3DIdentity;
            nanT.m11 = NAN;
            CHECK(!CATransform3DIsIdentity(nanT));
            CHECK(!CATransform3DEqualToTransform(nanT, nanT));

            CATransform3D posInf = CATransform3DIdentity;
            posInf.m41 = INFINITY;
            CATransform3D negInf = CATransform3DIdentity;
            negInf.m41 = -INFINITY;
            CHECK(!CATransform3DIsIdentity(posInf));
            CHECK(CATransform3DEqualToTransform(posInf, posInf));
            CHECK(!CATransform3DEqualToTransform(posInf, negInf));
        }

        /* AUD-11: CADisplayLink pause (zero RunLoop wakeups), resume, FPS/range changes, multi-mode, reentrancy, invalidate */
        {
            extern void *CFRunLoopObserverCreateWithHandler(void *alloc, unsigned long activities, unsigned char repeats, long order, void (^b)(void *obs, unsigned long act));
            extern void CFRunLoopAddObserver(CFRunLoopRef rl, void *obs, CFTypeRef mode);
            extern void CFRunLoopRemoveObserver(CFRunLoopRef rl, void *obs, CFTypeRef mode);
            extern void CFRunLoopObserverInvalidate(void *obs);

            NSRunLoop *rl = [NSRunLoop currentRunLoop];
            NSString *customMode = @"ScionAUD11CustomMode";
            NSString *modeB = @"ScionAUD11ModeB";
            __block int rlWakeups = 0;
            void *obs = CFRunLoopObserverCreateWithHandler(NULL, 0x20 /* kCFRunLoopBeforeWaiting */, 1, 0, ^(void *o, unsigned long act) {
                (void)o; (void)act;
                rlWakeups++;
            });
            CFRunLoopAddObserver(CFRunLoopGetCurrent(), obs, kCFRunLoopCommonModes);

            /* 1. Paused display link must NOT wake up the RunLoop or fire callbacks */
            _AUD11DLTarget *t1 = [[_AUD11DLTarget alloc] init];
            CADisplayLink *dl1 = [CADisplayLink displayLinkWithTarget:t1 selector:@selector(step:)];
            dl1.preferredFramesPerSecond = 60;
            dl1.paused = YES;
            [dl1 addToRunLoop:rl forMode:customMode];
            int w0 = rlWakeups;
            [rl runMode:customMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.08]];
            CHECK(t1.ticks == 0 && rlWakeups == w0);

            /* Bounded observable-condition pump: returns as soon as cond() holds (absorbs CI scheduler jitter) */
            BOOL (^waitFor)(NSString *, double, BOOL (^)(void)) = ^BOOL(NSString *m, double maxSec, BOOL (^cond)(void)) {
                CFTimeInterval deadline = CACurrentMediaTime() + maxSec;
                while (!cond() && CACurrentMediaTime() < deadline) {
                    [rl runMode:m beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
                }
                return cond();
            };

            /* 2. Resume fires ticks with monotonic timestamp/duration/targetTimestamp and real RunLoop wakeups */
            dl1.paused = NO;
            CHECK(waitFor(customMode, 0.35, ^BOOL { return t1.ticks >= 1; }));
            CFTimeInterval ts1 = t1.lastTs;
            CHECK(waitFor(customMode, 0.35, ^BOOL { return t1.ticks >= 2; }));
            CHECK(t1.ticks >= 2 && rlWakeups >= w0 + 2 && ts1 > 0.0 && t1.lastTs >= ts1 &&
                  fabs(t1.lastDur - (1.0 / 60.0)) < 0.002 &&
                  fabs(t1.lastTargetTs - (t1.lastTs + t1.lastDur)) < 1e-9);

            /* 3. Pause again stops all RunLoop wakeups immediately */
            dl1.paused = YES;
            int ticksAtPause = t1.ticks;
            int wPause = rlWakeups;
            [rl runMode:customMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.08]];
            CHECK(t1.ticks == ticksAtPause && rlWakeups == wPause);

            /* 4. preferredFramesPerSecond and preferredFrameRateRange update duration dynamically */
            dl1.preferredFramesPerSecond = 20;
            CHECK(fabs(dl1.duration - (1.0 / 20.0)) < 1e-6);
            CAFrameRateRange rng = { .minimum = 15.0f, .maximum = 30.0f, .preferred = 25.0f };
            dl1.preferredFrameRateRange = rng;
            CHECK(fabs(dl1.duration - (1.0 / 25.0)) < 1e-6);
            dl1.paused = NO;
            CHECK(waitFor(customMode, 0.35, ^BOOL { return t1.ticks > ticksAtPause; }));
            CHECK(t1.ticks > ticksAtPause && fabs(t1.lastDur - (1.0 / 25.0)) < 1e-6);

            /* 5. Multi-mode add must NOT duplicate callbacks, and removing one mode preserves the other */
            [dl1 addToRunLoop:rl forMode:modeB];
            int ticksBeforeMulti = t1.ticks;
            CHECK(waitFor(customMode, 0.35, ^BOOL { return t1.ticks > ticksBeforeMulti; }));
            CHECK(t1.ticks == ticksBeforeMulti + 1);
            [dl1 removeFromRunLoop:rl forMode:customMode];
            int ticksBeforeRem = t1.ticks;
            int wRem = rlWakeups;
            [rl runMode:customMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.08]];
            CHECK(t1.ticks == ticksBeforeRem && rlWakeups == wRem);
            CHECK(waitFor(modeB, 0.35, ^BOOL { return t1.ticks > ticksBeforeRem; }));
            CHECK(t1.ticks > ticksBeforeRem && rlWakeups > wRem);

            /* 6. State changes inside callback: pause inside callback stops further ticks & wakeups */
            __block int cbCount = 0;
            t1.onTick = ^(CADisplayLink *dl) {
                cbCount++;
                dl.paused = YES;
            };
            CHECK(waitFor(modeB, 0.35, ^BOOL { return cbCount >= 1; }));
            int wCbPause = rlWakeups;
            [rl runMode:modeB beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.08]];
            CHECK(cbCount == 1 && rlWakeups == wCbPause);
            t1.onTick = nil;
            [dl1 invalidate];

            /* 7. Invalidate inside callback releases target cleanly and ignores subsequent add/resume */
            __weak _AUD11DLTarget *weakT2 = nil;
            CADisplayLink *dl2 = nil;
            __block BOOL didInval = NO;
            @autoreleasepool {
                _AUD11DLTarget *t2 = [[_AUD11DLTarget alloc] init];
                weakT2 = t2;
                dl2 = [CADisplayLink displayLinkWithTarget:t2 selector:@selector(step:)];
                dl2.preferredFramesPerSecond = 60;
                t2.onTick = ^(CADisplayLink *dl) { didInval = YES; [dl invalidate]; };
                [dl2 addToRunLoop:rl forMode:modeB];
                CHECK(waitFor(modeB, 0.35, ^BOOL { return didInval; }));
                t2 = nil;
            }
            CHECK(weakT2 == nil);
            dl2.paused = NO;
            [dl2 addToRunLoop:rl forMode:modeB];
            int wInval = rlWakeups;
            [rl runMode:modeB beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.06]];
            CHECK(rlWakeups == wInval);

            CFRunLoopRemoveObserver(CFRunLoopGetCurrent(), obs, kCFRunLoopCommonModes);
            CFRunLoopObserverInvalidate(obs);
        }

        if (fails) {
            for (NSString *fm in g_fail_msgs) printf("FAIL_SUMMARY: %s\n", fm.UTF8String);
        }
        printf(fails ? "QUARTZCORE FAIL (%d)\n" : "QUARTZCORE OK\n", fails);
    }
    return fails != 0;
}
