/* perf.m — Opt-in SCION_UI_PROF, SCION_MEM_PROF, SCION_UI_DIAG, and SCION_KB_DIAG telemetry.
 * Explicit instrumentation hooks called directly from AppKit classes (zero swizzling, zero overhead when off).
 * Guest Objective-C MRC (-fno-objc-arc). Clean-room implementation. */
#import "internal.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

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
struct ScionObjcCacheStats {
    uint64_t active_tables, active_capacity, active_used, active_bytes;
    uint64_t retired_pending, retired_pending_bytes, retired_peak_bytes;
    uint64_t reclaimed_tables, reclaimed_bytes;
    uint64_t freed_tables, freed_bytes;
    uint64_t reused_tables, reused_bytes;
    uint64_t pool_tables, pool_bytes;
    uint64_t flushes, grows;
    uint64_t readers_registered, readers_total_slots, readers_active_now;
    uint64_t current_epoch, min_active_epoch;
    uint32_t reclaim_mode;
    uint32_t retention_reason;
};
extern void _scion_objc_mem_stats(struct ScionObjcMemStats *out);
extern void _scion_objc_cache_stats(struct ScionObjcCacheStats *out);
extern void _scion_dl_prof_stats(int64_t *active, uint64_t *created, uint64_t *inval);

int mw_ui_diag_enabled(void) {
    static int cached = -1;
    if (cached < 0) {
        const char *v = getenv("SCION_UI_DIAG");
        cached = (v && v[0] && strcmp(v, "0") != 0) ? 1 : 0;
    }
    return cached;
}

int mw_kb_diag_enabled(void) {
    static int cached = -1;
    if (cached < 0) {
        const char *v = getenv("SCION_KB_DIAG");
        cached = (v && v[0] && strcmp(v, "0") != 0) ? 1 : 0;
    }
    return cached;
}

void mw_kb_diag_log_event(NSWindow *w, NSEvent *e) {
    if (!w || !e) return;
    NSEventType t = e.type;
    if (t == NSEventTypeKeyDown || t == NSEventTypeKeyUp || t == NSEventTypeFlagsChanged) {
        id fr = [w firstResponder];
        fprintf(stderr, "[kb-diag] sendEvent type=%lu keyCode=0x%x mods=0x%lx wid=%u firstResponder=%s\n",
                (unsigned long)t, (unsigned)e.keyCode, (unsigned long)e.modifierFlags,
                [w _mwId], fr ? class_getName([fr class]) : "nil");
        fflush(stderr);
    }
}

int mw_mem_prof_enabled(void) {
    static int on = -1;
    if (on < 0) {
        const char *v = getenv("SCION_MEM_PROF");
        on = (v && *v && strcmp(v, "0") != 0) ? 1 : 0;
    }
    return on;
}

__attribute__((constructor))
static void mw_perf_mem_init(void) {
    if (mw_mem_prof_enabled()) {
        _scion_objc_mem_tracking_set(1);
    }
}

/* ======================================================================= Control render/binding counters */
static uint64_t g_ctrl_prof_dh_raster, g_ctrl_prof_dh_hit, g_ctrl_prof_bind_push;
static int g_ctrl_prof_atexit;
static double g_ctrl_prof_last_dump;

static void mw_ctrl_prof_dump(const char *tag) {
    if (!g_ctrl_prof_dh_raster && !g_ctrl_prof_dh_hit && !g_ctrl_prof_bind_push) return;
    fprintf(stderr, "[ui-prof-ctrl %s] dh_raster=%llu dh_hit=%llu seg_bind_push=%llu\n",
            tag, (unsigned long long)g_ctrl_prof_dh_raster,
            (unsigned long long)g_ctrl_prof_dh_hit,
            (unsigned long long)g_ctrl_prof_bind_push);
    fflush(stderr);
}

static void mw_ctrl_prof_exit(void) { mw_ctrl_prof_dump("exit"); }

void mw_ctrl_prof_tick(int kind) {
    if (!mw_ui_prof_enabled()) return;
    if (!g_ctrl_prof_atexit) {
        g_ctrl_prof_atexit = 1;
        g_ctrl_prof_last_dump = CACurrentMediaTime();
        atexit(mw_ctrl_prof_exit);
    }
    if (kind == 0) g_ctrl_prof_dh_raster++;
    else if (kind == 1) g_ctrl_prof_dh_hit++;
    else if (kind == 2) g_ctrl_prof_bind_push++;
    double now = CACurrentMediaTime();
    if (now - g_ctrl_prof_last_dump >= 5.0) {
        g_ctrl_prof_last_dump = now;
        mw_ctrl_prof_dump("5s");
    }
}

/* ======================================================================= Extended SCION_UI_PROF & SCION_MEM_PROF */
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
static uint64_t g_prof_track_upd;
static uint64_t g_prof_ls_passes, g_prof_ls_vars, g_prof_ls_terms, g_prof_ls_nnz;
static uint64_t g_prof_ls_comps, g_prof_ls_rounds, g_prof_ls_hits, g_prof_ls_changed;
static double g_prof_ls_build_ms, g_prof_ls_solve_ms, g_prof_ls_apply_ms;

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
    int64_t dl_active = 0;
    uint64_t dl_created = 0, dl_inval = 0;
    _scion_dl_prof_stats(&dl_active, &dl_created, &dl_inval);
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
            (long long)dl_active, (unsigned long long)dl_created, (unsigned long long)dl_inval, (unsigned long long)g_prof_track_upd);
    if (g_prof_ls_passes > 0) {
        double inv = 1.0 / (double)g_prof_ls_passes;
        fprintf(stderr,
                "[ui-prof-layout %s] passes=%llu build=%.2fms solve=%.2fms apply=%.2fms "
                "avg_vars=%.1f avg_terms=%.1f avg_nnz=%.1f avg_comps=%.1f rounds=%llu hits=%llu changed=%llu\n",
                tag, (unsigned long long)g_prof_ls_passes,
                g_prof_ls_build_ms, g_prof_ls_solve_ms, g_prof_ls_apply_ms,
                (double)g_prof_ls_vars * inv, (double)g_prof_ls_terms * inv,
                (double)g_prof_ls_nnz * inv, (double)g_prof_ls_comps * inv,
                (unsigned long long)g_prof_ls_rounds, (unsigned long long)g_prof_ls_hits,
                (unsigned long long)g_prof_ls_changed);
    }
    for (int i = 0; i < g_wprof_n; i++) {
        MwWinProf *p = &g_wprof[i];
        if (!p->renders && !p->events && !p->shows && !p->hides) continue;
        int live_vis = 0;
        for (NSWindow *w in g_windows_list()) {
            if ([w _mwId] == p->wid) { live_vis = w.isVisible ? 1 : 0; break; }
        }
        p->vis = live_vis;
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
    struct ScionObjcCacheStats cm;
    memset(&cm, 0, sizeof cm);
    _scion_objc_cache_stats(&cm);
    int64_t dl_active = 0;
    _scion_dl_prof_stats(&dl_active, NULL, NULL);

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
        if (hm.flags & MW_MEM_HAS_CPU_TIME) {
            uint32_t cores = hm.cpu_cores ? hm.cpu_cores : 1u;
            fprintf(stderr, " cpu=%.1f%%(1c)/%.1f%%(%uc u=%.2fs k=%.2fs)",
                    cpu_pct, cpu_pct / (double)cores, cores, hm.cpu_user_ns / 1e9, hm.cpu_kernel_ns / 1e9);
        }
        fprintf(stderr, "\n");
        if (hm.flags & MW_MEM_HAS_JIT) {
            fprintf(stderr,
                    "  [mem-prof-jit] jits=%u(spare=%u) cfg=%.1fMB inv=%llu alias=%llu "
                    "mem_cb=%llu interp_fb=%llu ex_wr=%llu svc=%llu code_rd=%llu\n",
                    hm.jit_created, hm.jit_spare, to_mb(hm.jit_cfg_cache_bytes),
                    (unsigned long long)hm.jit_inv_log, (unsigned long long)hm.jit_aliases,
                    (unsigned long long)hm.jit_mem_cb, (unsigned long long)hm.jit_interp_fb,
                    (unsigned long long)hm.jit_ex_writes, (unsigned long long)hm.jit_svcs,
                    (unsigned long long)hm.jit_code_reads);
            if (hm.jit_detail_count > 0) {
                fprintf(stderr, "  [mem-prof-jit-per]");
                for (uint32_t ji = 0; ji < hm.jit_detail_count && ji < 8; ji++) {
                    fprintf(stderr, " #%u(mem=%llu fb=%llu ex=%llu svc=%llu rd=%llu)",
                            ji,
                            (unsigned long long)hm.jit_detail[ji].mem_cb,
                            (unsigned long long)hm.jit_detail[ji].interp_fb,
                            (unsigned long long)hm.jit_detail[ji].ex_writes,
                            (unsigned long long)hm.jit_detail[ji].svcs,
                            (unsigned long long)hm.jit_detail[ji].code_reads);
                }
                fprintf(stderr, "\n");
            }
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
    const char *mode_s = cm.reclaim_mode == 1 ? "ebr-membarrier" : "ebr-fence";
    const char *ret_s = cm.retention_reason == 1 ? "active-reader" :
                        (cm.retention_reason == 2 ? "barrier-fallback" : "none");
    fprintf(stderr,
            "  [mem-prof-objc-cache] active=%llu(cap=%llu used=%llu %.1fKB) retired=%llu(%.1fKB peak=%.1fKB) "
            "reclaimed=%llu(%.1fKB freed=%llu/%.1fKB reused=%llu/%.1fKB pool=%llu/%.1fKB) "
            "flush=%llu grow=%llu readers=%llu/%llu(active=%llu) mode=%s retain=%s\n",
            (unsigned long long)cm.active_tables, (unsigned long long)cm.active_capacity,
            (unsigned long long)cm.active_used, to_kb(cm.active_bytes),
            (unsigned long long)cm.retired_pending, to_kb(cm.retired_pending_bytes), to_kb(cm.retired_peak_bytes),
            (unsigned long long)cm.reclaimed_tables, to_kb(cm.reclaimed_bytes),
            (unsigned long long)cm.freed_tables, to_kb(cm.freed_bytes),
            (unsigned long long)cm.reused_tables, to_kb(cm.reused_bytes),
            (unsigned long long)cm.pool_tables, to_kb(cm.pool_bytes),
            (unsigned long long)cm.flushes, (unsigned long long)cm.grows,
            (unsigned long long)cm.readers_registered, (unsigned long long)cm.readers_total_slots,
            (unsigned long long)cm.readers_active_now, mode_s, ret_s);
    NSUInteger win_total = [g_windows_list() count], win_vis = 0;
    for (NSWindow *w in g_windows_list()) if (w.isVisible) win_vis++;
    fprintf(stderr,
            "  [mem-prof-ui] wins(guest=%lu/%lu) text_cache=(%u/%.1fKB hit=%llu miss=%llu) dl=%lld\n",
            (unsigned long)win_vis, (unsigned long)win_total,
            hm.text_cache_entries, to_kb(hm.text_cache_bytes),
            (unsigned long long)hm.text_cache_hits, (unsigned long long)hm.text_cache_misses,
            (long long)dl_active);
    if (hm.flags & MW_MEM_HAS_THREADS) {
        fprintf(stderr,
                "  [mem-prof-threads] live=%u(peak=%u) joinable_exited=%u detached=%u "
                "slots=%u(free=%u reused=%llu) created=%llu reaped=%llu fail=%llu "
                "stacks=%.1fKB os_handles=%u\n",
                hm.thr_live, hm.thr_peak_live, hm.thr_joinable_exited, hm.thr_detached_active,
                hm.thr_slots_total, hm.thr_slots_free, (unsigned long long)hm.thr_reused_slots,
                (unsigned long long)hm.thr_created_total, (unsigned long long)hm.thr_reaped_total,
                (unsigned long long)hm.thr_create_failures, to_kb(hm.thr_stack_bytes_active),
                hm.thr_os_handles);
    }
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

/* ======================================================================= Explicit instrumentation hooks */
NSViewController *mw_view_controller_for_view(NSView *v) {
    return v ? [v viewController] : nil;
}

void mw_perf_note_tracking_update(void) {
    if (mw_ui_prof_enabled()) g_prof_track_upd++;
}

void mw_perf_note_layout_skip(void) {
    if (mw_ui_prof_enabled()) {
        mw_perf_prof_ensure_started();
        g_prof_layout_skip++;
    }
}

double mw_perf_layout_begin(void) {
    if (!mw_ui_prof_enabled()) return 0.0;
    mw_perf_prof_ensure_started();
    return CACurrentMediaTime();
}

void mw_perf_layout_solver(double build_ms, double solve_ms, double apply_ms,
                           uint64_t vars, uint64_t terms, uint64_t nnz,
                           uint64_t comps, uint64_t rounds, uint64_t cache_hit, uint64_t changed) {
    if (!mw_ui_prof_enabled()) return;
    mw_perf_prof_ensure_started();
    g_prof_ls_passes++;
    g_prof_ls_build_ms += build_ms;
    g_prof_ls_solve_ms += solve_ms;
    g_prof_ls_apply_ms += apply_ms;
    g_prof_ls_vars += vars;
    g_prof_ls_terms += terms;
    g_prof_ls_nnz += nnz;
    g_prof_ls_comps += comps;
    g_prof_ls_rounds += rounds;
    g_prof_ls_hits += cache_hit;
    g_prof_ls_changed += changed;
}

void mw_perf_layout_end(double t0) {
    if (t0 <= 0.0) return;
    double ms = (CACurrentMediaTime() - t0) * 1000.0;
    g_prof_layout_run++;
    g_prof_layout_ms += ms;
    if (ms > g_prof_layout_max_ms) g_prof_layout_max_ms = ms;
}

void mw_perf_note_needs_render(NSWindow *w) {
    if (mw_ui_prof_enabled() && w && w.isVisible && g_prof_dirty_ts == 0.0) {
        mw_perf_prof_ensure_started();
        g_prof_dirty_ts = CACurrentMediaTime();
    } else if (mw_mem_prof_enabled()) {
        mw_perf_prof_ensure_started();
    }
}

double mw_perf_event_begin(void) {
    if (mw_ui_prof_enabled()) {
        mw_perf_prof_ensure_started();
        return CACurrentMediaTime();
    }
    if (mw_mem_prof_enabled()) mw_perf_prof_ensure_started();
    return 0.0;
}

void mw_perf_event_end(NSWindow *w, double t0) {
    if (t0 <= 0.0) return;
    double ms = (CACurrentMediaTime() - t0) * 1000.0;
    g_prof_ev_n++;
    g_prof_ev_ms += ms;
    if (ms > g_prof_ev_max_ms) g_prof_ev_max_ms = ms;
    MwWinProf *wp = mw_wprof_get(w);
    if (wp) {
        wp->events++;
        wp->event_ms += ms;
        if (ms > wp->event_max_ms) wp->event_max_ms = ms;
    }
}

double mw_perf_render_begin(void) {
    if (mw_ui_prof_enabled()) {
        mw_perf_prof_ensure_started();
        return CACurrentMediaTime();
    }
    if (mw_mem_prof_enabled()) mw_perf_prof_ensure_started();
    return 0.0;
}

void mw_perf_render_end(NSWindow *w, double t0) {
    if (t0 <= 0.0) return;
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
    MwWinProf *wp = mw_wprof_get(w);
    if (wp) {
        wp->renders++;
        wp->render_ms += ms;
        if (ms > wp->render_max_ms) wp->render_max_ms = ms;
    }
}

void mw_perf_note_visibility(NSWindow *w, BOOL wasVisible, BOOL nowVisible) {
    if (!w || wasVisible == nowVisible) return;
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
