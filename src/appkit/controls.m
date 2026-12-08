/* controls.m — AppKit controls and cells: NSCell, NSControl, NSButton, NSTextField, NSSecureTextField, NSSearchField,
 * NSSegmentedControl, NSSwitch, NSStepper, NSPopUpButton, NSColorWell, NSProgressIndicator, NSImageView, NSBox,
 * and NSVisualEffectView. Split from widgets.m to keep module boundaries clear and maintainable. */
#import "internal.h"
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

static NSSize text_size(NSString *s, NSFont *f) { return mw_text_size(s ? s : @"", f); }
/* ======================================================================= controls
 * Drawn in an approximation of the macOS dark appearance. Setters that change what a control shows mark it for display. */
static NSColor *W(CGFloat a) { return [NSColor colorWithWhite:1 alpha:a]; }
static NSFont *cfont(NSControl *c) { return c.font ? c.font : [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:c.controlSize]]; }
static BOOL inside(NSView *v, NSEvent *e) { return NSMouseInRect([v convertPoint:e.locationInWindow fromView:nil], v.bounds, v.isFlipped); }
static NSPoint local(NSView *v, NSEvent *e) { return [v convertPoint:e.locationInWindow fromView:nil]; }
static NSRect center_rect(NSRect b, CGFloat w, CGFloat h) { return NSMakeRect(b.origin.x + (b.size.width - w) / 2, b.origin.y + (b.size.height - h) / 2, w, h); }
#define SET_OBJ(Name, ivar, Type) - (void)set##Name:(Type)v { [v retain]; [ivar release]; ivar = v; self.needsDisplay = YES; }
#define SET_VAL(Name, ivar, Type) - (void)set##Name:(Type)v { ivar = v; self.needsDisplay = YES; }

@implementation NSCell { NSString *_title; NSAttributedString *_attributedStringValue; }
- (instancetype)init { if ((self = [super init])) { _enabled = YES; _type = 1; } return self; }
- (instancetype)initTextCell:(NSString *)s { if ((self = [self init])) self.stringValue = s; return self; }
- (instancetype)initImageCell:(NSImage *)i { if ((self = [self init])) { _type = 2; self.image = i; } return self; }
- (void)dealloc { [_stringValue release]; [_title release]; [_objectValue release]; [_font release]; [_image release]; [_attributedStringValue release];
    [_formatter release]; [_representedObject release]; [_menu release]; [_keyEquivalent release]; [super dealloc]; }
- (id)copyWithZone:(NSZone *)z {
    NSCell *c = [[[self class] alloc] init];
    c.objectValue = _objectValue; c.state = _state; c.font = _font; c.alignment = _alignment; c.image = _image; c.enabled = _enabled;
    c.tag = _tag; c.action = _action; c.target = _target; c.formatter = _formatter; c.lineBreakMode = _lineBreakMode; c.controlView = _controlView;
    return c;
}
/* the value: objectValue, with the string form kept in step */
- (void)setObjectValue:(id)o {
    [o retain]; [_objectValue release]; _objectValue = o;
    NSString *s = _formatter && o ? [_formatter stringForObjectValue:o] : [o isKindOfClass:[NSString class]] ? o : [o isKindOfClass:[NSAttributedString class]] ? [o string] : [o description];
    [_stringValue release]; _stringValue = [s ?: @"" copy];
    [_controlView setNeedsDisplay:YES];
}
- (void)setStringValue:(NSString *)s { self.objectValue = [[s ?: @"" copy] autorelease]; }
- (NSString *)title { return _title ?: _stringValue ?: @""; }
- (void)setTitle:(NSString *)t { [_title release]; _title = [t copy]; if (_type != 2) self.stringValue = t; }
- (NSAttributedString *)attributedStringValue { return _attributedStringValue ?: [[[NSAttributedString alloc] initWithString:self.stringValue ?: @""] autorelease]; }
- (void)setAttributedStringValue:(NSAttributedString *)a { [_attributedStringValue release]; _attributedStringValue = [a copy]; self.stringValue = a.string; }
- (int)intValue { return [_objectValue respondsToSelector:@selector(intValue)] ? [_objectValue intValue] : 0; }
- (void)setIntValue:(int)v { self.objectValue = @(v); }
- (NSInteger)integerValue { return [_objectValue respondsToSelector:@selector(integerValue)] ? [_objectValue integerValue] : 0; }
- (void)setIntegerValue:(NSInteger)v { self.objectValue = @(v); }
- (float)floatValue { return [_objectValue respondsToSelector:@selector(floatValue)] ? [_objectValue floatValue] : 0; }
- (void)setFloatValue:(float)v { self.objectValue = @(v); }
- (double)doubleValue { return [_objectValue respondsToSelector:@selector(doubleValue)] ? [_objectValue doubleValue] : 0; }
- (void)setDoubleValue:(double)v { self.objectValue = @(v); }
- (BOOL)boolValue { return [_objectValue respondsToSelector:@selector(boolValue)] && [_objectValue boolValue]; }
- (void)setNextState { self.state = _state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn; }
- (NSInteger)nextState { return _state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn; }
- (BOOL)acceptsFirstResponder { return _enabled && !_refusesFirstResponder; }
- (NSInteger)interiorBackgroundStyle { return _backgroundStyle; }
- (NSSize)cellSize { return [self cellSizeForBounds:NSMakeRect(0, 0, 1e5, 1e5)]; }
- (NSSize)cellSizeForBounds:(NSRect)r {
    if (_type == 2 && _image) return _image.size;
    NSSize t = mw_text_size(self.stringValue, _font ?: [NSFont systemFontOfSize:13]);
    return NSMakeSize(ceil(t.width) + 4, ceil(t.height) + 2);
}
- (NSRect)drawingRectForBounds:(NSRect)r { return NSInsetRect(r, 2, 0); }
- (NSRect)titleRectForBounds:(NSRect)r { return [self drawingRectForBounds:r]; }
- (NSRect)imageRectForBounds:(NSRect)r { return r; }
- (void)drawWithFrame:(NSRect)f inView:(NSView *)v { [self drawInteriorWithFrame:f inView:v]; }
- (void)drawInteriorWithFrame:(NSRect)f inView:(NSView *)v {
    if (_type == 2 || ([_objectValue isKindOfClass:[NSImage class]])) { mw_draw_image(_image ?: _objectValue, [self imageRectForBounds:f], nil, _enabled ? 1 : 0.5); return; }
    NSColor *c = [self respondsToSelector:@selector(textColor)] ? [(id)self textColor] : nil;
    if (!c) c = _enabled ? [NSColor controlTextColor] : [NSColor disabledControlTextColor];
    mw_draw_text_in(self.stringValue, [self titleRectForBounds:f], _font ?: [NSFont systemFontOfSize:13], c, _alignment, _lineBreakMode ?: NSLineBreakByTruncatingTail, _wraps, YES);
}
- (void)highlight:(BOOL)f withFrame:(NSRect)r inView:(NSView *)v { _highlighted = f; [v setNeedsDisplay:YES]; }
- (BOOL)trackMouse:(NSEvent *)e inRect:(NSRect)r ofView:(NSView *)v untilMouseUp:(BOOL)u { return YES; }
- (NSRect)expansionFrameWithFrame:(NSRect)f inView:(NSView *)v { return NSZeroRect; }
- (NSUInteger)hitTestForEvent:(NSEvent *)e inRect:(NSRect)r ofView:(NSView *)v { return 1; }
- (void)resetCursorRect:(NSRect)r inView:(NSView *)v {}
- (void)endEditing:(NSText *)t {}
- (void)drawFocusRingMaskWithFrame:(NSRect)f inView:(NSView *)v {}
- (NSRect)focusRingMaskBoundsForFrame:(NSRect)f inView:(NSView *)v { return f; }
@end
static NSColor *mw_wcolor_gray(CGFloat a) { return [NSColor colorWithWhite:0.5 alpha:a]; }

@implementation NSControl
+ (Class)cellClass {
    Class c = objc_getAssociatedObject(self, "mw_cell_class");
    if (c) return c;
    if ([self isSubclassOfClass:[NSTextField class]]) return [NSTextFieldCell class];
    if ([self isSubclassOfClass:[NSButton class]]) return [NSButtonCell class];
    if ([self isSubclassOfClass:[NSSlider class]]) return [NSSliderCell class];
    return [NSCell class];
}
+ (void)setCellClass:(Class)c {
    objc_setAssociatedObject(self, "mw_cell_class", c, OBJC_ASSOCIATION_ASSIGN);
}
- (NSCell *)cell {
    if (!_cell) {
        Class cls = [[self class] cellClass];
        if (!cls) cls = [NSCell class];
        NSCell *c = [[cls alloc] init];
        if ([c respondsToSelector:@selector(setControlView:)]) [c setControlView:self];
        if ([self isKindOfClass:[NSTextField class]] && [c isKindOfClass:[NSTextFieldCell class]]) {
            NSTextField *tf = (NSTextField *)self;
            NSTextFieldCell *tfc = (NSTextFieldCell *)c;
            NSNumber *bz = objc_getAssociatedObject(tf, "mw_tf_bezel");
            if (bz) tfc.bezelStyle = [bz integerValue];
            tfc.usesSingleLineMode = tf.usesSingleLineMode;
            if (tf.placeholderString) tfc.placeholderString = tf.placeholderString;
        } else if ([self isKindOfClass:[NSSlider class]] && [c isKindOfClass:[NSSliderCell class]]) {
            mw_slider_bind_cell((NSSlider *)self, (NSSliderCell *)c);
        }
        [self setCell:c];
        [c release];
    }
    return _cell;
}
- (instancetype)initWithFrame:(NSRect)r { if ((self = [super initWithFrame:r])) { _enabled = YES; _stringValue = @""; } return self; }
- (void)dealloc { [_stringValue release]; [_attributedStringValue release]; [_objectValue release]; [_font release]; [_formatter release]; [_cell release]; [super dealloc]; }
- (void)setStringValue:(NSString *)s {
    s = [[s ? s : @"" copy] autorelease];
    BOOL hadAttr = (_attributedStringValue != nil);
    if (hadAttr) { [_attributedStringValue release]; _attributedStringValue = nil; }
    if (!hadAttr && [s isEqualToString:_stringValue] && [_objectValue isEqual:s]) return;
    [_stringValue release]; _stringValue = [s retain]; [_objectValue release]; _objectValue = [s retain];
    [self invalidateIntrinsicContentSize]; self.needsDisplay = YES;
}
- (void)setAttributedStringValue:(NSAttributedString *)s {
    NSAttributedString *cp = [s copy];
    [_attributedStringValue release]; _attributedStringValue = cp;
    NSString *plain = cp ? cp.string : @"";
    [_stringValue release]; _stringValue = [plain copy];
    [_objectValue release]; _objectValue = [_stringValue retain];
    [self invalidateIntrinsicContentSize]; self.needsDisplay = YES;
}
- (void)setObjectValue:(id)o { [o retain]; [_objectValue release]; _objectValue = o; [_stringValue release]; _stringValue = [([o description] ? [o description] : @"") copy]; self.needsDisplay = YES; }
- (int)intValue { return [_stringValue intValue]; }
- (void)setIntValue:(int)v { self.stringValue = [NSString stringWithFormat:@"%d", v]; }
- (NSInteger)integerValue { return [_stringValue integerValue]; }
- (void)setIntegerValue:(NSInteger)v { self.stringValue = [NSString stringWithFormat:@"%ld", (long)v]; }
- (float)floatValue { return [_stringValue floatValue]; }
- (void)setFloatValue:(float)v { self.stringValue = [NSString stringWithFormat:@"%.9g", v]; }
- (double)doubleValue { return [_stringValue doubleValue]; }
- (void)setDoubleValue:(double)v { self.stringValue = [NSString stringWithFormat:@"%.17g", v]; }
- (void)setFont:(NSFont *)f { [f retain]; [_font release]; _font = f; [self invalidateIntrinsicContentSize]; self.needsDisplay = YES; }
- (void)setControlSize:(NSControlSize)s { _controlSize = s; [self invalidateIntrinsicContentSize]; self.needsDisplay = YES; }
SET_VAL(Enabled, _enabled, BOOL)
SET_VAL(Highlighted, _highlighted, BOOL)
SET_VAL(Alignment, _alignment, NSTextAlignment)
SET_VAL(LineBreakMode, _lineBreakMode, NSLineBreakMode)
- (BOOL)sendAction:(SEL)a to:(id)t { return a ? [NSApp sendAction:a to:t from:self] : NO; }
- (void)performClick:(id)s { if (_enabled) [self sendAction:_action to:_target]; }
- (void)sizeToFit { NSSize s = [self intrinsicContentSize]; if (s.width > 0 && s.height > 0) [self setFrameSize:s]; }
- (NSSize)sizeThatFits:(NSSize)s { return [self intrinsicContentSize]; }
- (void)takeStringValueFrom:(id)s { self.stringValue = [s stringValue]; }
- (void)takeIntValueFrom:(id)s { self.intValue = [s intValue]; }
- (void)takeDoubleValueFrom:(id)s { self.doubleValue = [s doubleValue]; }
/* pressed while the mouse is down inside; a click is a release inside */
- (void)mouseDown:(NSEvent *)e { if (_enabled) self.highlighted = YES; }
- (void)mouseDragged:(NSEvent *)e { if (_enabled && inside(self, e) != _highlighted) self.highlighted = !_highlighted; }
- (void)mouseUp:(NSEvent *)e { self.highlighted = NO; if (inside(self, e)) [self performClick:self]; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
@end

@implementation NSButton { NSButtonType _type; }
+ (instancetype)buttonWithTitle:(NSString *)t target:(id)tg action:(SEL)a {
    NSButton *b = [[[self alloc] initWithFrame:NSZeroRect] autorelease];
    b.title = t; b.target = tg; b.action = a; b.bezelStyle = NSBezelStyleRounded; [b sizeToFit];
    return b;
}
+ (instancetype)buttonWithImage:(NSImage *)i target:(id)tg action:(SEL)a { NSButton *b = [self buttonWithTitle:@"" target:tg action:a]; b.image = i; [b sizeToFit]; return b; }
+ (instancetype)buttonWithTitle:(NSString *)t image:(NSImage *)i target:(id)tg action:(SEL)a { NSButton *b = [self buttonWithTitle:t target:tg action:a]; b.image = i; [b sizeToFit]; return b; }
+ (instancetype)checkboxWithTitle:(NSString *)t target:(id)tg action:(SEL)a { NSButton *b = [self buttonWithTitle:t target:tg action:a]; [b setButtonType:NSButtonTypeSwitch]; [b sizeToFit]; return b; }
+ (instancetype)radioButtonWithTitle:(NSString *)t target:(id)tg action:(SEL)a { NSButton *b = [self buttonWithTitle:t target:tg action:a]; [b setButtonType:NSButtonTypeRadio]; [b sizeToFit]; return b; }
- (instancetype)initWithFrame:(NSRect)r { if ((self = [super initWithFrame:r])) { _title = @"Button"; _bordered = YES; _keyEquivalent = @""; _keyEquivalentModifierMask = 0; } return self; }
- (void)dealloc {
    [_title release]; [_alternateTitle release]; [_keyEquivalent release]; [_attributedTitle release]; [_image release]; [_alternateImage release];
    [_bezelColor release]; [_contentTintColor release]; [super dealloc];
}
- (void)setButtonType:(NSButtonType)t { _type = t; [self invalidateIntrinsicContentSize]; self.needsDisplay = YES; }
- (void)setTitle:(NSString *)t {
    [_attributedTitle release]; _attributedTitle = nil;
    [_title release]; _title = [t ? t : @"" copy];
    [self invalidateIntrinsicContentSize]; self.needsDisplay = YES;
}
- (void)setAttributedTitle:(NSAttributedString *)t {
    NSAttributedString *cp = [t copy];
    [_attributedTitle release]; _attributedTitle = cp;
    [_title release]; _title = [cp ? cp.string : @"" copy];
    [self invalidateIntrinsicContentSize]; self.needsDisplay = YES;
}
- (void)setImage:(NSImage *)i { [i retain]; [_image release]; _image = i; [self invalidateIntrinsicContentSize]; self.needsDisplay = YES; }
SET_OBJ(ContentTintColor, _contentTintColor, NSColor *)
SET_OBJ(BezelColor, _bezelColor, NSColor *)
SET_VAL(State, _state, NSControlStateValue)
SET_VAL(Bordered, _bordered, BOOL)
SET_VAL(Transparent, _transparent, BOOL)
SET_VAL(ImagePosition, _imagePosition, NSInteger)
- (void)setBezelStyle:(NSBezelStyle)s { _bezelStyle = s; [self invalidateIntrinsicContentSize]; self.needsDisplay = YES; }
- (NSString *)stringValue { return [NSString stringWithFormat:@"%ld", (long)_state]; }
- (NSInteger)integerValue { return _state; }
- (int)intValue { return (int)_state; }
- (void)setIntValue:(int)v { self.state = v; }
- (void)setIntegerValue:(NSInteger)v { self.state = v; }
- (void)setNextState {
    if (_type == NSButtonTypeSwitch || _type == NSButtonTypePushOnPushOff || _type == NSButtonTypeToggle || _type == NSButtonTypeOnOff)
        self.state = (_allowsMixedState && _state == NSControlStateValueOff) ? NSControlStateValueMixed : _state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn;
    else if (_type == NSButtonTypeRadio) {
        self.state = NSControlStateValueOn;
        /* radio buttons with the same action in the same superview form a group */
        for (NSView *v in self.superview.subviews)
            if (v != self && [v isKindOfClass:[NSButton class]] && ((NSButton *)v)->_type == NSButtonTypeRadio && ((NSButton *)v).action == self.action) ((NSButton *)v).state = NSControlStateValueOff;
    }
}
- (void)performClick:(id)s {
    if (!self.isEnabled) return;
    [self setNextState];
    [super performClick:s];
    if ([self _mwCheck]) {
        mw_binding_push(self, NSValueBinding, @(_state == NSControlStateValueOn));
    }
}
- (void)highlight:(BOOL)f { self.highlighted = f; }
- (BOOL)validateUserInterfaceItem:(id)i { return YES; }
- (BOOL)performKeyEquivalent:(NSEvent *)e {
    if (![_keyEquivalent length] || !self.isEnabled || self.isHiddenOrHasHiddenAncestor) return NO;
    NSEventModifierFlags m = e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption);
    if (![e.charactersIgnoringModifiers isEqualToString:_keyEquivalent] || m != (_keyEquivalentModifierMask & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption))) return NO;
    [self performClick:self];
    return YES;
}
- (BOOL)_mwCheck { return _type == NSButtonTypeSwitch || _type == NSButtonTypeRadio; }
- (NSSize)intrinsicContentSize {
    if (_bezelStyle == NSBezelStyleHelpButton) return NSMakeSize(21, 21);
    NSSize t = [_title length] ? text_size(_title, cfont(self)) : NSZeroSize;
    if ([self _mwCheck] && (_imagePosition == NSImageBelow || _imagePosition == NSImageAbove)) {
        return NSMakeSize(fmax(ceil(t.width) + 6, 20), ceil(t.height) + 18);
    }
    if ([self _mwCheck]) return NSMakeSize(ceil(t.width) + 22, 18);
    CGFloat iw = _image ? fmax(_image.size.width, 16) : 0, gap = iw > 0 && t.width > 0 ? 4 : 0;
    CGFloat h = self.controlSize == NSControlSizeSmall ? 19 : self.controlSize == NSControlSizeMini ? 16 : 21;
    if (!_bordered && _image && !t.width) return NSMakeSize(iw + 4, fmax(_image.size.height, 16) + 4);
    return NSMakeSize(ceil(iw + gap + t.width) + (t.width > 0 ? 24 : 10), h);
}
- (void)drawRect:(NSRect)r {
    if (_transparent) return;
    NSRect b = self.bounds;
    BOOL en = self.isEnabled, on = _state == NSControlStateValueOn;
    NSFont *f = cfont(self);
    NSColor *text = en ? [NSColor labelColor] : [NSColor disabledControlTextColor];
    if (_bezelStyle == NSBezelStyleHelpButton) {
        CGFloat d = fmin(fmin(b.size.width, b.size.height), 20);
        NSRect circle = NSMakeRect(b.origin.x + (b.size.width - d) / 2.0, b.origin.y + (b.size.height - d) / 2.0, d, d);
        NSBezierPath *p = [NSBezierPath bezierPathWithOvalInRect:circle];
        [mw_wcolor_gray(self.isHighlighted ? 0.35 : 0.2) setFill];
        [p fill];
        [mw_wcolor_gray(0.35) setStroke];
        p.lineWidth = 1;
        [p stroke];
        mw_draw_text_in(@"?", circle, [NSFont systemFontOfSize:fmax(10, d * 0.65)], text, NSTextAlignmentCenter, NSLineBreakByClipping, NO, YES);
        return;
    }
    if ([self _mwCheck] && (_imagePosition == NSImageBelow || _imagePosition == NSImageAbove)) {
        BOOL mixed = _state == NSControlStateValueMixed;
        BOOL filled = on || mixed;
        BOOL boxBottom = (_imagePosition == NSImageBelow);
        CGFloat boxY = self.isFlipped
            ? (boxBottom ? NSMaxY(b) - 15 : b.origin.y + 1)
            : (boxBottom ? b.origin.y + 1 : NSMaxY(b) - 15);
        NSRect box = NSMakeRect(b.origin.x + (b.size.width - 14) / 2.0, boxY, 14, 14);
        mw_fill_round(box, 3.5, filled ? [NSColor controlAccentColor] : mw_wcolor_gray(self.isHighlighted ? 0.3 : 0.15));
        if (!filled) mw_stroke_round(box, 3.5, 1, mw_wcolor_gray(0.3));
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
        mw_draw_text_in(_title, NSMakeRect(b.origin.x, textY, b.size.width, textH), f, text,
                        NSTextAlignmentCenter, NSLineBreakByTruncatingTail, NO, YES);
        return;
    }
    if ([self _mwCheck]) {
        NSRect box = NSMakeRect(b.origin.x + 1, b.origin.y + (b.size.height - 14) / 2, 14, 14);
        BOOL filled = on || _state == NSControlStateValueMixed;
        if (_type == NSButtonTypeRadio) {
            NSBezierPath *o = [NSBezierPath bezierPathWithOvalInRect:box];
            [(filled ? [NSColor controlAccentColor] : W(self.isHighlighted ? 0.3 : 0.15)) setFill]; [o fill];
            if (!filled) { [W(0.3) setStroke]; o.lineWidth = 1; [o stroke]; }
            else { [[NSColor whiteColor] setFill]; [[NSBezierPath bezierPathWithOvalInRect:center_rect(box, 6, 6)] fill]; }
        } else {
            mw_fill_round(box, 3.5, filled ? [NSColor controlAccentColor] : W(self.isHighlighted ? 0.3 : 0.15));
            if (!filled) mw_stroke_round(box, 3.5, 1, W(0.3));
            [[NSColor whiteColor] setStroke];
            NSBezierPath *p = [NSBezierPath bezierPath];
            p.lineWidth = 2; p.lineCapStyle = NSLineCapStyleRound; p.lineJoinStyle = NSLineJoinStyleRound;
            BOOL up = !self.isFlipped;
            CGFloat x = box.origin.x, y = box.origin.y, k = up ? 1 : -1, y0 = up ? y : NSMaxY(box);
            if (_state == NSControlStateValueMixed) { [p moveToPoint:NSMakePoint(x + 3.5, y + 7)]; [p lineToPoint:NSMakePoint(x + 10.5, y + 7)]; [p stroke]; }
            else if (on) {
                [p moveToPoint:NSMakePoint(x + 3.5, y0 + k * 7.5)]; [p lineToPoint:NSMakePoint(x + 6, y0 + k * 4.5)]; [p lineToPoint:NSMakePoint(x + 10.5, y0 + k * 10)];
                [p stroke];
            }
        }
        mw_draw_text_in(_title, NSMakeRect(b.origin.x + 20, b.origin.y, fmax(0, b.size.width - 20), b.size.height), f, text, NSTextAlignmentLeft,
                        NSLineBreakByTruncatingTail, NO, YES);
        return;
    }
    CGFloat ch = fmin(b.size.height, self.controlSize == NSControlSizeMini ? 16 : self.controlSize == NSControlSizeSmall ? 19 : 22);
    NSRect bezel = _bordered ? NSInsetRect(center_rect(b, b.size.width, ch), 1, 0) : b;
    if (_bordered) {
        BOOL deflt = [_keyEquivalent isEqualToString:@"\r"];
        BOOL toggled = on && (_type == NSButtonTypePushOnPushOff || _type == NSButtonTypeToggle || _type == NSButtonTypeOnOff);
        NSColor *fill = deflt ? [NSColor controlAccentColor] : _bezelColor ? _bezelColor : W(toggled ? 0.32 : 0.2);
        mw_fill_round(bezel, fmin(5, ch / 2), en ? fill : W(0.1));
        if (self.isHighlighted) mw_fill_round(bezel, fmin(5, ch / 2), W(0.15));
    } else if (self.isHighlighted) text = [text colorWithAlphaComponent:text.alphaComponent * 0.6];
    NSColor *content = _contentTintColor ? (en ? _contentTintColor : [_contentTintColor colorWithAlphaComponent:0.3]) : text;
    NSAttributedString *attrTitle = (_imagePosition != NSImageOnly && [_attributedTitle length]) ? _attributedTitle : nil;
    NSString *title = _imagePosition == NSImageOnly ? @"" : _title;
    NSMutableAttributedString *resolvedAttr = nil;
    CGFloat tw = 0;
    if (attrTitle) {
        resolvedAttr = [[attrTitle mutableCopy] autorelease];
        NSUInteger alen = [attrTitle length], pos = 0;
        NSMutableParagraphStyle *ps = [[[NSMutableParagraphStyle alloc] init] autorelease];
        ps.alignment = NSTextAlignmentLeft;
        ps.lineBreakMode = NSLineBreakByClipping;
        while (pos < alen) {
            NSRange rng = NSMakeRange(0, 0);
            NSDictionary *a = [attrTitle attributesAtIndex:pos effectiveRange:&rng];
            if (rng.length == 0) break;
            if (!a[NSFontAttributeName]) [resolvedAttr addAttribute:NSFontAttributeName value:f range:rng];
            if (!en || !a[NSForegroundColorAttributeName]) [resolvedAttr addAttribute:NSForegroundColorAttributeName value:content range:rng];
            if (!a[NSParagraphStyleAttributeName]) [resolvedAttr addAttribute:NSParagraphStyleAttributeName value:ps range:rng];
            pos = NSMaxRange(rng);
        }
        tw = mw_attr_size(resolvedAttr, 0).width;
    } else {
        tw = [title length] ? text_size(title, f).width : 0;
    }
    NSSize is = _image ? _image.size : NSZeroSize;
    if (_image && [_image respondsToSelector:@selector(_mwSymbol)] && [(id)_image _mwSymbol]) { /* symbols scale with the control */
        CGFloat side = fmin(fmin(bezel.size.width, bezel.size.height) - 4, f.pointSize * 1.3);
        is = NSMakeSize(side, side);
    }
    CGFloat gap = _image && tw > 0 ? 4 : 0, total = is.width + gap + tw, x = bezel.origin.x + (bezel.size.width - total) / 2;
    if (_image) mw_draw_image(_image, NSMakeRect(round(x), bezel.origin.y + (bezel.size.height - is.height) / 2, is.width, is.height), content, 1);
    if (resolvedAttr && tw > 0) {
        CGFloat drawH = mw_attr_size(resolvedAttr, tw + 2).height;
        if (drawH <= 0) drawH = bezel.size.height;
        CGFloat ty = bezel.origin.y + (bezel.size.height - drawH) * 0.5;
        mw_attr_draw(resolvedAttr, NSMakeRect(x + is.width + gap, ty, tw + 2, drawH), NO);
    } else if (tw > 0) {
        mw_draw_text_in(title, NSMakeRect(x + is.width + gap, bezel.origin.y, tw + 1, bezel.size.height), f, content, NSTextAlignmentLeft,
                        NSLineBreakByClipping, NO, YES);
    }
}
@end

@implementation NSTextField { BOOL _mwWraps; }
+ (instancetype)labelWithString:(NSString *)s {
    NSTextField *f = [[[self alloc] initWithFrame:NSZeroRect] autorelease];
    f.stringValue = s; f.editable = NO; f.selectable = NO; f.bezeled = NO; f.bordered = NO; f.drawsBackground = NO; [f sizeToFit];
    return f;
}
+ (instancetype)wrappingLabelWithString:(NSString *)s { NSTextField *f = [self labelWithString:s]; f.selectable = YES; f->_mwWraps = YES; return f; }
+ (instancetype)labelWithAttributedString:(NSAttributedString *)s { NSTextField *f = [self labelWithString:s.string]; f.attributedStringValue = s; return f; }
+ (instancetype)textFieldWithString:(NSString *)s {
    NSTextField *f = [[[self alloc] initWithFrame:NSZeroRect] autorelease];
    f.stringValue = s; f.editable = YES; f.selectable = YES; f.bezeled = YES; f.drawsBackground = YES;
    [f setFrameSize:NSMakeSize(96, 21)];
    return f;
}
- (instancetype)initWithFrame:(NSRect)r { if ((self = [super initWithFrame:r])) { _editable = YES; _selectable = YES; _bezeled = YES; } return self; }
- (void)dealloc { [_placeholderString release]; [_placeholderAttributedString release]; [_textColor release]; [_backgroundColor release]; [super dealloc]; }
SET_OBJ(TextColor, _textColor, NSColor *)
SET_OBJ(BackgroundColor, _backgroundColor, NSColor *)
SET_VAL(DrawsBackground, _drawsBackground, BOOL)
SET_VAL(Bezeled, _bezeled, BOOL)
SET_VAL(Bordered, _bordered, BOOL)
- (void)setPlaceholderString:(NSString *)s { [_placeholderString release]; _placeholderString = [s copy]; self.needsDisplay = YES; }
- (NSTextFieldBezelStyle)bezelStyle {
    NSNumber *n = objc_getAssociatedObject(self, "mw_tf_bezel");
    if (n) return (NSTextFieldBezelStyle)[n unsignedIntegerValue];
    NSCell *c = [self cell];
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
- (void)setUsesSingleLineMode:(BOOL)flag {
    [super setUsesSingleLineMode:flag];
    if (flag) _mwWraps = NO;
    NSCell *c = [self cell];
    if ([c isKindOfClass:[NSCell class]]) c.usesSingleLineMode = flag;
    [self invalidateIntrinsicContentSize];
    self.needsDisplay = YES;
}
- (void)_mwSetWraps:(BOOL)w { _mwWraps = w; }
- (BOOL)_mwWrapping { return _mwWraps || (_maximumNumberOfLines != 1 && _preferredMaxLayoutWidth > 0); }
- (NSSize)intrinsicContentSize {
    NSFont *f = cfont(self);
    /* a wrapping label without preferredMaxLayoutWidth wraps at the width layout gave it (Auto Layout's automatic width) */
    CGFloat maxw = _preferredMaxLayoutWidth > 0 ? _preferredMaxLayoutWidth : _mwWraps && self.frame.size.width > 4 ? self.frame.size.width : 0;
    NSSize t = [self _mwWrapping] || maxw > 0 ? mw_text_size_wrapped(self.stringValue, f, maxw - 4) : text_size(self.stringValue, f);
    if (maxw > 0 && _preferredMaxLayoutWidth <= 0) t.width = fmin(t.width, maxw - 4);
    if (![self.stringValue length]) t.height = text_size(@"X", f).height;
    NSSize s = _bezeled || _bordered ? NSMakeSize(fmax(ceil(t.width) + 8, 40), ceil(t.height) + 5) : NSMakeSize(ceil(t.width) + 4, ceil(t.height));
    if ((_bezeled || _bordered) && self.bezelStyle == NSTextFieldRoundedBezel) s.width += 6;
    return s;
}
- (BOOL)acceptsFirstResponder { return !self.refusesFirstResponder && (_editable || _selectable); }
- (BOOL)becomeFirstResponder { self.needsDisplay = YES; return YES; }
- (BOOL)resignFirstResponder { self.needsDisplay = YES; return YES; }
- (void)selectText:(id)s { [self.window makeFirstResponder:self]; }
- (BOOL)validateUserInterfaceItem:(id)i { return YES; }
- (void)mouseDown:(NSEvent *)e { if (_editable || _selectable) [self.window makeFirstResponder:self]; else [self.nextResponder mouseDown:e]; }
- (void)mouseDragged:(NSEvent *)e { if (!_editable && !_selectable) [self.nextResponder mouseDragged:e]; }
- (void)mouseUp:(NSEvent *)e { if (!_editable && !_selectable) [self.nextResponder mouseUp:e]; }
/* minimal editing: typing appends, Backspace deletes the last character, Return sends the action */
- (void)keyDown:(NSEvent *)e { if (_editable) [self interpretKeyEvents:@[e]]; else [super keyDown:e]; }
- (void)_mwChanged {
    if ([(id)self.delegate respondsToSelector:@selector(controlTextDidChange:)])
        [self.delegate controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:self]];
    [[NSNotificationCenter defaultCenter] postNotificationName:NSControlTextDidChangeNotification object:self];
    mw_binding_push(self, NSValueBinding, self.stringValue);
}
- (void)insertText:(id)s {
    NSString *t = [s isKindOfClass:[NSAttributedString class]] ? [s string] : s;
    self.stringValue = [self.stringValue stringByAppendingString:t];
    [self _mwChanged];
}
- (void)deleteBackward:(id)s { NSString *v = self.stringValue; if ([v length]) { self.stringValue = [v substringToIndex:[v length] - 1]; [self _mwChanged]; } }
- (void)insertNewline:(id)s {
    mw_binding_push(self, NSValueBinding, self.stringValue);
    [self sendAction:self.action to:self.target];
}
- (void)insertTab:(id)s { [self.window selectNextKeyView:self]; }
- (void)drawRect:(NSRect)r {
    NSRect b = self.bounds;
    BOOL en = self.isEnabled, field = _bezeled || _bordered;
    if (field && self.bezelStyle == NSTextFieldRoundedBezel) {
        CGFloat radius = fmin(b.size.height / 2.0, 10.0);
        NSColor *bg = _drawsBackground ? (_backgroundColor ? _backgroundColor : [NSColor textBackgroundColor]) : mw_wcolor_gray(0.05);
        mw_fill_round(b, radius, bg);
        BOOL focus = self.window.firstResponder == self && _editable;
        mw_stroke_round(b, radius, focus ? 2 : 1, focus ? [NSColor keyboardFocusIndicatorColor] : mw_wcolor_gray(0.25));
        NSString *s = self.stringValue;
        NSFont *f = cfont(self);
        NSColor *c = _textColor ? _textColor : [NSColor textColor];
        if (!en) c = [c colorWithAlphaComponent:c.alphaComponent * 0.35];
        if (![s length] && [_placeholderString length]) { s = _placeholderString; c = [NSColor placeholderTextColor]; }
        NSRect t = NSInsetRect(b, 8, 1);
        NSLineBreakMode lb = self.lineBreakMode == NSLineBreakByWordWrapping ? NSLineBreakByClipping : self.lineBreakMode;
        mw_draw_text_in(s, t, f, c, self.alignment, lb, NO, YES);
        return;
    }
    if (field) {
        mw_fill_round(b, _bezeled ? 4 : 0, _drawsBackground ? (_backgroundColor ? _backgroundColor : [NSColor textBackgroundColor]) : W(0.05));
        BOOL focus = self.window.firstResponder == self && _editable;
        mw_stroke_round(b, _bezeled ? 4 : 0, focus ? 2 : 1, focus ? [NSColor keyboardFocusIndicatorColor] : W(0.2));
    } else if (_drawsBackground && _backgroundColor) mw_fill_round(b, 0, _backgroundColor);
    NSString *s = self.stringValue;
    NSFont *f = cfont(self);
    NSColor *c = _textColor ? _textColor : field ? [NSColor textColor] : [NSColor labelColor];
    if (!en) c = [c colorWithAlphaComponent:c.alphaComponent * 0.35];
    if (![s length] && [_placeholderString length]) { s = _placeholderString; c = [NSColor placeholderTextColor]; }
    BOOL wrap = [self _mwWrapping] && !field;
    NSRect t = field ? NSInsetRect(b, 4, 1) : NSInsetRect(b, 2, 0);
    NSAttributedString *attr = [self attributedStringValue];
    if ([attr length] && [s isEqualToString:attr.string]) {
        NSMutableAttributedString *resolved = [[attr mutableCopy] autorelease];
        NSUInteger alen = [attr length], pos = 0;
        NSMutableParagraphStyle *ps = [[[NSMutableParagraphStyle alloc] init] autorelease];
        ps.alignment = self.alignment;
        ps.lineBreakMode = wrap ? self.lineBreakMode : (self.lineBreakMode == NSLineBreakByWordWrapping ? NSLineBreakByClipping : self.lineBreakMode);
        while (pos < alen) {
            NSRange rng = NSMakeRange(0, 0);
            NSDictionary *a = [attr attributesAtIndex:pos effectiveRange:&rng];
            if (rng.length == 0) break;
            if (!a[NSFontAttributeName]) [resolved addAttribute:NSFontAttributeName value:f range:rng];
            if (!en || !a[NSForegroundColorAttributeName]) [resolved addAttribute:NSForegroundColorAttributeName value:c range:rng];
            if (!a[NSParagraphStyleAttributeName]) [resolved addAttribute:NSParagraphStyleAttributeName value:ps range:rng];
            pos = NSMaxRange(rng);
        }
        if (field || !wrap) {
            CGFloat drawH = mw_attr_size(resolved, t.size.width).height;
            if (drawH <= 0) drawH = t.size.height;
            CGFloat ty = t.origin.y + (t.size.height - drawH) * 0.5;
            mw_attr_draw(resolved, NSMakeRect(t.origin.x, ty, t.size.width, drawH), NO);
        } else {
            mw_attr_draw(resolved, t, YES);
        }
        return;
    }
    mw_draw_text_in(s, t, f, c, self.alignment, wrap ? self.lineBreakMode : (self.lineBreakMode == NSLineBreakByWordWrapping ? NSLineBreakByClipping : self.lineBreakMode),
                    wrap, field || !wrap);
}
@end
@implementation NSSecureTextField
- (void)drawRect:(NSRect)r {
    NSString *real = [[self.stringValue retain] autorelease], *dots = [@"" stringByPaddingToLength:[real length] withString:@"•" startingAtIndex:0];
    [super setStringValue:dots]; [super drawRect:r]; [super setStringValue:real];
}
@end
@implementation NSSearchField @end

static const char kSegRasterImgKey = 0;
static const char kSegRasterMetaKey = 0;

@interface NSImage (MWCacheGenDecl)
- (BOOL)_mwDrawHandlerIn:(NSRect)r;
- (uint64_t)_mwCacheGen;
@end

static void mw_draw_seg_image(NSImage *img, NSRect dst, NSColor *tint, NSView *view) {
    if (!img || dst.size.width <= 0 || dst.size.height <= 0) return;
    BOOL isHandlerTemplate = img.isTemplate && ![img _mwSymbol]
        && [img respondsToSelector:@selector(_mwBitmap)] && ![(id)img _mwBitmap]
        && [img respondsToSelector:@selector(_mwDrawHandlerIn:)] && img.isValid
        && img.size.width > 0 && img.size.height > 0;
    if (isHandlerTemplate) {
        CGFloat sc = (view && view.window && view.window.backingScaleFactor > 0.0) ? view.window.backingScaleFactor : mw_scale0();
        if (sc <= 0.0) sc = 1.0;
        NSAppearance *app = view ? ([view respondsToSelector:@selector(effectiveAppearance)] ? view.effectiveAppearance : view.appearance) : nil;
        if (!app && view.window && [view.window respondsToSelector:@selector(effectiveAppearance)]) app = view.window.effectiveAppearance;
        NSString *appName = app.name ?: @"default";
        uint64_t gen = [img respondsToSelector:@selector(_mwCacheGen)] ? [img _mwCacheGen] : 0;
        BOOL allowCache = (img.cacheMode != NSImageCacheNever);
        NSString *metaKey = [NSString stringWithFormat:@"%.3f|%.2fx%.2f|%@|%llu|%d",
                             (double)sc, (double)img.size.width, (double)img.size.height,
                             appName, (unsigned long long)gen, (int)img.isTemplate];

        if (allowCache) {
            NSImage *cached = objc_getAssociatedObject(img, &kSegRasterImgKey);
            NSString *cachedMeta = objc_getAssociatedObject(img, &kSegRasterMetaKey);
            if (cached && cachedMeta && [cachedMeta isEqualToString:metaKey]) {
                mw_ctrl_prof_tick(1);
                mw_draw_image(cached, dst, tint, 1.0);
                return;
            }
        }
        mw_ctrl_prof_tick(0);
        size_t pw = (size_t)fmax(1.0, ceil(img.size.width * sc));
        size_t ph = (size_t)fmax(1.0, ceil(img.size.height * sc));
        NSBitmapImageRep *bm = [[[NSBitmapImageRep alloc] _mwInitWidth:pw height:ph] autorelease];
        bm.size = img.size;
        NSGraphicsContext *g = [NSGraphicsContext graphicsContextWithBitmapImageRep:bm];
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:g];
        BOOL ok = [img _mwDrawHandlerIn:NSMakeRect(0, 0, img.size.width, img.size.height)];
        [NSGraphicsContext restoreGraphicsState];
        NSImage *tmp = [[[NSImage alloc] initWithSize:img.size] autorelease];
        [tmp addRepresentation:bm];
        tmp.template = YES;
        if (allowCache && ok) {
            objc_setAssociatedObject(img, &kSegRasterImgKey, tmp, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(img, &kSegRasterMetaKey, metaKey, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else {
            objc_setAssociatedObject(img, &kSegRasterImgKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(img, &kSegRasterMetaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        mw_draw_image(tmp, dst, tint, 1.0);
        return;
    }
    mw_draw_image(img, dst, tint, 1.0);
}

@implementation NSSegmentedControl {
    NSMutableArray *_labels, *_widths, *_tags, *_images, *_enabledSegs;
    NSMutableSet *_sel;
    NSMutableDictionary *_segTips, *_segMenus;
    NSInteger _pressed, _down;
}
+ (Class)cellClass {
    Class custom = objc_getAssociatedObject(self, "mw_cell_class");
    return custom ? custom : [NSSegmentedCell class];
}
+ (instancetype)segmentedControlWithLabels:(NSArray *)l trackingMode:(NSSegmentSwitchTracking)m target:(id)t action:(SEL)a {
    NSSegmentedControl *c = [[[self alloc] initWithFrame:NSZeroRect] autorelease];
    c.segmentCount = (NSInteger)[l count];
    for (NSUInteger i = 0; i < [l count]; i++) [c setLabel:l[i] forSegment:(NSInteger)i];
    c.trackingMode = m; c.target = t; c.action = a;
    [c sizeToFit];
    return c;
}
+ (instancetype)segmentedControlWithImages:(NSArray *)i trackingMode:(NSSegmentSwitchTracking)m target:(id)t action:(SEL)a {
    NSMutableArray *l = [NSMutableArray array];
    for (NSUInteger k = 0; k < [i count]; k++) [l addObject:@""];
    NSSegmentedControl *c = [self segmentedControlWithLabels:l trackingMode:m target:t action:a];
    for (NSUInteger k = 0; k < [i count]; k++) [c setImage:i[k] forSegment:(NSInteger)k];
    return c;
}
- (instancetype)initWithFrame:(NSRect)r {
    if ((self = [super initWithFrame:r])) {
        _labels = [[NSMutableArray alloc] init]; _widths = [[NSMutableArray alloc] init]; _tags = [[NSMutableArray alloc] init];
        _images = [[NSMutableArray alloc] init]; _enabledSegs = [[NSMutableArray alloc] init]; _sel = [[NSMutableSet alloc] init];
        _selectedSegment = -1; _pressed = -1; _down = -1;
    }
    return self;
}
- (void)dealloc {
    [_labels release]; [_widths release]; [_tags release]; [_images release]; [_enabledSegs release];
    [_sel release]; [_segTips release]; [_segMenus release]; [_selectedSegmentBezelColor release];
    [super dealloc];
}
- (void)setSegmentCount:(NSInteger)n {
    _segmentCount = n;
    while ((NSInteger)[_labels count] < n) { [_labels addObject:@""]; [_widths addObject:@0]; [_tags addObject:@0]; [_images addObject:[NSNull null]]; [_enabledSegs addObject:@YES]; }
    while ((NSInteger)[_labels count] > n) { [_labels removeLastObject]; [_widths removeLastObject]; [_tags removeLastObject]; [_images removeLastObject]; [_enabledSegs removeLastObject]; }
    [self invalidateIntrinsicContentSize]; self.needsDisplay = YES;
}
- (void)setSelectedSegment:(NSInteger)s {
    if (s < 0 || s >= _segmentCount) s = -1;
    if (s == _selectedSegment && (s < 0 || [self isSelectedForSegment:s])) return;
    _selectedSegment = s;
    if (_trackingMode != NSSegmentSwitchTrackingSelectAny) [_sel removeAllObjects];
    if (s >= 0) [_sel addObject:@(s)];
    self.needsDisplay = YES;
}
SET_VAL(SegmentDistribution, _segmentDistribution, NSSegmentDistribution)
SET_OBJ(SelectedSegmentBezelColor, _selectedSegmentBezelColor, NSColor *)
- (NSInteger)indexOfSelectedItem { return _selectedSegment; }
- (NSInteger)selectedTag { return (_selectedSegment >= 0 && _selectedSegment < _segmentCount) ? [self tagForSegment:_selectedSegment] : 0; }
- (void)setIntegerValue:(NSInteger)v { self.selectedSegment = v; }
- (int)intValue { return (int)_selectedSegment; }
- (void)setIntValue:(int)v { self.selectedSegment = v; }
- (id)objectValue { return @(_selectedSegment); }
- (void)setObjectValue:(id)o { self.selectedSegment = [o respondsToSelector:@selector(integerValue)] ? [o integerValue] : -1; }
- (void)setLabel:(NSString *)l forSegment:(NSInteger)s { if (s >= 0 && s < _segmentCount) { _labels[(NSUInteger)s] = l ? l : @""; [self invalidateIntrinsicContentSize]; self.needsDisplay = YES; } }
- (NSString *)labelForSegment:(NSInteger)s { return s >= 0 && s < _segmentCount ? _labels[(NSUInteger)s] : nil; }
- (void)setWidth:(CGFloat)w forSegment:(NSInteger)s { if (s >= 0 && s < _segmentCount) { _widths[(NSUInteger)s] = @(w); [self invalidateIntrinsicContentSize]; self.needsDisplay = YES; } }
- (CGFloat)widthForSegment:(NSInteger)s { return s >= 0 && s < _segmentCount ? [_widths[(NSUInteger)s] doubleValue] : 0; }
- (void)setEnabled:(BOOL)e forSegment:(NSInteger)s { if (s >= 0 && s < _segmentCount) { _enabledSegs[(NSUInteger)s] = @(e); self.needsDisplay = YES; } }
- (BOOL)isEnabledForSegment:(NSInteger)s { return s >= 0 && s < _segmentCount && [_enabledSegs[(NSUInteger)s] boolValue]; }
- (void)setSelected:(BOOL)f forSegment:(NSInteger)s {
    if (f) { if (_trackingMode != NSSegmentSwitchTrackingSelectAny) [_sel removeAllObjects]; [_sel addObject:@(s)]; _selectedSegment = s; }
    else { [_sel removeObject:@(s)]; if (_selectedSegment == s) _selectedSegment = -1; }
    self.needsDisplay = YES;
}
- (BOOL)isSelectedForSegment:(NSInteger)s { return [_sel containsObject:@(s)]; }
- (void)setImage:(NSImage *)i forSegment:(NSInteger)s { if (s >= 0 && s < _segmentCount) { _images[(NSUInteger)s] = i ? (id)i : [NSNull null]; [self invalidateIntrinsicContentSize]; self.needsDisplay = YES; } }
- (NSImage *)imageForSegment:(NSInteger)s { id i = s >= 0 && s < _segmentCount ? _images[(NSUInteger)s] : nil; return i == [NSNull null] ? nil : i; }
- (void)setToolTip:(NSString *)t forSegment:(NSInteger)s {
    if (s < 0 || s >= _segmentCount) return;
    if (t) {
        if (!_segTips) _segTips = [[NSMutableDictionary alloc] init];
        _segTips[@(s)] = [[t copy] autorelease];
    } else {
        [_segTips removeObjectForKey:@(s)];
    }
}
- (NSString *)toolTipForSegment:(NSInteger)s {
    if (s < 0 || s >= _segmentCount) return nil;
    return _segTips[@(s)];
}
- (void)setTag:(NSInteger)t forSegment:(NSInteger)s { if (s >= 0 && s < _segmentCount) _tags[(NSUInteger)s] = @(t); }
- (NSInteger)tagForSegment:(NSInteger)s { return s >= 0 && s < _segmentCount ? [_tags[(NSUInteger)s] integerValue] : 0; }
- (BOOL)selectSegmentWithTag:(NSInteger)t { for (NSInteger i = 0; i < _segmentCount; i++) if ([self tagForSegment:i] == t) { self.selectedSegment = i; return YES; } return NO; }
- (void)setMenu:(NSMenu *)m forSegment:(NSInteger)s {
    if (s < 0 || s >= _segmentCount) return;
    if (m) {
        if (!_segMenus) _segMenus = [[NSMutableDictionary alloc] init];
        _segMenus[@(s)] = m;
    } else {
        [_segMenus removeObjectForKey:@(s)];
    }
}
- (NSMenu *)menuForSegment:(NSInteger)s {
    if (s < 0 || s >= _segmentCount) return nil;
    return _segMenus[@(s)];
}
- (NSInteger)integerValue { return _selectedSegment; }
- (CGFloat)_mwNatural:(NSInteger)i {
    CGFloat w = [self widthForSegment:i];
    if (w > 0) return w;
    return fmax(text_size(_labels[(NSUInteger)i], cfont(self)).width + 18, [self imageForSegment:i] ? 30 : 0);
}
- (NSSize)intrinsicContentSize {
    CGFloat w = 0;
    for (NSInteger i = 0; i < _segmentCount; i++) w += [self _mwNatural:i];
    return NSMakeSize(ceil(w) + 2, self.controlSize == NSControlSizeMini ? 16 : self.controlSize == NSControlSizeSmall ? 20 : 24);
}
/* the segments' widths across the bounds: fixed ones stay, the others share the rest (equally or by their natural size) */
- (void)_mwWidths:(CGFloat *)out {
    CGFloat fixed = 0, natural = 0, avail = self.bounds.size.width - 2;
    NSInteger loose = 0;
    for (NSInteger i = 0; i < _segmentCount; i++) {
        if ([self widthForSegment:i] > 0) fixed += [self widthForSegment:i];
        else { natural += [self _mwNatural:i]; loose++; }
    }
    for (NSInteger i = 0; i < _segmentCount; i++) {
        if ([self widthForSegment:i] > 0) out[i] = [self widthForSegment:i];
        else if (_segmentDistribution == NSSegmentDistributionFillEqually) out[i] = (avail - fixed) / loose;
        else out[i] = natural > 0 && _segmentDistribution != NSSegmentDistributionFit ? [self _mwNatural:i] * (avail - fixed) / natural : [self _mwNatural:i];
    }
}
- (NSInteger)_mwSegmentAt:(NSPoint)p {
    if (_segmentCount <= 0 || !NSMouseInRect(p, self.bounds, self.isFlipped)) return -1;
    CGFloat w[_segmentCount];
    [self _mwWidths:w];
    CGFloat x = self.bounds.origin.x + 1.0;
    for (NSInteger i = 0; i < _segmentCount; i++) {
        BOOL last = (i == _segmentCount - 1);
        if (p.x >= x && (p.x < x + w[i] || (last && p.x <= NSMaxX(self.bounds)))) return i;
        x += w[i];
    }
    return -1;
}
- (void)mouseDown:(NSEvent *)e {
    NSInteger s = [self _mwSegmentAt:local(self, e)];
    NSInteger down = (self.isEnabled && [self isEnabledForSegment:s]) ? s : -1;
    _down = down;
    _pressed = down;
    self.needsDisplay = YES;
}
- (void)mouseDragged:(NSEvent *)e {
    if (_down < 0) return;
    NSInteger s = [self _mwSegmentAt:local(self, e)];
    NSInteger next = (s == _down) ? _down : -1;
    if (next != _pressed) {
        _pressed = next;
        self.needsDisplay = YES;
    }
}
- (void)mouseUp:(NSEvent *)e {
    NSInteger s = [self _mwSegmentAt:local(self, e)];
    NSInteger down = _down;
    _down = -1;
    _pressed = -1;
    self.needsDisplay = YES;
    if (s < 0 || s != down || !self.isEnabled || ![self isEnabledForSegment:s]) return;

    NSInteger before = _selectedSegment;
    if (_trackingMode == NSSegmentSwitchTrackingSelectAny) {
        BOOL nextSel = ![self isSelectedForSegment:s];
        [self setSelected:nextSel forSegment:s];
        _selectedSegment = s;
        self.needsDisplay = YES;
    } else {
        self.selectedSegment = s;
    }

    if (_trackingMode != NSSegmentSwitchTrackingMomentary && _selectedSegment != before) {
        mw_ctrl_prof_tick(2);
        if (mw_ui_diag_enabled()) {
            fprintf(stderr, "[ui-diag] SegmentedControl click: seg=%ld (%ld->%ld) mode=%ld\n",
                    (long)s, (long)before, (long)_selectedSegment, (long)_trackingMode);
            fflush(stderr);
        }
        mw_binding_push(self, @"selectedIndex", @(_selectedSegment));
        if (_selectedSegment >= 0) mw_binding_push(self, @"selectedTag", @(self.selectedTag));
    }

    [self sendAction:self.action to:self.target];

    if (_trackingMode == NSSegmentSwitchTrackingMomentary) {
        [self setSelected:NO forSegment:s];
        self.selectedSegment = -1;
        self.needsDisplay = YES;
    }
}
- (void)drawRect:(NSRect)r {
    NSRect b = self.bounds;
    CGFloat h = fmin(b.size.height, [self intrinsicContentSize].height), w[_segmentCount > 0 ? _segmentCount : 1];
    NSRect track = center_rect(b, b.size.width, h);
    mw_fill_round(track, 6, W(0.1));
    [self _mwWidths:w];
    NSFont *f = cfont(self);
    CGFloat x = track.origin.x + 1.0;
    for (NSInteger i = 0; i < _segmentCount; i++) {
        NSRect seg = NSMakeRect(x, track.origin.y, w[i], h);
        BOOL sel = [self isSelectedForSegment:i], en = self.isEnabled && [self isEnabledForSegment:i];
        if (sel) mw_fill_round(NSInsetRect(seg, 1, 2), 5, en ? (_selectedSegmentBezelColor ? _selectedSegmentBezelColor : W(0.32)) : W(0.15));
        if (_pressed == i) mw_fill_round(NSInsetRect(seg, 1, 2), 5, W(0.12));
        if (i > 0 && !sel && ![self isSelectedForSegment:i - 1]) mw_fill_round(NSMakeRect(x - 0.5, seg.origin.y + h * 0.25, 1, h * 0.5), 0, W(0.15));
        NSColor *c = en ? [NSColor labelColor] : [NSColor tertiaryLabelColor];
        NSImage *img = [self imageForSegment:i];
        if (img) {
            NSSize isz = img.size;
            CGFloat maxW = fmax(1.0, seg.size.width - 6.0), maxH = fmax(1.0, h - 4.0);
            CGFloat iw = isz.width > 0 ? isz.width : fmin(16.0, maxW);
            CGFloat ih = isz.height > 0 ? isz.height : fmin(16.0, maxH);
            CGFloat scale = fmin(1.0, fmin(maxW / iw, maxH / ih));
            mw_draw_seg_image(img, center_rect(seg, iw * scale, ih * scale), c, self);
        } else {
            NSString *lbl = _labels[(NSUInteger)i];
            mw_draw_text_in(lbl ? lbl : @"", NSInsetRect(seg, 4, 0), f, c, NSTextAlignmentCenter, NSLineBreakByTruncatingTail, NO, YES);
        }
        x += w[i];
    }
}
@end

@implementation NSSwitch
- (NSSize)intrinsicContentSize { return self.controlSize == NSControlSizeMini ? NSMakeSize(26, 15) : self.controlSize == NSControlSizeSmall ? NSMakeSize(32, 18) : NSMakeSize(38, 22); }
- (void)setState:(NSControlStateValue)s { _state = s; self.needsDisplay = YES; }
- (void)performClick:(id)s { if (!self.isEnabled) return; self.state = _state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn; [super performClick:s]; }
- (NSInteger)integerValue { return _state; }
- (void)drawRect:(NSRect)r {
    NSSize n = [self intrinsicContentSize];
    NSRect b = self.bounds;
    CGFloat h = fmin(b.size.height, n.height), w = fmin(b.size.width, h * n.width / n.height);
    NSRect track = center_rect(b, w, h);
    BOOL on = _state == NSControlStateValueOn;
    mw_fill_round(track, h / 2, on ? (self.isEnabled ? [NSColor controlAccentColor] : W(0.3)) : W(self.isHighlighted ? 0.3 : 0.2));
    CGFloat k = h - 3;
    NSRect knob = NSMakeRect(on ? NSMaxX(track) - 1.5 - k : track.origin.x + 1.5, track.origin.y + 1.5, k, k);
    [(self.isEnabled ? [NSColor colorWithWhite:0.95 alpha:1] : W(0.5)) setFill];
    [[NSBezierPath bezierPathWithOvalInRect:knob] fill];
}
@end

/* NSSlider and NSSliderCell are implemented in slider.m */
@implementation NSStepper
- (instancetype)initWithFrame:(NSRect)r { if ((self = [super initWithFrame:r])) { _maxValue = 59; _increment = 1; _autorepeat = YES; } return self; }
- (NSSize)intrinsicContentSize { return NSMakeSize(15, 22); }
- (void)mouseUp:(NSEvent *)e {
    if (!self.isEnabled || !inside(self, e)) return;
    BOOL up = (local(self, e).y > NSMidY(self.bounds)) != self.isFlipped;
    double v = self.doubleValue + (up ? _increment : -_increment);
    if (v > _maxValue) v = _valueWraps ? _minValue : _maxValue;
    if (v < _minValue) v = _valueWraps ? _maxValue : _minValue;
    self.doubleValue = v;
    [self sendAction:self.action to:self.target];
}
- (void)drawRect:(NSRect)r {
    NSRect b = center_rect(self.bounds, fmin(self.bounds.size.width, 15), fmin(self.bounds.size.height, 22));
    mw_fill_round(b, 4, W(0.2));
    NSImage *u = [NSImage imageWithSystemSymbolName:@"chevron.up" accessibilityDescription:nil], *d = [NSImage imageWithSystemSymbolName:@"chevron.down" accessibilityDescription:nil];
    CGFloat h = b.size.height / 2;
    BOOL fl = self.isFlipped;
    mw_draw_image(u, NSMakeRect(b.origin.x, fl ? b.origin.y : b.origin.y + h, b.size.width, h), nil, 1);
    mw_draw_image(d, NSMakeRect(b.origin.x, fl ? b.origin.y + h : b.origin.y, b.size.width, h), nil, 1);
}
@end

@implementation NSPopUpButton
@synthesize autoenablesItems = _autoenablesItems;
+ (Class)cellClass {
    Class custom = objc_getAssociatedObject(self, "mw_cell_class");
    return custom ? custom : [NSPopUpButtonCell class];
}
- (instancetype)initWithFrame:(NSRect)r pullsDown:(BOOL)f {
    if ((self = [super initWithFrame:r])) {
        _pullsDown = f; _autoenablesItems = YES;
        _menu = [[NSMenu alloc] init];
        [_menu _mwSetPopUpButton:self];
        objc_setAssociatedObject(self, "mw_sel", @(-1), 1);
    }
    return self;
}
- (instancetype)initWithFrame:(NSRect)r { return [self initWithFrame:r pullsDown:NO]; }
+ (instancetype)popUpButtonWithMenu:(NSMenu *)m target:(id)t action:(SEL)a { NSPopUpButton *b = [[[self alloc] initWithFrame:NSZeroRect pullsDown:NO] autorelease]; b.menu = m; b.target = t; b.action = a; if (m.numberOfItems) [b selectItemAtIndex:0]; [b sizeToFit]; return b; }
+ (instancetype)pullDownButtonWithTitle:(NSString *)t menu:(NSMenu *)m { NSPopUpButton *b = [[[self alloc] initWithFrame:NSZeroRect pullsDown:YES] autorelease]; b.menu = m; b.title = t; [b sizeToFit]; return b; }
- (void)dealloc { [_menu _mwSetPopUpButton:nil]; [_menu release]; [super dealloc]; }
- (void)setMenu:(NSMenu *)m {
    if (m == _menu) return;
    [_menu _mwSetPopUpButton:nil];
    [m retain]; [_menu release]; _menu = m;
    [_menu _mwSetPopUpButton:self];
    if (m) _autoenablesItems = m.autoenablesItems;
    NSInteger sel = self.indexOfSelectedItem;
    if (!m || !m.numberOfItems) {
        objc_setAssociatedObject(self, "mw_sel", @(-1), 1);
    } else if (!_pullsDown && (sel < 0 || sel >= m.numberOfItems)) {
        [self selectItemAtIndex:0];
    }
    [self invalidateIntrinsicContentSize];
    self.needsDisplay = YES;
}
- (BOOL)autoenablesItems { return _menu ? _menu.autoenablesItems : _autoenablesItems; }
- (void)setAutoenablesItems:(BOOL)f { _autoenablesItems = f; if (_menu) _menu.autoenablesItems = f; }
- (NSInteger)_sel { return [objc_getAssociatedObject(self, "mw_sel") integerValue]; }
- (NSInteger)numberOfItems { return _menu.numberOfItems; }
- (NSInteger)indexOfSelectedItem { return [self _sel]; }
- (NSArray *)itemArray { return _menu.itemArray; }
- (NSArray *)itemTitles { NSMutableArray *a = [NSMutableArray array]; for (NSMenuItem *i in _menu.itemArray) [a addObject:i.title]; return a; }
- (NSMenuItem *)selectedItem { return [self _sel] >= 0 && [self _sel] < _menu.numberOfItems ? [_menu itemAtIndex:[self _sel]] : nil; }
- (NSMenuItem *)lastItem { return [_menu.itemArray lastObject]; }
- (NSString *)titleOfSelectedItem { return self.selectedItem.title; }
- (NSInteger)selectedTag { return self.selectedItem.tag; }
- (void)addItemWithTitle:(NSString *)t { [_menu addItemWithTitle:t action:NULL keyEquivalent:@""]; if ([self _sel] < 0) [self selectItemAtIndex:0]; [self invalidateIntrinsicContentSize]; }
- (void)addItemsWithTitles:(NSArray *)t { for (NSString *s in t) [self addItemWithTitle:s]; }
- (void)insertItemWithTitle:(NSString *)t atIndex:(NSInteger)i { [_menu insertItemWithTitle:t action:NULL keyEquivalent:@"" atIndex:i]; [self invalidateIntrinsicContentSize]; }
- (void)removeItemWithTitle:(NSString *)t {
    NSInteger i = [self indexOfItemWithTitle:t];
    if (i >= 0) [self removeItemAtIndex:i];
}
- (void)removeItemAtIndex:(NSInteger)i {
    if (!_menu || i < 0 || i >= _menu.numberOfItems) return;
    NSInteger sel = self.indexOfSelectedItem;
    [_menu removeItemAtIndex:i];
    if (!_menu.numberOfItems) {
        objc_setAssociatedObject(self, "mw_sel", @(-1), 1);
    } else if (sel == i) {
        [self selectItemAtIndex:(i < _menu.numberOfItems ? i : _menu.numberOfItems - 1)];
    } else if (sel > i) {
        objc_setAssociatedObject(self, "mw_sel", @(sel - 1), 1);
    }
    [self invalidateIntrinsicContentSize];
    self.needsDisplay = YES;
}
- (void)removeAllItems { [_menu removeAllItems]; objc_setAssociatedObject(self, "mw_sel", @(-1), 1); self.needsDisplay = YES; }
- (void)selectItem:(NSMenuItem *)i { [self selectItemAtIndex:[_menu indexOfItem:i]]; }
- (void)selectItemAtIndex:(NSInteger)i {
    objc_setAssociatedObject(self, "mw_sel", @(i), 1);
    for (NSMenuItem *m in _menu.itemArray) m.state = NSControlStateValueOff;
    if (i >= 0 && i < _menu.numberOfItems) [_menu itemAtIndex:i].state = NSControlStateValueOn;
    if (!_pullsDown && i >= 0 && i < _menu.numberOfItems) self.title = [_menu itemAtIndex:i].title;
    self.needsDisplay = YES;
    mw_binding_push(self, @"selectedIndex", @(self.indexOfSelectedItem));
    mw_binding_push(self, @"selectedTag", @(self.selectedTag));
    if (self.selectedItem) mw_binding_push(self, @"selectedValue", self.selectedItem.title);
}
- (void)selectItemWithTitle:(NSString *)t { [self selectItemAtIndex:[_menu indexOfItemWithTitle:t]]; }
- (BOOL)selectItemWithTag:(NSInteger)t { NSInteger i = [_menu indexOfItemWithTag:t]; if (i < 0) return NO; [self selectItemAtIndex:i]; return YES; }
- (NSMenuItem *)itemAtIndex:(NSInteger)i { return [_menu itemAtIndex:i]; }
- (NSMenuItem *)itemWithTitle:(NSString *)t { return [_menu itemWithTitle:t]; }
- (NSString *)itemTitleAtIndex:(NSInteger)i { return [_menu itemAtIndex:i].title; }
- (NSInteger)indexOfItemWithTitle:(NSString *)t { return [_menu indexOfItemWithTitle:t]; }
- (NSInteger)indexOfItemWithTag:(NSInteger)t { return [_menu indexOfItemWithTag:t]; }
- (NSInteger)indexOfItem:(NSMenuItem *)i { return [_menu indexOfItem:i]; }
- (void)synchronizeTitleAndSelectedItem { }
- (void)setNextState { }
- (NSSize)intrinsicContentSize { CGFloat w = text_size(self.title, cfont(self)).width; for (NSMenuItem *i in _menu.itemArray) w = fmax(w, text_size(i.title, cfont(self)).width); return NSMakeSize(ceil(w) + 40, 21); }
/* the menu opens below the button; the chosen item becomes the selection and the button sends its action */
- (void)mouseDown:(NSEvent *)e {
    if (!self.isEnabled || !_menu.numberOfItems) return;
    self.highlighted = YES;
    NSRect b = self.bounds;
    NSPoint at = [self convertPoint:NSMakePoint(b.origin.x, self.isFlipped ? NSMaxY(b) : b.origin.y) toView:nil];
    NSMenuItem *i = mw_popup_choose(_menu, self.window, at);
    self.highlighted = NO;
    if (!i || !i.enabled) return;
    if (!_pullsDown) [self selectItem:i];
    if (i.action) [NSApp sendAction:i.action to:i.target from:i];
    else [self sendAction:self.action to:self.target];
}
- (void)mouseUp:(NSEvent *)e { }
- (void)drawRect:(NSRect)r {
    NSRect b = self.bounds, bezel = NSInsetRect(center_rect(b, b.size.width, fmin(b.size.height, 22)), 1, 0);
    mw_fill_round(bezel, 5, W(self.isHighlighted ? 0.3 : 0.2));
    NSColor *c = self.isEnabled ? [NSColor labelColor] : [NSColor disabledControlTextColor];
    mw_draw_text_in(_pullsDown ? self.title : (self.titleOfSelectedItem ? self.titleOfSelectedItem : @""), NSMakeRect(bezel.origin.x + 8, bezel.origin.y, bezel.size.width - 30, bezel.size.height),
                    cfont(self), c, NSTextAlignmentLeft, NSLineBreakByTruncatingTail, NO, YES);
    NSRect arrow = NSMakeRect(NSMaxX(bezel) - 19, bezel.origin.y + (bezel.size.height - 16) / 2, 16, 16);
    mw_fill_round(arrow, 4, self.isEnabled ? [NSColor controlAccentColor] : W(0.2));
    mw_draw_image([NSImage imageWithSystemSymbolName:_pullsDown ? @"chevron.down" : @"chevron.up.chevron.down" accessibilityDescription:nil], NSInsetRect(arrow, 2, 2), [NSColor whiteColor], 1);
}
@end
@implementation NSColorWell
- (void)dealloc { [_color release]; [super dealloc]; }
- (void)setColor:(NSColor *)c { [_color release]; _color = [c copy]; self.needsDisplay = YES; }
- (void)drawRect:(NSRect)r {
    mw_fill_round(self.bounds, 4, W(0.2));
    mw_fill_round(NSInsetRect(self.bounds, 3, 3), 2, _color ? _color : [NSColor blackColor]);
}
@end
@implementation NSProgressIndicator { NSTimer *_anim; BOOL _animating; }
- (instancetype)initWithFrame:(NSRect)r { if ((self = [super initWithFrame:r])) { _maxValue = 100; _indeterminate = YES; _usesThreadedAnimation = YES; } return self; }
- (void)dealloc { [_anim invalidate]; [super dealloc]; }
SET_VAL(DoubleValue, _doubleValue, double)
SET_VAL(MinValue, _minValue, double)
SET_VAL(MaxValue, _maxValue, double)
SET_VAL(Indeterminate, _indeterminate, BOOL)
SET_VAL(Style, _style, NSProgressIndicatorStyle)
/* animation: redraws ~30 times a second while it runs (the timer holds the view until it stops) */
- (void)startAnimation:(id)s {
    if (_animating) return;
    _animating = YES;
    _anim = [NSTimer timerWithTimeInterval:1.0 / 30 repeats:YES block:^(NSTimer *t) { if (self.window.isVisible && !self.isHiddenOrHasHiddenAncestor) self.needsDisplay = YES; }];
    [[NSRunLoop mainRunLoop] addTimer:_anim forMode:NSRunLoopCommonModes];
    self.needsDisplay = YES;
}
- (void)stopAnimation:(id)s { _animating = NO; [_anim invalidate]; _anim = nil; self.needsDisplay = YES; }
- (void)viewDidMoveToWindow { if (!self.window) [self stopAnimation:nil]; }
- (void)incrementBy:(double)d { self.doubleValue = _doubleValue + d; }
- (void)sizeToFit { [self setFrameSize:[self intrinsicContentSize]]; }
- (NSSize)intrinsicContentSize {
    if (_style == NSProgressIndicatorStyleSpinning) return _controlSize == NSControlSizeSmall ? NSMakeSize(16, 16) : _controlSize == NSControlSizeMini ? NSMakeSize(10, 10) : NSMakeSize(32, 32);
    return NSMakeSize(-1, _controlSize == NSControlSizeSmall ? 12 : 20);
}
- (void)drawRect:(NSRect)r {
    NSRect b = self.bounds;
    double now = CACurrentMediaTime();
    if (_style == NSProgressIndicatorStyleSpinning) {
        if (!_animating && !_displayedWhenStopped) return;
        CGFloat rad = fmin(b.size.width, b.size.height) / 2 - 0.5;
        int step = (int)(now * 12) % 12;
        NSBezierPath *p = [NSBezierPath bezierPath];
        p.lineWidth = fmax(1, rad * 0.2); p.lineCapStyle = NSLineCapStyleRound;
        for (int i = 0; i < 12; i++) {
            CGFloat a = M_PI / 2 - i * M_PI / 6;
            [p removeAllPoints];
            [p moveToPoint:NSMakePoint(NSMidX(b) + cos(a) * rad * 0.5, NSMidY(b) + sin(a) * rad * 0.5)];
            [p lineToPoint:NSMakePoint(NSMidX(b) + cos(a) * (rad - p.lineWidth / 2), NSMidY(b) + sin(a) * (rad - p.lineWidth / 2))];
            [W(0.2 + 0.7 * (double)((i - step + 12) % 12 == 0 ? 1 : 1 - ((i - step + 12) % 12) / 12.0)) setStroke];
            [p stroke];
        }
        return;
    }
    CGFloat h = fmin(b.size.height, 6);
    NSRect track = center_rect(b, b.size.width, h);
    mw_fill_round(track, h / 2, W(0.15));
    if (_indeterminate) {
        if (!_animating) return;
        CGFloat w = track.size.width * 0.3, x = track.origin.x + fmod(now * 0.6, 1.3) * track.size.width - w;
        NSRect seg = NSIntersectionRect(NSMakeRect(x, track.origin.y, w, h), track);
        if (seg.size.width > 0) mw_fill_round(seg, h / 2, [NSColor controlAccentColor]);
        return;
    }
    double range = _maxValue - _minValue, t = range > 0 ? fmax(0, fmin(1, (_doubleValue - _minValue) / range)) : 0;
    if (t > 0) mw_fill_round(NSMakeRect(track.origin.x, track.origin.y, fmax(h, track.size.width * t), h), h / 2, [NSColor controlAccentColor]);
}
@end
@implementation NSImageView
+ (instancetype)imageViewWithImage:(NSImage *)i { NSImageView *v = [[[self alloc] initWithFrame:NSMakeRect(0, 0, i.size.width, i.size.height)] autorelease]; v.image = i; return v; }
- (void)dealloc { [_image release]; [_contentTintColor release]; [super dealloc]; }
SET_OBJ(Image, _image, NSImage *)
SET_OBJ(ContentTintColor, _contentTintColor, NSColor *)
SET_VAL(ImageScaling, _imageScaling, NSImageScaling)
- (NSSize)intrinsicContentSize { return _image ? _image.size : NSMakeSize(-1, -1); }
- (void)mouseDown:(NSEvent *)e { if (self.action) [super mouseDown:e]; else [self.nextResponder mouseDown:e]; }
- (void)mouseDragged:(NSEvent *)e { if (self.action) [super mouseDragged:e]; else [self.nextResponder mouseDragged:e]; }
- (void)mouseUp:(NSEvent *)e { if (self.action) [super mouseUp:e]; else [self.nextResponder mouseUp:e]; }
- (void)drawRect:(NSRect)r {
    if (!_image) return;
    NSRect b = self.bounds;
    NSSize s = _image.size;
    if (s.width <= 0 || s.height <= 0) s = b.size;
    CGFloat k = fmin(b.size.width / s.width, b.size.height / s.height);
    if (_imageScaling == NSImageScaleAxesIndependently) s = b.size;
    else if (_imageScaling == NSImageScaleProportionallyUpOrDown || (_imageScaling == NSImageScaleProportionallyDown && k < 1)) s = NSMakeSize(s.width * k, s.height * k);
    mw_draw_image(_image, center_rect(b, s.width, s.height), _contentTintColor, self.isEnabled ? 1 : 0.5);
}
@end
@implementation NSBox
- (instancetype)initWithFrame:(NSRect)r { if ((self = [super initWithFrame:r])) { _borderWidth = 1; NSView *c = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, r.size.width, r.size.height)]; c.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable; self.contentView = c; [c release]; } return self; }
- (void)dealloc { [_title release]; [_fillColor release]; [_borderColor release]; [_contentView release]; [super dealloc]; }
- (void)setContentView:(NSView *)v { [_contentView removeFromSuperview]; [v retain]; [_contentView release]; _contentView = v; if (v) [self addSubview:v]; }
SET_OBJ(FillColor, _fillColor, NSColor *)
SET_OBJ(BorderColor, _borderColor, NSColor *)
SET_VAL(BoxType, _boxType, NSBoxType)
SET_VAL(BorderWidth, _borderWidth, CGFloat)
SET_VAL(CornerRadius, _cornerRadius, CGFloat)
SET_VAL(Transparent, _transparent, BOOL)
- (NSSize)intrinsicContentSize { return _boxType == NSBoxSeparator ? NSMakeSize(-1, 1) : NSMakeSize(-1, -1); }
- (void)drawRect:(NSRect)r {
    if (_transparent) return;
    NSRect b = self.bounds;
    if (_boxType == NSBoxSeparator) {
        NSRect line = b.size.width >= b.size.height ? NSMakeRect(b.origin.x, NSMidY(b) - 0.5, b.size.width, 1) : NSMakeRect(NSMidX(b) - 0.5, b.origin.y, 1, b.size.height);
        mw_fill_round(line, 0, [NSColor separatorColor]);
    } else if (_boxType == NSBoxCustom) {
        if (_fillColor) mw_fill_round(b, _cornerRadius, _fillColor);
        mw_stroke_round(b, _cornerRadius, _borderWidth, _borderColor ? _borderColor : W(0.1));
    } else { mw_fill_round(b, 5, W(0.04)); mw_stroke_round(b, 5, 1, W(0.1)); }
}
@end
@implementation NSVisualEffectView
- (void)dealloc { [_maskImage release]; [super dealloc]; }
/* no blur behind windows: a translucent dark material */
- (void)drawRect:(NSRect)r { mw_fill_round(self.bounds, self.layer ? self.layer.cornerRadius : 0, [NSColor colorWithWhite:0.14 alpha:0.94]); }
@end
