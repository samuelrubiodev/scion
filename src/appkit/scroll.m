/* scroll.m — NSScrollView layout/scroller-style management, NSClipView scrolling, NSScroller rendering/tracking,
 * and NSAccessibility properties for NSView/NSCell. */
#import "internal.h"
#include <math.h>

@interface NSView (MWNibDecode) - (void)_mwDecodeNib:(NSCoder *)c; @end
@interface NSClipView (MWScrollingInternal) - (BOOL)_mwScrollWithEvent:(NSEvent *)e; @end
@interface NSScrollView (MWScrollerStyleDecl)
@property NSScrollerStyle scrollerStyle;
@property NSScrollerKnobStyle scrollerKnobStyle;
@end

NSNotificationName const NSPreferredScrollerStyleDidChangeNotification = @"NSPreferredScrollerStyleDidChangeNotification";

/* ======================================================================= NSClipView observer & scrolling */
@interface _MWClipObserver : NSObject {
@public
    NSClipView *clip;   /* assign: owned by clip via associated object */
    NSView *observed;   /* assign: unregistered on swap or dealloc */
}
- (void)watch:(NSView *)doc;
@end
@implementation _MWClipObserver
- (void)watch:(NSView *)doc {
    if (observed == doc) return;
    if (observed) [[NSNotificationCenter defaultCenter] removeObserver:self name:NSViewFrameDidChangeNotification object:observed];
    observed = doc;
    if (observed) [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_docFrameChanged:) name:NSViewFrameDidChangeNotification object:observed];
}
- (void)_docFrameChanged:(NSNotification *)n { [clip viewFrameChanged:n]; }
- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    observed = nil;
    clip = nil;
    [super dealloc];
}
@end

static _MWClipObserver *mw_clip_observer(NSClipView *c) {
    _MWClipObserver *obs = objc_getAssociatedObject(c, "mw_clip_obs");
    if (!obs) {
        obs = [[[_MWClipObserver alloc] init] autorelease];
        obs->clip = c;
        objc_setAssociatedObject(c, "mw_clip_obs", obs, OBJC_ASSOCIATION_RETAIN);
    }
    return obs;
}

@implementation NSClipView (MWScrolling)
- (NSRect)documentRect { NSView *d = self.documentView; return d ? NSUnionRect(d.frame, self.bounds) : self.bounds; }
- (NSRect)documentVisibleRect { NSView *d = self.documentView; return d ? [d convertRect:self.bounds fromView:self] : NSZeroRect; }
- (NSRect)constrainBoundsRect:(NSRect)r {
    NSRect d = self.documentView ? self.documentView.frame : NSZeroRect;
    r.origin.x = fmax(d.origin.x, fmin(r.origin.x, NSMaxX(d) - r.size.width));
    r.origin.y = fmax(d.origin.y, fmin(r.origin.y, NSMaxY(d) - r.size.height));
    if (d.size.width <= r.size.width) r.origin.x = d.origin.x;
    if (d.size.height <= r.size.height) r.origin.y = d.origin.y;
    return r;
}
- (void)scrollToPoint:(NSPoint)p {
    NSRect r = [self constrainBoundsRect:NSMakeRect(p.x, p.y, self.bounds.size.width, self.bounds.size.height)];
    if (NSEqualPoints(r.origin, self.bounds.origin)) return;
    [self setBoundsOrigin:r.origin];
    self.needsDisplay = YES;
    [[NSNotificationCenter defaultCenter] postNotificationName:NSViewBoundsDidChangeNotification object:self];
    NSScrollView *s = (NSScrollView *)self.superview;
    if ([s isKindOfClass:[NSScrollView class]]) [s reflectScrolledClipView:self];
}
- (BOOL)_mwScrollWithEvent:(NSEvent *)e {
    if (!e) return NO;
    NSView *doc = self.documentView;
    if (!doc) return NO;
    CGFloat dx = e.hasPreciseScrollingDeltas ? e.scrollingDeltaX : e.scrollingDeltaX * 16;
    CGFloat dy = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 16;
    NSRect d = doc.frame, b = self.bounds;
    BOOL canV = d.size.height > b.size.height + 0.5;
    BOOL canH = d.size.width > b.size.width + 0.5;
    if (!canV && !canH) return NO;
    if ((fabs(dy) > 0 && !canV) && (fabs(dx) == 0 || !canH)) return NO;
    if ((fabs(dx) > 0 && !canH) && (fabs(dy) == 0 || !canV)) return NO;
    if (dx == 0 && dy == 0) return YES;
    [self scrollToPoint:NSMakePoint(b.origin.x - dx, b.origin.y - dy)];
    return YES;
}
- (void)scrollWheel:(NSEvent *)e {
    NSView *sv = self.superview;
    if ([sv isKindOfClass:[NSScrollView class]] && ((NSScrollView *)sv).contentView == self) {
        [super scrollWheel:e];
        return;
    }
    if (![self _mwScrollWithEvent:e]) [super scrollWheel:e];
}
- (void)viewFrameChanged:(NSNotification *)n {
    [self scrollToPoint:self.bounds.origin];
    NSScrollView *s = (NSScrollView *)self.superview;
    if ([s isKindOfClass:[NSScrollView class]]) [s reflectScrolledClipView:self];
}
- (void)drawRect:(NSRect)r {
    if (self.drawsBackground) { [(self.backgroundColor ?: [NSColor controlBackgroundColor]) set]; NSRectFill(r); }
}
@end

/* ======================================================================= NSScrollView state & scrolling */
@interface _MWScrollState : NSObject {
@public
    NSScroller *verticalScroller;
    NSScroller *horizontalScroller;
    NSScrollerStyle scrollerStyle;
    NSScrollerKnobStyle scrollerKnobStyle;
    BOOL hasVerticalScroller;
    BOOL hasHorizontalScroller;
    BOOL autohidesScrollers;
    NSBorderType borderType;
    BOOL tiling;
    NSScrollView *owner; /* assign: cleared on dealloc */
}
@end
@implementation _MWScrollState
- (instancetype)init {
    if ((self = [super init])) {
        scrollerStyle = [NSScroller preferredScrollerStyle];
        scrollerKnobStyle = NSScrollerKnobStyleDefault;
    }
    return self;
}
- (void)dealloc {
    if (verticalScroller.target == owner) verticalScroller.target = nil;
    if (horizontalScroller.target == owner) horizontalScroller.target = nil;
    [verticalScroller release];
    [horizontalScroller release];
    owner = nil;
    [super dealloc];
}
@end

static _MWScrollState *mw_scroll_state(NSScrollView *sv) {
    _MWScrollState *st = objc_getAssociatedObject(sv, "mw_scroll_state");
    if (!st) {
        st = [[[_MWScrollState alloc] init] autorelease];
        st->owner = sv;
        objc_setAssociatedObject(sv, "mw_scroll_state", st, OBJC_ASSOCIATION_RETAIN);
    }
    return st;
}

@implementation NSScrollView (MWScrolling)
- (NSScroller *)_mwMakeScrollerWithState:(_MWScrollState *)st {
    NSScroller *s = [[[NSScroller alloc] initWithFrame:NSZeroRect] autorelease];
    s.scrollerStyle = st->scrollerStyle;
    s.knobStyle = st->scrollerKnobStyle;
    s.target = self;
    s.action = @selector(_mwScrollerAction:);
    return s;
}
- (NSScrollerStyle)scrollerStyle { return mw_scroll_state(self)->scrollerStyle; }
- (void)setScrollerStyle:(NSScrollerStyle)s {
    if (s != NSScrollerStyleLegacy && s != NSScrollerStyleOverlay) s = [NSScroller preferredScrollerStyle];
    _MWScrollState *st = mw_scroll_state(self);
    if (st->scrollerStyle == s) return;
    st->scrollerStyle = s;
    st->verticalScroller.scrollerStyle = s;
    st->horizontalScroller.scrollerStyle = s;
    [self tile];
    self.needsDisplay = YES;
}
- (NSScrollerKnobStyle)scrollerKnobStyle { return mw_scroll_state(self)->scrollerKnobStyle; }
- (void)setScrollerKnobStyle:(NSScrollerKnobStyle)s {
    _MWScrollState *st = mw_scroll_state(self);
    if (st->scrollerKnobStyle == s) return;
    st->scrollerKnobStyle = s;
    st->verticalScroller.knobStyle = s;
    st->horizontalScroller.knobStyle = s;
    self.needsDisplay = YES;
}
- (NSScroller *)verticalScroller { return mw_scroll_state(self)->verticalScroller; }
- (void)setVerticalScroller:(NSScroller *)s {
    _MWScrollState *st = mw_scroll_state(self);
    if (st->verticalScroller == s) return;
    if (st->verticalScroller) {
        if (st->verticalScroller.target == self) st->verticalScroller.target = nil;
        [st->verticalScroller removeFromSuperview];
    }
    [s retain]; [st->verticalScroller release]; st->verticalScroller = s;
    if (s) {
        s.scrollerStyle = st->scrollerStyle;
        s.knobStyle = st->scrollerKnobStyle;
        if (!s.target) { s.target = self; s.action = @selector(_mwScrollerAction:); }
        [self addSubview:s];
    }
    [self tile];
    [self reflectScrolledClipView:self.contentView];
}
- (NSScroller *)horizontalScroller { return mw_scroll_state(self)->horizontalScroller; }
- (void)setHorizontalScroller:(NSScroller *)s {
    _MWScrollState *st = mw_scroll_state(self);
    if (st->horizontalScroller == s) return;
    if (st->horizontalScroller) {
        if (st->horizontalScroller.target == self) st->horizontalScroller.target = nil;
        [st->horizontalScroller removeFromSuperview];
    }
    [s retain]; [st->horizontalScroller release]; st->horizontalScroller = s;
    if (s) {
        s.scrollerStyle = st->scrollerStyle;
        s.knobStyle = st->scrollerKnobStyle;
        if (!s.target) { s.target = self; s.action = @selector(_mwScrollerAction:); }
        [self addSubview:s];
    }
    [self tile];
    [self reflectScrolledClipView:self.contentView];
}
- (BOOL)hasVerticalScroller { return mw_scroll_state(self)->hasVerticalScroller; }
- (void)setHasVerticalScroller:(BOOL)f {
    _MWScrollState *st = mw_scroll_state(self);
    if (st->hasVerticalScroller == f && (!f || st->verticalScroller != nil)) return;
    st->hasVerticalScroller = f;
    if (f && !st->verticalScroller) self.verticalScroller = [self _mwMakeScrollerWithState:st];
    else { [self tile]; [self reflectScrolledClipView:self.contentView]; }
    self.needsDisplay = YES;
}
- (BOOL)hasHorizontalScroller { return mw_scroll_state(self)->hasHorizontalScroller; }
- (void)setHasHorizontalScroller:(BOOL)f {
    _MWScrollState *st = mw_scroll_state(self);
    if (st->hasHorizontalScroller == f && (!f || st->horizontalScroller != nil)) return;
    st->hasHorizontalScroller = f;
    if (f && !st->horizontalScroller) self.horizontalScroller = [self _mwMakeScrollerWithState:st];
    else { [self tile]; [self reflectScrolledClipView:self.contentView]; }
    self.needsDisplay = YES;
}
- (BOOL)autohidesScrollers { return mw_scroll_state(self)->autohidesScrollers; }
- (void)setAutohidesScrollers:(BOOL)f {
    _MWScrollState *st = mw_scroll_state(self);
    if (st->autohidesScrollers == f) return;
    st->autohidesScrollers = f;
    [self tile];
    self.needsDisplay = YES;
}
- (NSBorderType)borderType { return mw_scroll_state(self)->borderType; }
- (void)setBorderType:(NSBorderType)b {
    _MWScrollState *st = mw_scroll_state(self);
    if (st->borderType == b) return;
    st->borderType = b;
    [self tile];
    self.needsDisplay = YES;
}
- (void)setDocumentView:(NSView *)v {
    NSClipView *c = self.contentView;
    c.documentView = v;
    if (c) [mw_clip_observer(c) watch:v];
    [self tile];
    [self reflectScrolledClipView:c];
}
- (void)setFrameSize:(NSSize)s {
    NSSize old = self.frame.size;
    [super setFrameSize:s];
    if (!NSEqualSizes(old, s)) { [self tile]; [self reflectScrolledClipView:self.contentView]; }
}
- (void)layout {
    [super layout];
    [self tile];
}
- (void)tile {
    _MWScrollState *st = mw_scroll_state(self);
    if (st->tiling) return;
    st->tiling = YES;
    NSClipView *c = self.contentView;
    if (c && c.superview != self) [self addSubview:c positioned:NSWindowBelow relativeTo:nil];
    if (c) [mw_clip_observer(c) watch:c.documentView];
    NSRect b = self.bounds;
    CGFloat e = st->borderType == NSNoBorder ? 0 : 1;
    NSRect inner = NSMakeRect(e, e, fmax(0, b.size.width - 2 * e), fmax(0, b.size.height - 2 * e));
    BOOL showV = st->hasVerticalScroller && st->verticalScroller != nil;
    BOOL showH = st->hasHorizontalScroller && st->horizontalScroller != nil;
    if (st->autohidesScrollers && c.documentView) {
        NSRect docF = c.documentView.frame;
        if (docF.size.height <= inner.size.height + 0.5) showV = NO;
        if (docF.size.width <= inner.size.width + 0.5) showH = NO;
    }
    if (st->verticalScroller) st->verticalScroller.hidden = !showV;
    if (st->horizontalScroller) st->horizontalScroller.hidden = !showH;
    CGFloat vw = showV ? [[st->verticalScroller class] scrollerWidthForControlSize:st->verticalScroller.controlSize scrollerStyle:st->scrollerStyle] : 0;
    CGFloat hw = showH ? [[st->horizontalScroller class] scrollerWidthForControlSize:st->horizontalScroller.controlSize scrollerStyle:st->scrollerStyle] : 0;
    NSRect contentRect = st->scrollerStyle == NSScrollerStyleLegacy
        ? NSMakeRect(inner.origin.x, inner.origin.y + hw, fmax(0, inner.size.width - vw), fmax(0, inner.size.height - hw))
        : inner;
    if (c && !NSEqualRects(c.frame, contentRect)) [c setFrame:contentRect];
    if (showV) {
        NSRect vRect = NSMakeRect(NSMaxX(inner) - vw, inner.origin.y + hw, vw, fmax(0, inner.size.height - hw));
        if (!NSEqualRects(st->verticalScroller.frame, vRect)) [st->verticalScroller setFrame:vRect];
    }
    if (showH) {
        NSRect hRect = NSMakeRect(inner.origin.x, inner.origin.y, fmax(0, inner.size.width - vw), hw);
        if (!NSEqualRects(st->horizontalScroller.frame, hRect)) [st->horizontalScroller setFrame:hRect];
    }
    st->tiling = NO;
}
- (void)reflectScrolledClipView:(NSClipView *)c {
    for (NSView *v in self.subviews) /* the table header follows the horizontal scroll */
        if (v != c && [v isKindOfClass:[NSClipView class]]) { NSRect b = v.bounds; b.origin.x = c.bounds.origin.x; [v setBoundsOrigin:b.origin]; v.needsDisplay = YES; }
    if (!c || c != self.contentView) return;
    _MWScrollState *st = mw_scroll_state(self);
    NSRect doc = c.documentView ? c.documentView.frame : NSZeroRect;
    NSRect vis = c.bounds;
    BOOL visChanged = NO;
    if (st->verticalScroller) {
        BOOL needV = doc.size.height > vis.size.height + 0.5;
        if (needV) {
            st->verticalScroller.knobProportion = vis.size.height / doc.size.height;
            st->verticalScroller.doubleValue = (vis.origin.y - doc.origin.y) / (doc.size.height - vis.size.height);
            st->verticalScroller.enabled = YES;
        } else {
            st->verticalScroller.knobProportion = 1.0;
            st->verticalScroller.doubleValue = 0.0;
            st->verticalScroller.enabled = NO;
        }
        if (st->autohidesScrollers && st->verticalScroller.hidden == (st->hasVerticalScroller && needV)) visChanged = YES;
    }
    if (st->horizontalScroller) {
        BOOL needH = doc.size.width > vis.size.width + 0.5;
        if (needH) {
            st->horizontalScroller.knobProportion = vis.size.width / doc.size.width;
            st->horizontalScroller.doubleValue = (vis.origin.x - doc.origin.x) / (doc.size.width - vis.size.width);
            st->horizontalScroller.enabled = YES;
        } else {
            st->horizontalScroller.knobProportion = 1.0;
            st->horizontalScroller.doubleValue = 0.0;
            st->horizontalScroller.enabled = NO;
        }
        if (st->autohidesScrollers && st->horizontalScroller.hidden == (st->hasHorizontalScroller && needH)) visChanged = YES;
    }
    if (visChanged) [self tile];
}
- (void)_mwScrollerAction:(NSScroller *)sender {
    NSClipView *c = self.contentView;
    if (!c || !c.documentView) return;
    _MWScrollState *st = mw_scroll_state(self);
    NSRect doc = c.documentView.frame, vis = c.bounds;
    if (sender == st->verticalScroller) {
        CGFloat maxY = fmax(0, doc.size.height - vis.size.height);
        [c scrollToPoint:NSMakePoint(vis.origin.x, doc.origin.y + sender.doubleValue * maxY)];
    } else if (sender == st->horizontalScroller) {
        CGFloat maxX = fmax(0, doc.size.width - vis.size.width);
        [c scrollToPoint:NSMakePoint(doc.origin.x + sender.doubleValue * maxX, vis.origin.y)];
    }
}
- (void)drawRect:(NSRect)r {
    if (self.drawsBackground) { [(self.backgroundColor ?: [NSColor controlBackgroundColor]) set]; NSRectFill(r); }
    if (mw_scroll_state(self)->borderType != NSNoBorder) {
        [[NSColor separatorColor] set];
        [NSBezierPath strokeRect:NSInsetRect(self.bounds, 0.5, 0.5)];
    }
}
- (NSRect)documentVisibleRect { return [self.contentView documentVisibleRect]; }
- (void)scrollWheel:(NSEvent *)e {
    NSClipView *c = self.contentView;
    if (c && [c _mwScrollWithEvent:e]) return;
    [super scrollWheel:e];
}
- (void)flashScrollers { self.verticalScroller.needsDisplay = YES; self.horizontalScroller.needsDisplay = YES; }
+ (NSSize)frameSizeForContentSize:(NSSize)s horizontalScrollerClass:(Class)hc verticalScrollerClass:(Class)vc borderType:(NSBorderType)b controlSize:(NSControlSize)cs scrollerStyle:(NSScrollerStyle)st {
    CGFloat e = b == NSNoBorder ? 0 : 2;
    CGFloat vw = (vc && st == NSScrollerStyleLegacy) ? [vc scrollerWidthForControlSize:cs scrollerStyle:st] : 0;
    CGFloat hw = (hc && st == NSScrollerStyleLegacy) ? [hc scrollerWidthForControlSize:cs scrollerStyle:st] : 0;
    return NSMakeSize(s.width + e + vw, s.height + e + hw);
}
+ (NSSize)contentSizeForFrameSize:(NSSize)s horizontalScrollerClass:(Class)hc verticalScrollerClass:(Class)vc borderType:(NSBorderType)b controlSize:(NSControlSize)cs scrollerStyle:(NSScrollerStyle)st {
    CGFloat e = b == NSNoBorder ? 0 : 2;
    CGFloat vw = (vc && st == NSScrollerStyleLegacy) ? [vc scrollerWidthForControlSize:cs scrollerStyle:st] : 0;
    CGFloat hw = (hc && st == NSScrollerStyleLegacy) ? [hc scrollerWidthForControlSize:cs scrollerStyle:st] : 0;
    return NSMakeSize(fmax(0, s.width - e - vw), fmax(0, s.height - e - hw));
}
@end

@implementation NSView (MWScrolling)
- (NSScrollView *)enclosingScrollView { for (NSView *v = self.superview; v; v = v.superview) if ([v isKindOfClass:[NSScrollView class]]) return (NSScrollView *)v; return nil; }
- (NSClipView *)_mwEnclosingClip { for (NSView *v = self.superview; v; v = v.superview) if ([v isKindOfClass:[NSClipView class]]) return (NSClipView *)v; return nil; }
- (void)scrollPoint:(NSPoint)p {
    NSClipView *c = [self _mwEnclosingClip];
    if (c) [c scrollToPoint:[self convertPoint:p toView:c.documentView ? c.documentView : c]];
}
- (BOOL)scrollRectToVisible:(NSRect)r {
    NSClipView *c = [self _mwEnclosingClip];
    if (!c || !c.documentView) return NO;
    NSRect t = [self convertRect:r toView:c.documentView], b = c.bounds;
    NSPoint o = b.origin;
    if (NSMinX(t) < NSMinX(b)) o.x = NSMinX(t); else if (NSMaxX(t) > NSMaxX(b)) o.x = NSMaxX(t) - b.size.width;
    if (NSMinY(t) < NSMinY(b)) o.y = NSMinY(t); else if (NSMaxY(t) > NSMaxY(b)) o.y = NSMaxY(t) - b.size.height;
    if (NSEqualPoints(o, b.origin)) return NO;
    [c scrollToPoint:o];
    return YES;
}
- (NSRect)_mwVisible {   /* the part of the view a clip view shows */
    NSClipView *c = [self _mwEnclosingClip];
    return c ? NSIntersectionRect(self.bounds, [self convertRect:c.bounds fromView:c]) : self.bounds;
}
@end

/* ======================================================================= NSScroller */
@implementation NSScroller { NSScrollerPart _hit; CGFloat _grab; NSScrollerStyle _scrollerStyle; NSScrollerKnobStyle _knobStyle; }
- (instancetype)initWithFrame:(NSRect)r {
    if ((self = [super initWithFrame:r])) {
        _scrollerStyle = [[self class] preferredScrollerStyle];
        _knobStyle = NSScrollerKnobStyleDefault;
        _knobProportion = 1.0;
    }
    return self;
}
+ (CGFloat)scrollerWidthForControlSize:(NSControlSize)s scrollerStyle:(NSScrollerStyle)st {
    BOOL compact = (s == NSControlSizeSmall || s == NSControlSizeMini);
    if (st == NSScrollerStyleOverlay) return compact ? 10 : 11;
    return compact ? 11 : 15;
}
+ (CGFloat)scrollerWidth { return [self scrollerWidthForControlSize:NSControlSizeRegular scrollerStyle:[self preferredScrollerStyle]]; }
+ (NSScrollerStyle)preferredScrollerStyle { return NSScrollerStyleLegacy; }
+ (BOOL)isCompatibleWithOverlayScrollers { return self == [NSScroller class]; }
- (NSRect)rectForPart:(NSScrollerPart)p {
    NSRect b = self.bounds; BOOL v = b.size.height >= b.size.width;
    if (p == NSScrollerKnobSlot || p == NSScrollerNoPart) return b;
    if (p != NSScrollerKnob) return NSZeroRect;
    CGFloat len = v ? b.size.height : b.size.width, k = fmax(16, len * fmin(1, fmax(0, _knobProportion))), pos = (len - k) * fmax(0, fmin(1, self.doubleValue));
    return v ? NSMakeRect(b.origin.x + 2, b.origin.y + pos, fmax(0, b.size.width - 4), k) : NSMakeRect(b.origin.x + pos, b.origin.y + 2, k, fmax(0, b.size.height - 4));
}
- (BOOL)isFlipped { return YES; }
- (NSScrollerPart)testPart:(NSPoint)p {
    NSPoint q = [self convertPoint:p fromView:nil];
    if (NSPointInRect(q, [self rectForPart:NSScrollerKnob])) return NSScrollerKnob;
    if (!NSPointInRect(q, self.bounds)) return NSScrollerNoPart;
    NSRect k = [self rectForPart:NSScrollerKnob]; BOOL v = self.bounds.size.height >= self.bounds.size.width;
    return (v ? q.y < NSMinY(k) : q.x < NSMinX(k)) ? NSScrollerDecrementPage : NSScrollerIncrementPage;
}
- (void)drawKnobSlotInRect:(NSRect)r highlight:(BOOL)h {
    if (_scrollerStyle == NSScrollerStyleOverlay && !h) return;
    [[NSColor colorWithWhite:0.5 alpha:(h ? 0.18 : 0.12)] set];
    NSRectFill(r);
}
- (void)drawKnob {
    NSColor *c = _knobStyle == NSScrollerKnobStyleLight ? [NSColor colorWithWhite:0.9 alpha:0.7]
               : _knobStyle == NSScrollerKnobStyleDark  ? [NSColor colorWithWhite:0.2 alpha:0.7]
               : [NSColor colorWithWhite:0.5 alpha:0.6];
    mw_fill_round([self rectForPart:NSScrollerKnob], _scrollerStyle == NSScrollerStyleOverlay ? 3 : 4, c);
}
- (void)drawRect:(NSRect)r {
    [self drawKnobSlotInRect:[self rectForPart:NSScrollerKnobSlot] highlight:NO];
    if (_knobProportion < 1 && self.isEnabled) [self drawKnob];
}
- (void)_mwTrack:(NSEvent *)e {
    NSPoint q = [self convertPoint:e.locationInWindow fromView:nil];
    NSRect b = self.bounds, k = [self rectForPart:NSScrollerKnob]; BOOL v = b.size.height >= b.size.width;
    CGFloat len = v ? b.size.height : b.size.width, kl = v ? k.size.height : k.size.width;
    if (len - kl <= 0) return;
    CGFloat t = ((v ? q.y : q.x) - _grab) / (len - kl);
    self.doubleValue = fmax(0, fmin(1, t));
    _hit = NSScrollerKnob;
    self.needsDisplay = YES;
    [self sendAction:self.action to:self.target];
}
- (void)mouseDown:(NSEvent *)e {
    _hit = [self testPart:e.locationInWindow];
    NSPoint q = [self convertPoint:e.locationInWindow fromView:nil];
    NSRect k = [self rectForPart:NSScrollerKnob]; BOOL v = self.bounds.size.height >= self.bounds.size.width;
    if (_hit == NSScrollerKnob) { _grab = v ? q.y - k.origin.y : q.x - k.origin.x; return; }
    _grab = v ? k.size.height / 2 : k.size.width / 2;   /* a click in the track jumps there */
    [self sendAction:self.action to:self.target];
    [self _mwTrack:e];
}
- (void)mouseDragged:(NSEvent *)e { [self _mwTrack:e]; }
- (NSScrollerPart)hitPart { return _hit; }
- (void)setKnobProportion:(CGFloat)k {
    k = fmax(0.0, fmin(1.0, k));
    if (fabs(_knobProportion - k) < 1e-6) return;
    _knobProportion = k;
    self.needsDisplay = YES;
}
- (void)setDoubleValue:(double)d {
    d = fmax(0.0, fmin(1.0, d));
    if (fabs(self.doubleValue - d) < 1e-6) return;
    [super setDoubleValue:d];
    self.needsDisplay = YES;
}
- (NSScrollerKnobStyle)knobStyle { return _knobStyle; }
- (void)setKnobStyle:(NSScrollerKnobStyle)s {
    if (_knobStyle == s) return;
    _knobStyle = s;
    self.needsDisplay = YES;
}
- (NSScrollerStyle)scrollerStyle { return _scrollerStyle; }
- (void)setScrollerStyle:(NSScrollerStyle)s {
    if (s != NSScrollerStyleLegacy && s != NSScrollerStyleOverlay) s = [[self class] preferredScrollerStyle];
    if (_scrollerStyle == s) return;
    _scrollerStyle = s;
    self.needsDisplay = YES;
}
- (NSUsableScrollerParts)usableParts { return (_knobProportion < 1.0 && self.isEnabled) ? NSAllScrollerParts : NSNoScrollerParts; }
- (void)_mwDecodeNib:(NSCoder *)c {
    [super _mwDecodeNib:c];
    if ([c containsValueForKey:@"NSPercent"]) _knobProportion = [c decodeDoubleForKey:@"NSPercent"];
    if ([c containsValueForKey:@"NSCurValue"]) [super setDoubleValue:[c decodeDoubleForKey:@"NSCurValue"]];
}
@end

/* ======================================================================= NSAccessibility properties (NSView / NSCell) */
@implementation NSView (MWAccessibilityMore)
- (NSString *)accessibilityRole { return objc_getAssociatedObject(self, "mw_ax_role"); }
- (void)setAccessibilityRole:(NSString *)r { objc_setAssociatedObject(self, "mw_ax_role", r, OBJC_ASSOCIATION_COPY); }
- (id)accessibilityTitleUIElement { return objc_getAssociatedObject(self, "mw_ax_title_ui"); }
- (void)setAccessibilityTitleUIElement:(id)e { objc_setAssociatedObject(self, "mw_ax_title_ui", e, OBJC_ASSOCIATION_ASSIGN); }
- (BOOL)isAccessibilitySelectorAllowed:(SEL)selector { return YES; }
@end

@implementation NSCell (MWAccessibility)
- (NSString *)accessibilityLabel { return objc_getAssociatedObject(self, "mw_ax_label"); }
- (void)setAccessibilityLabel:(NSString *)s { objc_setAssociatedObject(self, "mw_ax_label", s, OBJC_ASSOCIATION_COPY); }
- (NSString *)accessibilityIdentifier { return objc_getAssociatedObject(self, "mw_ax_id"); }
- (void)setAccessibilityIdentifier:(NSString *)s { objc_setAssociatedObject(self, "mw_ax_id", s, OBJC_ASSOCIATION_COPY); }
- (NSString *)accessibilityHelp { return objc_getAssociatedObject(self, "mw_ax_help"); }
- (void)setAccessibilityHelp:(NSString *)s { objc_setAssociatedObject(self, "mw_ax_help", s, OBJC_ASSOCIATION_COPY); }
- (NSString *)accessibilityTitle { return objc_getAssociatedObject(self, "mw_ax_title"); }
- (void)setAccessibilityTitle:(NSString *)s { objc_setAssociatedObject(self, "mw_ax_title", s, OBJC_ASSOCIATION_COPY); }
- (NSString *)accessibilityRole { return objc_getAssociatedObject(self, "mw_ax_role"); }
- (void)setAccessibilityRole:(NSString *)r { objc_setAssociatedObject(self, "mw_ax_role", r, OBJC_ASSOCIATION_COPY); }
- (id)accessibilityValue { return objc_getAssociatedObject(self, "mw_ax_val"); }
- (void)setAccessibilityValue:(id)v { objc_setAssociatedObject(self, "mw_ax_val", v, OBJC_ASSOCIATION_RETAIN); }
- (id)accessibilityTitleUIElement { return objc_getAssociatedObject(self, "mw_ax_title_ui"); }
- (void)setAccessibilityTitleUIElement:(id)e { objc_setAssociatedObject(self, "mw_ax_title_ui", e, OBJC_ASSOCIATION_ASSIGN); }
- (BOOL)isAccessibilityElement { NSNumber *n = objc_getAssociatedObject(self, "mw_ax_elem"); return n ? [n boolValue] : YES; }
- (void)setAccessibilityElement:(BOOL)b { objc_setAssociatedObject(self, "mw_ax_elem", @(b), OBJC_ASSOCIATION_RETAIN); }
- (BOOL)isAccessibilitySelectorAllowed:(SEL)selector { return YES; }
@end
