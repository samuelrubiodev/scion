/* slider.m — NSSlider and NSSliderCell (linear, circular, vertical, tick marks, keyboard, bindings).
 * Guest Objective-C MRC (-fno-objc-arc). Clean-room implementation. */
#import "internal.h"

static NSColor *mw_sl_wcolor(CGFloat a) { return [NSColor colorWithWhite:0.5 alpha:a]; }

@interface _MWSliderState : NSObject {
@public
    NSSliderType sliderType;
    NSTickMarkPosition tickMarkPosition;
    double minValue;
    double maxValue;
    double altIncrementValue;
    NSInteger numberOfTickMarks;
    BOOL allowsTickMarkValuesOnly;
    BOOL vertical;
    BOOL syncing;
}
@end

@implementation _MWSliderState
- (instancetype)init {
    if ((self = [super init])) {
        sliderType = NSSliderTypeLinear;
        tickMarkPosition = NSTickMarkPositionBelow;
        minValue = 0.0;
        maxValue = 1.0;
        altIncrementValue = -1.0;
    }
    return self;
}
@end

static _MWSliderState *mw_slider_state_for(id obj) {
    _MWSliderState *st = objc_getAssociatedObject(obj, "mw_slider_state");
    if (!st) {
        st = [[[_MWSliderState alloc] init] autorelease];
        if ([obj isKindOfClass:[NSSlider class]]) {
            NSSlider *s = (NSSlider *)obj;
            st->minValue = s.minValue;
            st->maxValue = s.maxValue;
            st->altIncrementValue = s.altIncrementValue;
            st->numberOfTickMarks = s.numberOfTickMarks;
            st->allowsTickMarkValuesOnly = s.allowsTickMarkValuesOnly;
            st->vertical = s.isVertical;
        }
        objc_setAssociatedObject(obj, "mw_slider_state", st, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return st;
}

void mw_slider_bind_cell(NSSlider *s, NSSliderCell *cell) {
    _MWSliderState *st = mw_slider_state_for(s);
    objc_setAssociatedObject(cell, "mw_slider_state", st, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    cell.doubleValue = s.doubleValue;
}

static double mw_slider_tick_value(NSInteger index, double mn, double mx, NSInteger ticks) {
    if (ticks <= 0 || index < 0 || index >= ticks) return mn;
    if (ticks == 1) return (mn + mx) * 0.5;
    return mn + ((double)index / (double)(ticks - 1)) * (mx - mn);
}

static double mw_slider_closest_tick(double value, double mn, double mx, NSInteger ticks) {
    if (ticks <= 0) return value;
    if (ticks == 1) return (mn + mx) * 0.5;
    double c = mx >= mn ? fmax(mn, fmin(mx, value)) : value;
    double range = mx - mn;
    if (fabs(range) < 1e-12) return mn;
    double step = range / (double)(ticks - 1);
    NSInteger idx = (NSInteger)llround((c - mn) / step);
    if (idx < 0) idx = 0;
    if (idx >= ticks) idx = ticks - 1;
    return mn + (double)idx * step;
}

static double mw_slider_normalize_value(double v, double mn, double mx, NSInteger ticks, BOOL snapOnly) {
    if (mx >= mn) v = fmax(mn, fmin(mx, v));
    if (snapOnly && ticks > 0) v = mw_slider_closest_tick(v, mn, mx, ticks);
    return v;
}

static BOOL mw_slider_is_vertical(NSSlider *s, _MWSliderState *st) {
    if (st->sliderType == NSSliderTypeCircular) return NO;
    return st->vertical || s.bounds.size.height > s.bounds.size.width;
}

static CGFloat mw_slider_knob_radius(NSSlider *s) {
    NSRect b = s.bounds;
    CGFloat cap = s.controlSize == NSControlSizeMini ? 5.0 : s.controlSize == NSControlSizeSmall ? 6.0 : 8.0;
    return fmax(3.0, fmin(fmin(b.size.width, b.size.height) * 0.5 - 1.0, cap));
}

static NSRect mw_slider_tick_rect(NSRect b, BOOL flipped, _MWSliderState *st, CGFloat knobR, NSInteger index) {
    NSInteger ticks = st->numberOfTickMarks;
    if (ticks <= 0 || index < 0 || index >= ticks) return NSZeroRect;
    double frac = ticks == 1 ? 0.5 : (double)index / (double)(ticks - 1);
    if (st->sliderType == NSSliderTypeCircular) {
        CGFloat cx = NSMidX(b), cy = NSMidY(b);
        CGFloat rad = fmax(4.0, fmin(b.size.width, b.size.height) * 0.5 - 4.0);
        double cfrac = ticks == 1 ? 0.0 : (double)index / (double)ticks;
        double ang = flipped ? (-M_PI_2 + cfrac * 2.0 * M_PI) : (M_PI_2 - cfrac * 2.0 * M_PI);
        CGFloat tx = cx + cos(ang) * (rad + 2.5);
        CGFloat ty = cy + sin(ang) * (rad + 2.5);
        return NSMakeRect(tx - 1.5, ty - 1.5, 3.0, 3.0);
    }
    BOOL vert = st->vertical || b.size.height > b.size.width;
    if (vert) {
        CGFloat span = fmax(0.0, b.size.height - 2.0 * knobR);
        CGFloat y = flipped ? (b.origin.y + b.size.height - knobR - frac * span) : (b.origin.y + knobR + frac * span);
        CGFloat x = (st->tickMarkPosition == NSTickMarkPositionLeading) ? (b.origin.x + 1.0) : (NSMaxX(b) - 5.0);
        return NSMakeRect(x, y - 0.5, 4.0, 1.0);
    } else {
        CGFloat span = fmax(0.0, b.size.width - 2.0 * knobR);
        CGFloat x = b.origin.x + knobR + frac * span;
        BOOL top = (st->tickMarkPosition == NSTickMarkPositionAbove);
        CGFloat y = (top != flipped) ? (NSMaxY(b) - 5.0) : (b.origin.y + 1.0);
        return NSMakeRect(x - 0.5, y, 1.0, 4.0);
    }
}

static NSInteger mw_slider_tick_index_at(NSRect b, BOOL flipped, _MWSliderState *st, CGFloat knobR, NSPoint p) {
    for (NSInteger i = 0; i < st->numberOfTickMarks; i++) {
        NSRect tr = NSInsetRect(mw_slider_tick_rect(b, flipped, st, knobR, i), -3.0, -3.0);
        if (NSPointInRect(p, tr)) return i;
    }
    return NSNotFound;
}

@implementation NSSliderCell
- (NSSlider *)_mwSliderOwner {
    NSView *cv = [self controlView];
    return [cv isKindOfClass:[NSSlider class]] ? (NSSlider *)cv : nil;
}
- (void)_mwNotifyOwnerLayout:(BOOL)layoutChanged {
    NSSlider *s = [self _mwSliderOwner];
    if (!s) return;
    if (layoutChanged) [s invalidateIntrinsicContentSize];
    s.needsDisplay = YES;
}
- (NSSliderType)sliderType { return mw_slider_state_for(self)->sliderType; }
- (void)setSliderType:(NSSliderType)t {
    if (t != NSSliderTypeLinear && t != NSSliderTypeCircular) t = NSSliderTypeLinear;
    _MWSliderState *st = mw_slider_state_for(self);
    if (st->sliderType == t) return;
    st->sliderType = t;
    [self _mwNotifyOwnerLayout:YES];
}
- (double)minValue { return mw_slider_state_for(self)->minValue; }
- (void)setMinValue:(double)v {
    _MWSliderState *st = mw_slider_state_for(self);
    if (st->minValue == v) return;
    st->minValue = v;
    NSSlider *s = [self _mwSliderOwner];
    if (s && !st->syncing) {
        st->syncing = YES;
        s.minValue = v;
        st->syncing = NO;
    } else {
        self.doubleValue = mw_slider_normalize_value(self.doubleValue, st->minValue, st->maxValue, st->numberOfTickMarks, st->allowsTickMarkValuesOnly);
    }
}
- (double)maxValue { return mw_slider_state_for(self)->maxValue; }
- (void)setMaxValue:(double)v {
    _MWSliderState *st = mw_slider_state_for(self);
    if (st->maxValue == v) return;
    st->maxValue = v;
    NSSlider *s = [self _mwSliderOwner];
    if (s && !st->syncing) {
        st->syncing = YES;
        s.maxValue = v;
        st->syncing = NO;
    } else {
        self.doubleValue = mw_slider_normalize_value(self.doubleValue, st->minValue, st->maxValue, st->numberOfTickMarks, st->allowsTickMarkValuesOnly);
    }
}
- (double)altIncrementValue { return mw_slider_state_for(self)->altIncrementValue; }
- (void)setAltIncrementValue:(double)v {
    _MWSliderState *st = mw_slider_state_for(self);
    st->altIncrementValue = v;
    NSSlider *s = [self _mwSliderOwner];
    if (s && !st->syncing) { st->syncing = YES; s.altIncrementValue = v; st->syncing = NO; }
}
- (NSInteger)numberOfTickMarks { return mw_slider_state_for(self)->numberOfTickMarks; }
- (void)setNumberOfTickMarks:(NSInteger)n {
    if (n < 0) n = 0;
    _MWSliderState *st = mw_slider_state_for(self);
    if (st->numberOfTickMarks == n) return;
    st->numberOfTickMarks = n;
    NSSlider *s = [self _mwSliderOwner];
    if (s && !st->syncing) {
        st->syncing = YES;
        s.numberOfTickMarks = n;
        st->syncing = NO;
    } else {
        self.doubleValue = mw_slider_normalize_value(self.doubleValue, st->minValue, st->maxValue, st->numberOfTickMarks, st->allowsTickMarkValuesOnly);
    }
    [self _mwNotifyOwnerLayout:YES];
}
- (BOOL)allowsTickMarkValuesOnly { return mw_slider_state_for(self)->allowsTickMarkValuesOnly; }
- (void)setAllowsTickMarkValuesOnly:(BOOL)f {
    _MWSliderState *st = mw_slider_state_for(self);
    if (st->allowsTickMarkValuesOnly == f) return;
    st->allowsTickMarkValuesOnly = f;
    NSSlider *s = [self _mwSliderOwner];
    if (s && !st->syncing) {
        st->syncing = YES;
        s.allowsTickMarkValuesOnly = f;
        st->syncing = NO;
    } else {
        self.doubleValue = mw_slider_normalize_value(self.doubleValue, st->minValue, st->maxValue, st->numberOfTickMarks, st->allowsTickMarkValuesOnly);
    }
    [self _mwNotifyOwnerLayout:NO];
}
- (NSTickMarkPosition)tickMarkPosition { return mw_slider_state_for(self)->tickMarkPosition; }
- (void)setTickMarkPosition:(NSTickMarkPosition)p {
    _MWSliderState *st = mw_slider_state_for(self);
    if (st->tickMarkPosition == p) return;
    st->tickMarkPosition = p;
    [self _mwNotifyOwnerLayout:NO];
}
- (BOOL)isVertical { return mw_slider_state_for(self)->vertical; }
- (void)setVertical:(BOOL)v {
    _MWSliderState *st = mw_slider_state_for(self);
    if (st->vertical == v) return;
    st->vertical = v;
    NSSlider *s = [self _mwSliderOwner];
    if (s && !st->syncing) { st->syncing = YES; s.vertical = v; st->syncing = NO; }
    [self _mwNotifyOwnerLayout:YES];
}
- (CGFloat)knobThickness {
    return self.controlSize == NSControlSizeMini ? 10.0 : self.controlSize == NSControlSizeSmall ? 12.0 : 16.0;
}
- (void)setDoubleValue:(double)v {
    _MWSliderState *st = mw_slider_state_for(self);
    double norm = mw_slider_normalize_value(v, st->minValue, st->maxValue, st->numberOfTickMarks, st->allowsTickMarkValuesOnly);
    [super setDoubleValue:norm];
    NSSlider *s = [self _mwSliderOwner];
    if (s && !st->syncing && fabs(s.doubleValue - norm) > 1e-12) {
        st->syncing = YES;
        s.doubleValue = norm;
        st->syncing = NO;
    }
}
- (double)closestTickMarkValueToValue:(double)value {
    _MWSliderState *st = mw_slider_state_for(self);
    return mw_slider_closest_tick(value, st->minValue, st->maxValue, st->numberOfTickMarks);
}
- (double)tickMarkValueAtIndex:(NSInteger)index {
    _MWSliderState *st = mw_slider_state_for(self);
    return mw_slider_tick_value(index, st->minValue, st->maxValue, st->numberOfTickMarks);
}
- (NSRect)rectOfTickMarkAtIndex:(NSInteger)index {
    NSSlider *s = [self _mwSliderOwner];
    if (!s) return NSZeroRect;
    return mw_slider_tick_rect(s.bounds, s.isFlipped, mw_slider_state_for(self), mw_slider_knob_radius(s), index);
}
- (NSInteger)indexOfTickMarkAtPoint:(NSPoint)point {
    NSSlider *s = [self _mwSliderOwner];
    if (!s) return NSNotFound;
    return mw_slider_tick_index_at(s.bounds, s.isFlipped, mw_slider_state_for(self), mw_slider_knob_radius(s), point);
}
@end

@implementation NSSlider
+ (instancetype)sliderWithTarget:(id)t action:(SEL)a { return [self sliderWithValue:0 minValue:0 maxValue:1 target:t action:a]; }
+ (instancetype)sliderWithValue:(double)v minValue:(double)mn maxValue:(double)mx target:(id)t action:(SEL)a {
    NSSlider *s = [[[self alloc] initWithFrame:NSMakeRect(0, 0, 96, 21)] autorelease];
    s.minValue = mn; s.maxValue = mx; s.doubleValue = v; s.target = t; s.action = a;
    return s;
}
- (instancetype)initWithFrame:(NSRect)r {
    if ((self = [super initWithFrame:r])) {
        _maxValue = 1;
        self.continuous = YES;
    }
    return self;
}
- (void)dealloc { [_trackFillColor release]; [super dealloc]; }
- (void)setTrackFillColor:(NSColor *)v { [v retain]; [_trackFillColor release]; _trackFillColor = v; self.needsDisplay = YES; }
- (NSSliderType)sliderType { return mw_slider_state_for(self)->sliderType; }
- (void)setSliderType:(NSSliderType)t {
    if (t != NSSliderTypeLinear && t != NSSliderTypeCircular) t = NSSliderTypeLinear;
    _MWSliderState *st = mw_slider_state_for(self);
    if (st->sliderType == t) return;
    st->sliderType = t;
    [self invalidateIntrinsicContentSize];
    self.needsDisplay = YES;
}
- (NSTickMarkPosition)tickMarkPosition { return mw_slider_state_for(self)->tickMarkPosition; }
- (void)setTickMarkPosition:(NSTickMarkPosition)p {
    _MWSliderState *st = mw_slider_state_for(self);
    if (st->tickMarkPosition == p) return;
    st->tickMarkPosition = p;
    self.needsDisplay = YES;
}
- (double)closestTickMarkValueToValue:(double)value {
    _MWSliderState *st = mw_slider_state_for(self);
    return mw_slider_closest_tick(value, _minValue, _maxValue, st->numberOfTickMarks);
}
- (double)tickMarkValueAtIndex:(NSInteger)index {
    _MWSliderState *st = mw_slider_state_for(self);
    return mw_slider_tick_value(index, _minValue, _maxValue, st->numberOfTickMarks);
}
- (NSRect)rectOfTickMarkAtIndex:(NSInteger)index {
    return mw_slider_tick_rect(self.bounds, self.isFlipped, mw_slider_state_for(self), mw_slider_knob_radius(self), index);
}
- (NSInteger)indexOfTickMarkAtPoint:(NSPoint)point {
    return mw_slider_tick_index_at(self.bounds, self.isFlipped, mw_slider_state_for(self), mw_slider_knob_radius(self), point);
}
- (void)_mwSyncSliderValue {
    _MWSliderState *st = mw_slider_state_for(self);
    double cur = self.doubleValue;
    double norm = mw_slider_normalize_value(cur, st->minValue, st->maxValue, st->numberOfTickMarks, st->allowsTickMarkValuesOnly);
    if (fabs(norm - cur) > 1e-12) {
        [super setDoubleValue:norm];
    }
    NSCell *c = [self cell];
    if ([c isKindOfClass:[NSSliderCell class]] && !st->syncing && fabs(c.doubleValue - self.doubleValue) > 1e-12) {
        st->syncing = YES;
        c.doubleValue = self.doubleValue;
        st->syncing = NO;
    }
}
- (void)setObjectValue:(id)obj {
    if ([obj isKindOfClass:[NSNumber class]]) {
        _MWSliderState *st = mw_slider_state_for(self);
        double norm = mw_slider_normalize_value([obj doubleValue], _minValue, _maxValue, _numberOfTickMarks, _allowsTickMarkValuesOnly);
        BOOL changed = fabs(norm - self.doubleValue) > 1e-12;
        [super setObjectValue:@(norm)];
        NSCell *c = [self cell];
        if ([c isKindOfClass:[NSSliderCell class]] && !st->syncing && fabs(c.doubleValue - norm) > 1e-12) {
            st->syncing = YES;
            c.doubleValue = norm;
            st->syncing = NO;
        }
        if (changed) self.needsDisplay = YES;
        return;
    }
    [super setObjectValue:obj];
}
- (void)setDoubleValue:(double)v {
    _MWSliderState *st = mw_slider_state_for(self);
    double norm = mw_slider_normalize_value(v, _minValue, _maxValue, _numberOfTickMarks, _allowsTickMarkValuesOnly);
    BOOL changed = fabs(norm - self.doubleValue) > 1e-12;
    [super setDoubleValue:norm];
    NSCell *c = [self cell];
    if ([c isKindOfClass:[NSSliderCell class]] && !st->syncing && fabs(c.doubleValue - norm) > 1e-12) {
        st->syncing = YES;
        c.doubleValue = norm;
        st->syncing = NO;
    }
    if (changed) self.needsDisplay = YES;
}
- (void)setFloatValue:(float)v { [self setDoubleValue:(double)v]; }
- (void)setIntValue:(int)v { [self setDoubleValue:(double)v]; }
- (void)setIntegerValue:(NSInteger)v { [self setDoubleValue:(double)v]; }
- (void)setMinValue:(double)v {
    _MWSliderState *st = mw_slider_state_for(self);
    BOOL changed = (st->minValue != v || _minValue != v);
    st->minValue = v;
    _minValue = v;
    if (changed) {
        [self _mwSyncSliderValue];
        self.needsDisplay = YES;
    }
}
- (void)setMaxValue:(double)v {
    _MWSliderState *st = mw_slider_state_for(self);
    BOOL changed = (st->maxValue != v || _maxValue != v);
    st->maxValue = v;
    _maxValue = v;
    if (changed) {
        [self _mwSyncSliderValue];
        self.needsDisplay = YES;
    }
}
- (void)setNumberOfTickMarks:(NSInteger)n {
    if (n < 0) n = 0;
    _MWSliderState *st = mw_slider_state_for(self);
    BOOL changed = (st->numberOfTickMarks != n || _numberOfTickMarks != n);
    st->numberOfTickMarks = n;
    _numberOfTickMarks = n;
    if (changed) {
        [self _mwSyncSliderValue];
        [self invalidateIntrinsicContentSize];
        self.needsDisplay = YES;
    }
}
- (void)setAllowsTickMarkValuesOnly:(BOOL)f {
    _MWSliderState *st = mw_slider_state_for(self);
    BOOL changed = (st->allowsTickMarkValuesOnly != f || _allowsTickMarkValuesOnly != f);
    st->allowsTickMarkValuesOnly = f;
    _allowsTickMarkValuesOnly = f;
    if (changed) {
        [self _mwSyncSliderValue];
        self.needsDisplay = YES;
    }
}
- (void)setVertical:(BOOL)v {
    _MWSliderState *st = mw_slider_state_for(self);
    BOOL changed = (st->vertical != v || _vertical != v);
    st->vertical = v;
    _vertical = v;
    if (changed) {
        [self invalidateIntrinsicContentSize];
        self.needsDisplay = YES;
    }
}
- (NSSize)intrinsicContentSize {
    _MWSliderState *st = mw_slider_state_for(self);
    if (st->sliderType == NSSliderTypeCircular) {
        CGFloat d = self.controlSize == NSControlSizeMini ? 17.0 : self.controlSize == NSControlSizeSmall ? 21.0 : 28.0;
        return NSMakeSize(d, d);
    }
    CGFloat thick = st->numberOfTickMarks > 0 ? 25.0 : 21.0;
    return st->vertical ? NSMakeSize(thick, 96.0) : NSMakeSize(96.0, thick);
}
- (BOOL)acceptsFirstResponder { return self.isEnabled; }
- (void)keyDown:(NSEvent *)e {
    if (!self.isEnabled) { [super keyDown:e]; return; }
    unsigned short kc = e.keyCode;
    NSString *chars = e.charactersIgnoringModifiers;
    unichar ch = chars.length ? [chars characterAtIndex:0] : 0;
    double mn = _minValue, mx = _maxValue, range = mx - mn;
    double step = (_numberOfTickMarks > 1 && range > 0) ? (range / (double)(_numberOfTickMarks - 1))
                : (_altIncrementValue > 0 ? _altIncrementValue : (range > 0 ? range / 10.0 : 1.0));
    double nextVal = self.doubleValue;
    if (kc == 124 || kc == 126 || ch == 0xF703 || ch == 0xF700 || ch == '+' || ch == '=') {
        nextVal += step;
    } else if (kc == 123 || kc == 125 || ch == 0xF702 || ch == 0xF701 || ch == '-') {
        nextVal -= step;
    } else if (kc == 115 || ch == 0xF729) {
        nextVal = mn;
    } else if (kc == 119 || ch == 0xF72B) {
        nextVal = mx;
    } else {
        [super keyDown:e];
        return;
    }
    nextVal = mw_slider_normalize_value(nextVal, mn, mx, _numberOfTickMarks, _allowsTickMarkValuesOnly);
    if (fabs(nextVal - self.doubleValue) > 1e-12) {
        self.doubleValue = nextVal;
        [self sendAction:self.action to:self.target];
        mw_binding_push(self, NSValueBinding, @(self.doubleValue));
    }
}
- (void)_mwTrack:(NSEvent *)e {
    _MWSliderState *st = mw_slider_state_for(self);
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    NSRect b = self.bounds;
    double mn = _minValue, mx = _maxValue;
    double t = 0.0;
    if (st->sliderType == NSSliderTypeCircular) {
        CGFloat dx = p.x - NSMidX(b);
        CGFloat dy = p.y - NSMidY(b);
        double ang = atan2(dx, self.isFlipped ? -dy : dy);
        if (ang < 0.0) ang += 2.0 * M_PI;
        t = ang / (2.0 * M_PI);
    } else {
        CGFloat k = mw_slider_knob_radius(self);
        if (mw_slider_is_vertical(self, st)) {
            CGFloat span = b.size.height - 2.0 * k;
            t = span > 0.5 ? (p.y - b.origin.y - k) / span : 0.0;
            if (self.isFlipped) t = 1.0 - t;
        } else {
            CGFloat span = b.size.width - 2.0 * k;
            t = span > 0.5 ? (p.x - b.origin.x - k) / span : 0.0;
        }
    }
    t = fmax(0.0, fmin(1.0, t));
    double v = mw_slider_normalize_value(mn + t * (mx - mn), mn, mx, _numberOfTickMarks, _allowsTickMarkValuesOnly);
    if (fabs(v - self.doubleValue) > 1e-12) {
        self.doubleValue = v;
        if (self.isContinuous) {
            [self sendAction:self.action to:self.target];
            mw_binding_push(self, NSValueBinding, @(self.doubleValue));
        }
    }
}
- (void)mouseDown:(NSEvent *)e { if (self.isEnabled) { self.highlighted = YES; [self _mwTrack:e]; } }
- (void)mouseDragged:(NSEvent *)e { if (self.isEnabled) [self _mwTrack:e]; }
- (void)mouseUp:(NSEvent *)e {
    if (!self.isHighlighted) return;
    self.highlighted = NO;
    [self sendAction:self.action to:self.target];
    mw_binding_push(self, NSValueBinding, @(self.doubleValue));
}
- (void)drawRect:(NSRect)r {
    _MWSliderState *st = mw_slider_state_for(self);
    NSRect b = self.bounds;
    double mn = _minValue, mx = _maxValue, range = mx - mn;
    double t = range > 0.0 ? fmax(0.0, fmin(1.0, (self.doubleValue - mn) / range)) : 0.0;
    NSColor *fill = self.isEnabled ? (_trackFillColor ?: [NSColor controlAccentColor]) : mw_sl_wcolor(0.3);

    if (st->sliderType == NSSliderTypeCircular) {
        CGFloat cx = NSMidX(b), cy = NSMidY(b);
        CGFloat inset = st->numberOfTickMarks > 0 ? 5.0 : 1.5;
        CGFloat rad = fmax(4.0, fmin(b.size.width, b.size.height) * 0.5 - inset);
        if (st->numberOfTickMarks > 0) {
            [[NSColor colorWithWhite:0.55 alpha:(self.isEnabled ? 0.8 : 0.35)] setFill];
            for (NSInteger i = 0; i < st->numberOfTickMarks; i++) {
                NSRectFill(mw_slider_tick_rect(b, self.isFlipped, st, rad, i));
            }
        }
        NSRect dialRect = NSMakeRect(cx - rad, cy - rad, rad * 2.0, rad * 2.0);
        NSBezierPath *dial = [NSBezierPath bezierPathWithOvalInRect:dialRect];
        [[NSColor colorWithWhite:(self.isHighlighted ? 0.34 : 0.26) alpha:(self.isEnabled ? 1.0 : 0.5)] setFill];
        [dial fill];
        [[NSColor colorWithWhite:0.55 alpha:(self.isEnabled ? 0.7 : 0.35)] setStroke];
        dial.lineWidth = 1.0;
        [dial stroke];
        double ang = self.isFlipped ? (-M_PI_2 + t * 2.0 * M_PI) : (M_PI_2 - t * 2.0 * M_PI);
        CGFloat dotDist = rad * 0.58;
        CGFloat dotR = fmax(2.0, rad * 0.16);
        CGFloat dx = cx + cos(ang) * dotDist;
        CGFloat dy = cy + sin(ang) * dotDist;
        [fill setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(dx - dotR, dy - dotR, dotR * 2.0, dotR * 2.0)] fill];
        return;
    }

    BOOL vert = mw_slider_is_vertical(self, st);
    CGFloat k = mw_slider_knob_radius(self);
    NSPoint c;
    if (st->numberOfTickMarks > 0) {
        [[NSColor colorWithWhite:0.55 alpha:(self.isEnabled ? 0.8 : 0.35)] setFill];
        for (NSInteger i = 0; i < st->numberOfTickMarks; i++) {
            NSRectFill(mw_slider_tick_rect(b, self.isFlipped, st, k, i));
        }
    }
    if (vert) {
        CGFloat cx = NSMidX(b);
        if (st->numberOfTickMarks > 0) cx += (st->tickMarkPosition == NSTickMarkPositionLeading) ? 2.0 : -2.0;
        NSRect track = NSMakeRect(cx - 2.0, b.origin.y + k, 4.0, fmax(0.0, b.size.height - 2.0 * k));
        mw_fill_round(track, 2.0, mw_sl_wcolor(0.25));
        CGFloat y = self.isFlipped ? (NSMaxY(track) - t * track.size.height) : (track.origin.y + t * track.size.height);
        NSRect active = self.isFlipped ? NSMakeRect(track.origin.x, y, 4.0, NSMaxY(track) - y) : NSMakeRect(track.origin.x, track.origin.y, 4.0, y - track.origin.y);
        mw_fill_round(active, 2.0, fill);
        c = NSMakePoint(cx, y);
    } else {
        CGFloat cy = NSMidY(b);
        if (st->numberOfTickMarks > 0) {
            BOOL top = (st->tickMarkPosition == NSTickMarkPositionAbove);
            cy += (top != self.isFlipped) ? -2.0 : 2.0;
        }
        NSRect track = NSMakeRect(b.origin.x + k, cy - 2.0, fmax(0.0, b.size.width - 2.0 * k), 4.0);
        mw_fill_round(track, 2.0, mw_sl_wcolor(0.25));
        CGFloat x = track.origin.x + t * track.size.width;
        mw_fill_round(NSMakeRect(track.origin.x, track.origin.y, x - track.origin.x, 4.0), 2.0, fill);
        c = NSMakePoint(x, cy);
    }
    NSBezierPath *knob = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(c.x - k, c.y - k, 2.0 * k, 2.0 * k)];
    [[NSColor colorWithWhite:(self.isHighlighted ? 0.85 : 0.95) alpha:(self.isEnabled ? 1.0 : 0.5)] setFill];
    [knob fill];
    [[NSColor colorWithWhite:0.35 alpha:(self.isEnabled ? 0.5 : 0.25)] setStroke];
    knob.lineWidth = 0.75;
    [knob stroke];
}
@end
