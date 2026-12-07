/* prefs_compat.m — AppKit compatibility for preferences windows, toolbars, view controller lifecycle,
 * text field bezel styles, button layouts, grid column/row reordering, and bidirectional Cocoa bindings.
 * Guest Objective-C MRC (-fno-objc-arc). Clean-room implementation. */
#import "internal.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void mw_swizzle(Class cls, SEL a, SEL b) {
    Method ma = class_getInstanceMethod(cls, a);
    Method mb = class_getInstanceMethod(cls, b);
    if (ma && mb) method_exchangeImplementations(ma, mb);
}

/* ======================================================================= Opt-in diagnostics (SCION_UI_DIAG=1) */
int mw_ui_diag_enabled(void) {
    static int cached = -1;
    if (cached < 0) {
        const char *v = getenv("SCION_UI_DIAG");
        cached = (v && v[0] && strcmp(v, "0") != 0) ? 1 : 0;
    }
    return cached;
}

#define UI_DIAG(fmt, ...) do { if (mw_ui_diag_enabled()) fprintf(stderr, "[scion-ui-diag] " fmt "\n", ##__VA_ARGS__); } while (0)

/* ======================================================================= Helper drawing */
static NSColor *mw_wcolor(CGFloat a) { return [NSColor colorWithWhite:0.5 alpha:a]; }
static NSFont *mw_cfont(NSControl *c) {
    if (c.font) return c.font;
    CGFloat sz = c.controlSize == NSControlSizeMini ? 9.0 : c.controlSize == NSControlSizeSmall ? 11.0 : 13.0;
    return [NSFont systemFontOfSize:sz];
}

/* ======================================================================= NSControl cell + NSTextField bezelStyle */
@implementation NSControl (MWCellCompat)
+ (Class)_mwCompatCellClass {
    Class c = objc_getAssociatedObject(self, "mw_cell_class");
    if (c) return c;
    if ([self isSubclassOfClass:[NSTextField class]]) return [NSTextFieldCell class];
    if ([self isSubclassOfClass:[NSButton class]]) return [NSButtonCell class];
    if ([self isSubclassOfClass:[NSSlider class]]) return [NSSliderCell class];
    return [NSCell class];
}
+ (void)_mwCompatSetCellClass:(Class)c {
    objc_setAssociatedObject(self, "mw_cell_class", c, OBJC_ASSOCIATION_ASSIGN);
}
- (NSCell *)_mwCompatCell {
    NSCell *c = [self _mwCompatCell];
    if (!c) {
        Class cls = [[self class] cellClass];
        if (!cls) cls = [NSCell class];
        c = [[cls alloc] init];
        if ([c respondsToSelector:@selector(setControlView:)]) [c setControlView:self];
        if ([self isKindOfClass:[NSTextField class]] && [c isKindOfClass:[NSTextFieldCell class]]) {
            NSTextField *tf = (NSTextField *)self;
            NSTextFieldCell *tfc = (NSTextFieldCell *)c;
            NSNumber *bz = objc_getAssociatedObject(tf, "mw_tf_bezel");
            if (bz) tfc.bezelStyle = [bz integerValue];
            tfc.usesSingleLineMode = tf.usesSingleLineMode;
            if (tf.placeholderString) tfc.placeholderString = tf.placeholderString;
        } else if ([self isKindOfClass:[NSSlider class]] && [c isKindOfClass:[NSSliderCell class]]) {
            extern void mw_slider_bind_cell(NSSlider *s, NSSliderCell *cell);
            mw_slider_bind_cell((NSSlider *)self, (NSSliderCell *)c);
        }
        [self setCell:c];
        [c release];
    }
    return c;
}
@end

@implementation NSTextFieldCell (MWBezelCompat)
- (void)_mwCompatSetBezelStyle:(NSInteger)style {
    [self _mwCompatSetBezelStyle:style];
    NSView *cv = [self controlView];
    if (cv) {
        [cv invalidateIntrinsicContentSize];
        cv.needsDisplay = YES;
    }
}
@end

@implementation NSTextField (MWBezelCompat)
- (NSTextFieldBezelStyle)bezelStyle {
    NSNumber *n = objc_getAssociatedObject(self, "mw_tf_bezel");
    if (n) return (NSTextFieldBezelStyle)[n unsignedIntegerValue];
    NSCell *c = [self _mwCompatCell];
    if ([c isKindOfClass:[NSTextFieldCell class]]) {
        return (NSTextFieldBezelStyle)[(NSTextFieldCell *)c bezelStyle];
    }
    return NSTextFieldSquareBezel;
}
- (void)setBezelStyle:(NSTextFieldBezelStyle)style {
    NSTextFieldBezelStyle old = [self bezelStyle];
    objc_setAssociatedObject(self, "mw_tf_bezel", @(style), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSCell *c = [self cell];
    if ([c isKindOfClass:[NSTextFieldCell class]]) {
        [(NSTextFieldCell *)c setBezelStyle:(NSInteger)style];
    }
    if (old != style) {
        [self invalidateIntrinsicContentSize];
        self.needsDisplay = YES;
    }
}
- (void)_mwCompatSetUsesSingleLineMode:(BOOL)flag {
    [self _mwCompatSetUsesSingleLineMode:flag];
    if (flag) [self _mwSetWraps:NO];
    NSCell *c = [self cell];
    if ([c isKindOfClass:[NSCell class]]) c.usesSingleLineMode = flag;
    [self invalidateIntrinsicContentSize];
    self.needsDisplay = YES;
}
- (BOOL)_mwCompatAcceptsFirstResponder {
    if (self.refusesFirstResponder) return NO;
    return [self _mwCompatAcceptsFirstResponder];
}
- (NSSize)_mwCompatIntrinsicContentSize {
    NSSize s = [self _mwCompatIntrinsicContentSize];
    if ((self.isBezeled || self.isBordered) && self.bezelStyle == NSTextFieldRoundedBezel) {
        s.width += 6;
    }
    return s;
}
- (void)_mwCompatDrawRect:(NSRect)r {
    BOOL field = self.isBezeled || self.isBordered;
    if (!field || self.bezelStyle != NSTextFieldRoundedBezel) {
        [self _mwCompatDrawRect:r];
        return;
    }
    NSRect b = self.bounds;
    CGFloat radius = fmin(b.size.height / 2.0, 10.0);
    BOOL en = self.isEnabled;
    NSColor *bg = self.drawsBackground ? (self.backgroundColor ? self.backgroundColor : [NSColor textBackgroundColor]) : mw_wcolor(0.05);
    mw_fill_round(b, radius, bg);
    BOOL focus = self.window.firstResponder == self && self.isEditable;
    mw_stroke_round(b, radius, focus ? 2 : 1, focus ? [NSColor keyboardFocusIndicatorColor] : mw_wcolor(0.25));
    NSString *s = self.stringValue;
    NSFont *f = mw_cfont(self);
    NSColor *c = self.textColor ? self.textColor : [NSColor textColor];
    if (!en) c = [c colorWithAlphaComponent:c.alphaComponent * 0.35];
    if (![s length] && [self.placeholderString length]) { s = self.placeholderString; c = [NSColor placeholderTextColor]; }
    NSRect t = NSInsetRect(b, 8, 1);
    NSLineBreakMode lb = self.lineBreakMode == NSLineBreakByWordWrapping ? NSLineBreakByClipping : self.lineBreakMode;
    mw_draw_text_in(s, t, f, c, self.alignment, lb, NO, YES);
}
- (void)_mwCompatChanged {
    [self _mwCompatChanged];
    mw_binding_push(self, NSValueBinding, self.stringValue);
}
- (void)_mwCompatInsertNewline:(id)sender {
    mw_binding_push(self, NSValueBinding, self.stringValue);
    [self _mwCompatInsertNewline:sender];
}
@end

/* ======================================================================= NSButton vertical checkbox & help button */
@interface NSButton (MWPrivateCheck)
- (BOOL)_mwCheck;
@end

@implementation NSButton (MWPrefsCompat)
- (void)_mwCompatSetBezelStyle:(NSBezelStyle)s {
    [self _mwCompatSetBezelStyle:s];
    [self invalidateIntrinsicContentSize];
    self.needsDisplay = YES;
}
- (NSSize)_mwCompatBtnIntrinsicContentSize {
    if (self.bezelStyle == NSBezelStyleHelpButton) return NSMakeSize(21, 21);
    if ([self _mwCheck] && (self.imagePosition == NSImageBelow || self.imagePosition == NSImageAbove)) {
        NSFont *f = mw_cfont(self);
        NSSize t = [self.title length] ? mw_text_size(self.title, f) : NSZeroSize;
        return NSMakeSize(fmax(ceil(t.width) + 6, 20), ceil(t.height) + 18);
    }
    return [self _mwCompatBtnIntrinsicContentSize];
}
- (void)_mwCompatBtnDrawRect:(NSRect)r {
    if (self.isTransparent) return;
    if (self.bezelStyle == NSBezelStyleHelpButton) {
        NSRect b = self.bounds;
        CGFloat d = fmin(fmin(b.size.width, b.size.height), 20);
        NSRect circle = NSMakeRect(b.origin.x + (b.size.width - d) / 2.0, b.origin.y + (b.size.height - d) / 2.0, d, d);
        NSBezierPath *p = [NSBezierPath bezierPathWithOvalInRect:circle];
        [mw_wcolor(self.isHighlighted ? 0.35 : 0.2) setFill];
        [p fill];
        [mw_wcolor(0.35) setStroke];
        p.lineWidth = 1;
        [p stroke];
        NSColor *tc = self.isEnabled ? [NSColor labelColor] : [NSColor disabledControlTextColor];
        mw_draw_text_in(@"?", circle, [NSFont systemFontOfSize:fmax(10, d * 0.65)], tc, NSTextAlignmentCenter, NSLineBreakByClipping, NO, YES);
        return;
    }
    if ([self _mwCheck] && (self.imagePosition == NSImageBelow || self.imagePosition == NSImageAbove)) {
        NSRect b = self.bounds;
        BOOL en = self.isEnabled, on = self.state == NSControlStateValueOn;
        BOOL mixed = self.state == NSControlStateValueMixed;
        BOOL filled = on || mixed;
        NSFont *f = mw_cfont(self);
        NSColor *text = en ? [NSColor labelColor] : [NSColor disabledControlTextColor];
        BOOL boxBottom = (self.imagePosition == NSImageBelow);
        CGFloat boxY = self.isFlipped
            ? (boxBottom ? NSMaxY(b) - 15 : b.origin.y + 1)
            : (boxBottom ? b.origin.y + 1 : NSMaxY(b) - 15);
        NSRect box = NSMakeRect(b.origin.x + (b.size.width - 14) / 2.0, boxY, 14, 14);
        mw_fill_round(box, 3.5, filled ? [NSColor controlAccentColor] : mw_wcolor(self.isHighlighted ? 0.3 : 0.15));
        if (!filled) mw_stroke_round(box, 3.5, 1, mw_wcolor(0.3));
        if (filled) {
            [[NSColor whiteColor] setStroke];
            NSBezierPath *p = [NSBezierPath bezierPath];
            p.lineWidth = 2; p.lineCapStyle = NSLineCapStyleRound; p.lineJoinStyle = NSLineJoinStyleRound;
            BOOL up = !self.isFlipped;
            CGFloat x = box.origin.x, y = box.origin.y, k = up ? 1 : -1, y0 = up ? y : NSMaxY(box);
            if (mixed) {
                [p moveToPoint:NSMakePoint(x + 3.5, y + 7)]; [p lineToPoint:NSMakePoint(x + 10.5, y + 7)]; [p stroke];
            } else {
                [p moveToPoint:NSMakePoint(x + 3.5, y0 + k * 7.5)]; [p lineToPoint:NSMakePoint(x + 6, y0 + k * 4.5)];
                [p lineToPoint:NSMakePoint(x + 10.5, y0 + k * 10)]; [p stroke];
            }
        }
        CGFloat textH = fmax(0, b.size.height - 16);
        CGFloat textY = self.isFlipped
            ? (boxBottom ? b.origin.y : b.origin.y + 16)
            : (boxBottom ? b.origin.y + 16 : b.origin.y);
        mw_draw_text_in(self.title, NSMakeRect(b.origin.x, textY, b.size.width, textH), f, text,
                        NSTextAlignmentCenter, NSLineBreakByTruncatingTail, NO, YES);
        return;
    }
    [self _mwCompatBtnDrawRect:r];
}
- (void)_mwCompatPerformClick:(id)sender {
    [self _mwCompatPerformClick:sender];
    if ([self _mwCheck]) {
        mw_binding_push(self, NSValueBinding, @(self.state == NSControlStateValueOn));
    }
}
@end

/* ======================================================================= Bidirectional bindings hooks on controls */
@implementation NSPopUpButton (MWBindingPush)
- (void)_mwCompatPopUpSelectIndex:(NSInteger)i {
    [self _mwCompatPopUpSelectIndex:i];
    mw_binding_push(self, @"selectedIndex", @(self.indexOfSelectedItem));
    mw_binding_push(self, @"selectedTag", @(self.selectedTag));
    if (self.selectedItem) mw_binding_push(self, @"selectedValue", self.selectedItem.title);
}
@end

@implementation NSSegmentedControl (MWBindingPush)
- (void)_mwCompatSegMouseUp:(NSEvent *)e {
    NSInteger before = self.selectedSegment;
    [self _mwCompatSegMouseUp:e];
    if (self.selectedSegment != before) {
        mw_binding_push(self, @"selectedIndex", @(self.selectedSegment));
    }
}
@end

/* ======================================================================= NSSlider & NSSliderCell */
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

@implementation NSSliderCell (MWSliderCompat)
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

@implementation NSSlider (MWSliderCompat)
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
    return mw_slider_closest_tick(value, self.minValue, self.maxValue, st->numberOfTickMarks);
}
- (double)tickMarkValueAtIndex:(NSInteger)index {
    _MWSliderState *st = mw_slider_state_for(self);
    return mw_slider_tick_value(index, self.minValue, self.maxValue, st->numberOfTickMarks);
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
    NSCell *c = [self _mwCompatCell];
    if ([c isKindOfClass:[NSSliderCell class]] && !st->syncing && fabs(c.doubleValue - self.doubleValue) > 1e-12) {
        st->syncing = YES;
        c.doubleValue = self.doubleValue;
        st->syncing = NO;
    }
}
- (void)setObjectValue:(id)obj {
    if ([obj isKindOfClass:[NSNumber class]]) {
        _MWSliderState *st = mw_slider_state_for(self);
        double norm = mw_slider_normalize_value([obj doubleValue], self.minValue, self.maxValue, self.numberOfTickMarks, self.allowsTickMarkValuesOnly);
        BOOL changed = fabs(norm - self.doubleValue) > 1e-12;
        [super setObjectValue:@(norm)];
        NSCell *c = [self _mwCompatCell];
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
    double norm = mw_slider_normalize_value(v, self.minValue, self.maxValue, self.numberOfTickMarks, self.allowsTickMarkValuesOnly);
    BOOL changed = fabs(norm - self.doubleValue) > 1e-12;
    [super setDoubleValue:norm];
    NSCell *c = [self _mwCompatCell];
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
- (void)_mwCompatSliderSetMinValue:(double)v {
    _MWSliderState *st = mw_slider_state_for(self);
    BOOL changed = (st->minValue != v || self.minValue != v);
    st->minValue = v;
    [self _mwCompatSliderSetMinValue:v];
    if (changed) {
        [self _mwSyncSliderValue];
        self.needsDisplay = YES;
    }
}
- (void)_mwCompatSliderSetMaxValue:(double)v {
    _MWSliderState *st = mw_slider_state_for(self);
    BOOL changed = (st->maxValue != v || self.maxValue != v);
    st->maxValue = v;
    [self _mwCompatSliderSetMaxValue:v];
    if (changed) {
        [self _mwSyncSliderValue];
        self.needsDisplay = YES;
    }
}
- (void)_mwCompatSliderSetNumberOfTickMarks:(NSInteger)n {
    if (n < 0) n = 0;
    _MWSliderState *st = mw_slider_state_for(self);
    BOOL changed = (st->numberOfTickMarks != n || self.numberOfTickMarks != n);
    st->numberOfTickMarks = n;
    [self _mwCompatSliderSetNumberOfTickMarks:n];
    if (changed) {
        [self _mwSyncSliderValue];
        [self invalidateIntrinsicContentSize];
        self.needsDisplay = YES;
    }
}
- (void)_mwCompatSliderSetAllowsTickMarkValuesOnly:(BOOL)f {
    _MWSliderState *st = mw_slider_state_for(self);
    BOOL changed = (st->allowsTickMarkValuesOnly != f || self.allowsTickMarkValuesOnly != f);
    st->allowsTickMarkValuesOnly = f;
    [self _mwCompatSliderSetAllowsTickMarkValuesOnly:f];
    if (changed) {
        [self _mwSyncSliderValue];
        self.needsDisplay = YES;
    }
}
- (void)_mwCompatSliderSetVertical:(BOOL)v {
    _MWSliderState *st = mw_slider_state_for(self);
    BOOL changed = (st->vertical != v || self.isVertical != v);
    st->vertical = v;
    [self _mwCompatSliderSetVertical:v];
    if (changed) {
        [self invalidateIntrinsicContentSize];
        self.needsDisplay = YES;
    }
}
- (NSSize)_mwCompatSliderIntrinsicContentSize {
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
    double mn = self.minValue, mx = self.maxValue, range = mx - mn;
    double step = (self.numberOfTickMarks > 1 && range > 0) ? (range / (double)(self.numberOfTickMarks - 1))
                : (self.altIncrementValue > 0 ? self.altIncrementValue : (range > 0 ? range / 10.0 : 1.0));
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
    nextVal = mw_slider_normalize_value(nextVal, mn, mx, self.numberOfTickMarks, self.allowsTickMarkValuesOnly);
    if (fabs(nextVal - self.doubleValue) > 1e-12) {
        self.doubleValue = nextVal;
        [self sendAction:self.action to:self.target];
        mw_binding_push(self, NSValueBinding, @(self.doubleValue));
    }
}
- (void)_mwCompatSliderTrack:(NSEvent *)e {
    _MWSliderState *st = mw_slider_state_for(self);
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    NSRect b = self.bounds;
    double mn = self.minValue, mx = self.maxValue;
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
    double v = mw_slider_normalize_value(mn + t * (mx - mn), mn, mx, self.numberOfTickMarks, self.allowsTickMarkValuesOnly);
    if (fabs(v - self.doubleValue) > 1e-12) {
        self.doubleValue = v;
        if (self.isContinuous) {
            [self sendAction:self.action to:self.target];
            mw_binding_push(self, NSValueBinding, @(self.doubleValue));
        }
    }
}
- (void)_mwCompatSliderMouseUp:(NSEvent *)e {
    [self _mwCompatSliderMouseUp:e];
    mw_binding_push(self, NSValueBinding, @(self.doubleValue));
}
- (void)_mwCompatSliderDrawRect:(NSRect)r {
    _MWSliderState *st = mw_slider_state_for(self);
    NSRect b = self.bounds;
    double mn = self.minValue, mx = self.maxValue, range = mx - mn;
    double t = range > 0.0 ? fmax(0.0, fmin(1.0, (self.doubleValue - mn) / range)) : 0.0;
    NSColor *fill = self.isEnabled ? (self.trackFillColor ?: [NSColor controlAccentColor]) : mw_wcolor(0.3);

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
        mw_fill_round(track, 2.0, mw_wcolor(0.25));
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
        mw_fill_round(track, 2.0, mw_wcolor(0.25));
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

/* ======================================================================= NSGridView moveColumn/moveRow */
@implementation NSGridView (MWMove)
static Ivar g_gridRowsIvar, g_gridColsIvar, g_gridCellsIvar;
static void grid_init_ivars(void) {
    if (!g_gridColsIvar) {
        Class cls = [NSGridView class];
        g_gridRowsIvar = class_getInstanceVariable(cls, "_rows");
        g_gridColsIvar = class_getInstanceVariable(cls, "_cols");
        g_gridCellsIvar = class_getInstanceVariable(cls, "_cells");
    }
}
- (void)moveColumnAtIndex:(NSInteger)fromIndex toIndex:(NSInteger)toIndex {
    grid_init_ivars();
    NSMutableArray *cols = (NSMutableArray *)object_getIvar(self, g_gridColsIvar);
    NSMutableArray *cells = (NSMutableArray *)object_getIvar(self, g_gridCellsIvar);
    NSInteger nc = (NSInteger)[cols count];
    if (fromIndex < 0 || fromIndex >= nc || toIndex < 0 || toIndex >= nc || fromIndex == toIndex) return;
    id col = [[cols objectAtIndex:(NSUInteger)fromIndex] retain];
    [cols removeObjectAtIndex:(NSUInteger)fromIndex];
    [cols insertObject:col atIndex:(NSUInteger)toIndex];
    [col release];
    for (NSMutableArray *row in cells) {
        if (fromIndex < (NSInteger)[row count] && toIndex < (NSInteger)[row count]) {
            id cell = [[row objectAtIndex:(NSUInteger)fromIndex] retain];
            [row removeObjectAtIndex:(NSUInteger)fromIndex];
            [row insertObject:cell atIndex:(NSUInteger)toIndex];
            [cell release];
        }
    }
    [self invalidateIntrinsicContentSize];
    self.needsLayout = YES;
    self.needsDisplay = YES;
}
- (void)moveRowAtIndex:(NSInteger)fromIndex toIndex:(NSInteger)toIndex {
    grid_init_ivars();
    NSMutableArray *rows = (NSMutableArray *)object_getIvar(self, g_gridRowsIvar);
    NSMutableArray *cells = (NSMutableArray *)object_getIvar(self, g_gridCellsIvar);
    NSInteger nr = (NSInteger)[rows count];
    if (fromIndex < 0 || fromIndex >= nr || toIndex < 0 || toIndex >= nr || fromIndex == toIndex) return;
    id row = [[rows objectAtIndex:(NSUInteger)fromIndex] retain];
    [rows removeObjectAtIndex:(NSUInteger)fromIndex];
    [rows insertObject:row atIndex:(NSUInteger)toIndex];
    [row release];
    id cellRow = [[cells objectAtIndex:(NSUInteger)fromIndex] retain];
    [cells removeObjectAtIndex:(NSUInteger)fromIndex];
    [cells insertObject:cellRow atIndex:(NSUInteger)toIndex];
    [cellRow release];
    [self invalidateIntrinsicContentSize];
    self.needsLayout = YES;
    self.needsDisplay = YES;
}
@end

/* ======================================================================= NSView & NSViewController lifecycle + fittingSize */
@implementation NSView (MWPrefsCompat)
- (NSSize)_mwCompatFittingSize {
    return mw_fitting_size(self);
}
- (NSViewController *)_mwCompatViewController {
    return objc_getAssociatedObject(self, "mw_vc");
}
- (void)_mwCompatAddSubview:(NSView *)v positioned:(NSWindowOrderingMode)place relativeTo:(NSView *)other {
    [self _mwCompatAddSubview:v positioned:place relativeTo:other];
    if (self.window && self.window.isVisible && v) {
        NSViewController *vc = [v viewController];
        if (vc) {
            [vc _mwNotifyWillAppear];
            [vc _mwNotifyDidAppear];
        }
    }
}
- (void)_mwCompatRemoveFromSuperview {
    NSWindow *w = self.window;
    NSViewController *vc = [self viewController];
    BOOL visible = (w && w.isVisible && vc != nil);
    if (visible) [vc _mwNotifyWillDisappear];
    [self _mwCompatRemoveFromSuperview];
    if (visible) [vc _mwNotifyDidDisappear];
}
@end

@implementation NSViewController (MWLifecycle)
static Ivar g_vcViewIvar;
static NSView *vc_raw_view(NSViewController *vc) {
    if (!g_vcViewIvar) g_vcViewIvar = class_getInstanceVariable([NSViewController class], "_view");
    return (NSView *)object_getIvar(vc, g_vcViewIvar);
}
- (NSView *)_mwCompatVCView {
    NSView *v = [self _mwCompatVCView];
    if (v && objc_getAssociatedObject(v, "mw_vc") != self) {
        objc_setAssociatedObject(v, "mw_vc", self, OBJC_ASSOCIATION_ASSIGN);
    }
    return v;
}
- (void)_mwCompatVCSetView:(NSView *)v {
    NSView *old = vc_raw_view(self);
    if (old && objc_getAssociatedObject(old, "mw_vc") == self) {
        objc_setAssociatedObject(old, "mw_vc", nil, OBJC_ASSOCIATION_ASSIGN);
    }
    [self _mwCompatVCSetView:v];
    if (v) objc_setAssociatedObject(v, "mw_vc", self, OBJC_ASSOCIATION_ASSIGN);
}
- (void)_mwCompatVCDealloc {
    NSView *old = vc_raw_view(self);
    if (old && objc_getAssociatedObject(old, "mw_vc") == self) {
        objc_setAssociatedObject(old, "mw_vc", nil, OBJC_ASSOCIATION_ASSIGN);
    }
    [self _mwCompatVCDealloc];
}
- (BOOL)_mwIsAppeared {
    return [objc_getAssociatedObject(self, "mw_appeared") boolValue];
}
- (void)_mwNotifyWillAppear {
    if ([self _mwIsAppeared]) return;
    UI_DIAG("VC viewWillAppear: %s", class_getName([self class]));
    [self viewWillAppear];
    NSView *myView = self.isViewLoaded ? vc_raw_view(self) : nil;
    for (NSViewController *c in [self childViewControllers]) {
        if (c.isViewLoaded && myView && [vc_raw_view(c) isDescendantOf:myView]) [c _mwNotifyWillAppear];
    }
}
- (void)_mwNotifyDidAppear {
    if ([self _mwIsAppeared]) return;
    objc_setAssociatedObject(self, "mw_appeared", @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UI_DIAG("VC viewDidAppear: %s", class_getName([self class]));
    [self viewDidAppear];
    NSView *myView = self.isViewLoaded ? vc_raw_view(self) : nil;
    for (NSViewController *c in [self childViewControllers]) {
        if (c.isViewLoaded && myView && [vc_raw_view(c) isDescendantOf:myView]) [c _mwNotifyDidAppear];
    }
}
- (void)_mwNotifyWillDisappear {
    if (![self _mwIsAppeared]) return;
    UI_DIAG("VC viewWillDisappear: %s", class_getName([self class]));
    [self viewWillDisappear];
    for (NSViewController *c in [self childViewControllers]) [c _mwNotifyWillDisappear];
}
- (void)_mwNotifyDidDisappear {
    if (![self _mwIsAppeared]) return;
    objc_setAssociatedObject(self, "mw_appeared", @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UI_DIAG("VC viewDidDisappear: %s", class_getName([self class]));
    [self viewDidDisappear];
    for (NSViewController *c in [self childViewControllers]) [c _mwNotifyDidDisappear];
}
@end

/* ======================================================================= NSToolbar + _MWToolbarView + _MWWindowHostView */
static const CGFloat kMWToolbarHeight = 52.0;

@interface NSToolbarItem : NSObject
@property(readonly, copy) NSString *itemIdentifier;
@property(copy) NSString *label, *paletteLabel, *toolTip;
@property(retain) NSImage *image;
@property(retain) NSView *view;
@property(assign) id target;
@property SEL action;
@property NSInteger tag;
@property(getter=isEnabled) BOOL enabled;
@end

@interface NSToolbar : NSObject
@property(readonly, copy) NSString *identifier;
@property(assign) id delegate;
@property(getter=isVisible) BOOL visible;
@property(copy) NSString *selectedItemIdentifier;
- (NSArray *)items;
- (NSArray *)visibleItems;
- (void)_mwEnsureItemsLoaded;
@end

static BOOL mw_is_space_id(NSString *ident) {
    return !ident || [ident isEqualToString:@"NSToolbarSpaceItem"] ||
           [ident isEqualToString:@"NSToolbarFlexibleSpaceItem"] ||
           [ident isEqualToString:@"NSToolbarSeparatorItem"];
}

static CGFloat mw_toolbar_item_width(NSToolbarItem *it) {
    NSString *lbl = it.label ? it.label : @"";
    CGFloat tw = [lbl length] ? mw_text_width(lbl, [NSFont systemFontOfSize:11]) : 0;
    return fmax(56.0, ceil(tw) + 20.0);
}

@interface _MWToolbarView : NSView {
    NSToolbar *_toolbar; /* assign */
    NSInteger _pressedIdx;
}
@property(assign) NSToolbar *toolbar;
@end

@implementation _MWToolbarView
@synthesize toolbar = _toolbar;
- (instancetype)initWithFrame:(NSRect)r {
    if ((self = [super initWithFrame:r])) _pressedIdx = -1;
    return self;
}
- (NSArray *)_drawItems {
    if (!_toolbar) return @[];
    [_toolbar _mwEnsureItemsLoaded];
    NSMutableArray *a = [NSMutableArray array];
    for (NSToolbarItem *it in [_toolbar items]) {
        if (!mw_is_space_id(it.itemIdentifier)) [a addObject:it];
    }
    return a;
}
- (NSRect)_rectForIndex:(NSUInteger)idx inItems:(NSArray *)items {
    CGFloat totalW = 0;
    for (NSToolbarItem *it in items) totalW += mw_toolbar_item_width(it) + 6.0;
    if (totalW > 6.0) totalW -= 6.0;
    CGFloat x = fmax(8.0, floor((self.bounds.size.width - totalW) / 2.0));
    for (NSUInteger i = 0; i < idx && i < items.count; i++) {
        x += mw_toolbar_item_width(items[i]) + 6.0;
    }
    CGFloat w = idx < items.count ? mw_toolbar_item_width(items[idx]) : 0;
    return NSMakeRect(x, 4.0, w, fmax(0, self.bounds.size.height - 8.0));
}
- (NSInteger)_indexAtPoint:(NSPoint)p items:(NSArray *)items {
    for (NSUInteger i = 0; i < items.count; i++) {
        if (NSPointInRect(p, [self _rectForIndex:i inItems:items])) return (NSInteger)i;
    }
    return -1;
}
- (void)drawRect:(NSRect)dirtyRect {
    NSRect b = self.bounds;
    NSColor *bg = [NSColor windowBackgroundColor];
    [bg setFill];
    NSRectFill(b);
    /* Subtle bottom separator */
    [mw_wcolor(0.22) setFill];
    NSRectFill(NSMakeRect(0, 0, b.size.width, 1));
    NSArray *items = [self _drawItems];
    NSString *selId = _toolbar.selectedItemIdentifier;
    NSFont *f = [NSFont systemFontOfSize:11];
    for (NSUInteger i = 0; i < items.count; i++) {
        NSToolbarItem *it = items[i];
        NSRect cell = [self _rectForIndex:i inItems:items];
        BOOL selected = selId && [it.itemIdentifier isEqualToString:selId];
        BOOL pressed = ((NSInteger)i == _pressedIdx);
        if (selected || pressed) {
            mw_fill_round(cell, 6.0, mw_wcolor(pressed ? 0.28 : 0.18));
        }
        NSColor *tint = selected ? [NSColor controlAccentColor] : [NSColor labelColor];
        if (!it.isEnabled) tint = [NSColor disabledControlTextColor];
        if (it.image) {
            NSRect ir = NSMakeRect(cell.origin.x + (cell.size.width - 22.0) / 2.0,
                                   cell.origin.y + cell.size.height - 24.0, 22.0, 22.0);
            mw_draw_image(it.image, ir, tint, 1.0);
        }
        if ([it.label length]) {
            NSRect lr = NSMakeRect(cell.origin.x + 2, cell.origin.y + 1, cell.size.width - 4, 15.0);
            mw_draw_text_in(it.label, lr, f, tint, NSTextAlignmentCenter, NSLineBreakByTruncatingTail, NO, YES);
        }
    }
}
- (void)mouseDown:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    _pressedIdx = [self _indexAtPoint:p items:[self _drawItems]];
    self.needsDisplay = YES;
}
- (void)mouseUp:(NSEvent *)e {
    NSArray *items = [self _drawItems];
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    NSInteger idx = [self _indexAtPoint:p items:items];
    NSInteger pressed = _pressedIdx;
    _pressedIdx = -1;
    self.needsDisplay = YES;
    if (idx < 0 || idx != pressed || (NSUInteger)idx >= items.count) return;
    NSToolbarItem *it = items[(NSUInteger)idx];
    if (!it.isEnabled) return;
    _toolbar.selectedItemIdentifier = it.itemIdentifier;
    UI_DIAG("Toolbar click: id=%s label=%s", [it.itemIdentifier UTF8String], it.label ? [it.label UTF8String] : "");
    if (it.action) [NSApp sendAction:it.action to:it.target from:it];
}
@end

@interface _MWWindowHostView : NSView {
    _MWToolbarView *_toolbarView;
    NSView *_hostedContent; /* assign; owned by NSWindow */
}
@property(readonly) _MWToolbarView *toolbarView;
- (void)syncWithWindow:(NSWindow *)w;
@end

@implementation _MWWindowHostView
@synthesize toolbarView = _toolbarView;
- (instancetype)initWithFrame:(NSRect)r {
    if ((self = [super initWithFrame:r])) {
        _toolbarView = [[_MWToolbarView alloc] initWithFrame:NSZeroRect];
        [self addSubview:_toolbarView];
    }
    return self;
}
- (void)dealloc {
    [_toolbarView release];
    [super dealloc];
}
- (void)syncWithWindow:(NSWindow *)w {
    CGFloat tbh = [w _mwToolbarHeight];
    NSRect content = [w contentRectForFrameRect:w.frame];
    CGFloat W = fmax(1.0, content.size.width);
    CGFloat H = fmax(1.0, content.size.height);
    NSRect hostFrame = NSMakeRect(0, 0, W, H + tbh);
    if (!NSEqualRects(self.frame, hostFrame)) [self setFrame:hostFrame];
    _toolbarView.toolbar = w.toolbar;
    _toolbarView.hidden = (tbh <= 0);
    [_toolbarView setFrame:NSMakeRect(0, H, W, tbh)];
    NSView *cv = w.contentView;
    if (cv && cv != self) {
        if (cv.superview != self) {
            if (_hostedContent && _hostedContent != cv && _hostedContent.superview == self) {
                [_hostedContent removeFromSuperview];
            }
            [self addSubview:cv];
        }
        _hostedContent = cv;
        NSRect cvFrame = NSMakeRect(0, 0, W, H);
        if (!NSEqualRects(cv.frame, cvFrame)) [cv setFrame:cvFrame];
    }
    [self _mwSetWindow:w];
    _toolbarView.needsDisplay = YES;
}
- (void)layout {
    [super layout];
    if (self.window) [self syncWithWindow:self.window];
}
@end

@implementation NSToolbar (MWPrefsCompat)
static Ivar g_tbItemsIvar;
static NSMutableArray *tb_items(NSToolbar *tb) {
    if (!g_tbItemsIvar) g_tbItemsIvar = class_getInstanceVariable([NSToolbar class], "_items");
    return (NSMutableArray *)object_getIvar(tb, g_tbItemsIvar);
}
- (void)_mwEnsureItemsLoaded {
    NSMutableArray *items = tb_items(self);
    id d = self.delegate;
    if (!items || items.count > 0 || !d) return;
    if ([d respondsToSelector:@selector(toolbarDefaultItemIdentifiers:)] &&
        [d respondsToSelector:@selector(toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar:)]) {
        NSArray *ids = [d toolbarDefaultItemIdentifiers:self];
        for (NSString *ident in ids) {
            id it = [d toolbar:self itemForItemIdentifier:ident willBeInsertedIntoToolbar:YES];
            if (it) [items addObject:it];
        }
        UI_DIAG("Toolbar lazy-loaded %lu items", (unsigned long)items.count);
    }
}
- (NSArray *)_mwCompatItems {
    [self _mwEnsureItemsLoaded];
    return [self _mwCompatItems];
}
- (NSArray *)_mwCompatVisibleItems {
    [self _mwEnsureItemsLoaded];
    NSArray *all = [self items];
    NSWindow *w = objc_getAssociatedObject(self, "mw_toolbar_window");
    if (!w) return all;
    CGFloat avail = [w contentRectForFrameRect:w.frame].size.width - 16.0;
    if (avail <= 0) return all;
    NSMutableArray *vis = [NSMutableArray array];
    CGFloat used = 0;
    for (NSToolbarItem *it in all) {
        if (mw_is_space_id(it.itemIdentifier)) { [vis addObject:it]; continue; }
        CGFloat iw = mw_toolbar_item_width(it) + (vis.count ? 6.0 : 0.0);
        if (used + iw <= avail + 0.5) {
            [vis addObject:it];
            used += iw;
        } else {
            break;
        }
    }
    return vis;
}
- (void)_mwCompatSetSelectedItemIdentifier:(NSString *)ident {
    [self _mwCompatSetSelectedItemIdentifier:ident];
    NSWindow *w = objc_getAssociatedObject(self, "mw_toolbar_window");
    if (w) {
        _MWWindowHostView *host = objc_getAssociatedObject(w, "mw_host_view");
        if (host) host.toolbarView.needsDisplay = YES;
        [w _mwSetNeedsRender];
    }
}
- (void)_mwCompatSetVisible:(BOOL)vis {
    BOOL old = self.isVisible;
    [self _mwCompatSetVisible:vis];
    if (old != vis) {
        NSWindow *w = objc_getAssociatedObject(self, "mw_toolbar_window");
        if (w) [w performSelector:@selector(_mwSyncToolbarHost)];
    }
}
@end

/* ======================================================================= NSWindow toolbar host & VC lifecycle */
@implementation NSWindow (MWPrefsCompat)
- (CGFloat)_mwToolbarHeight {
    NSToolbar *tb = self.toolbar;
    return (tb && tb.isVisible) ? kMWToolbarHeight : 0.0;
}
- (_MWWindowHostView *)_mwHostViewCreating:(BOOL)create {
    _MWWindowHostView *h = objc_getAssociatedObject(self, "mw_host_view");
    if (!h && create) {
        h = [[[_MWWindowHostView alloc] initWithFrame:NSZeroRect] autorelease];
        objc_setAssociatedObject(self, "mw_host_view", h, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return h;
}
- (void)_mwSyncToolbarHost {
    CGFloat tbh = [self _mwToolbarHeight];
    if (tbh > 0) {
        _MWWindowHostView *h = [self _mwHostViewCreating:YES];
        [h syncWithWindow:self];
    } else {
        _MWWindowHostView *h = [self _mwHostViewCreating:NO];
        if (h) {
            NSView *cv = self.contentView;
            if (cv && cv.superview == h) [cv removeFromSuperview];
            [cv _mwSetWindow:self];
            NSRect c = [self contentRectForFrameRect:self.frame];
            [cv setFrame:NSMakeRect(0, 0, c.size.width, c.size.height)];
        }
    }
    [self _mwSetNeedsRender];
}
- (NSView *)_mwCompatRootView {
    if ([self _mwToolbarHeight] > 0) {
        _MWWindowHostView *h = [self _mwHostViewCreating:YES];
        [h syncWithWindow:self];
        return h;
    }
    return [self _mwCompatRootView];
}
- (NSRect)_mwCompatContentRectForFrameRect:(NSRect)r {
    NSRect c = [self _mwCompatContentRectForFrameRect:r];
    CGFloat tbh = [self _mwToolbarHeight];
    if (tbh > 0) c.size.height = fmax(1.0, c.size.height - tbh);
    return c;
}
- (NSRect)_mwCompatFrameRectForContentRect:(NSRect)r {
    NSRect f = [self _mwCompatFrameRectForContentRect:r];
    CGFloat tbh = [self _mwToolbarHeight];
    if (tbh > 0) f.size.height += tbh;
    return f;
}
- (void)_mwCompatSetContentRect:(NSRect)c {
    CGFloat tbh = [self _mwToolbarHeight];
    if (tbh > 0) c.size.height += tbh;
    [self _mwCompatSetContentRect:c];
}
- (void)_mwCompatSetContentSize:(NSSize)s {
    NSRect f = self.frame;
    NSRect c = [self contentRectForFrameRect:f];
    c.origin.y += c.size.height - s.height;
    c.size = s;
    [self setFrame:[self frameRectForContentRect:c] display:YES];
}
- (void)_mwCompatGeometry {
    [self _mwCompatGeometry];
    if ([self _mwToolbarHeight] > 0) {
        [[self _mwHostViewCreating:YES] syncWithWindow:self];
        [self.contentView layoutSubtreeIfNeeded];
    }
}
- (void)_mwCompatSetContentView:(NSView *)v {
    [self _mwCompatSetContentView:v];
    if ([self _mwToolbarHeight] > 0) [self _mwSyncToolbarHost];
}
- (void)_mwCompatSetToolbar:(NSToolbar *)tb {
    NSToolbar *oldTb = self.toolbar;
    CGFloat oldH = [self _mwToolbarHeight];
    NSSize oldContent = [self contentRectForFrameRect:self.frame].size;
    if (oldTb) objc_setAssociatedObject(oldTb, "mw_toolbar_window", nil, OBJC_ASSOCIATION_ASSIGN);
    [self _mwCompatSetToolbar:tb];
    if (tb) {
        objc_setAssociatedObject(tb, "mw_toolbar_window", self, OBJC_ASSOCIATION_ASSIGN);
        [tb _mwEnsureItemsLoaded];
    }
    CGFloat newH = [self _mwToolbarHeight];
    UI_DIAG("Window setToolbar: items=%lu oldH=%.0f newH=%.0f content=%.0fx%.0f",
            tb ? (unsigned long)[tb items].count : 0ul, oldH, newH, oldContent.width, oldContent.height);
    if (fabs(newH - oldH) > 0.5) {
        /* Preserve Cocoa content size while adding/removing the toolbar strip at the top */
        [self setContentSize:oldContent];
    }
    [self _mwSyncToolbarHost];
}
- (void)_mwCompatSetContentViewController:(NSViewController *)vc {
    NSViewController *oldVC = self.contentViewController;
    if (oldVC && oldVC != vc && self.isVisible) {
        [oldVC _mwNotifyWillDisappear];
        [oldVC _mwNotifyDidDisappear];
    }
    [self _mwCompatSetContentViewController:vc];
    if (vc) {
        NSView *v = vc.view;
        NSSize s = v.frame.size;
        if (s.width < 1 || s.height < 1) {
            NSSize pref = vc.preferredContentSize;
            if (pref.width >= 1 && pref.height >= 1) s = pref;
            else s = [v fittingSize];
        }
        UI_DIAG("Window setContentViewController: %s size=%.0fx%.0f title=%s",
                class_getName([vc class]), s.width, s.height, vc.title ? [vc.title UTF8String] : "");
        if (s.width >= 1 && s.height >= 1) [self setContentSize:s];
        if ([vc.title length] && ![self.title length]) self.title = vc.title;
        if (self.isVisible) {
            [vc _mwNotifyWillAppear];
            [vc _mwNotifyDidAppear];
        }
    }
}
static Ivar g_winWidIvar, g_winClosedIvar, g_winVisIvar, g_winKeyIvar, g_winMiniIvar, g_winMouseDownIvar;
static void win_init_ivars(void) {
    if (!g_winWidIvar) {
        Class cls = [NSWindow class];
        g_winWidIvar = class_getInstanceVariable(cls, "_wid");
        g_winClosedIvar = class_getInstanceVariable(cls, "_closed");
        g_winVisIvar = class_getInstanceVariable(cls, "_isVisible");
        g_winKeyIvar = class_getInstanceVariable(cls, "_isKey");
        g_winMiniIvar = class_getInstanceVariable(cls, "_isMini");
        g_winMouseDownIvar = class_getInstanceVariable(cls, "_mouseDownView");
    }
}
- (instancetype)_mwCompatInitWithContentRect:(NSRect)r styleMask:(NSWindowStyleMask)s backing:(NSBackingStoreType)b defer:(BOOL)d screen:(NSScreen *)sc {
    self = [self _mwCompatInitWithContentRect:r styleMask:s backing:b defer:d screen:sc];
    if (self) {
        win_init_ivars();
        uint32_t wid = g_winWidIvar ? *(uint32_t *)((uint8_t *)self + ivar_getOffset(g_winWidIvar)) : 0;
        UI_DIAG("Window create: wid=%u rect=%.0fx%.0f releasedWhenClosed=%d", wid, r.size.width, r.size.height, (int)self.isReleasedWhenClosed);
    }
    return self;
}
- (void)_mwCompatShow:(int)how {
    win_init_ivars();
    uint32_t *pWid = g_winWidIvar ? (uint32_t *)((uint8_t *)self + ivar_getOffset(g_winWidIvar)) : NULL;
    BOOL *pClosed = g_winClosedIvar ? (BOOL *)((uint8_t *)self + ivar_getOffset(g_winClosedIvar)) : NULL;
    BOOL *pKey = g_winKeyIvar ? (BOOL *)((uint8_t *)self + ivar_getOffset(g_winKeyIvar)) : NULL;
    BOOL *pMini = g_winMiniIvar ? (BOOL *)((uint8_t *)self + ivar_getOffset(g_winMiniIvar)) : NULL;
    uint32_t wid = pWid ? *pWid : 0;
    BOOL was = self.isVisible;
    BOOL reused = NO;
    if (how != 0 && pClosed && *pClosed) {
        /* Reusable NSWindow reopened after -close: restore active state and re-register in window list */
        *pClosed = NO;
        if (pMini) *pMini = NO;
        if (![g_windows_list() containsObject:self]) [g_windows_list() addObject:self];
        reused = YES;
        UI_DIAG("Window reuse(show=%d): wid=%u title=%s", how, wid, self.title ? [self.title UTF8String] : "");
    }
    if (how == 0 && pKey && *pKey) {
        *pKey = NO;
        [self resignKeyWindow];
        [self resignMainWindow];
        mw_tracking_update(self, nil, YES);
    }
    if (how == 2 && pMini && *pMini && wid) {
        ui(UI_WINDOW_SET, wid, UI_W_MINIMIZE, 0, 0, 0);
        *pMini = NO;
    }
    NSViewController *vc = self.contentViewController;
    if (how != 0 && !was && vc) [vc _mwNotifyWillAppear];
    else if (how == 0 && was && vc) [vc _mwNotifyWillDisappear];
    [self _mwCompatShow:how];
    if (how != 0 && !was) {
        if (vc) [vc _mwNotifyDidAppear];
        if ([self _mwToolbarHeight] > 0) [self _mwSyncToolbarHost];
        [[self _mwRootView] layoutSubtreeIfNeeded];
        [[self _mwRootView] setNeedsDisplay:YES];
        [self _mwSetNeedsRender];
    } else if (how == 0 && was && vc) {
        [vc _mwNotifyDidDisappear];
    }
    NSRect c = [self contentRectForFrameRect:self.frame];
    UI_DIAG("Window show(%d): wid=%u reused=%d visible=%d->%d key=%d content=%.0fx%.0f tbh=%.0f title=%s",
            how, wid, (int)reused, (int)was, (int)self.isVisible, (int)self.isKeyWindow,
            c.size.width, c.size.height, [self _mwToolbarHeight], self.title ? [self.title UTF8String] : "");
}
- (void)_mwCompatPerformClose:(id)sender {
    win_init_ivars();
    uint32_t wid = g_winWidIvar ? *(uint32_t *)((uint8_t *)self + ivar_getOffset(g_winWidIvar)) : 0;
    UI_DIAG("Window performClose: wid=%u visible=%d title=%s", wid, (int)self.isVisible, self.title ? [self.title UTF8String] : "");
    [self _mwCompatPerformClose:sender];
}
- (void)_mwCompatClose {
    win_init_ivars();
    uint32_t *pWid = g_winWidIvar ? (uint32_t *)((uint8_t *)self + ivar_getOffset(g_winWidIvar)) : NULL;
    BOOL *pClosed = g_winClosedIvar ? (BOOL *)((uint8_t *)self + ivar_getOffset(g_winClosedIvar)) : NULL;
    BOOL *pVis = g_winVisIvar ? (BOOL *)((uint8_t *)self + ivar_getOffset(g_winVisIvar)) : NULL;
    BOOL *pKey = g_winKeyIvar ? (BOOL *)((uint8_t *)self + ivar_getOffset(g_winKeyIvar)) : NULL;
    BOOL *pMini = g_winMiniIvar ? (BOOL *)((uint8_t *)self + ivar_getOffset(g_winMiniIvar)) : NULL;
    NSView **pMouseDown = g_winMouseDownIvar ? (NSView **)((uint8_t *)self + ivar_getOffset(g_winMouseDownIvar)) : NULL;
    uint32_t wid = pWid ? *pWid : 0;
    if (pClosed && *pClosed) {
        UI_DIAG("Window close(noop, already closed): wid=%u", wid);
        return;
    }
    BOOL wasVis = (pVis && *pVis);
    if (pClosed) *pClosed = YES;
    [self retain];
    if (wasVis && self.contentViewController) {
        [self.contentViewController _mwNotifyWillDisappear];
        [self.contentViewController _mwNotifyDidDisappear];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowWillCloseNotification object:self];
    if (pMouseDown && *pMouseDown) { [*pMouseDown release]; *pMouseDown = nil; }
    if (pKey && *pKey) {
        *pKey = NO;
        [self resignKeyWindow];
        [self resignMainWindow];
        mw_tracking_update(self, nil, YES);
    }
    if (pVis) *pVis = NO;
    if (pMini) *pMini = NO;
    /* Hide the native host window instead of destroying it so reusable windows can be shown again;
     * real native destruction (UI_W_CLOSE) happens in -dealloc. */
    if (wid) ui(UI_WINDOW_SET, wid, UI_W_SHOW, 0, 0, 0);
    [g_windows_list() removeObjectIdenticalTo:self];
    BOOL didRel = [objc_getAssociatedObject(self, "mw_did_rel_close") boolValue];
    BOOL willAutoRel = self.isReleasedWhenClosed && !didRel;
    if (willAutoRel) {
        objc_setAssociatedObject(self, "mw_did_rel_close", @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self autorelease];
    }
    UI_DIAG("Window close: wid=%u releasedWhenClosed=%d autoreleased=%d title=%s",
            wid, (int)self.isReleasedWhenClosed, (int)willAutoRel, self.title ? [self.title UTF8String] : "");
    [self release];
    BOOL any = NO;
    for (NSWindow *w in g_windows_list()) if (w.isVisible) { any = YES; break; }
    id d = [NSApp delegate];
    if (!any && [d respondsToSelector:@selector(applicationShouldTerminateAfterLastWindowClosed:)] && [d applicationShouldTerminateAfterLastWindowClosed:NSApp])
        [NSApp performSelector:@selector(terminate:) withObject:nil afterDelay:0];
}
- (void)_mwCompatWindowDealloc {
    win_init_ivars();
    uint32_t *pWid = g_winWidIvar ? (uint32_t *)((uint8_t *)self + ivar_getOffset(g_winWidIvar)) : NULL;
    BOOL *pClosed = g_winClosedIvar ? (BOOL *)((uint8_t *)self + ivar_getOffset(g_winClosedIvar)) : NULL;
    uint32_t wid = pWid ? *pWid : 0;
    UI_DIAG("Window dealloc: wid=%u closed=%d", wid, pClosed ? (int)*pClosed : 0);
    [self.contentView _mwDetachLayers];
    if (pWid && *pWid) {
        ui(UI_WINDOW_SET, *pWid, UI_W_CLOSE, 0, 0, 0);
        *pWid = 0;
    }
    [g_windows_list() removeObjectIdenticalTo:self];
    [self _mwCompatWindowDealloc];
}
static void mw_adjust_event_for_toolbar(NSEvent *e, CGFloat tbh) {
    if (!e || tbh <= 0 || objc_getAssociatedObject(e, "mw_tb_adj")) return;
    NSEventType t = e.type;
    if (t == NSEventTypeKeyDown || t == NSEventTypeKeyUp || t == NSEventTypeFlagsChanged) return;
    static Ivar locIvar;
    if (!locIvar) locIvar = class_getInstanceVariable([NSEvent class], "_loc");
    if (locIvar) {
        NSPoint *loc = (NSPoint *)((uint8_t *)e + ivar_getOffset(locIvar));
        loc->y += tbh;
        objc_setAssociatedObject(e, "mw_tb_adj", @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
- (void)_mwCompatSendEvent:(NSEvent *)e {
    CGFloat tbh = [self _mwToolbarHeight];
    if (tbh > 0) mw_adjust_event_for_toolbar(e, tbh);
    if (tbh > 0 &&
        (e.type == NSEventTypeLeftMouseDown || e.type == NSEventTypeLeftMouseUp)) {
        _MWWindowHostView *host = [self _mwHostViewCreating:NO];
        _MWToolbarView *tbv = host.toolbarView;
        if (tbv && !tbv.isHidden) {
            BOOL inBar = NSPointInRect(e.locationInWindow, tbv.frame);
            NSNumber *capturing = objc_getAssociatedObject(self, "mw_tb_mouse");
            if (e.type == NSEventTypeLeftMouseDown && inBar) {
                objc_setAssociatedObject(self, "mw_tb_mouse", @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [tbv mouseDown:e];
                [self _mwSetNeedsRender];
                return;
            }
            if (e.type == NSEventTypeLeftMouseUp && [capturing boolValue]) {
                objc_setAssociatedObject(self, "mw_tb_mouse", nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [tbv mouseUp:e];
                [self _mwSetNeedsRender];
                return;
            }
        }
    }
    [self _mwCompatSendEvent:e];
}
@end

/* ======================================================================= Cocoa Bindings fixes + bidirectional push */
@interface NSObject (MWBindingAccess)
- (NSMutableDictionary *)_mwBindings;
@end

@interface _MWBinding : NSObject {
@public
    id target;
    NSString *binding, *keyPath;
    id observed;
    NSDictionary *options;
    BOOL applying;
}
@end

static id mw_eval_binding_val(_MWBinding *bi) {
    if (!bi || !bi->observed || !bi->keyPath) return nil;
    id v = [bi->observed valueForKeyPath:bi->keyPath];
    NSValueTransformer *t = bi->options[NSValueTransformerBindingOption];
    if (!t && bi->options[NSValueTransformerNameBindingOption]) {
        t = [NSValueTransformer valueTransformerForName:bi->options[NSValueTransformerNameBindingOption]];
    }
    if (t) v = [t transformedValue:v];
    return v;
}

void mw_binding_push(id control, NSString *binding, id value) {
    if (!control || !binding) return;
    NSMutableDictionary *d = objc_getAssociatedObject(control, "mw_bindings");
    if (!d) return;
    _MWBinding *bi = d[binding];
    if (!bi || bi->applying || !bi->observed || !bi->keyPath) return;
    bi->applying = YES;
    [[bi retain] autorelease];
    @try {
        id outVal = value;
        NSValueTransformer *t = bi->options[NSValueTransformerBindingOption];
        if (!t && bi->options[NSValueTransformerNameBindingOption]) {
            t = [NSValueTransformer valueTransformerForName:bi->options[NSValueTransformerNameBindingOption]];
        }
        if (t && [[t class] allowsReverseTransformation]) {
            outVal = [t reverseTransformedValue:outVal];
        }
        [bi->observed setValue:outVal forKeyPath:bi->keyPath];
    } @catch (NSException *e) {
    } @finally {
        bi->applying = NO;
    }
}

static void (*g_orig_binding_apply)(id, SEL);
static void mw_binding_apply_override(id self, SEL _cmd) {
    _MWBinding *bi = (_MWBinding *)self;
    if (bi->applying || !bi->target || !bi->observed) return;
    NSString *b = bi->binding;
    id tgt = bi->target;

    /* 1. Multi-predicate enabled / enabled2 / enabled3... logical AND */
    if ([b isEqualToString:NSEnabledBinding] || [b hasPrefix:@"enabled"]) {
        bi->applying = YES;
        [[bi retain] autorelease];
        @try {
            NSDictionary *all = [tgt _mwBindings];
            BOOL enabled = YES;
            for (NSString *k in all) {
                if (![k isEqualToString:NSEnabledBinding] && ![k hasPrefix:@"enabled"]) continue;
                id val = mw_eval_binding_val((_MWBinding *)all[k]);
                if (![val boolValue]) { enabled = NO; break; }
            }
            [tgt setValue:@(enabled) forKey:@"enabled"];
        } @catch (NSException *e) {
        } @finally {
            bi->applying = NO;
        }
        return;
    }

    /* 2. NSSegmentedControl selectedIndex */
    if ([b isEqualToString:@"selectedIndex"] && [tgt respondsToSelector:@selector(setSelectedSegment:)]) {
        bi->applying = YES;
        [[bi retain] autorelease];
        @try {
            id v = mw_eval_binding_val(bi);
            [(NSSegmentedControl *)tgt setSelectedSegment:[v integerValue]];
        } @catch (NSException *e) {
        } @finally {
            bi->applying = NO;
        }
        return;
    }

    /* 3. NSTextField value with NSNullPlaceholderBindingOption keeps stringValue empty and sets placeholderString */
    if ([b isEqualToString:NSValueBinding] && [tgt isKindOfClass:[NSTextField class]] && bi->options[NSNullPlaceholderBindingOption]) {
        bi->applying = YES;
        [[bi retain] autorelease];
        @try {
            id v = mw_eval_binding_val(bi);
            NSTextField *tf = (NSTextField *)tgt;
            tf.placeholderString = [bi->options[NSNullPlaceholderBindingOption] description];
            if (!v || ([v isKindOfClass:[NSString class]] && ![(NSString *)v length])) {
                tf.stringValue = @"";
            } else {
                tf.stringValue = [v description];
            }
        } @catch (NSException *e) {
        } @finally {
            bi->applying = NO;
        }
        return;
    }

    if (g_orig_binding_apply) g_orig_binding_apply(self, _cmd);
}

/* ======================================================================= Module bootstrap (+load) */
@interface _MWPrefsCompatBootstrap : NSObject @end
@implementation _MWPrefsCompatBootstrap
+ (void)load {
    /* NSControl cell & cellClass */
    Method cm1 = class_getClassMethod([NSControl class], @selector(cellClass));
    Method cm2 = class_getClassMethod([NSControl class], @selector(_mwCompatCellClass));
    if (cm1 && cm2) method_exchangeImplementations(cm1, cm2);
    Method sm1 = class_getClassMethod([NSControl class], @selector(setCellClass:));
    Method sm2 = class_getClassMethod([NSControl class], @selector(_mwCompatSetCellClass:));
    if (sm1 && sm2) method_exchangeImplementations(sm1, sm2);
    mw_swizzle([NSControl class], @selector(cell), @selector(_mwCompatCell));

    /* NSTextFieldCell & NSTextField */
    mw_swizzle([NSTextFieldCell class], @selector(setBezelStyle:), @selector(_mwCompatSetBezelStyle:));
    mw_swizzle([NSTextField class], @selector(setUsesSingleLineMode:), @selector(_mwCompatSetUsesSingleLineMode:));
    mw_swizzle([NSTextField class], @selector(acceptsFirstResponder), @selector(_mwCompatAcceptsFirstResponder));
    mw_swizzle([NSTextField class], @selector(intrinsicContentSize), @selector(_mwCompatIntrinsicContentSize));
    mw_swizzle([NSTextField class], @selector(drawRect:), @selector(_mwCompatDrawRect:));
    mw_swizzle([NSTextField class], @selector(_mwChanged), @selector(_mwCompatChanged));
    mw_swizzle([NSTextField class], @selector(insertNewline:), @selector(_mwCompatInsertNewline:));

    /* NSButton */
    mw_swizzle([NSButton class], @selector(setBezelStyle:), @selector(_mwCompatSetBezelStyle:));
    mw_swizzle([NSButton class], @selector(intrinsicContentSize), @selector(_mwCompatBtnIntrinsicContentSize));
    mw_swizzle([NSButton class], @selector(drawRect:), @selector(_mwCompatBtnDrawRect:));
    mw_swizzle([NSButton class], @selector(performClick:), @selector(_mwCompatPerformClick:));

    /* Control bidirectional binding hooks */
    mw_swizzle([NSPopUpButton class], @selector(selectItemAtIndex:), @selector(_mwCompatPopUpSelectIndex:));
    mw_swizzle([NSSegmentedControl class], @selector(mouseUp:), @selector(_mwCompatSegMouseUp:));
    mw_swizzle([NSSlider class], @selector(setMinValue:), @selector(_mwCompatSliderSetMinValue:));
    mw_swizzle([NSSlider class], @selector(setMaxValue:), @selector(_mwCompatSliderSetMaxValue:));
    mw_swizzle([NSSlider class], @selector(setNumberOfTickMarks:), @selector(_mwCompatSliderSetNumberOfTickMarks:));
    mw_swizzle([NSSlider class], @selector(setAllowsTickMarkValuesOnly:), @selector(_mwCompatSliderSetAllowsTickMarkValuesOnly:));
    mw_swizzle([NSSlider class], @selector(setVertical:), @selector(_mwCompatSliderSetVertical:));
    mw_swizzle([NSSlider class], @selector(intrinsicContentSize), @selector(_mwCompatSliderIntrinsicContentSize));
    mw_swizzle([NSSlider class], @selector(_mwTrack:), @selector(_mwCompatSliderTrack:));
    mw_swizzle([NSSlider class], @selector(mouseUp:), @selector(_mwCompatSliderMouseUp:));
    mw_swizzle([NSSlider class], @selector(drawRect:), @selector(_mwCompatSliderDrawRect:));

    /* NSView & NSViewController */
    mw_swizzle([NSView class], @selector(fittingSize), @selector(_mwCompatFittingSize));
    mw_swizzle([NSView class], @selector(viewController), @selector(_mwCompatViewController));
    mw_swizzle([NSView class], @selector(addSubview:positioned:relativeTo:), @selector(_mwCompatAddSubview:positioned:relativeTo:));
    mw_swizzle([NSView class], @selector(removeFromSuperview), @selector(_mwCompatRemoveFromSuperview));
    mw_swizzle([NSViewController class], @selector(view), @selector(_mwCompatVCView));
    mw_swizzle([NSViewController class], @selector(setView:), @selector(_mwCompatVCSetView:));
    mw_swizzle([NSViewController class], @selector(dealloc), @selector(_mwCompatVCDealloc));

    /* NSToolbar */
    Class tbCls = NSClassFromString(@"NSToolbar");
    if (tbCls) {
        mw_swizzle(tbCls, @selector(items), @selector(_mwCompatItems));
        mw_swizzle(tbCls, @selector(visibleItems), @selector(_mwCompatVisibleItems));
        mw_swizzle(tbCls, @selector(setSelectedItemIdentifier:), @selector(_mwCompatSetSelectedItemIdentifier:));
        mw_swizzle(tbCls, @selector(setVisible:), @selector(_mwCompatSetVisible:));
    }

    /* NSWindow */
    mw_swizzle([NSWindow class], @selector(_mwRootView), @selector(_mwCompatRootView));
    mw_swizzle([NSWindow class], @selector(contentRectForFrameRect:), @selector(_mwCompatContentRectForFrameRect:));
    mw_swizzle([NSWindow class], @selector(frameRectForContentRect:), @selector(_mwCompatFrameRectForContentRect:));
    mw_swizzle([NSWindow class], @selector(_mwSetContentRect:), @selector(_mwCompatSetContentRect:));
    mw_swizzle([NSWindow class], @selector(setContentSize:), @selector(_mwCompatSetContentSize:));
    mw_swizzle([NSWindow class], @selector(_mwGeometry), @selector(_mwCompatGeometry));
    mw_swizzle([NSWindow class], @selector(setContentView:), @selector(_mwCompatSetContentView:));
    mw_swizzle([NSWindow class], @selector(setToolbar:), @selector(_mwCompatSetToolbar:));
    mw_swizzle([NSWindow class], @selector(setContentViewController:), @selector(_mwCompatSetContentViewController:));
    mw_swizzle([NSWindow class], @selector(initWithContentRect:styleMask:backing:defer:screen:), @selector(_mwCompatInitWithContentRect:styleMask:backing:defer:screen:));
    mw_swizzle([NSWindow class], @selector(_mwShow:), @selector(_mwCompatShow:));
    mw_swizzle([NSWindow class], @selector(performClose:), @selector(_mwCompatPerformClose:));
    mw_swizzle([NSWindow class], @selector(close), @selector(_mwCompatClose));
    mw_swizzle([NSWindow class], @selector(dealloc), @selector(_mwCompatWindowDealloc));
    mw_swizzle([NSWindow class], @selector(sendEvent:), @selector(_mwCompatSendEvent:));

    /* _MWBinding */
    Class bindCls = NSClassFromString(@"_MWBinding");
    if (bindCls) {
        Method bm = class_getInstanceMethod(bindCls, @selector(_mwApply));
        if (bm) {
            g_orig_binding_apply = (void (*)(id, SEL))method_getImplementation(bm);
            method_setImplementation(bm, (IMP)mw_binding_apply_override);
        }
    }
}
@end
