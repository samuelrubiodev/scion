/* hotkey_compat.m — NSButtonCell rendering defaults (bezel, state, alignment, cellSize),
 * host-backed Carbon TIS input source bridge, RunLoop hotkey drain, and opt-in SCION_KB_DIAG telemetry.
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

/* ======================================================================= Host-backed Carbon TIS Input Source */
#define MW_UCKL_MAGIC 0x53434B4Cu /* 'SCKL' */
typedef struct {
    uint16_t keyLayoutHeaderFormat;
    uint16_t keyLayoutDataVersion;
    uint32_t keyLayoutFeatureInfoOffset;
    uint32_t keyboardTypeCount;
    uint32_t scion_magic;
    uint64_t layout_id;
    uint32_t kbd_type;
    uint32_t is_ascii_capable;
    char source_id[128];
} MwUCKeyboardLayoutBlob;

typedef void *(*MwTisCreateFn)(int kind);
typedef void *(*MwTisPropFn)(void *src, const void *key);
extern void _scion_register_tis_hooks(MwTisCreateFn create_fn, MwTisPropFn prop_fn, const void *const *keys, int nkeys);
extern void _scion_drain_hotkeys(void);

@interface _MWTISInputSource : NSObject {
@public
    uint64_t _layoutId;
    uint32_t _kbdType;
    BOOL _isASCIICapable;
    NSString *_sourceID;
    NSString *_localizedName;
    NSData *_layoutData;
}
@end

@implementation _MWTISInputSource
- (instancetype)initWithHostInfo:(const MwKeyLayoutInfo *)info {
    if ((self = [super init])) {
        _layoutId = info->layout_id;
        _kbdType = info->kbd_type;
        _isASCIICapable = info->is_ascii_capable != 0;
        _sourceID = [[NSString alloc] initWithUTF8String:info->source_id[0] ? info->source_id : "org.scion.keylayout.unknown"];
        _localizedName = [[NSString alloc] initWithUTF8String:info->localized_name[0] ? info->localized_name : "Unknown"];

        MwUCKeyboardLayoutBlob blob;
        memset(&blob, 0, sizeof(blob));
        blob.keyLayoutHeaderFormat = 0x0002u;
        blob.keyLayoutDataVersion = 0;
        blob.keyLayoutFeatureInfoOffset = 0;
        blob.keyboardTypeCount = 1;
        blob.scion_magic = MW_UCKL_MAGIC;
        blob.layout_id = info->layout_id;
        blob.kbd_type = info->kbd_type;
        blob.is_ascii_capable = info->is_ascii_capable;
        memcpy(blob.source_id, info->source_id, sizeof(blob.source_id));
        _layoutData = [[NSData alloc] initWithBytes:&blob length:sizeof(blob)];
    }
    return self;
}
- (void)dealloc {
    [_sourceID release];
    [_localizedName release];
    [_layoutData release];
    [super dealloc];
}
@end

static _MWTISInputSource *g_cached_tis;
static int g_mw_kb_diag = -1;

static int mw_kb_diag_enabled(void) {
    if (g_mw_kb_diag < 0) {
        const char *v = getenv("SCION_KB_DIAG");
        g_mw_kb_diag = (v && v[0] && strcmp(v, "0") != 0) ? 1 : 0;
    }
    return g_mw_kb_diag;
}

static void *mw_tis_create_cb(int kind) {
    (void)kind;
    MwKeyLayoutInfo info;
    memset(&info, 0, sizeof(info));
    if (ui(UI_KEYBOARD, 0, U(&info), 0, 0, 0) != 1 || info.layout_id == 0) {
        return NULL; /* Host layout unavailable: do not fabricate dummy data */
    }
    if (!g_cached_tis || g_cached_tis->_layoutId != info.layout_id) {
        [_MWTISInputSource class];
        _MWTISInputSource *fresh = [[_MWTISInputSource alloc] initWithHostInfo:&info];
        [g_cached_tis release];
        g_cached_tis = fresh;
        if (mw_kb_diag_enabled()) {
            fprintf(stderr, "[kb-diag] TIS active layout id=0x%llx kbd_type=%u ascii=%u source=%s name=%s\n",
                    (unsigned long long)info.layout_id, info.kbd_type, info.is_ascii_capable,
                    info.source_id, info.localized_name);
            fflush(stderr);
        }
    }
    return (void *)[g_cached_tis retain]; /* CF Copy rule: caller releases with CFRelease */
}

static void *mw_tis_prop_cb(void *src, const void *key) {
    if (!src || !key) return NULL;
    id obj = (id)src;
    if (![obj isKindOfClass:[_MWTISInputSource class]]) return NULL;
    _MWTISInputSource *tis = (_MWTISInputSource *)obj;

    id kobj = (id)key;
    if (![kobj isKindOfClass:[NSString class]]) return NULL;
    NSString *ks = (NSString *)kobj;

    if ([ks isEqualToString:@"TISPropertyUnicodeKeyLayoutData"]) return (void *)tis->_layoutData;
    if ([ks isEqualToString:@"TISPropertyInputSourceID"]) return (void *)tis->_sourceID;
    if ([ks isEqualToString:@"TISPropertyLocalizedName"]) return (void *)tis->_localizedName;
    if ([ks isEqualToString:@"TISPropertyInputSourceCategory"]) return (void *)@"TISCategoryKeyboardInputSource";
    if ([ks isEqualToString:@"TISPropertyInputSourceType"]) return (void *)@"TISTypeKeyboardLayout";
    if ([ks isEqualToString:@"TISPropertyInputSourceIsASCIICapable"]) return (void *)(tis->_isASCIICapable ? kCFBooleanTrue : kCFBooleanFalse);
    if ([ks isEqualToString:@"TISPropertyInputSourceIsEnabled"]) return (void *)kCFBooleanTrue;
    if ([ks isEqualToString:@"TISPropertyInputSourceIsSelected"]) return (void *)kCFBooleanTrue;
    return NULL;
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
- (int)_mwHKPass {
    _scion_drain_hotkeys();
    return [self _mwHKPass];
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
    mw_hk_swizzle([NSRunLoop class], @selector(_pass), @selector(_mwHKPass));

    static const void *tis_keys[8];
    tis_keys[0] = (const void *)@"TISPropertyUnicodeKeyLayoutData";
    tis_keys[1] = (const void *)@"TISPropertyInputSourceID";
    tis_keys[2] = (const void *)@"TISPropertyLocalizedName";
    tis_keys[3] = (const void *)@"TISPropertyInputSourceCategory";
    tis_keys[4] = (const void *)@"TISPropertyInputSourceType";
    tis_keys[5] = (const void *)@"TISPropertyInputSourceIsASCIICapable";
    tis_keys[6] = (const void *)@"TISPropertyInputSourceIsEnabled";
    tis_keys[7] = (const void *)@"TISPropertyInputSourceIsSelected";
    _scion_register_tis_hooks(mw_tis_create_cb, mw_tis_prop_cb, tis_keys, 8);
}
@end
