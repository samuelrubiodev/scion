/* controls_compat.m — AppKit compatibility for NSPopUpButton / NSPopUpButtonCell,
 * NSMenu target resolution, and NSSegmentedControl / NSSegmentedCell.
 * Guest Objective-C MRC (-fno-objc-arc). Clean-room implementation. */
#import "internal.h"
#include <stdlib.h>
#include <string.h>

extern NSString *const NSNoSelectionPlaceholderBindingOption;

static void mw_ctrl_swizzle(Class cls, SEL orig, SEL repl) {
    Method ma = class_getInstanceMethod(cls, orig);
    Method mb = class_getInstanceMethod(cls, repl);
    if (!ma || !mb) return;
    if (class_addMethod(cls, orig, method_getImplementation(mb), method_getTypeEncoding(mb))) {
        class_replaceMethod(cls, repl, method_getImplementation(ma), method_getTypeEncoding(ma));
    } else {
        method_exchangeImplementations(ma, mb);
    }
}

static void mw_ctrl_swizzle_class(Class cls, SEL orig, SEL repl) {
    Class meta = object_getClass(cls);
    mw_ctrl_swizzle(meta, orig, repl);
}

/* ======================================================================= NSApplication targetForAction:to:from: */
static id mw_target_in_window(NSWindow *w, SEL a) {
    if (!w) return nil;
    for (NSResponder *r = w.firstResponder; r; r = r.nextResponder) {
        if ([r respondsToSelector:a]) return r;
    }
    if ([w respondsToSelector:a]) return w;
    if ([(id)w.delegate respondsToSelector:a]) return w.delegate;
    if ([w.windowController respondsToSelector:a]) return w.windowController;
    id doc = w.windowController.document;
    if ([doc respondsToSelector:a]) return doc;
    return nil;
}

@implementation NSApplication (MWControlsCompat)
- (id)_mwCtrlTargetForAction:(SEL)a to:(id)t from:(id)s {
    if (!a) return nil;
    if (t) return [t respondsToSelector:a] ? t : nil;
    NSWindow *k = [self keyWindow];
    id r = mw_target_in_window(k, a);
    if (r) return r;
    NSWindow *m = [self mainWindow];
    if (m && m != k) {
        r = mw_target_in_window(m, a);
        if (r) return r;
    }
    return [self _mwCtrlTargetForAction:a to:t from:s];
}
@end

/* ======================================================================= NSControl cellClass */
@implementation NSControl (MWControlsCellCompat)
+ (Class)_mwCtrlCellClass {
    Class custom = objc_getAssociatedObject(self, "mw_cell_class");
    if (custom) return custom;
    if ([self isSubclassOfClass:[NSPopUpButton class]]) return [NSPopUpButtonCell class];
    if ([self isSubclassOfClass:[NSSegmentedControl class]]) return [NSSegmentedCell class];
    return [self _mwCtrlCellClass];
}
@end

/* ======================================================================= NSPopUpButton & NSPopUpButtonCell */
@implementation NSPopUpButton (MWControlsCompat)
- (instancetype)_mwCtrlPopUpInitWithFrame:(NSRect)r pullsDown:(BOOL)f {
    self = [self _mwCtrlPopUpInitWithFrame:r pullsDown:f];
    if (self && self.menu) [self.menu _mwSetPopUpButton:self];
    return self;
}
- (void)_mwCtrlPopUpDealloc {
    [self.menu _mwSetPopUpButton:nil];
    [self _mwCtrlPopUpDealloc];
}
- (void)_mwCtrlPopUpSetMenu:(NSMenu *)m {
    NSMenu *old = self.menu;
    if (m == old) return;
    [old _mwSetPopUpButton:nil];
    [self _mwCtrlPopUpSetMenu:m];
    [m _mwSetPopUpButton:self];
    if (m) [self _mwCtrlPopUpSetAutoenablesItems:m.autoenablesItems];
    NSInteger sel = self.indexOfSelectedItem;
    if (!m || !m.numberOfItems) {
        objc_setAssociatedObject(self, "mw_sel", @(-1), 1);
    } else if (!self.pullsDown && (sel < 0 || sel >= m.numberOfItems)) {
        [self selectItemAtIndex:0];
    }
    [self invalidateIntrinsicContentSize];
    self.needsDisplay = YES;
}
- (BOOL)_mwCtrlPopUpAutoenablesItems {
    NSMenu *m = self.menu;
    return m ? m.autoenablesItems : [self _mwCtrlPopUpAutoenablesItems];
}
- (void)_mwCtrlPopUpSetAutoenablesItems:(BOOL)f {
    [self _mwCtrlPopUpSetAutoenablesItems:f];
    if (self.menu) self.menu.autoenablesItems = f;
}
- (void)_mwCtrlPopUpRemoveItemAtIndex:(NSInteger)i {
    NSMenu *m = self.menu;
    if (!m || i < 0 || i >= m.numberOfItems) return;
    NSInteger sel = self.indexOfSelectedItem;
    [m removeItemAtIndex:i];
    if (!m.numberOfItems) {
        objc_setAssociatedObject(self, "mw_sel", @(-1), 1);
    } else if (sel == i) {
        [self selectItemAtIndex:(i < m.numberOfItems ? i : m.numberOfItems - 1)];
    } else if (sel > i) {
        objc_setAssociatedObject(self, "mw_sel", @(sel - 1), 1);
    }
    [self invalidateIntrinsicContentSize];
    self.needsDisplay = YES;
}
- (void)_mwCtrlPopUpRemoveItemWithTitle:(NSString *)t {
    NSInteger i = [self indexOfItemWithTitle:t];
    if (i >= 0) [self removeItemAtIndex:i];
}
- (void)_mwCtrlPopUpMouseDown:(NSEvent *)e {
    NSMenu *m = self.menu;
    if (!self.isEnabled || !m.numberOfItems) return;
    self.highlighted = YES;
    NSRect b = self.bounds;
    NSPoint at = [self convertPoint:NSMakePoint(b.origin.x, self.isFlipped ? NSMaxY(b) : b.origin.y) toView:nil];
    NSMenuItem *i = mw_popup_choose(m, self.window, at);
    self.highlighted = NO;
    if (!i || !i.enabled) return;
    if (!self.pullsDown) [self selectItem:i];
    if (i.action) [NSApp sendAction:i.action to:i.target from:i];
    else [self sendAction:self.action to:self.target];
}
@end

static NSPopUpButton *mw_pb_view(NSPopUpButtonCell *c) {
    NSView *v = c.controlView;
    return [v isKindOfClass:[NSPopUpButton class]] ? (NSPopUpButton *)v : nil;
}

@implementation NSPopUpButtonCell (MWControlsCompat)
- (NSMenu *)_mwCtrlCellMenu { NSPopUpButton *b = mw_pb_view(self); return b ? b.menu : [self _mwCtrlCellMenu]; }
- (void)_mwCtrlCellSetMenu:(NSMenu *)m { NSPopUpButton *b = mw_pb_view(self); if (b) b.menu = m; else [self _mwCtrlCellSetMenu:m]; }
- (BOOL)_mwCtrlCellAutoenables { NSPopUpButton *b = mw_pb_view(self); return b ? b.autoenablesItems : [self _mwCtrlCellAutoenables]; }
- (void)_mwCtrlCellSetAutoenables:(BOOL)f { [self _mwCtrlCellSetAutoenables:f]; NSPopUpButton *b = mw_pb_view(self); if (b) b.autoenablesItems = f; }
- (BOOL)_mwCtrlCellPullsDown { NSPopUpButton *b = mw_pb_view(self); return b ? b.pullsDown : [self _mwCtrlCellPullsDown]; }
- (void)_mwCtrlCellSetPullsDown:(BOOL)f { [self _mwCtrlCellSetPullsDown:f]; NSPopUpButton *b = mw_pb_view(self); if (b) b.pullsDown = f; }
- (NSInteger)numberOfItems { NSPopUpButton *b = mw_pb_view(self); return b ? b.numberOfItems : self.menu.numberOfItems; }
- (NSArray *)itemArray { NSPopUpButton *b = mw_pb_view(self); return b ? b.itemArray : self.menu.itemArray; }
- (NSMenuItem *)selectedItem { NSPopUpButton *b = mw_pb_view(self); return b ? b.selectedItem : nil; }
- (NSInteger)indexOfSelectedItem { NSPopUpButton *b = mw_pb_view(self); return b ? b.indexOfSelectedItem : -1; }
- (NSString *)titleOfSelectedItem { NSPopUpButton *b = mw_pb_view(self); return b ? b.titleOfSelectedItem : nil; }
- (NSMenuItem *)itemAtIndex:(NSInteger)i { NSPopUpButton *b = mw_pb_view(self); return b ? [b itemAtIndex:i] : [self.menu itemAtIndex:i]; }
- (void)selectItem:(NSMenuItem *)i { NSPopUpButton *b = mw_pb_view(self); if (b) [b selectItem:i]; }
- (void)selectItemAtIndex:(NSInteger)i { NSPopUpButton *b = mw_pb_view(self); if (b) [b selectItemAtIndex:i]; }
- (void)selectItemWithTitle:(NSString *)t { NSPopUpButton *b = mw_pb_view(self); if (b) [b selectItemWithTitle:t]; }
- (BOOL)selectItemWithTag:(NSInteger)t { NSPopUpButton *b = mw_pb_view(self); return b ? [b selectItemWithTag:t] : NO; }
@end

/* ======================================================================= NSSegmentedControl & NSSegmentedCell */
@interface NSSegmentedControl (MWPrivateWidths)
- (void)_mwWidths:(CGFloat *)out;
- (NSInteger)_mwSegmentAt:(NSPoint)p;
@end

static NSColor *mw_seg_w(CGFloat a) { return [NSColor colorWithWhite:1.0 alpha:a]; }
static NSFont *mw_seg_font(NSControl *c) {
    return c.font ? c.font : [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:c.controlSize]];
}
static NSRect mw_seg_center(NSRect b, CGFloat w, CGFloat h) {
    return NSMakeRect(b.origin.x + (b.size.width - w) / 2.0, b.origin.y + (b.size.height - h) / 2.0, w, h);
}

static void mw_draw_seg_image(NSImage *img, NSRect dst, NSColor *tint) {
    if (!img || dst.size.width <= 0 || dst.size.height <= 0) return;
    BOOL isHandlerTemplate = img.isTemplate && ![img _mwSymbol]
        && [img respondsToSelector:@selector(_mwBitmap)] && ![(id)img _mwBitmap]
        && [img respondsToSelector:@selector(_mwDrawHandlerIn:)] && img.isValid
        && img.size.width > 0 && img.size.height > 0;
    if (isHandlerTemplate) {
        CGFloat sc = mw_scale0();
        size_t pw = (size_t)fmax(1.0, ceil(img.size.width * sc));
        size_t ph = (size_t)fmax(1.0, ceil(img.size.height * sc));
        NSBitmapImageRep *bm = [[[NSBitmapImageRep alloc] _mwInitWidth:pw height:ph] autorelease];
        bm.size = img.size;
        NSGraphicsContext *g = [NSGraphicsContext graphicsContextWithBitmapImageRep:bm];
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:g];
        [(id)img _mwDrawHandlerIn:NSMakeRect(0, 0, img.size.width, img.size.height)];
        [NSGraphicsContext restoreGraphicsState];
        NSImage *tmp = [[[NSImage alloc] initWithSize:img.size] autorelease];
        [tmp addRepresentation:bm];
        tmp.template = YES;
        mw_draw_image(tmp, dst, tint, 1.0);
        return;
    }
    mw_draw_image(img, dst, tint, 1.0);
}

static void mw_seg_set_selected_ivar(NSSegmentedControl *c, NSInteger s) {
    static Ivar selIvar;
    if (!selIvar) selIvar = class_getInstanceVariable([NSSegmentedControl class], "_selectedSegment");
    if (selIvar) *(NSInteger *)((uint8_t *)c + ivar_getOffset(selIvar)) = s;
}

static NSInteger mw_seg_get_assoc_int(id obj, const void *key, NSInteger def) {
    NSNumber *n = objc_getAssociatedObject(obj, key);
    return n ? [n integerValue] : def;
}
static void mw_seg_set_assoc_int(id obj, const void *key, NSInteger val) {
    objc_setAssociatedObject(obj, key, @(val), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static NSMutableDictionary *mw_seg_dict(id obj, const void *key, BOOL create) {
    NSMutableDictionary *d = objc_getAssociatedObject(obj, key);
    if (!d && create) {
        d = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(obj, key, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return d;
}

static const char kSegDownKey = 0;
static const char kSegPressedKey = 0;
static const char kSegTipsKey = 0;
static const char kSegMenusKey = 0;

@implementation NSSegmentedControl (MWControlsCompat)
- (void)_mwCtrlSegSetSelectedSegment:(NSInteger)s {
    if (s < 0 || s >= self.segmentCount) s = -1;
    [self _mwCtrlSegSetSelectedSegment:s];
}
- (NSInteger)selectedTag {
    NSInteger s = self.selectedSegment;
    return (s >= 0 && s < self.segmentCount) ? [self tagForSegment:s] : 0;
}
- (void)setIntegerValue:(NSInteger)v { self.selectedSegment = v; }
- (int)intValue { return (int)self.selectedSegment; }
- (void)setIntValue:(int)v { self.selectedSegment = v; }
- (id)objectValue { return @(self.selectedSegment); }
- (void)setObjectValue:(id)o { self.selectedSegment = [o respondsToSelector:@selector(integerValue)] ? [o integerValue] : -1; }
- (void)_mwCtrlSegSetToolTip:(NSString *)t forSegment:(NSInteger)s {
    if (s < 0 || s >= self.segmentCount) return;
    NSMutableDictionary *d = mw_seg_dict(self, &kSegTipsKey, t != nil);
    if (t) d[@(s)] = [[t copy] autorelease];
    else [d removeObjectForKey:@(s)];
}
- (NSString *)toolTipForSegment:(NSInteger)s {
    if (s < 0 || s >= self.segmentCount) return nil;
    return mw_seg_dict(self, &kSegTipsKey, NO)[@(s)];
}
- (void)_mwCtrlSegSetMenu:(NSMenu *)m forSegment:(NSInteger)s {
    if (s < 0 || s >= self.segmentCount) return;
    NSMutableDictionary *d = mw_seg_dict(self, &kSegMenusKey, m != nil);
    if (m) d[@(s)] = m;
    else [d removeObjectForKey:@(s)];
}
- (NSMenu *)menuForSegment:(NSInteger)s {
    if (s < 0 || s >= self.segmentCount) return nil;
    return mw_seg_dict(self, &kSegMenusKey, NO)[@(s)];
}
- (NSInteger)_mwCtrlSegAt:(NSPoint)p {
    NSInteger n = self.segmentCount;
    if (n <= 0 || !NSMouseInRect(p, self.bounds, self.isFlipped)) return -1;
    CGFloat w[n];
    [self _mwWidths:w];
    CGFloat x = self.bounds.origin.x + 1.0;
    for (NSInteger i = 0; i < n; i++) {
        BOOL last = (i == n - 1);
        if (p.x >= x && (p.x < x + w[i] || (last && p.x <= NSMaxX(self.bounds)))) return i;
        x += w[i];
    }
    return -1;
}
- (void)_mwCtrlSegMouseDown:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    NSInteger s = [self _mwSegmentAt:p];
    NSInteger down = (self.isEnabled && [self isEnabledForSegment:s]) ? s : -1;
    mw_seg_set_assoc_int(self, &kSegDownKey, down);
    mw_seg_set_assoc_int(self, &kSegPressedKey, down);
    self.needsDisplay = YES;
}
- (void)_mwCtrlSegMouseDragged:(NSEvent *)e {
    NSInteger down = mw_seg_get_assoc_int(self, &kSegDownKey, -1);
    if (down < 0) return;
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    NSInteger s = [self _mwSegmentAt:p];
    NSInteger next = (s == down) ? down : -1;
    if (next != mw_seg_get_assoc_int(self, &kSegPressedKey, -1)) {
        mw_seg_set_assoc_int(self, &kSegPressedKey, next);
        self.needsDisplay = YES;
    }
}
- (void)_mwCtrlSegMouseUp:(NSEvent *)e {
    NSPoint pt = [self convertPoint:e.locationInWindow fromView:nil];
    NSInteger s = [self _mwSegmentAt:pt];
    NSInteger down = mw_seg_get_assoc_int(self, &kSegDownKey, -1);
    mw_seg_set_assoc_int(self, &kSegDownKey, -1);
    mw_seg_set_assoc_int(self, &kSegPressedKey, -1);
    self.needsDisplay = YES;
    if (s < 0 || s != down || !self.isEnabled || ![self isEnabledForSegment:s]) return;

    NSInteger before = self.selectedSegment;
    NSSegmentSwitchTracking mode = self.trackingMode;
    if (mode == NSSegmentSwitchTrackingSelectAny) {
        BOOL nextSel = ![self isSelectedForSegment:s];
        [self setSelected:nextSel forSegment:s];
        mw_seg_set_selected_ivar(self, s);
        self.needsDisplay = YES;
    } else {
        self.selectedSegment = s;
    }

    if (mode != NSSegmentSwitchTrackingMomentary && self.selectedSegment != before) {
        mw_binding_push(self, @"selectedIndex", @(self.selectedSegment));
        if (self.selectedSegment >= 0) mw_binding_push(self, @"selectedTag", @(self.selectedTag));
    }

    [self sendAction:self.action to:self.target];

    if (mode == NSSegmentSwitchTrackingMomentary) {
        [self setSelected:NO forSegment:s];
        self.selectedSegment = -1;
        self.needsDisplay = YES;
    }
}
- (void)_mwCtrlSegDrawRect:(NSRect)r {
    NSInteger n = self.segmentCount;
    NSRect b = self.bounds;
    CGFloat h = fmin(b.size.height, [self intrinsicContentSize].height);
    CGFloat w[n > 0 ? n : 1];
    NSRect track = mw_seg_center(b, b.size.width, h);
    mw_fill_round(track, 6, mw_seg_w(0.1));
    [self _mwWidths:w];
    NSFont *f = mw_seg_font(self);
    NSInteger pressed = mw_seg_get_assoc_int(self, &kSegPressedKey, -1);
    CGFloat x = track.origin.x + 1.0;
    for (NSInteger i = 0; i < n; i++) {
        NSRect seg = NSMakeRect(x, track.origin.y, w[i], h);
        BOOL sel = [self isSelectedForSegment:i];
        BOOL en = self.isEnabled && [self isEnabledForSegment:i];
        if (sel) {
            NSColor *bezel = self.selectedSegmentBezelColor ? self.selectedSegmentBezelColor : mw_seg_w(0.32);
            mw_fill_round(NSInsetRect(seg, 1, 2), 5, en ? bezel : mw_seg_w(0.15));
        }
        if (pressed == i) mw_fill_round(NSInsetRect(seg, 1, 2), 5, mw_seg_w(0.12));
        if (i > 0 && !sel && ![self isSelectedForSegment:i - 1]) {
            mw_fill_round(NSMakeRect(x - 0.5, seg.origin.y + h * 0.25, 1, h * 0.5), 0, mw_seg_w(0.15));
        }
        NSColor *c = en ? [NSColor labelColor] : [NSColor tertiaryLabelColor];
        NSImage *img = [self imageForSegment:i];
        if (img) {
            NSSize isz = img.size;
            CGFloat maxW = fmax(1.0, seg.size.width - 6.0), maxH = fmax(1.0, h - 4.0);
            CGFloat iw = isz.width > 0 ? isz.width : fmin(16.0, maxW);
            CGFloat ih = isz.height > 0 ? isz.height : fmin(16.0, maxH);
            CGFloat scale = fmin(1.0, fmin(maxW / iw, maxH / ih));
            mw_draw_seg_image(img, mw_seg_center(seg, iw * scale, ih * scale), c);
        } else {
            NSString *lbl = [self labelForSegment:i];
            mw_draw_text_in(lbl ? lbl : @"", NSInsetRect(seg, 4, 0), f, c, NSTextAlignmentCenter, NSLineBreakByTruncatingTail, NO, YES);
        }
        x += w[i];
    }
}
@end

static NSSegmentedControl *mw_seg_view(NSSegmentedCell *c) {
    NSView *v = c.controlView;
    return [v isKindOfClass:[NSSegmentedControl class]] ? (NSSegmentedControl *)v : nil;
}

static const char kCellSegCountKey = 0;
static const char kCellSelSegKey = 0;
static const char kCellTrackKey = 0;

@implementation NSSegmentedCell (MWControlsCompat)
- (NSInteger)segmentCount { NSSegmentedControl *v = mw_seg_view(self); return v ? v.segmentCount : mw_seg_get_assoc_int(self, &kCellSegCountKey, 0); }
- (void)setSegmentCount:(NSInteger)n { mw_seg_set_assoc_int(self, &kCellSegCountKey, n); NSSegmentedControl *v = mw_seg_view(self); if (v) v.segmentCount = n; }
- (NSInteger)selectedSegment { NSSegmentedControl *v = mw_seg_view(self); return v ? v.selectedSegment : mw_seg_get_assoc_int(self, &kCellSelSegKey, -1); }
- (void)setSelectedSegment:(NSInteger)s { mw_seg_set_assoc_int(self, &kCellSelSegKey, s); NSSegmentedControl *v = mw_seg_view(self); if (v) v.selectedSegment = s; }
- (NSSegmentSwitchTracking)trackingMode { NSSegmentedControl *v = mw_seg_view(self); return v ? v.trackingMode : (NSSegmentSwitchTracking)mw_seg_get_assoc_int(self, &kCellTrackKey, 0); }
- (void)setTrackingMode:(NSSegmentSwitchTracking)m { mw_seg_set_assoc_int(self, &kCellTrackKey, (NSInteger)m); NSSegmentedControl *v = mw_seg_view(self); if (v) v.trackingMode = m; }
- (void)setSelected:(BOOL)f forSegment:(NSInteger)s { NSSegmentedControl *v = mw_seg_view(self); if (v) [v setSelected:f forSegment:s]; }
- (BOOL)isSelectedForSegment:(NSInteger)s { NSSegmentedControl *v = mw_seg_view(self); return v ? [v isSelectedForSegment:s] : (s == self.selectedSegment); }
- (void)setEnabled:(BOOL)e forSegment:(NSInteger)s { NSSegmentedControl *v = mw_seg_view(self); if (v) [v setEnabled:e forSegment:s]; }
- (BOOL)isEnabledForSegment:(NSInteger)s { NSSegmentedControl *v = mw_seg_view(self); return v ? [v isEnabledForSegment:s] : YES; }
- (void)setLabel:(NSString *)l forSegment:(NSInteger)s { NSSegmentedControl *v = mw_seg_view(self); if (v) [v setLabel:l forSegment:s]; }
- (NSString *)labelForSegment:(NSInteger)s { NSSegmentedControl *v = mw_seg_view(self); return v ? [v labelForSegment:s] : nil; }
- (void)setImage:(NSImage *)i forSegment:(NSInteger)s { NSSegmentedControl *v = mw_seg_view(self); if (v) [v setImage:i forSegment:s]; }
- (NSImage *)imageForSegment:(NSInteger)s { NSSegmentedControl *v = mw_seg_view(self); return v ? [v imageForSegment:s] : nil; }
- (void)setWidth:(CGFloat)w forSegment:(NSInteger)s { NSSegmentedControl *v = mw_seg_view(self); if (v) [v setWidth:w forSegment:s]; }
- (CGFloat)widthForSegment:(NSInteger)s { NSSegmentedControl *v = mw_seg_view(self); return v ? [v widthForSegment:s] : 0; }
- (void)setTag:(NSInteger)t forSegment:(NSInteger)s { NSSegmentedControl *v = mw_seg_view(self); if (v) [v setTag:t forSegment:s]; }
- (NSInteger)tagForSegment:(NSInteger)s { NSSegmentedControl *v = mw_seg_view(self); return v ? [v tagForSegment:s] : 0; }
- (BOOL)selectSegmentWithTag:(NSInteger)t { NSSegmentedControl *v = mw_seg_view(self); return v ? [v selectSegmentWithTag:t] : NO; }
- (void)setToolTip:(NSString *)t forSegment:(NSInteger)s { NSSegmentedControl *v = mw_seg_view(self); if (v) [v setToolTip:t forSegment:s]; }
- (NSString *)toolTipForSegment:(NSInteger)s { NSSegmentedControl *v = mw_seg_view(self); return v ? [v toolTipForSegment:s] : nil; }
- (void)setMenu:(NSMenu *)m forSegment:(NSInteger)s { NSSegmentedControl *v = mw_seg_view(self); if (v) [v setMenu:m forSegment:s]; }
- (NSMenu *)menuForSegment:(NSInteger)s { NSSegmentedControl *v = mw_seg_view(self); return v ? [v menuForSegment:s] : nil; }
@end

/* ======================================================================= _MWBinding segmented selectedIndex/selectedTag */
@interface _MWCtrlBindingLayout : NSObject {
@public
    id target;
    NSString *binding, *keyPath;
    id observed;
    NSDictionary *options;
    BOOL applying;
}
@end

static void (*g_prev_ctrl_binding_apply)(id, SEL);
static void mw_ctrl_binding_apply(id self, SEL _cmd) {
    _MWCtrlBindingLayout *bi = (_MWCtrlBindingLayout *)self;
    if (bi->applying || !bi->target || !bi->observed) return;
    if ([bi->target isKindOfClass:[NSSegmentedControl class]] &&
        ([bi->binding isEqualToString:@"selectedIndex"] || [bi->binding isEqualToString:@"selectedTag"])) {
        bi->applying = YES;
        [[bi retain] autorelease];
        @try {
            id v = [bi->observed valueForKeyPath:bi->keyPath];
            NSValueTransformer *t = bi->options[NSValueTransformerBindingOption];
            if (!t && bi->options[NSValueTransformerNameBindingOption]) {
                t = [NSValueTransformer valueTransformerForName:bi->options[NSValueTransformerNameBindingOption]];
            }
            if (t) v = [t transformedValue:v];
            if (!v && bi->options[NSNullPlaceholderBindingOption]) v = bi->options[NSNullPlaceholderBindingOption];
            if (!v && bi->options[NSNoSelectionPlaceholderBindingOption]) v = bi->options[NSNoSelectionPlaceholderBindingOption];
            NSSegmentedControl *sc = (NSSegmentedControl *)bi->target;
            if ([bi->binding isEqualToString:@"selectedTag"]) {
                if (v && v != [NSNull null]) [sc selectSegmentWithTag:[v integerValue]];
                else [sc setSelectedSegment:-1];
            } else {
                [sc setSelectedSegment:(v && v != [NSNull null]) ? [v integerValue] : -1];
            }
        } @catch (NSException *e) {
        } @finally {
            bi->applying = NO;
        }
        return;
    }
    if (g_prev_ctrl_binding_apply) g_prev_ctrl_binding_apply(self, _cmd);
}

/* ======================================================================= Bootstrap (+load) */
@interface _MWControlsCompatBootstrap : NSObject @end
@implementation _MWControlsCompatBootstrap
+ (void)load {
    mw_ctrl_swizzle([NSApplication class], @selector(targetForAction:to:from:), @selector(_mwCtrlTargetForAction:to:from:));
    mw_ctrl_swizzle_class([NSControl class], @selector(cellClass), @selector(_mwCtrlCellClass));

    mw_ctrl_swizzle([NSPopUpButton class], @selector(initWithFrame:pullsDown:), @selector(_mwCtrlPopUpInitWithFrame:pullsDown:));
    mw_ctrl_swizzle([NSPopUpButton class], @selector(dealloc), @selector(_mwCtrlPopUpDealloc));
    mw_ctrl_swizzle([NSPopUpButton class], @selector(setMenu:), @selector(_mwCtrlPopUpSetMenu:));
    mw_ctrl_swizzle([NSPopUpButton class], @selector(autoenablesItems), @selector(_mwCtrlPopUpAutoenablesItems));
    mw_ctrl_swizzle([NSPopUpButton class], @selector(setAutoenablesItems:), @selector(_mwCtrlPopUpSetAutoenablesItems:));
    mw_ctrl_swizzle([NSPopUpButton class], @selector(removeItemAtIndex:), @selector(_mwCtrlPopUpRemoveItemAtIndex:));
    mw_ctrl_swizzle([NSPopUpButton class], @selector(removeItemWithTitle:), @selector(_mwCtrlPopUpRemoveItemWithTitle:));
    mw_ctrl_swizzle([NSPopUpButton class], @selector(mouseDown:), @selector(_mwCtrlPopUpMouseDown:));

    mw_ctrl_swizzle([NSPopUpButtonCell class], @selector(menu), @selector(_mwCtrlCellMenu));
    mw_ctrl_swizzle([NSPopUpButtonCell class], @selector(setMenu:), @selector(_mwCtrlCellSetMenu:));
    mw_ctrl_swizzle([NSPopUpButtonCell class], @selector(autoenablesItems), @selector(_mwCtrlCellAutoenables));
    mw_ctrl_swizzle([NSPopUpButtonCell class], @selector(setAutoenablesItems:), @selector(_mwCtrlCellSetAutoenables:));
    mw_ctrl_swizzle([NSPopUpButtonCell class], @selector(pullsDown), @selector(_mwCtrlCellPullsDown));
    mw_ctrl_swizzle([NSPopUpButtonCell class], @selector(setPullsDown:), @selector(_mwCtrlCellSetPullsDown:));

    mw_ctrl_swizzle([NSSegmentedControl class], @selector(setSelectedSegment:), @selector(_mwCtrlSegSetSelectedSegment:));
    mw_ctrl_swizzle([NSSegmentedControl class], @selector(setToolTip:forSegment:), @selector(_mwCtrlSegSetToolTip:forSegment:));
    mw_ctrl_swizzle([NSSegmentedControl class], @selector(setMenu:forSegment:), @selector(_mwCtrlSegSetMenu:forSegment:));
    mw_ctrl_swizzle([NSSegmentedControl class], @selector(_mwSegmentAt:), @selector(_mwCtrlSegAt:));
    mw_ctrl_swizzle([NSSegmentedControl class], @selector(mouseDown:), @selector(_mwCtrlSegMouseDown:));
    mw_ctrl_swizzle([NSSegmentedControl class], @selector(mouseDragged:), @selector(_mwCtrlSegMouseDragged:));
    mw_ctrl_swizzle([NSSegmentedControl class], @selector(mouseUp:), @selector(_mwCtrlSegMouseUp:));
    mw_ctrl_swizzle([NSSegmentedControl class], @selector(drawRect:), @selector(_mwCtrlSegDrawRect:));

    Class bindCls = NSClassFromString(@"_MWBinding");
    if (bindCls) {
        Method bm = class_getInstanceMethod(bindCls, @selector(_mwApply));
        if (bm) {
            g_prev_ctrl_binding_apply = (void (*)(id, SEL))method_getImplementation(bm);
            method_setImplementation(bm, (IMP)mw_ctrl_binding_apply);
        }
    }
}
@end
