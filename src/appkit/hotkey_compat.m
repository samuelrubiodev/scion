/* hotkey_compat.m — NSButtonCell rendering defaults (bezel, state, alignment, cellSize),
 * Carbon TIS CFData bridge, RunLoop hotkey drain, and opt-in SCION_KB_DIAG telemetry.
 * Guest Objective-C MRC (-fno-objc-arc). Clean-room implementation. */
#import "internal.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void mw_hk_swizzle(Class cls, SEL orig, SEL repl) {
    Method ma = class_getInstanceMethod(cls, orig);
    Method mb = class_getInstanceMethod(cls, repl);
    if (!ma || !mb) return;
    if (class_addMethod(cls, orig, method_getImplementation(mb), method_getTypeEncoding(mb))) {
        class_replaceMethod(cls, repl, method_getImplementation(ma), method_getTypeEncoding(ma));
    } else {
        method_exchangeImplementations(ma, mb);
    }
}

/* ======================================================================= NSButtonCell defaults & rendering */
@implementation NSButtonCell (MWHotkeyCompat)
- (instancetype)_mwHKInit {
    if ((self = [self _mwHKInit])) {
        self.bordered = YES;
        self.bezelStyle = NSBezelStyleRounded;
    }
    return self;
}

- (NSSize)_mwHKCellSizeForBounds:(NSRect)r {
    NSSize s = [self _mwHKCellSizeForBounds:r];
    if (self.isBordered && !self.isTransparent) {
        if (s.width < 28.0) s.width = 28.0;
        if (s.height < 21.0) s.height = 21.0;
        else s.height += 4.0;
    }
    return s;
}

- (void)_mwHKDrawBezelWithFrame:(NSRect)f inView:(NSView *)v {
    if (self.isTransparent || !self.isBordered) return;
    CGFloat radius = 5.0;
    if (self.bezelStyle == NSBezelStyleRegularSquare) radius = 3.0;
    else if (self.bezelStyle == NSBezelStyleRoundRect) radius = 5.0;

    NSRect pill = NSInsetRect(f, 1.0, 1.0);
    if (pill.size.width <= 0 || pill.size.height <= 0) return;

    BOOL active = self.isHighlighted || self.state == NSControlStateValueOn;
    NSColor *fill;
    if (!self.isEnabled) {
        fill = [NSColor colorWithWhite:0.5 alpha:0.14];
    } else if (active) {
        fill = [NSColor colorWithWhite:0.5 alpha:0.42];
    } else {
        fill = [NSColor colorWithWhite:0.5 alpha:0.25];
    }
    mw_fill_round(pill, radius, fill);

    if (self.isEnabled && active) {
        mw_stroke_round(NSInsetRect(pill, 0.5, 0.5), radius, 1.5, [NSColor controlAccentColor]);
    } else if (self.isEnabled) {
        mw_stroke_round(NSInsetRect(pill, 0.5, 0.5), radius, 1.0, [NSColor colorWithWhite:1.0 alpha:0.14]);
    }
}

- (NSRect)_mwHKDrawTitle:(NSAttributedString *)t withFrame:(NSRect)f inView:(NSView *)v {
    NSTextAlignment align = self.alignment;
    NSRect tf = f;
    if (align == NSTextAlignmentRight) {
        tf.size.width = fmax(0.0, tf.size.width - 6.0);
    } else if (align == NSTextAlignmentLeft) {
        tf.origin.x += 6.0;
        tf.size.width = fmax(0.0, tf.size.width - 6.0);
    } else {
        align = NSTextAlignmentCenter;
    }
    NSColor *col = self.isEnabled ? [NSColor controlTextColor] : [NSColor disabledControlTextColor];
    mw_draw_text_in(t.string, tf, self.font ?: [NSFont systemFontOfSize:13], col, align, NSLineBreakByTruncatingTail, NO, YES);
    return tf;
}
@end

/* ======================================================================= Carbon TIS CFData bridge + RunLoop drain + SCION_KB_DIAG */
typedef void *(*MwTisCreateFn)(void);
typedef void *(*MwTisPropFn)(void *src, const void *key);
extern void _scion_register_tis_hooks(MwTisCreateFn create_fn, MwTisPropFn prop_fn);
extern void _scion_drain_hotkeys(void);

static NSData *g_mw_tis_layout_data;
static int g_mw_kb_diag = -1;

static int mw_kb_diag_enabled(void) {
    if (g_mw_kb_diag < 0) {
        const char *v = getenv("SCION_KB_DIAG");
        g_mw_kb_diag = (v && v[0] && strcmp(v, "0") != 0) ? 1 : 0;
    }
    return g_mw_kb_diag;
}

static void *mw_tis_create_cb(void) {
    if (!g_mw_tis_layout_data) {
        static const uint8_t dummy[64] = {0};
        g_mw_tis_layout_data = [[NSData alloc] initWithBytes:dummy length:sizeof(dummy)];
    }
    return (void *)[g_mw_tis_layout_data retain];
}

static void *mw_tis_prop_cb(void *src, const void *key) {
    (void)src; (void)key;
    if (!g_mw_tis_layout_data) {
        static const uint8_t dummy[64] = {0};
        g_mw_tis_layout_data = [[NSData alloc] initWithBytes:dummy length:sizeof(dummy)];
    }
    return (void *)g_mw_tis_layout_data;
}

@implementation NSWindow (MWHotkeyKBDiag)
- (void)_mwHKSendEvent:(NSEvent *)e {
    if (mw_kb_diag_enabled() && e) {
        NSEventType t = e.type;
        if (t == NSEventTypeKeyDown || t == NSEventTypeKeyUp || t == NSEventTypeFlagsChanged) {
            id fr = [self firstResponder];
            fprintf(stderr, "[kb-diag] sendEvent type=%lu keyCode=0x%x mods=0x%lx wid=%u firstResponder=%s\n",
                    (unsigned long)t, (unsigned)e.keyCode, (unsigned long)e.modifierFlags,
                    [self _mwId], fr ? class_getName([fr class]) : "nil");
            fflush(stderr);
        }
    }
    [self _mwHKSendEvent:e];
}
@end

@implementation NSRunLoop (MWHotkeyDrain)
- (int)_mwHKPassInMode:(NSString *)m {
    _scion_drain_hotkeys();
    return [self _mwHKPassInMode:m];
}
@end

/* ======================================================================= Bootstrap (+load) */
@interface _MWHotkeyCompatBootstrap : NSObject @end
@implementation _MWHotkeyCompatBootstrap
+ (void)load {
    mw_hk_swizzle([NSButtonCell class], @selector(init), @selector(_mwHKInit));
    mw_hk_swizzle([NSButtonCell class], @selector(cellSizeForBounds:), @selector(_mwHKCellSizeForBounds:));
    mw_hk_swizzle([NSButtonCell class], @selector(drawBezelWithFrame:inView:), @selector(_mwHKDrawBezelWithFrame:inView:));
    mw_hk_swizzle([NSButtonCell class], @selector(drawTitle:withFrame:inView:), @selector(_mwHKDrawTitle:withFrame:inView:));
    mw_hk_swizzle([NSWindow class], @selector(sendEvent:), @selector(_mwHKSendEvent:));
    mw_hk_swizzle([NSRunLoop class], @selector(_passInMode:), @selector(_mwHKPassInMode:));
    _scion_register_tis_hooks(mw_tis_create_cb, mw_tis_prop_cb);
}
@end
