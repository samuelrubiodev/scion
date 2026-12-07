/* tooltip.m — NSView tooltip regions (addToolTipRect:owner:userData:, removeToolTip:,
 * removeAllToolTips), NSToolTipOwner dynamic queries (view:stringForToolTip:point:userData:),
 * view-level toolTip fallback, hover delay timer, and lightweight non-activating presentation.
 * Guest Objective-C MRC (-fno-objc-arc). Clean-room implementation.
 *
 * ponytail: Tooltips are presented using a reused, borderless, non-activating, ignoresMouseEvents
 * guest NSWindow rather than native Win32 TOOLTIPS_CLASS / X11 tooltip windows, and screen-edge
 * clamping uses the primary screen's visibleFrame. The hover delay defaults to 0.65s instead of
 * reading NSInitialToolTipDelay from user defaults. Host-level UI_EV_MOUSE_EXIT notifications that
 * bypass NSWindow.sendEvent: are not intercepted directly; instead, any mouse exit event sent to
 * NSWindow, any click/keyDown, window hide/close, view hide/removal/resize, or dealloc dismisses
 * the tooltip immediately. Extending to native host tooltips or per-monitor clamping can replace
 * mw_tooltip_show_popup() without changing the public NSView/NSToolTipOwner API. */
#import "internal.h"

typedef NSInteger NSToolTipTag;

@interface NSObject (MWToolTipOwnerDecl)
- (NSString *)view:(NSView *)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)point userData:(void *)data;
@end

@interface NSWindow (MWToolTipShowDecl)
- (void)_mwShow:(int)how;
@end

id objc_storeWeak(id *loc, id obj);
id objc_loadWeakRetained(id *loc);
void objc_destroyWeak(id *loc);

static void mw_tt_swizzle(Class cls, SEL orig, SEL repl) {
    Method ma = class_getInstanceMethod(cls, orig);
    Method mb = class_getInstanceMethod(cls, repl);
    if (!ma || !mb) return;
    if (class_addMethod(cls, orig, method_getImplementation(mb), method_getTypeEncoding(mb))) {
        class_replaceMethod(cls, repl, method_getImplementation(ma), method_getTypeEncoding(ma));
    } else {
        method_exchangeImplementations(ma, mb);
    }
}

/* ======================================================================= Tooltip entry */
@interface _MWToolTipRect : NSObject {
@public
    NSToolTipTag _tag;
    NSRect _rect;
    id _owner; /* weak: AppKit does not retain tooltip owners (prevents retain cycles on owner:self) */
    void *_userData;
}
@end

@implementation _MWToolTipRect
- (void)dealloc {
    objc_destroyWeak(&_owner);
    [super dealloc];
}
@end

/* ======================================================================= Lightweight tooltip popup view */
@interface _MWToolTipPopupView : NSView
@property(copy) NSString *tipText;
@end

@implementation _MWToolTipPopupView
- (void)dealloc {
    [_tipText release];
    [super dealloc];
}
- (BOOL)isOpaque { return NO; }
- (void)drawRect:(NSRect)dirtyRect {
    NSRect b = self.bounds;
    if (b.size.width <= 0 || b.size.height <= 0) return;
    mw_fill_round(b, 4.0, [NSColor colorWithWhite:0.14 alpha:0.94]);
    mw_stroke_round(NSInsetRect(b, 0.5, 0.5), 4.0, 1.0, [NSColor colorWithWhite:1.0 alpha:0.18]);
    if ([_tipText length]) {
        NSRect tr = NSInsetRect(b, 7.0, 3.0);
        mw_draw_text_in(_tipText, tr, [NSFont systemFontOfSize:11.0],
                        [NSColor colorWithWhite:0.96 alpha:1.0],
                        NSTextAlignmentLeft, NSLineBreakByTruncatingTail, NO, YES);
    }
}
@end

/* ======================================================================= Manager state (main thread) */
static const void *kMWToolTipsAssocKey = &kMWToolTipsAssocKey;
static const void *kMWToolTipViewIdKey = &kMWToolTipViewIdKey;
static NSToolTipTag g_next_tip_tag = 1;
static uint64_t g_next_tip_view_id = 1;
static NSInteger g_tip_reg_count = 0;

static id g_cur_tip_view = nil; /* weak */
static uint64_t g_cur_tip_view_id = 0; /* monotonic identity, safe during dealloc and immune to address reuse */
static NSToolTipTag g_cur_tip_tag = 0; /* > 0 for explicit rect, 0 for view.toolTip */

static uint64_t mw_tooltip_view_id(NSView *v, BOOL create) {
    if (!v) return 0;
    NSNumber *num = objc_getAssociatedObject(v, kMWToolTipViewIdKey);
    if (!num && create) {
        uint64_t nid = g_next_tip_view_id++;
        if (nid == 0) nid = g_next_tip_view_id++;
        num = [NSNumber numberWithUnsignedLongLong:nid];
        objc_setAssociatedObject(v, kMWToolTipViewIdKey, num, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return num ? [num unsignedLongLongValue] : 0;
}
static NSPoint g_cur_local_pt;
static NSPoint g_cur_win_pt;

static NSTimer *g_tip_timer = nil;
static NSWindow *g_tip_win = nil;
static _MWToolTipPopupView *g_tip_view = nil;
static NSString *g_active_tip_text = nil;
static NSTimeInterval g_tip_delay = 0.65;
static NSInteger g_tip_timer_schedules = 0;

static NSMutableArray<_MWToolTipRect *> *mw_view_tooltips(NSView *v, BOOL create) {
    NSMutableArray *arr = objc_getAssociatedObject(v, kMWToolTipsAssocKey);
    if (!arr && create) {
        arr = [NSMutableArray array];
        objc_setAssociatedObject(v, kMWToolTipsAssocKey, arr, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return arr;
}

static void mw_tooltip_cancel_timer(void) {
    if (g_tip_timer) {
        [g_tip_timer invalidate];
        [g_tip_timer release];
        g_tip_timer = nil;
    }
}

static void mw_tooltip_hide_popup(void) {
    [g_active_tip_text release];
    g_active_tip_text = nil;
    if (g_tip_win && g_tip_win.isVisible) {
        [g_tip_win orderOut:nil];
    }
}

static void mw_tooltip_clear_current(void) {
    mw_tooltip_cancel_timer();
    mw_tooltip_hide_popup();
    objc_storeWeak(&g_cur_tip_view, nil);
    g_cur_tip_view_id = 0;
    g_cur_tip_tag = 0;
}

static NSString *mw_tooltip_resolve_text(NSView *v, NSToolTipTag tag, NSPoint localPt) {
    if (!v) return nil;
    if (tag > 0) {
        NSMutableArray<_MWToolTipRect *> *arr = mw_view_tooltips(v, NO);
        _MWToolTipRect *match = nil;
        for (_MWToolTipRect *r in arr) {
            if (r->_tag == tag) { match = r; break; }
        }
        if (!match) return nil;
        id owner = objc_loadWeakRetained(&match->_owner);
        if (!owner) return nil;
        NSString *res = nil;
        if ([owner isKindOfClass:[NSString class]]) {
            res = [[owner copy] autorelease];
        } else if ([owner respondsToSelector:@selector(view:stringForToolTip:point:userData:)]) {
            res = [owner view:v stringForToolTip:tag point:localPt userData:match->_userData];
            if (res && ![res isKindOfClass:[NSString class]]) res = nil;
            res = [[res copy] autorelease];
        }
        [owner release];
        return ([res length] > 0) ? res : nil;
    }
    NSString *tip = v.toolTip;
    return ([tip length] > 0) ? [[tip copy] autorelease] : nil;
}

static void mw_tooltip_show_popup(NSWindow *ownerWin, NSPoint winPt, NSString *text) {
    if (!ownerWin || ![text length]) return;
    NSSize ts = mw_text_size(text, [NSFont systemFontOfSize:11.0]);
    CGFloat w = ceil(ts.width) + 14.0;
    CGFloat h = ceil(ts.height) + 8.0;
    if (w < 24.0) w = 24.0;
    if (h < 20.0) h = 20.0;

    NSRect screenPtRect = [ownerWin convertRectToScreen:NSMakeRect(winPt.x, winPt.y, 0, 0)];
    CGFloat x = screenPtRect.origin.x + 12.0;
    CGFloat y = screenPtRect.origin.y - h - 14.0;

    NSScreen *scr = [NSScreen mainScreen];
    if (scr) {
        NSRect vf = scr.visibleFrame;
        if (x + w > NSMaxX(vf) - 4.0) x = NSMaxX(vf) - w - 4.0;
        if (x < vf.origin.x + 4.0) x = vf.origin.x + 4.0;
        if (y < vf.origin.y + 4.0) y = screenPtRect.origin.y + 18.0;
        if (y + h > NSMaxY(vf) - 4.0) y = NSMaxY(vf) - h - 4.0;
    }

    if (!g_tip_win) {
        g_tip_win = [[NSWindow alloc] initWithContentRect:NSMakeRect(x, y, w, h)
                                                styleMask:NSWindowStyleMaskBorderless
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
        [g_tip_win _mwSetNoMenu:YES];
        [g_tip_win _mwSetTransparent:YES];
        g_tip_win.opaque = NO;
        g_tip_win.backgroundColor = [NSColor clearColor];
        g_tip_win.ignoresMouseEvents = YES;
        g_tip_win.level = NSPopUpMenuWindowLevel;
        g_tip_win.hasShadow = YES;
        g_tip_view = [[_MWToolTipPopupView alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
        g_tip_win.contentView = g_tip_view;
    }

    g_tip_view.tipText = text;
    g_tip_view.frame = NSMakeRect(0, 0, w, h);
    [g_tip_win setFrame:NSMakeRect(x, y, w, h) display:NO];
    [g_tip_view setNeedsDisplay:YES];

    [g_active_tip_text release];
    g_active_tip_text = [text copy];
    [g_tip_win orderFront:nil];
}

static void mw_tooltip_timer_fired(NSTimer *t) {
    (void)t;
    mw_tooltip_cancel_timer();
    NSView *v = (NSView *)objc_loadWeakRetained(&g_cur_tip_view);
    if (!v || mw_tooltip_view_id(v, NO) != g_cur_tip_view_id) {
        [v release];
        mw_tooltip_clear_current();
        return;
    }
    NSWindow *w = v.window;
    if (!w || !w.isVisible || v.isHiddenOrHasHiddenAncestor) {
        [v release];
        mw_tooltip_clear_current();
        return;
    }
    NSString *text = mw_tooltip_resolve_text(v, g_cur_tip_tag, g_cur_local_pt);
    if ([text length] > 0) {
        mw_tooltip_show_popup(w, g_cur_win_pt, text);
    } else {
        mw_tooltip_hide_popup();
    }
    [v release];
}

static void mw_tooltip_mouse_moved(NSWindow *w, NSEvent *e, BOOL exited) {
    if (!w || w == g_tip_win) return;
    if (exited || !e) {
        NSView *cur = (NSView *)objc_loadWeakRetained(&g_cur_tip_view);
        BOOL sameWin = (!cur || cur.window == w);
        [cur release];
        if (sameWin) mw_tooltip_clear_current();
        return;
    }

    /* Fast path: O(1) exit when no tooltips are registered anywhere */
    if (g_tip_reg_count <= 0) {
        if (g_tip_timer || g_active_tip_text) mw_tooltip_clear_current();
        return;
    }

    NSPoint winPt = e.locationInWindow;
    NSView *hit = [w.contentView hitTest:winPt];
    NSView *foundView = nil;
    NSToolTipTag foundTag = 0;
    NSPoint foundLocal = NSZeroPoint;

    for (NSView *v = hit; v; v = v.superview) {
        if (v.isHidden) break;
        NSPoint lp = [v convertPoint:winPt fromView:nil];
        NSMutableArray<_MWToolTipRect *> *arr = mw_view_tooltips(v, NO);
        if (arr && [arr count] > 0) {
            for (NSInteger i = (NSInteger)[arr count] - 1; i >= 0; i--) {
                _MWToolTipRect *r = arr[(NSUInteger)i];
                if (NSMouseInRect(lp, r->_rect, v.isFlipped)) {
                    foundView = v;
                    foundTag = r->_tag;
                    foundLocal = lp;
                    break;
                }
            }
            if (foundView) break;
        }
        if ([v.toolTip length] > 0 && NSMouseInRect(lp, v.bounds, v.isFlipped)) {
            foundView = v;
            foundTag = 0;
            foundLocal = lp;
            break;
        }
    }

    NSView *cur = (NSView *)objc_loadWeakRetained(&g_cur_tip_view);
    BOOL sameTarget = (foundView != nil && cur == foundView && g_cur_tip_tag == foundTag);
    [cur release];

    if (sameTarget) {
        g_cur_local_pt = foundLocal;
        g_cur_win_pt = winPt;
        return;
    }

    mw_tooltip_clear_current();
    if (!foundView) return;

    objc_storeWeak(&g_cur_tip_view, foundView);
    g_cur_tip_view_id = mw_tooltip_view_id(foundView, YES);
    g_cur_tip_tag = foundTag;
    g_cur_local_pt = foundLocal;
    g_cur_win_pt = winPt;

    g_tip_timer_schedules++;
    g_tip_timer = [[NSTimer timerWithTimeInterval:g_tip_delay repeats:NO block:^(NSTimer *tm) {
        mw_tooltip_timer_fired(tm);
    }] retain];
    [[NSRunLoop mainRunLoop] addTimer:g_tip_timer forMode:NSRunLoopCommonModes];
}

static void mw_tooltip_window_hidden(NSWindow *w) {
    if (!w || w == g_tip_win) return;
    if (!g_tip_timer && !g_active_tip_text && !g_cur_tip_view) return;
    NSView *cur = (NSView *)objc_loadWeakRetained(&g_cur_tip_view);
    BOOL match = (!cur || cur.window == w);
    [cur release];
    if (match) mw_tooltip_clear_current();
}

static void mw_tooltip_view_invalidated(NSView *v) {
    if (!v || (!g_tip_timer && !g_active_tip_text && !g_cur_tip_view_id)) return;
    uint64_t vid = mw_tooltip_view_id(v, NO);
    if (vid && vid == g_cur_tip_view_id) {
        mw_tooltip_clear_current();
        return;
    }
    NSView *cur = (NSView *)objc_loadWeakRetained(&g_cur_tip_view);
    BOOL match = (cur && (cur == v || [cur isDescendantOf:v]));
    [cur release];
    if (match) mw_tooltip_clear_current();
}

static void mw_tooltip_view_dealloc(NSView *v) {
    if (!v) return;
    uint64_t vid = mw_tooltip_view_id(v, NO);
    if ([v.toolTip length] > 0 && g_tip_reg_count > 0) g_tip_reg_count--;
    NSMutableArray<_MWToolTipRect *> *arr = mw_view_tooltips(v, NO);
    if (arr) {
        NSInteger n = (NSInteger)[arr count];
        g_tip_reg_count -= n;
        if (g_tip_reg_count < 0) g_tip_reg_count = 0;
        [arr removeAllObjects];
        objc_setAssociatedObject(v, kMWToolTipsAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (vid) objc_setAssociatedObject(v, kMWToolTipViewIdKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    /* Never call objc_loadWeakRetained on `v` during its own dealloc; match by monotonic view ID. */
    if (vid && vid == g_cur_tip_view_id) mw_tooltip_clear_current();
}

/* ======================================================================= Public NSView tooltip APIs */
@implementation NSView (MWToolTips)

- (NSToolTipTag)addToolTipRect:(NSRect)rect owner:(id)userObject userData:(void *)data {
    if (!userObject || rect.size.width <= 0.0 || rect.size.height <= 0.0) return 0;
    _MWToolTipRect *entry = [[_MWToolTipRect alloc] init];
    entry->_tag = g_next_tip_tag++;
    if (entry->_tag <= 0) { g_next_tip_tag = 1; entry->_tag = g_next_tip_tag++; }
    entry->_rect = rect;
    objc_storeWeak(&entry->_owner, userObject);
    entry->_userData = data;
    [mw_view_tooltips(self, YES) addObject:entry];
    g_tip_reg_count++;
    NSToolTipTag tag = entry->_tag;
    [entry release];
    return tag;
}

- (void)removeToolTip:(NSToolTipTag)tag {
    if (tag <= 0) return;
    NSMutableArray<_MWToolTipRect *> *arr = mw_view_tooltips(self, NO);
    if (!arr) return;
    for (NSUInteger i = 0; i < [arr count]; i++) {
        _MWToolTipRect *r = arr[i];
        if (r->_tag == tag) {
            [arr removeObjectAtIndex:i];
            if (g_tip_reg_count > 0) g_tip_reg_count--;
            if (g_cur_tip_tag == tag) {
                NSView *cur = (NSView *)objc_loadWeakRetained(&g_cur_tip_view);
                BOOL match = (cur == self);
                [cur release];
                if (match) mw_tooltip_clear_current();
            }
            return;
        }
    }
}

- (void)removeAllToolTips {
    NSMutableArray<_MWToolTipRect *> *arr = mw_view_tooltips(self, NO);
    if (!arr || [arr count] == 0) return;
    NSInteger n = (NSInteger)[arr count];
    [arr removeAllObjects];
    g_tip_reg_count -= n;
    if (g_tip_reg_count < 0) g_tip_reg_count = 0;
    if (g_cur_tip_tag > 0) {
        NSView *cur = (NSView *)objc_loadWeakRetained(&g_cur_tip_view);
        BOOL match = (cur == self);
        [cur release];
        if (match) mw_tooltip_clear_current();
    }
}

/* Lifecycle hooks keeping tooltip state synchronized without modifying window.m */
- (void)_mwTTSetToolTip:(NSString *)t {
    BOOL had = ([self.toolTip length] > 0);
    [self _mwTTSetToolTip:t];
    BOOL has = ([self.toolTip length] > 0);
    if (!had && has) g_tip_reg_count++;
    else if (had && !has && g_tip_reg_count > 0) g_tip_reg_count--;
    if (g_cur_tip_tag == 0 && (g_tip_timer || g_active_tip_text || g_cur_tip_view)) {
        NSView *cur = (NSView *)objc_loadWeakRetained(&g_cur_tip_view);
        BOOL match = (cur == self);
        [cur release];
        if (match) mw_tooltip_clear_current();
    }
}

- (void)_mwTTSetHidden:(BOOL)h {
    [self _mwTTSetHidden:h];
    if (h) mw_tooltip_view_invalidated(self);
}

- (void)_mwTTSetFrameSize:(NSSize)s {
    [self _mwTTSetFrameSize:s];
    mw_tooltip_view_invalidated(self);
}

- (void)_mwTTSetBounds:(NSRect)b {
    [self _mwTTSetBounds:b];
    mw_tooltip_view_invalidated(self);
}

- (void)_mwTTSetWindow:(NSWindow *)w {
    mw_tooltip_view_invalidated(self);
    [self _mwTTSetWindow:w];
}

- (void)_mwTTDealloc {
    mw_tooltip_view_dealloc(self);
    [self _mwTTDealloc];
}

@end

@implementation NSWindow (MWToolTips)

- (void)_mwTTSendEvent:(NSEvent *)e {
    if (e && self != g_tip_win) {
        NSEventType t = e.type;
        if (t == NSEventTypeKeyDown || t == NSEventTypeLeftMouseDown ||
            t == NSEventTypeRightMouseDown || t == NSEventTypeOtherMouseDown) {
            mw_tooltip_window_hidden(self);
        }
    }
    [self _mwTTSendEvent:e];
    if (e && self != g_tip_win) {
        NSEventType t = e.type;
        if (t == NSEventTypeMouseMoved) {
            mw_tooltip_mouse_moved(self, e, NO);
        } else if (t == NSEventTypeMouseExited) {
            mw_tooltip_mouse_moved(self, e, YES);
        }
    }
}

- (void)_mwTTShow:(int)how {
    if (!how) mw_tooltip_window_hidden(self);
    [self _mwTTShow:how];
}

- (void)_mwTTClose {
    mw_tooltip_window_hidden(self);
    [self _mwTTClose];
}

@end

@interface _MWToolTipBootstrap : NSObject @end
@implementation _MWToolTipBootstrap
+ (void)load {
    mw_tt_swizzle([NSView class], @selector(setToolTip:), @selector(_mwTTSetToolTip:));
    mw_tt_swizzle([NSView class], @selector(setHidden:), @selector(_mwTTSetHidden:));
    mw_tt_swizzle([NSView class], @selector(setFrameSize:), @selector(_mwTTSetFrameSize:));
    mw_tt_swizzle([NSView class], @selector(setBounds:), @selector(_mwTTSetBounds:));
    mw_tt_swizzle([NSView class], @selector(_mwSetWindow:), @selector(_mwTTSetWindow:));
    mw_tt_swizzle([NSView class], @selector(dealloc), @selector(_mwTTDealloc));
    mw_tt_swizzle([NSWindow class], @selector(sendEvent:), @selector(_mwTTSendEvent:));
    mw_tt_swizzle([NSWindow class], @selector(_mwShow:), @selector(_mwTTShow:));
    mw_tt_swizzle([NSWindow class], @selector(close), @selector(_mwTTClose));
}
@end

/* ======================================================================= Test inspection helpers (exported in AppKit) */
void _scion_tooltip_set_delay(double seconds) {
    g_tip_delay = (seconds > 0.001) ? seconds : 0.001;
}
NSString *_scion_tooltip_active_text(void) {
    return g_active_tip_text;
}
BOOL _scion_tooltip_is_visible(void) {
    return g_tip_win != nil && g_tip_win.isVisible && g_active_tip_text != nil;
}
NSInteger _scion_tooltip_timer_schedule_count(void) {
    return g_tip_timer_schedules;
}
BOOL _scion_tooltip_has_pending_timer(void) {
    return g_tip_timer != nil;
}
