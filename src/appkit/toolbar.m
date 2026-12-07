/* toolbar.m — NSToolbar, NSToolbarItem, _MWToolbarView, and _MWWindowHostView.
 * Integrated AppKit toolbar strip hosting and lazy delegate item loading.
 * Guest Objective-C MRC (-fno-objc-arc). Clean-room implementation. */
#import "internal.h"
#include <stdio.h>

static const CGFloat kMWToolbarHeight = 52.0;

#define UI_DIAG(fmt, ...) do { if (mw_ui_diag_enabled()) fprintf(stderr, "[scion-ui-diag] " fmt "\n", ##__VA_ARGS__); } while (0)

static NSColor *mw_tb_wcolor(CGFloat a) { return [NSColor colorWithWhite:0.5 alpha:a]; }

static BOOL mw_is_space_id(NSString *ident) {
    return !ident || [ident isEqualToString:@"NSToolbarSpaceItem"] ||
           [ident isEqualToString:@"NSToolbarFlexibleSpaceItem"] ||
           [ident isEqualToString:@"NSToolbarSeparatorItem"];
}

@interface NSToolbarItem : NSObject <NSCopying>
@property(readonly, copy) NSString *itemIdentifier;
@property(copy) NSString *label, *paletteLabel, *toolTip;
@property(retain) NSImage *image;
@property(retain) NSView *view;
@property(assign) id target;
@property SEL action;
@property NSInteger tag;
@property(getter=isEnabled) BOOL enabled;
@property(getter=isBordered) BOOL bordered;
@end

@implementation NSToolbarItem
- (instancetype)initWithItemIdentifier:(NSString *)i {
    if ((self = [super init])) {
        _itemIdentifier = [i copy];
        _enabled = YES;
    }
    return self;
}
- (void)dealloc {
    [_itemIdentifier release];
    [_label release];
    [_paletteLabel release];
    [_toolTip release];
    [_image release];
    [_view release];
    [super dealloc];
}
- (id)copyWithZone:(NSZone *)z { return [self retain]; }
- (void)validate {}
@end

static CGFloat mw_toolbar_item_width(NSToolbarItem *it) {
    NSString *lbl = it.label ? it.label : @"";
    CGFloat tw = [lbl length] ? mw_text_width(lbl, [NSFont systemFontOfSize:11]) : 0;
    return fmax(56.0, ceil(tw) + 20.0);
}

@interface NSToolbar : NSObject
@property(readonly, copy) NSString *identifier;
@property(assign) id delegate;
@property(getter=isVisible) BOOL visible;
@property BOOL allowsUserCustomization, autosavesConfiguration, showsBaselineSeparator;
@property NSInteger displayMode, sizeMode;
@property(copy) NSString *selectedItemIdentifier;
- (NSArray *)items;
- (NSArray *)visibleItems;
- (void)_mwEnsureItemsLoaded;
- (void)_mwSetWindow:(NSWindow *)w;
@end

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
    [mw_tb_wcolor(0.22) setFill];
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
            mw_fill_round(cell, 6.0, mw_tb_wcolor(pressed ? 0.28 : 0.18));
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

    BOOL tbChanged = NO;
    if (_toolbarView) {
        if (_toolbarView.toolbar != w.toolbar) {
            _toolbarView.toolbar = w.toolbar;
            tbChanged = YES;
        }
        BOOL hideBar = (tbh <= 0);
        if (_toolbarView.isHidden != hideBar) {
            _toolbarView.hidden = hideBar;
            tbChanged = YES;
        }
        NSRect tbFrame = NSMakeRect(0, H, W, tbh);
        if (!NSEqualRects(_toolbarView.frame, tbFrame)) {
            [_toolbarView setFrame:tbFrame];
            tbChanged = YES;
        }
    }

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

    if (self.window != w) [self _mwSetWindow:w];
    if (_toolbarView && tbChanged) _toolbarView.needsDisplay = YES;
}
- (void)layout {
    [super layout];
    if (self.window) [self syncWithWindow:self.window];
}
@end

@implementation NSToolbar {
    NSMutableArray *_items;
    NSWindow *_window; /* assign */
}
- (instancetype)initWithIdentifier:(NSString *)i {
    if ((self = [super init])) {
        _identifier = [i copy];
        _visible = YES;
        _items = [[NSMutableArray alloc] init];
    }
    return self;
}
- (instancetype)init { return [self initWithIdentifier:@""]; }
- (void)dealloc {
    [_identifier release];
    [_items release];
    [_selectedItemIdentifier release];
    [super dealloc];
}
- (void)_mwSetWindow:(NSWindow *)w { _window = w; }
- (void)_mwEnsureItemsLoaded {
    if (!_items || _items.count > 0 || !_delegate) return;
    if ([_delegate respondsToSelector:@selector(toolbarDefaultItemIdentifiers:)] &&
        [_delegate respondsToSelector:@selector(toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar:)]) {
        NSArray *ids = [_delegate toolbarDefaultItemIdentifiers:self];
        for (NSString *ident in ids) {
            id it = [_delegate toolbar:self itemForItemIdentifier:ident willBeInsertedIntoToolbar:YES];
            if (it) [_items addObject:it];
        }
        UI_DIAG("Toolbar lazy-loaded %lu items", (unsigned long)_items.count);
    }
}
- (void)setDelegate:(id)d {
    _delegate = d;
    [_items removeAllObjects];
    [self _mwEnsureItemsLoaded];
}
- (NSArray *)items {
    [self _mwEnsureItemsLoaded];
    return [[_items copy] autorelease];
}
- (NSArray *)visibleItems {
    [self _mwEnsureItemsLoaded];
    NSArray *all = [self items];
    NSWindow *w = _window;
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
- (void)setSelectedItemIdentifier:(NSString *)ident {
    NSString *copy = [ident copy];
    [_selectedItemIdentifier release];
    _selectedItemIdentifier = copy;
    if (_window) {
        _MWWindowHostView *host = (id)objc_getAssociatedObject(_window, "mw_host_view");
        if (host) host.toolbarView.needsDisplay = YES;
        [_window _mwSetNeedsRender];
    }
}
- (void)setVisible:(BOOL)vis {
    BOOL old = _visible;
    _visible = vis;
    if (old != vis && _window) {
        [_window _mwSyncToolbarHost];
    }
}
- (void)insertItemWithItemIdentifier:(NSString *)i atIndex:(NSInteger)n {}
- (void)removeItemAtIndex:(NSInteger)n {
    if (n >= 0 && n < (NSInteger)_items.count) [_items removeObjectAtIndex:(NSUInteger)n];
}
- (void)validateVisibleItems {}
@end

/* ======================================================================= Window toolbar host helpers */
CGFloat mw_toolbar_height_for_window(NSWindow *w) {
    NSToolbar *tb = w ? w.toolbar : nil;
    return (tb && tb.isVisible) ? kMWToolbarHeight : 0.0;
}

NSView *mw_window_host_view(NSWindow *w, BOOL create) {
    if (!w) return nil;
    _MWWindowHostView *h = objc_getAssociatedObject(w, "mw_host_view");
    if (!h && create) {
        h = [[[_MWWindowHostView alloc] initWithFrame:NSZeroRect] autorelease];
        objc_setAssociatedObject(w, "mw_host_view", h, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return h;
}

void mw_window_sync_toolbar_host(NSWindow *w) {
    if (!w) return;
    CGFloat tbh = [w _mwToolbarHeight];
    if (tbh > 0) {
        _MWWindowHostView *h = (_MWWindowHostView *)mw_window_host_view(w, YES);
        [h syncWithWindow:w];
    } else {
        _MWWindowHostView *h = (_MWWindowHostView *)mw_window_host_view(w, NO);
        if (h) {
            NSView *cv = w.contentView;
            if (cv && cv.superview == h) [cv removeFromSuperview];
            [cv _mwSetWindow:w];
            NSRect c = [w contentRectForFrameRect:w.frame];
            [cv setFrame:NSMakeRect(0, 0, c.size.width, c.size.height)];
        }
    }
    [w _mwSetNeedsRender];
}

BOOL mw_window_handle_toolbar_event(NSWindow *w, NSEvent *e) {
    if (!w || !e) return NO;
    if (e.type != NSEventTypeLeftMouseDown && e.type != NSEventTypeLeftMouseUp) return NO;
    _MWWindowHostView *host = (_MWWindowHostView *)mw_window_host_view(w, NO);
    _MWToolbarView *tbv = host ? host.toolbarView : nil;
    if (!tbv || tbv.isHidden) return NO;
    BOOL inBar = NSPointInRect(e.locationInWindow, tbv.frame);
    NSNumber *capturing = objc_getAssociatedObject(w, "mw_tb_mouse");
    if (e.type == NSEventTypeLeftMouseDown && inBar) {
        objc_setAssociatedObject(w, "mw_tb_mouse", @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [tbv mouseDown:e];
        [w _mwSetNeedsRender];
        return YES;
    }
    if (e.type == NSEventTypeLeftMouseUp && [capturing boolValue]) {
        objc_setAssociatedObject(w, "mw_tb_mouse", nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [tbv mouseUp:e];
        [w _mwSetNeedsRender];
        return YES;
    }
    return NO;
}
