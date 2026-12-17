/* AppKit.dylib internals shared by its source files (guest, Objective-C MRC). */
#pragma once
#import <AppKit/AppKit.h>
#import <QuartzCore/CAMetalDisplayLink.h>
#import <CoreVideo/CoreVideo.h>
#import <CoreText/CoreText.h>
#include "../uibridge.h"
#import <objc/runtime.h>
#import <objc/message.h>
#include <math.h>
#include <float.h>
#include <dispatch/dispatch.h>
void *objc_autoreleasePoolPush(void); void objc_autoreleasePoolPop(void *);

int64_t _scion_ui(int op, uint64_t a, uint64_t b, uint64_t c, uint64_t d, uint64_t e);
#define U(x) ((uint64_t)(uintptr_t)(x))
static inline int64_t ui(int op, uint64_t a, uint64_t b, uint64_t c, uint64_t d, uint64_t e) { return _scion_ui(op, a, b, c, d, e); }

/* Coordinates: host pixels (top-left of the primary screen) <-> Cocoa points (bottom-left of the primary screen).
 * ponytail: global positions use the primary screen's scale; sizes use each window's own. Fine on one monitor or same-DPI
 * monitors; exact mixed-DPI placement would need per-monitor origins. */
CGFloat mw_scale0(void);      /* primary screen: points -> pixels */
CGFloat mw_height0(void);     /* primary screen height in points */
void mw_screens_changed(void);

void mw_app_activate(void);   /* starts the event pump (first window / NSApplication) */
NSWindow *mw_window_by_id(uint32_t id);
void mw_render_view_into(NSView *v, CGContextRef c, CAMetalLayer **metal);
void mw_window_event(NSWindow *w, const MwEvent *e);     /* resize, move, focus, close... */
void mw_menu_mark_dirty(void);
void mw_menu_sync(void);                                 /* sends the menu bar to the host if it changed */
void mw_menu_event(const MwEvent *e);
void mw_status_event(const MwEvent *e);
NSString *mw_status_report(void);                        /* statusbar.m: SCION_TEST_GUI */
void mw_status_test_click(int button);                   /* statusbar.m: SCION_TEST_CLICK */
NSRect mw_status_place(NSRect contentRect);              /* statusbar.m: a window opened from an icon stays on screen */
NSEvent *mw_run_event_monitors(NSEvent *e);              /* app.m: the local monitors (nil: swallowed); sets currentEvent */
BOOL mw_menu_has_key_equivalent(NSString *key, NSEventModifierFlags mods);
NSEvent *mw_event_from_host(const MwEvent *e, NSWindow *w);
void mw_tracking_update(NSWindow *w, NSEvent *e, BOOL exited);
void mw_event_set_area(NSEvent *e, NSTrackingArea *a);
void mw_windows_update(void);
NSMutableArray *g_windows_list(void);
void mw_get_last_mouse_delta(int32_t *dx, int32_t *dy);

/* drawing (draw.m, cgdraw.m) */
CGContextRef mw_cg(void);                                /* the current NSGraphicsContext's CGContext */
void _mwCGContextSetCTM(CGContextRef c, CGAffineTransform t);
void _mwCGContextClipToRectAligned(CGContextRef c, CGRect r); /* clip box rounded to device pixels (cheap) */
void _mwCGContextClipToAlphaMask(CGContextRef c, const uint8_t *alpha, size_t w, size_t h);
/* opt-in UI/render profiling (SCION_UI_PROF=1; zero overhead when off) */
int mw_ui_prof_enabled(void);
void mw_ui_prof_render(double ms, uint64_t pixels);
void mw_ui_prof_inval(int kind); /* 0=display 1=layer 2=layout 3=suppressed 4=updateLayer */
void mw_ui_prof_event(int kind); /* 0=move 1=coalesced 2=enter 3=exit 4=click */
/* opt-in UI lifecycle/layout diagnostics (SCION_UI_DIAG=1; zero overhead when off) */
int mw_ui_diag_enabled(void);
int mw_kb_diag_enabled(void);
void mw_kb_diag_log_event(NSWindow *w, NSEvent *e);
void mw_ctrl_prof_tick(int kind); /* 0=dh_raster 1=dh_hit 2=seg_bind_push */
void mw_slider_bind_cell(NSSlider *s, NSSliderCell *cell);
/* opt-in memory & CPU profiler (SCION_MEM_PROF=1; zero overhead when off) */
int mw_mem_prof_enabled(void);
void mw_perf_note_visibility(NSWindow *w, BOOL wasVisible, BOOL nowVisible);
void mw_perf_note_tracking_update(void);
void mw_perf_note_layout_skip(void);
double mw_perf_layout_begin(void);
void mw_perf_layout_end(double t0);
void mw_perf_layout_solver(double build_ms, double solve_ms, double apply_ms, uint64_t vars, uint64_t terms, uint64_t nnz, uint64_t comps, uint64_t rounds, uint64_t cache_hit, uint64_t changed);
void mw_perf_note_needs_render(NSWindow *w);
double mw_perf_event_begin(void);
void mw_perf_event_end(NSWindow *w, double t0);
double mw_perf_render_begin(void);
void mw_perf_render_end(NSWindow *w, double t0);
NSSize mw_text_size(NSString *s, NSFont *f);             /* points; one line per '\n' */
NSSize mw_text_size_wrapped(NSString *s, NSFont *f, CGFloat maxWidth);
void mw_font_metrics(NSFont *f, CGFloat *ascent, CGFloat *descent);
/* an alignment as archived (nibs) and as CoreText has it (1 right, 2 center) -> this architecture's NSTextAlignment */
static inline NSTextAlignment mw_alignment(NSInteger v) { return v == 1 ? NSTextAlignmentRight : v == 2 ? NSTextAlignmentCenter : (NSTextAlignment)v; }
static inline uint8_t mw_ct_alignment(NSTextAlignment a) { return a == NSTextAlignmentRight ? 1 : a == NSTextAlignmentCenter ? 2 : (uint8_t)a; }
CGFloat mw_text_width(NSString *s, NSFont *f);            /* one line, points */
void mw_draw_invalidate_text_caches(void);
void mw_coretext_invalidate_advances(void);
/* one line, its baseline's left end at p (user space), upright, in col (NULL: the context's fill color) */
void mw_draw_text_line(CGContextRef c, NSString *s, NSFont *f, CGColorRef col, CGPoint p);
/* coretext.m: attributed strings, laid out with their runs and paragraph styles (r: top-left in flipped views) */
void mw_attr_draw(NSAttributedString *s, NSRect r, BOOL wrap);
NSSize mw_attr_size(NSAttributedString *s, CGFloat maxWidth);
/* a string's lines wrapped at a width (0: not wrapped); positions are from the text's top-left, y down */
@interface _MWTextLayout : NSObject { @public NSArray *lines; CGFloat *base, *x, height; NSUInteger length; BOOL trailing_newline; } @end
_MWTextLayout *mw_text_layout(NSAttributedString *s, CGFloat width);
void mw_text_layout_draw(_MWTextLayout *t, NSPoint topLeft);
NSRect mw_text_caret(_MWTextLayout *t, NSUInteger index, NSFont *emptyFont);
NSUInteger mw_text_index(_MWTextLayout *t, NSPoint p);
NSUInteger mw_text_vertical(_MWTextLayout *t, NSUInteger index, int dir, NSFont *f);
NSArray<NSValue *> *mw_text_rects(_MWTextLayout *t, NSRange r);
/* text in a rect of the current context: wraps unless lb truncates or clips; vcenter centers the block vertically */
void mw_draw_text_in(NSString *s, NSRect r, NSFont *f, NSColor *c, NSTextAlignment a, NSLineBreakMode lb, BOOL wrap, BOOL vcenter);
NSImage *mw_catalog_image(NSString *name, NSBundle *bundle);   /* assets.m: an image of a bundle's Assets.car (nil: main) */
void mw_draw_image(NSImage *i, NSRect r, NSColor *tint, CGFloat alpha); /* upright; tint: template images (nil: labelColor) */
void mw_render_window(NSWindow *w);                      /* composites the views, presents (or overlays a CAMetalLayer) */
void mw_fill_round(NSRect r, CGFloat radius, NSColor *c);
void mw_stroke_round(NSRect r, CGFloat radius, CGFloat width, NSColor *c);
void mw_solve_layout(NSView *root);                      /* layout.m: Auto Layout for the subtree */
NSSize mw_fitting_size(NSView *root);                    /* layout.m: non-mutating Auto Layout fitting size */
void mw_layout_view_dealloc(NSView *v);                  /* layout.m: invalidate cached solver plans for v */
NSViewController *mw_view_controller_for_view(NSView *v); /* perf.m: owning NSViewController of v (if any) */
void mw_binding_push(id control, NSString *binding, id value); /* misc.m: push control edits to bound model */
void mw_cache_display(NSView *v, NSRect r, NSBitmapImageRep *rep);
NSMenuItem *mw_popup_choose(NSMenu *m, NSWindow *w, NSPoint p); /* menu.m: the chosen item (its action not performed) */
NSArray *mw_menu_items(NSMenu *m, MwMenuItem **items);  /* menu.m: m's visible items, depth first ([item, level] rows), and
                                                           as MwMenuItems with ids 1.. (calloc'd: free them) */

typedef NS_ENUM(NSUInteger, NSTextFieldBezelStyle) {
    NSTextFieldSquareBezel = 0,
    NSTextFieldRoundedBezel = 1
};
typedef NS_ENUM(NSUInteger, NSSliderType) {
    NSSliderTypeLinear = 0,
    NSSliderTypeCircular = 1
};
typedef NS_ENUM(NSUInteger, NSTickMarkPosition) {
    NSTickMarkPositionBelow = 0,
    NSTickMarkPositionAbove = 1,
    NSTickMarkPositionLeading = NSTickMarkPositionAbove,
    NSTickMarkPositionTrailing = NSTickMarkPositionBelow
};

@interface NSBitmapImageRep (MWInternal)
- (instancetype)_mwInitWidth:(size_t)w height:(size_t)h;   /* RGBA premultiplied, zeroed */
- (CGContextRef)_mwNewCGContext;                          /* draws into the pixels; CTM in points */
@end
@interface NSImage (MWInternal)
- (NSString *)_mwSymbol;
@end
/* tooltip.m explicit lifecycle hooks (zero swizzles) */
void mw_tooltip_note_set_tooltip(NSView *v, BOOL had, BOOL has);
void mw_tooltip_view_invalidated(NSView *v);
void mw_tooltip_view_dealloc(NSView *v);
void mw_tooltip_window_pre_event(NSWindow *w, NSEvent *e);
void mw_tooltip_window_post_event(NSWindow *w, NSEvent *e);
void mw_tooltip_window_hidden(NSWindow *w);

/* toolbar.m explicit host helpers */
CGFloat mw_toolbar_height_for_window(NSWindow *w);
NSView *mw_window_host_view(NSWindow *w, BOOL create);
void mw_window_sync_toolbar_host(NSWindow *w);
BOOL mw_window_handle_toolbar_event(NSWindow *w, NSEvent *e);

@interface NSEvent (MWToolbarAdjust)
- (void)_mwAdjustForToolbarHeight:(CGFloat)tbh;
@end

@interface NSWindow (MWInternal)
- (uint32_t)_mwId;
- (uint64_t)_mwHwnd;
- (void)_mwHandleMouse:(NSEvent *)e;
- (NSMutableSet *)_mwInside;
- (void)_mwSetNeedsRender;
- (BOOL)_mwIsRendering;
- (CGFloat)_mwToolbarHeight;
- (void)_mwSyncToolbarHost;
- (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)selector;
@end
@interface NSLayoutConstraint (MWInternal) - (void)_mwSetActiveFlag:(BOOL)a; @end
@interface NSSegmentedControl (MWInternal)
- (NSString *)toolTipForSegment:(NSInteger)s;
- (NSMenu *)menuForSegment:(NSInteger)s;
@end
@interface NSTextField (MWInternal)
- (void)_mwSetWraps:(BOOL)w;
- (NSTextFieldBezelStyle)bezelStyle;
- (void)setBezelStyle:(NSTextFieldBezelStyle)s;
@end
@interface NSSliderCell (MWSliderCompat)
@property NSSliderType sliderType;
@property double minValue, maxValue, altIncrementValue;
@property NSInteger numberOfTickMarks;
@property BOOL allowsTickMarkValuesOnly;
@property NSTickMarkPosition tickMarkPosition;
@property(getter=isVertical) BOOL vertical;
@property(readonly) CGFloat knobThickness;
- (double)closestTickMarkValueToValue:(double)value;
- (double)tickMarkValueAtIndex:(NSInteger)index;
- (NSRect)rectOfTickMarkAtIndex:(NSInteger)index;
- (NSInteger)indexOfTickMarkAtPoint:(NSPoint)point;
@end
@interface NSSlider (MWSliderCompat)
@property NSSliderType sliderType;
@property NSTickMarkPosition tickMarkPosition;
- (double)closestTickMarkValueToValue:(double)value;
- (double)tickMarkValueAtIndex:(NSInteger)index;
- (NSRect)rectOfTickMarkAtIndex:(NSInteger)index;
- (NSInteger)indexOfTickMarkAtPoint:(NSPoint)point;
@end
@interface NSView (MWInternal)
- (void)_mwSetWindow:(NSWindow *)w;
- (void)_mwBackingChanged;
- (void)_mwDetachLayers;
- (void)_mwClearNeedsDisplay;
- (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)selector;
@end
@interface NSViewController (MWLifecycle)
- (void)_mwNotifyWillAppear;
- (void)_mwNotifyDidAppear;
- (void)_mwNotifyWillDisappear;
- (void)_mwNotifyDidDisappear;
@end
@interface NSGridView (MWMove)
- (void)moveColumnAtIndex:(NSInteger)fromIndex toIndex:(NSInteger)toIndex;
- (void)moveRowAtIndex:(NSInteger)fromIndex toIndex:(NSInteger)toIndex;
@end
@interface NSScreen (MWDisplayLink)
- (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)selector;
@end
@interface NSBezierPath (MWRelativeCurve)
- (void)relativeCurveToPoint:(NSPoint)p controlPoint1:(NSPoint)a controlPoint2:(NSPoint)b;
@end
@interface NSMenuItem (MWImageVisibility)
@property NSInteger preferredImageVisibility;
- (BOOL)_mwIsSectionHeader;
@end
@interface NSMenu (MWInternal)
- (void)_mwChanged;
- (void)_mwSetPopUpButton:(NSPopUpButton *)b;
- (NSPopUpButton *)_mwPopUpButton;
@end
@interface CALayer (MWHost)
- (void)_mwSetHostWindow:(uint64_t)hwnd;
- (void)_mwSetOverlay:(const void *)bgra width:(NSUInteger)w height:(NSUInteger)h; /* CAMetalLayer: views drawn over the Metal image */
@end
@interface NSRunLoop (MWRunLoop)
- (int)_pass; - (int)_passInMode:(NSString *)m;
- (NSTimeInterval)_nextTimer;
- (NSTimeInterval)_nextTimerInMode:(NSString *)m;
@end

/* nib.m */
NSView *mw_nib_init_view(NSView *self, NSCoder *c);
void mw_load_main_nib(void);
/* document.m */
id mw_document_controller_if_any(void);
void mw_open_launch_documents(void);
@interface NSWindow (MWRoot) - (NSView *)_mwRootView; - (BOOL)_mwTransparent; - (void)_mwSetTransparent:(BOOL)t; @end
@interface NSWindow (MWNoMenu) - (void)_mwSetNoMenu:(BOOL)f; @end
