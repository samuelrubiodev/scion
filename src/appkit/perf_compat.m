/* perf_compat.m — Layout dirty-checking, visibility lifecycle, and extended SCION_UI_PROF telemetry.
 * Guest Objective-C MRC (-fno-objc-arc). Clean-room implementation. */
#import "internal.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void mw_perf_swizzle(Class cls, SEL orig, SEL repl) {
    Method ma = class_getInstanceMethod(cls, orig);
    Method mb = class_getInstanceMethod(cls, repl);
    if (!ma || !mb) return;
    if (class_addMethod(cls, orig, method_getImplementation(mb), method_getTypeEncoding(mb))) {
        class_replaceMethod(cls, repl, method_getImplementation(ma), method_getTypeEncoding(ma));
    } else {
        method_exchangeImplementations(ma, mb);
    }
}

/* ======================================================================= Extended SCION_UI_PROF (opt-in, zero cost when off) */
#define MW_PROF_MAX_WINS 16

typedef struct {
    uint32_t wid;
    int vis;
    uint64_t renders, events, shows, hides;
    double render_ms, render_max_ms;
    double event_ms, event_max_ms;
    char title[48];
} MwWinProf;

static MwWinProf g_wprof[MW_PROF_MAX_WINS];
static int g_wprof_n;
static int g_perf_prof_started;
static double g_perf_prof_t0;
static uint64_t g_prof_layout_run, g_prof_layout_skip;
static double g_prof_layout_ms, g_prof_layout_max_ms;
static uint64_t g_prof_ev_n;
static double g_prof_ev_ms, g_prof_ev_max_ms;
static uint64_t g_prof_ren_n, g_prof_lat_n;
static double g_prof_ren_ms, g_prof_ren_max_ms;
static double g_prof_lat_ms, g_prof_lat_max_ms;
static double g_prof_last_ev_ts;
static int64_t g_prof_dl_active;
static uint64_t g_prof_dl_created, g_prof_dl_inval;
static uint64_t g_prof_track_upd;

static MwWinProf *mw_wprof_get(NSWindow *w) {
    if (!w) return NULL;
    uint32_t wid = [w _mwId];
    for (int i = 0; i < g_wprof_n; i++) {
        if (g_wprof[i].wid == wid) {
            g_wprof[i].vis = w.isVisible ? 1 : 0;
            if (w.title.length && !g_wprof[i].title[0]) {
                snprintf(g_wprof[i].title, sizeof(g_wprof[i].title), "%s", [w.title UTF8String]);
            }
            return &g_wprof[i];
        }
    }
    if (g_wprof_n >= MW_PROF_MAX_WINS) return NULL;
    MwWinProf *p = &g_wprof[g_wprof_n++];
    memset(p, 0, sizeof(*p));
    p->wid = wid;
    p->vis = w.isVisible ? 1 : 0;
    if (w.title.length) snprintf(p->title, sizeof(p->title), "%s", [w.title UTF8String]);
    return p;
}

static void mw_perf_prof_dump(const char *tag) {
    if (!mw_ui_prof_enabled()) return;
    double elapsed = g_perf_prof_t0 > 0 ? (CACurrentMediaTime() - g_perf_prof_t0) : 0.0;
    double lAvg = g_prof_layout_run ? g_prof_layout_ms / (double)g_prof_layout_run : 0.0;
    double eAvg = g_prof_ev_n ? g_prof_ev_ms / (double)g_prof_ev_n : 0.0;
    double rAvg = g_prof_ren_n ? g_prof_ren_ms / (double)g_prof_ren_n : 0.0;
    double latAvg = g_prof_lat_n ? g_prof_lat_ms / (double)g_prof_lat_n : 0.0;
    fprintf(stderr,
            "[ui-prof-detail %s t=%.2fs] layout(run=%llu skip=%llu avg=%.2fms max=%.2fms tot=%.1fms) "
            "ev(n=%llu avg=%.2fms max=%.2fms tot=%.1fms) "
            "ren(n=%llu avg=%.2fms max=%.2fms tot=%.1fms lat=%.2f/%.2fms) "
            "dl(active=%lld add=%llu inv=%llu) trackUpd=%llu\n",
            tag, elapsed,
            (unsigned long long)g_prof_layout_run, (unsigned long long)g_prof_layout_skip,
            lAvg, g_prof_layout_max_ms, g_prof_layout_ms,
            (unsigned long long)g_prof_ev_n, eAvg, g_prof_ev_max_ms, g_prof_ev_ms,
            (unsigned long long)g_prof_ren_n, rAvg, g_prof_ren_max_ms, g_prof_ren_ms,
            latAvg, g_prof_lat_max_ms,
            (long long)g_prof_dl_active, (unsigned long long)g_prof_dl_created, (unsigned long long)g_prof_dl_inval, (unsigned long long)g_prof_track_upd);
    for (int i = 0; i < g_wprof_n; i++) {
        MwWinProf *p = &g_wprof[i];
        if (!p->renders && !p->events && !p->shows && !p->hides) continue;
        double wrAvg = p->renders ? p->render_ms / (double)p->renders : 0.0;
        double weAvg = p->events ? p->event_ms / (double)p->events : 0.0;
        fprintf(stderr,
                "  [ui-prof-win wid=%u vis=%d show=%llu hide=%llu] ren=%llu(avg=%.2fms max=%.2fms) "
                "ev=%llu(avg=%.2fms max=%.2fms) title=\"%s\"\n",
                p->wid, p->vis, (unsigned long long)p->shows, (unsigned long long)p->hides,
                (unsigned long long)p->renders, wrAvg, p->render_max_ms,
                (unsigned long long)p->events, weAvg, p->event_max_ms,
                p->title);
    }
    fflush(stderr);
}

static void mw_perf_prof_exit(void) { mw_perf_prof_dump("exit"); }

@interface _MWPerfProfTimer : NSObject
@end
@implementation _MWPerfProfTimer
- (void)tick:(NSTimer *)t { mw_perf_prof_dump("5s"); }
@end

static void mw_perf_prof_ensure_started(void) {
    if (g_perf_prof_started || !mw_ui_prof_enabled()) return;
    g_perf_prof_started = 1;
    g_perf_prof_t0 = CACurrentMediaTime();
    atexit(mw_perf_prof_exit);
    _MWPerfProfTimer *tgt = [[_MWPerfProfTimer alloc] init]; /* intentional process-lifetime singleton */
    NSTimer *tm = [NSTimer timerWithTimeInterval:5.0 target:tgt selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:tm forMode:NSRunLoopCommonModes];
}

/* ======================================================================= NSView layout dirty-check */
static BOOL mw_subtree_needs_layout(NSView *v) {
    if (v.needsLayout) return YES;
    for (NSView *sub in v.subviews) {
        if (mw_subtree_needs_layout(sub)) return YES;
    }
    return NO;
}

static const char kMWViewControllerKey = 0;
static const char kMWNeedsTrackingUpdateKey = 0;
NSViewController *mw_view_controller_for_view(NSView *v) {
    return v ? objc_getAssociatedObject(v, &kMWViewControllerKey) : nil;
}

static void mw_mark_tracking_dirty(NSView *v) {
    for (NSView *cur = v; cur; cur = cur.superview) {
        if (objc_getAssociatedObject(cur, &kMWNeedsTrackingUpdateKey)) break;
        objc_setAssociatedObject(cur, &kMWNeedsTrackingUpdateKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void mw_flush_tracking_updates(NSView *v) {
    if (!v || !objc_getAssociatedObject(v, &kMWNeedsTrackingUpdateKey)) return;
    objc_setAssociatedObject(v, &kMWNeedsTrackingUpdateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (NSView *sub in [[v.subviews copy] autorelease]) {
        mw_flush_tracking_updates(sub);
    }
    if (v.window) {
        if (mw_ui_prof_enabled()) g_prof_track_upd++;
        [v updateTrackingAreas];
    }
}

@implementation NSView (MWPerfCompat)
- (void)_mwPerfLayoutSubtreeIfNeeded {
    static int depth;
    if (!depth) {
        if (!mw_subtree_needs_layout(self)) {
            if (objc_getAssociatedObject(self, &kMWNeedsTrackingUpdateKey)) {
                mw_flush_tracking_updates(self);
            }
            if (mw_ui_prof_enabled()) {
                mw_perf_prof_ensure_started();
                g_prof_layout_skip++;
            }
            return;
        }
        int prof = mw_ui_prof_enabled();
        double t0 = 0.0;
        if (prof) {
            mw_perf_prof_ensure_started();
            t0 = CACurrentMediaTime();
        }
        depth++;
        [self _mwPerfLayoutSubtreeIfNeeded];
        depth--;
        if (objc_getAssociatedObject(self, &kMWNeedsTrackingUpdateKey)) {
            mw_flush_tracking_updates(self);
        }
        if (prof) {
            double ms = (CACurrentMediaTime() - t0) * 1000.0;
            g_prof_layout_run++;
            g_prof_layout_ms += ms;
            if (ms > g_prof_layout_max_ms) g_prof_layout_max_ms = ms;
        }
        return;
    }
    depth++;
    [self _mwPerfLayoutSubtreeIfNeeded];
    depth--;
}

- (void)_mwPerfViewLayout {
    NSViewController *vc = mw_view_controller_for_view(self);
    if (vc) [vc viewWillLayout];
    [self _mwPerfViewLayout];
    if (vc) [vc viewDidLayout];
}

- (void)_mwPerfSetFrameSize:(NSSize)s {
    NSSize old = self.frame.size;
    [self _mwPerfSetFrameSize:s];
    if (!NSEqualSizes(old, self.frame.size)) {
        mw_mark_tracking_dirty(self);
    }
}

- (void)_mwPerfSetFrameOrigin:(NSPoint)p {
    NSPoint old = self.frame.origin;
    [self _mwPerfSetFrameOrigin:p];
    if (!NSEqualPoints(old, self.frame.origin)) {
        mw_mark_tracking_dirty(self);
    }
}

- (void)_mwPerfRemoveTrackingArea:(NSTrackingArea *)a {
    if (a && self.window) {
        [[self.window _mwInside] removeObject:[NSValue valueWithPointer:a]];
    }
    [self _mwPerfRemoveTrackingArea:a];
}

- (void)_mwPerfSetHidden:(BOOL)h {
    BOOL old = self.isHidden;
    [self _mwPerfSetHidden:h];
    if (old != h && self.superview) {
        self.superview.needsLayout = YES;
    }
}
@end

/* ======================================================================= NSViewController view & preferredContentSize */
@implementation NSViewController (MWPerfCompat)
- (NSView *)_mwPerfView {
    NSView *v = [self _mwPerfView];
    if (v && !objc_getAssociatedObject(v, &kMWViewControllerKey)) {
        objc_setAssociatedObject(v, &kMWViewControllerKey, self, OBJC_ASSOCIATION_ASSIGN);
    }
    return v;
}

- (void)_mwPerfSetView:(NSView *)v {
    if (self.isViewLoaded) {
        NSView *old = [self _mwPerfView];
        if (old && old != v && objc_getAssociatedObject(old, &kMWViewControllerKey) == self) {
            objc_setAssociatedObject(old, &kMWViewControllerKey, nil, OBJC_ASSOCIATION_ASSIGN);
        }
    }
    [self _mwPerfSetView:v];
    if (v) objc_setAssociatedObject(v, &kMWViewControllerKey, self, OBJC_ASSOCIATION_ASSIGN);
}

- (void)_mwPerfSetPreferredContentSize:(NSSize)s {
    NSSize old = self.preferredContentSize;
    [self _mwPerfSetPreferredContentSize:s];
    if (self.isViewLoaded && (fabs(old.width - s.width) > 1e-4 || fabs(old.height - s.height) > 1e-4)) {
        NSView *v = [self _mwPerfView];
        if (v) {
            v.needsLayout = YES;
            if (v.superview) v.superview.needsLayout = YES;
        }
    }
}

- (void)_mwPerfVCDealloc {
    if (self.isViewLoaded) {
        NSView *v = [self _mwPerfView];
        if (v && objc_getAssociatedObject(v, &kMWViewControllerKey) == self) {
            objc_setAssociatedObject(v, &kMWViewControllerKey, nil, OBJC_ASSOCIATION_ASSIGN);
        }
    }
    [self _mwPerfVCDealloc];
}
@end

/* ======================================================================= NSWindow visibility, render & event profiling */
@interface NSWindow (MWPerfDecl)
- (void)_mwRenderNow;
- (void)_mwShow:(int)how;
@end

@implementation NSWindow (MWPerfCompat)
- (void)_mwPerfShow:(int)how {
    BOOL wasVisible = self.isVisible;
    if (how == 0 && wasVisible) {
        /* Clear active tracking areas and deliver mouseExited: on hide even
         * when the window is non-activating or already resigned key. */
        mw_tracking_update(self, nil, YES);
    }
    [self _mwPerfShow:how];
    BOOL nowVisible = self.isVisible;
    if (wasVisible != nowVisible) {
        if (mw_ui_prof_enabled()) {
            mw_perf_prof_ensure_started();
            MwWinProf *wp = mw_wprof_get(self);
            if (wp) {
                if (nowVisible) wp->shows++;
                else wp->hides++;
            }
            double elapsed = g_perf_prof_t0 > 0 ? (CACurrentMediaTime() - g_perf_prof_t0) : 0.0;
            fprintf(stderr, "[ui-prof-vis t=%.2fs] wid=%u %s vis=%d->%d title=\"%s\"\n",
                    elapsed, [self _mwId], nowVisible ? "show" : "hide",
                    wasVisible ? 1 : 0, nowVisible ? 1 : 0,
                    self.title.length ? [self.title UTF8String] : "");
            fflush(stderr);
        }
        [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidChangeOcclusionStateNotification
                                                            object:self];
    }
}

- (void)_mwPerfSendEvent:(NSEvent *)e {
    int prof = mw_ui_prof_enabled();
    double t0 = 0.0;
    if (prof) {
        mw_perf_prof_ensure_started();
        t0 = CACurrentMediaTime();
        g_prof_last_ev_ts = t0;
    }
    [self _mwPerfSendEvent:e];
    if (prof) {
        double ms = (CACurrentMediaTime() - t0) * 1000.0;
        g_prof_ev_n++;
        g_prof_ev_ms += ms;
        if (ms > g_prof_ev_max_ms) g_prof_ev_max_ms = ms;
        MwWinProf *wp = mw_wprof_get(self);
        if (wp) {
            wp->events++;
            wp->event_ms += ms;
            if (ms > wp->event_max_ms) wp->event_max_ms = ms;
        }
    }
}

- (void)_mwPerfRenderNow {
    int prof = mw_ui_prof_enabled();
    double t0 = 0.0;
    if (prof) {
        mw_perf_prof_ensure_started();
        t0 = CACurrentMediaTime();
    }
    [self _mwPerfRenderNow];
    if (prof) {
        double now = CACurrentMediaTime();
        double ms = (now - t0) * 1000.0;
        g_prof_ren_n++;
        g_prof_ren_ms += ms;
        if (ms > g_prof_ren_max_ms) g_prof_ren_max_ms = ms;
        if (g_prof_last_ev_ts > 0.0) {
            double lat = (now - g_prof_last_ev_ts) * 1000.0;
            g_prof_last_ev_ts = 0.0;
            g_prof_lat_n++;
            g_prof_lat_ms += lat;
            if (lat > g_prof_lat_max_ms) g_prof_lat_max_ms = lat;
        }
        MwWinProf *wp = mw_wprof_get(self);
        if (wp) {
            wp->renders++;
            wp->render_ms += ms;
            if (ms > wp->render_max_ms) wp->render_max_ms = ms;
        }
    }
}
@end

/* ======================================================================= CADisplayLink active count profiling */
static const char kDLActiveKey = 0;
static void (*g_orig_dl_add)(id, SEL, NSRunLoop *, NSRunLoopMode);
static void (*g_orig_dl_inval)(id, SEL);

static void mw_perf_dl_add(id self, SEL _cmd, NSRunLoop *rl, NSRunLoopMode mode) {
    if (mw_ui_prof_enabled() && !objc_getAssociatedObject(self, &kDLActiveKey)) {
        mw_perf_prof_ensure_started();
        objc_setAssociatedObject(self, &kDLActiveKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        g_prof_dl_active++;
        g_prof_dl_created++;
    }
    if (g_orig_dl_add) g_orig_dl_add(self, _cmd, rl, mode);
}

static void mw_perf_dl_inval(id self, SEL _cmd) {
    if (objc_getAssociatedObject(self, &kDLActiveKey)) {
        objc_setAssociatedObject(self, &kDLActiveKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (g_prof_dl_active > 0) g_prof_dl_active--;
        g_prof_dl_inval++;
    }
    if (g_orig_dl_inval) g_orig_dl_inval(self, _cmd);
}

/* ======================================================================= Bootstrap (+load) */
@interface _MWPerfCompatBootstrap : NSObject @end
@implementation _MWPerfCompatBootstrap
+ (void)load {
    mw_perf_swizzle([NSView class], @selector(layoutSubtreeIfNeeded), @selector(_mwPerfLayoutSubtreeIfNeeded));
    mw_perf_swizzle([NSView class], @selector(layout), @selector(_mwPerfViewLayout));
    mw_perf_swizzle([NSView class], @selector(setFrameSize:), @selector(_mwPerfSetFrameSize:));
    mw_perf_swizzle([NSView class], @selector(setFrameOrigin:), @selector(_mwPerfSetFrameOrigin:));
    mw_perf_swizzle([NSView class], @selector(removeTrackingArea:), @selector(_mwPerfRemoveTrackingArea:));
    mw_perf_swizzle([NSView class], @selector(setHidden:), @selector(_mwPerfSetHidden:));
    mw_perf_swizzle([NSViewController class], @selector(view), @selector(_mwPerfView));
    mw_perf_swizzle([NSViewController class], @selector(setView:), @selector(_mwPerfSetView:));
    mw_perf_swizzle([NSViewController class], @selector(setPreferredContentSize:), @selector(_mwPerfSetPreferredContentSize:));
    mw_perf_swizzle([NSViewController class], @selector(dealloc), @selector(_mwPerfVCDealloc));
    mw_perf_swizzle([NSWindow class], @selector(_mwShow:), @selector(_mwPerfShow:));
    mw_perf_swizzle([NSWindow class], @selector(sendEvent:), @selector(_mwPerfSendEvent:));
    mw_perf_swizzle([NSWindow class], @selector(_mwRenderNow), @selector(_mwPerfRenderNow));

    Class dlCls = NSClassFromString(@"CADisplayLink");
    if (dlCls) {
        Method ma = class_getInstanceMethod(dlCls, @selector(addToRunLoop:forMode:));
        if (ma) {
            g_orig_dl_add = (void (*)(id, SEL, NSRunLoop *, NSRunLoopMode))method_getImplementation(ma);
            method_setImplementation(ma, (IMP)mw_perf_dl_add);
        }
        Method mi = class_getInstanceMethod(dlCls, @selector(invalidate));
        if (mi) {
            g_orig_dl_inval = (void (*)(id, SEL))method_getImplementation(mi);
            method_setImplementation(mi, (IMP)mw_perf_dl_inval);
        }
    }
}
@end
