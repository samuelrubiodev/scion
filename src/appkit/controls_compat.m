/* controls_compat.m — AppKit compatibility for NSPopUpButton / NSPopUpButtonCell,
 * NSMenu target resolution, and NSSegmentedControl / NSSegmentedCell.
 * Guest Objective-C MRC (-fno-objc-arc). Clean-room implementation. */
#import "internal.h"
#include <stdlib.h>
#include <string.h>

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
}
@end
