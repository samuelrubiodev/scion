/* scion: minimal QuartzCore subset for Metal presentation (CALayer, CAMetalLayer, CAMetalDrawable).
 * On Windows each CAMetalLayer shows its own window sized to drawableSize, created on the first -nextDrawable;
 * closing that window ends the program (like an app that quits after its last window closes). */
#pragma once
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <CoreGraphics/CoreGraphics.h>

typedef NSString *CALayerCornerCurve;
extern CALayerCornerCurve const kCACornerCurveCircular;
extern CALayerCornerCurve const kCACornerCurveContinuous;
typedef NSString *CAShapeLayerFillRule;
typedef NSString *CAShapeLayerLineCap;
typedef NSString *CAShapeLayerLineJoin;
extern CAShapeLayerFillRule const kCAFillRuleNonZero, kCAFillRuleEvenOdd;
extern CAShapeLayerLineCap const kCALineCapButt, kCALineCapRound, kCALineCapSquare;
extern CAShapeLayerLineJoin const kCALineJoinMiter, kCALineJoinRound, kCALineJoinBevel;

typedef struct CATransform3D {
    CGFloat m11, m12, m13, m14;
    CGFloat m21, m22, m23, m24;
    CGFloat m31, m32, m33, m34;
    CGFloat m41, m42, m43, m44;
} CATransform3D;
extern const CATransform3D CATransform3DIdentity;
CATransform3D CATransform3DMakeTranslation(CGFloat tx, CGFloat ty, CGFloat tz);
CATransform3D CATransform3DMakeScale(CGFloat sx, CGFloat sy, CGFloat sz);
CATransform3D CATransform3DConcat(CATransform3D a, CATransform3D b);
BOOL CATransform3DIsIdentity(CATransform3D t);
BOOL CATransform3DEqualToTransform(CATransform3D a, CATransform3D b);

@interface CALayer : NSObject
+ (instancetype)layer;
@property(nonatomic) CGRect frame, bounds;
@property(nonatomic) CGPoint position;
@property CGPoint anchorPoint;
@property CGFloat contentsScale, zPosition;
@property(nonatomic) CGFloat cornerRadius, borderWidth;
@property(nonatomic, copy) CALayerCornerCurve cornerCurve;
@property(nonatomic) CATransform3D transform;
@property(nonatomic) float opacity;
@property(getter=isOpaque) BOOL opaque;
@property(nonatomic, getter=isHidden) BOOL hidden;
@property(nonatomic) BOOL masksToBounds;
@property BOOL needsDisplayOnBoundsChange, geometryFlipped;
@property(nonatomic) CGColorRef backgroundColor, borderColor;
@property(nonatomic, retain) id contents;
@property(copy) NSString *name;
@property(assign) id delegate;
@property(retain) CALayer *mask;
@property(readonly) CALayer *superlayer;
@property(copy) NSArray *sublayers;
@property(copy) NSDictionary *actions;
@property(copy) NSString *contentsGravity;
- (void)addSublayer:(CALayer *)l;
- (void)insertSublayer:(CALayer *)l atIndex:(unsigned)i;
- (void)removeFromSuperlayer;
- (void)setNeedsDisplay;
- (void)setNeedsLayout;
- (void)layoutIfNeeded;
- (void)displayIfNeeded;
- (void)removeAllAnimations;
@end

@interface CATransaction : NSObject
+ (void)begin; + (void)commit; + (void)flush;
+ (void)setDisableActions:(BOOL)b; + (void)setAnimationDuration:(CFTimeInterval)d;
@end
typedef NSString *CALayerContentsGravity;
CFTimeInterval CACurrentMediaTime(void);
extern NSString *const kCAGravityResize, *const kCAGravityResizeAspect, *const kCAGravityResizeAspectFill, *const kCAGravityCenter;

@protocol CAMetalDrawable <MTLDrawable>
@property(readonly) id<MTLTexture> texture;
@property(readonly) id layer;
@end

@interface CAMetalLayer : CALayer
@property(retain) id<MTLDevice> device;
@property(readonly) id<MTLDevice> preferredDevice;
@property(nonatomic) MTLPixelFormat pixelFormat;
@property BOOL framebufferOnly;
@property(nonatomic) CGSize drawableSize;
@property NSUInteger maximumDrawableCount;
@property BOOL presentsWithTransaction;
@property BOOL displaySyncEnabled;
@property BOOL allowsNextDrawableTimeout;
@property(readonly) id<MTLResidencySet> residencySet; /* scion: everything is resident; a set for the queue */
- (id<CAMetalDrawable>)nextDrawable;
@end

@interface CAShapeLayer : CALayer
@property(nonatomic) CGPathRef path;
@property(nonatomic) CGColorRef fillColor, strokeColor;
@property(nonatomic) CGFloat lineWidth, miterLimit, strokeStart, strokeEnd, lineDashPhase;
@property(copy) CAShapeLayerFillRule fillRule;
@property(copy) CAShapeLayerLineCap lineCap;
@property(copy) CAShapeLayerLineJoin lineJoin;
@property(copy) NSArray<NSNumber *> *lineDashPattern;
@end
