/* perf_compat.m — Layout dirty-checking, visibility lifecycle, text-mask cache, SCION_UI_PROF, and SCION_MEM_PROF telemetry.
 * Guest Objective-C MRC (-fno-objc-arc). Clean-room implementation. */
#import "internal.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern void mw_draw_text_line_uncached(CGContextRef c, NSString *s, NSFont *f, CGColorRef col, CGPoint p);

/* ======================================================================= Bounded text-line alpha-mask cache
 * Avoids repeated UI_TEXT hostcalls and GDI/FreeType rasterization when redrawing unchanged strings. */
@interface _MWPerfTextMask : NSObject {
    @public
    CGImageRef img;
    uint32_t w, h, pad;
    float descent;
    size_t bytes;
}
@end
@implementation _MWPerfTextMask
- (void)dealloc { CGImageRelease(img); [super dealloc]; }
@end

static NSMutableDictionary *g_text_mask_cache;
static uint64_t g_text_mask_bytes;
#define MW_TEXT_CACHE_MAX_ENTRIES 512
#define MW_TEXT_CACHE_MAX_BYTES (4ull * 1024ull * 1024ull)

static void mw_perf_free_mask(void *info, const void *data, size_t size) {
    (void)info; (void)size;
    free((void *)data);
}

static uint32_t mw_perf_css_weight(NSFont *f) {
    CGFloat w = f.weight;
    return w <= -0.6 ? 200 : w <= -0.3 ? 300 : w < 0.2 ? 400 : w < 0.28 ? 500 : w < 0.35 ? 600 : w < 0.5 ? 700 : 800;
}

void mw_draw_text_line(CGContextRef c, NSString *s, NSFont *f, CGColorRef col, CGPoint p) {
    if (!c || ![s length]) return;
    if ([s length] > 256) {
        mw_draw_text_line_uncached(c, s, f, col, p);
        return;
    }
    if (!f) f = [NSFont systemFontOfSize:[NSFont systemFontSize]];
    CGAffineTransform m = CGContextGetCTM(c);
    CGFloat sc = sqrt(fabs(m.a * m.d - m.b * m.c));
    if (sc <= 0) return;
    uint32_t weight = mw_perf_css_weight(f);
    uint32_t flags = f.isFixedPitch ? UI_TEXT_MONO : 0;
    NSString *k = [NSString stringWithFormat:@"%@\x1f%.2f\x1f%u\x1f%u\x1f%@",
                   f.fontName, f.pointSize * sc, weight, flags, s];
    _MWPerfTextMask *tm = g_text_mask_cache[k];
    if (!tm) {
        MwText t;
        memset(&t, 0, sizeof t);
        t.font = [f.fontName UTF8String];
        t.text = [s UTF8String];
        t.size = (float)(f.pointSize * sc);
        t.weight = weight;
        t.flags = flags;
        if (ui(UI_TEXT, U(&t), 0, 0, 0, 0) != 1 || !t.w || !t.h) return;
        size_t sz = (size_t)t.w * t.h;
        t.mask = malloc(sz);
        if (!t.mask) return;
        ui(UI_TEXT, U(&t), 0, 0, 0, 0);
        CGDataProviderRef dp = CGDataProviderCreateWithData(NULL, t.mask, sz, mw_perf_free_mask);
        CGImageRef img = CGImageCreate(t.w, t.h, 8, 8, t.w, NULL, kCGImageAlphaOnly, dp, NULL, false, 0);
        CGDataProviderRelease(dp);
        if (!img) return;
        tm = [[[_MWPerfTextMask alloc] init] autorelease];
        tm->img = img;
        tm->w = t.w;
        tm->h = t.h;
        tm->pad = t.pad;
        tm->descent = t.descent;
        tm->bytes = sz;
        if (!g_text_mask_cache || [g_text_mask_cache count] >= MW_TEXT_CACHE_MAX_ENTRIES ||
            g_text_mask_bytes + sz > MW_TEXT_CACHE_MAX_BYTES) {
            [g_text_mask_cache release];
            g_text_mask_cache = [[NSMutableDictionary alloc] init];
            g_text_mask_bytes = 0;
        }
        g_text_mask_cache[k] = tm;
        g_text_mask_bytes += sz;
    }
    CGPoint d = CGPointApplyAffineTransform(p, m);
    CGRect r = CGRectMake(round(d.x) - tm->pad, round(d.y) - tm->descent, tm->w, tm->h);
    CGContextSaveGState(c);
    _mwCGContextSetCTM(c, CGAffineTransformIdentity);
    if (col) CGContextSetFillColorWithColor(c, col);
    CGContextDrawImage(c, r, tm->img);
    CGContextRestoreGState(c);
}

struct ScionObjcMemStats {
    uint64_t obj_alloc, obj_dealloc;
    int64_t obj_live;
    uint64_t rc_live, rc_cap, rc_bytes;
    uint64_t assoc_live, assoc_cap, assoc_bytes;
    uint64_t weak_live, weak_cap, weak_bytes;
    uint64_t synclock_count;
    uint64_t pool_pushes, pool_pops, pool_drained, pool_cur_depth, pool_max_depth, pool_buf_bytes;
};
extern void _scion_objc_mem_tracking_set(int on);
extern void _scion_objc_mem_stats(struct ScionObjcMemStats *out);

int mw_mem_prof_enabled(void) {
    static int on = -1;
    if (on < 0) {
        const char *v = getenv("SCION_MEM_PROF");
        on = (v && *v && strcmp(v, "0") != 0) ? 1 : 0;
    }
    return on;
}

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
static double g_prof_dirty_ts;
static int64_t g_prof_dl_active;
static uint64_t g_prof_dl_created, g_prof_dl_inval;
static uint64_t g_prof_track_upd;
static NSWindow *g_notified_vis_win;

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

static uint64_t g_mp_prev_ws, g_mp_prev_priv, g_mp_prev_cpu_ns;
static double g_mp_prev_ts;
static uint64_t g_mp_peak_priv, g_mp_peak_rc_bytes;

static double to_mb(uint64_t b) { return (double)b / (1024.0 * 1024.0); }
static double to_kb(uint64_t b) { return (double)b / 1024.0; }

static void mw_mem_prof_dump(const char *tag) {
    if (!mw_mem_prof_enabled()) return;
    double now = CACurrentMediaTime();
    double elapsed = g_perf_prof_t0 > 0 ? (now - g_perf_prof_t0) : 0.0;
    MwMemStats hm;
    memset(&hm, 0, sizeof hm);
    int has_host = (ui(UI_MEM_STATS, (uint64_t)(uintptr_t)&hm, 0, 0, 0, 0) == 1);
    struct ScionObjcMemStats om;
    memset(&om, 0, sizeof om);
    _scion_objc_mem_stats(&om);

    if (hm.private_bytes > g_mp_peak_priv) g_mp_peak_priv = hm.private_bytes;
    if (om.rc_bytes > g_mp_peak_rc_bytes) g_mp_peak_rc_bytes = om.rc_bytes;

    double d_ws = g_mp_prev_ts > 0 ? ((double)((int64_t)hm.working_set - (int64_t)g_mp_prev_ws) / (1024.0 * 1024.0)) : 0.0;
    double d_priv = g_mp_prev_ts > 0 ? ((double)((int64_t)hm.private_bytes - (int64_t)g_mp_prev_priv) / (1024.0 * 1024.0)) : 0.0;
    uint64_t cpu_tot = hm.cpu_user_ns + hm.cpu_kernel_ns;
    double cpu_pct = 0.0;
    if ((hm.flags & MW_MEM_HAS_CPU_TIME) && g_mp_prev_ts > 0 && now > g_mp_prev_ts) {
        cpu_pct = 100.0 * (double)(cpu_tot - g_mp_prev_cpu_ns) / ((now - g_mp_prev_ts) * 1e9);
    }

    if (has_host) {
        fprintf(stderr,
                "[mem-prof %s t=%.2fs arch=%s] ws=%.2fMB(d=%+.2f peak=%.2f) priv_bytes=%.2fMB(d=%+.2f peak=%.2f)",
                tag, elapsed, hm.is_arm64 ? "arm64" : "x86_64",
                to_mb(hm.working_set), d_ws, to_mb(hm.peak_working_set),
                to_mb(hm.private_bytes), d_priv, to_mb(g_mp_peak_priv));
        if (hm.flags & MW_MEM_HAS_PRIV_WS)
            fprintf(stderr, " priv_ws=%.2fMB", to_mb(hm.private_ws));
        if (hm.flags & MW_MEM_HAS_VM_BREAKDOWN)
            fprintf(stderr, " vm(res=%.1fMB com=%.1fMB priv_data=%.2fMB exec_jit=%.2fMB mapped=%.2fMB img=%.2fMB)",
                    to_mb(hm.vm_reserved), to_mb(hm.vm_committed), to_mb(hm.private_data_bytes),
                    to_mb(hm.exec_jit_bytes), to_mb(hm.shared_mapped_bytes), to_mb(hm.image_mapped_bytes));
        if (hm.flags & MW_MEM_HAS_ALLOCATOR)
            fprintf(stderr, " heap(used=%.2fMB retained=%.2fMB)", to_mb(hm.alloc_in_use), to_mb(hm.alloc_retained));
        if (hm.flags & MW_MEM_HAS_CPU_TIME)
            fprintf(stderr, " cpu=%.1f%%(u=%.2fs k=%.2fs)", cpu_pct, hm.cpu_user_ns / 1e9, hm.cpu_kernel_ns / 1e9);
        fprintf(stderr, "\n");
        if (hm.flags & MW_MEM_HAS_JIT) {
            fprintf(stderr,
                    "  [mem-prof-jit] jits=%u(spare=%u) cfg=%.1fMB inv=%llu alias=%llu slow_cb=%llu code_rd=%llu\n",
                    hm.jit_created, hm.jit_spare, to_mb(hm.jit_cfg_cache_bytes),
                    (unsigned long long)hm.jit_inv_log, (unsigned long long)hm.jit_aliases,
                    (unsigned long long)hm.jit_callbacks, (unsigned long long)hm.jit_code_reads);
        }
    }
    fprintf(stderr,
            "  [mem-prof-objc] objs(live=%lld alloc=%llu dealloc=%llu) rc(live=%llu cap=%llu %.1fKB peak=%.1fKB) "
            "assoc(live=%llu cap=%llu %.1fKB) weak(live=%llu %.1fKB) sync=%llu pool(d=%llu max=%llu drain=%llu %.1fKB)\n",
            (long long)om.obj_live, (unsigned long long)om.obj_alloc, (unsigned long long)om.obj_dealloc,
            (unsigned long long)om.rc_live, (unsigned long long)om.rc_cap, to_kb(om.rc_bytes), to_kb(g_mp_peak_rc_bytes),
            (unsigned long long)om.assoc_live, (unsigned long long)om.assoc_cap, to_kb(om.assoc_bytes),
            (unsigned long long)om.weak_live, to_kb(om.weak_bytes), (unsigned long long)om.synclock_count,
            (unsigned long long)om.pool_cur_depth, (unsigned long long)om.pool_max_depth,
            (unsigned long long)om.pool_drained, to_kb(om.pool_buf_bytes));
    NSUInteger win_total = [g_windows_list() count], win_vis = 0;
    for (NSWindow *w in g_windows_list()) if (w.isVisible) win_vis++;
    fprintf(stderr,
            "  [mem-prof-ui] wins(guest=%lu/%lu) text_cache=(%lu/%.1fKB) dl=%lld\n",
            (unsigned long)win_vis, (unsigned long)win_total,
            (unsigned long)[g_text_mask_cache count], to_kb(g_text_mask_bytes),
            (long long)g_prof_dl_active);
    fflush(stderr);
    g_mp_prev_ws = hm.working_set;
    g_mp_prev_priv = hm.private_bytes;
    g_mp_prev_cpu_ns = cpu_tot;
    g_mp_prev_ts = now;
}

static void mw_perf_prof_exit(void) {
    mw_perf_prof_dump("exit");
    mw_mem_prof_dump("exit");
}

@interface _MWPerfProfTimer : NSObject
@end
@implementation _MWPerfProfTimer
- (void)tick:(NSTimer *)t {
    mw_perf_prof_dump("5s");
    mw_mem_prof_dump("5s");
}
@end

static void mw_perf_prof_ensure_started(void) {
    if (g_perf_prof_started || (!mw_ui_prof_enabled() && !mw_mem_prof_enabled())) return;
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

void mw_perf_note_visibility(NSWindow *w, BOOL wasVisible, BOOL nowVisible) {
    if (!w || wasVisible == nowVisible) return;
    g_notified_vis_win = w;
    if (!nowVisible) g_prof_dirty_ts = 0.0;
    if (mw_ui_prof_enabled() || mw_mem_prof_enabled()) mw_perf_prof_ensure_started();
    if (mw_ui_prof_enabled()) {
        MwWinProf *wp = mw_wprof_get(w);
        if (wp) {
            wp->vis = nowVisible ? 1 : 0;
            if (nowVisible) wp->shows++;
            else wp->hides++;
        }
        double elapsed = g_perf_prof_t0 > 0 ? (CACurrentMediaTime() - g_perf_prof_t0) : 0.0;
        fprintf(stderr, "[ui-prof-vis t=%.2fs] wid=%u %s vis=%d->%d title=\"%s\"\n",
                elapsed, [w _mwId], nowVisible ? "show" : "hide",
                wasVisible ? 1 : 0, nowVisible ? 1 : 0,
                w.title.length ? [w.title UTF8String] : "");
        fflush(stderr);
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidChangeOcclusionStateNotification
                                                        object:w];
}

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
        mw_perf_note_visibility(self, wasVisible, nowVisible);
    }
}

- (void)_mwPerfClose {
    BOOL wasVisible = self.isVisible;
    if (wasVisible) {
        mw_tracking_update(self, nil, YES);
    }
    NSWindow *prevNotified = g_notified_vis_win;
    g_notified_vis_win = nil;
    [self _mwPerfClose];
    BOOL nowVisible = self.isVisible;
    if (wasVisible != nowVisible && g_notified_vis_win != self) {
        mw_perf_note_visibility(self, wasVisible, nowVisible);
    }
    g_notified_vis_win = prevNotified;
}

- (void)_mwPerfSetNeedsRender {
    [self _mwPerfSetNeedsRender];
    if (mw_ui_prof_enabled() && self.isVisible && g_prof_dirty_ts == 0.0) {
        mw_perf_prof_ensure_started();
        g_prof_dirty_ts = CACurrentMediaTime();
    } else if (mw_mem_prof_enabled()) {
        mw_perf_prof_ensure_started();
    }
}

- (void)_mwPerfSendEvent:(NSEvent *)e {
    int prof = mw_ui_prof_enabled();
    double t0 = 0.0;
    if (prof) {
        mw_perf_prof_ensure_started();
        t0 = CACurrentMediaTime();
    } else if (mw_mem_prof_enabled()) {
        mw_perf_prof_ensure_started();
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
    } else if (mw_mem_prof_enabled()) {
        mw_perf_prof_ensure_started();
    }
    [self _mwPerfRenderNow];
    if (prof) {
        double now = CACurrentMediaTime();
        double ms = (now - t0) * 1000.0;
        g_prof_ren_n++;
        g_prof_ren_ms += ms;
        if (ms > g_prof_ren_max_ms) g_prof_ren_max_ms = ms;
        if (g_prof_dirty_ts > 0.0) {
            double lat = (now - g_prof_dirty_ts) * 1000.0;
            g_prof_dirty_ts = 0.0;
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
    if ((mw_ui_prof_enabled() || mw_mem_prof_enabled()) && !objc_getAssociatedObject(self, &kDLActiveKey)) {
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
    if (mw_mem_prof_enabled()) {
        _scion_objc_mem_tracking_set(1);
    }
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
    mw_perf_swizzle([NSWindow class], @selector(close), @selector(_mwPerfClose));
    mw_perf_swizzle([NSWindow class], @selector(sendEvent:), @selector(_mwPerfSendEvent:));
    mw_perf_swizzle([NSWindow class], @selector(_mwRenderNow), @selector(_mwPerfRenderNow));
    mw_perf_swizzle([NSWindow class], @selector(_mwSetNeedsRender), @selector(_mwPerfSetNeedsRender));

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
