/* ui_mem.cpp — Host process memory, CPU, and ARM64 JIT telemetry (UI_MEM_STATS),
 * bounded host-side LRU UI_TEXT cache (invalidated on UI_FONT_ADD), and
 * hidden/closed window backing-buffer cleanup wrapper around hc_ui_hotkey.
 * Telemetry is opt-in: zero overhead unless UI_MEM_STATS is queried (SCION_MEM_PROF=1). */
#include "scion.h"
#include "uibridge.h"

#include <algorithm>
#include <cmath>
#include <list>
#include <mutex>
#include <unordered_map>

#include <atomic>
#ifndef _WIN32
#include <linux/membarrier.h>
#include <malloc.h>
#include <sys/resource.h>
#include <sys/syscall.h>
#endif

namespace {

/* ======================================================================= Bounded host-side LRU UI_TEXT cache */
constexpr size_t kTextCacheMaxEntries = 512;
constexpr uint64_t kTextCacheMaxBytes = 4ull * 1024ull * 1024ull;
constexpr size_t kTextCacheMaxTextLen = 256;

struct TextCacheKey {
    std::string font;
    std::string text;
    int px;
    uint32_t weight;
    uint32_t flags;
    bool operator==(const TextCacheKey &o) const {
        return px == o.px && weight == o.weight && flags == o.flags &&
               font == o.font && text == o.text;
    }
};

struct TextCacheKeyHash {
    size_t operator()(const TextCacheKey &k) const noexcept {
        size_t h = 1469598103934665603ull;
        auto mix = [&](const void *p, size_t n) {
            const uint8_t *b = (const uint8_t *)p;
            for (size_t i = 0; i < n; i++) { h ^= b[i]; h *= 1099511628211ull; }
        };
        mix(k.font.data(), k.font.size());
        uint8_t sep = 0x1f;
        mix(&sep, 1);
        mix(k.text.data(), k.text.size());
        mix(&k.px, sizeof k.px);
        mix(&k.weight, sizeof k.weight);
        mix(&k.flags, sizeof k.flags);
        return h;
    }
};

struct TextCacheEntry {
    TextCacheKey key;
    float width = 0, ascent = 0, descent = 0;
    uint32_t w = 0, h = 0, pad = 0;
    bool has_mask = false;
    std::vector<uint8_t> mask;
    uint64_t bytes = 0;
};

static std::mutex g_tc_mu;
static std::list<TextCacheEntry> g_tc_lru;
static std::unordered_map<TextCacheKey, std::list<TextCacheEntry>::iterator, TextCacheKeyHash> g_tc_map;
static uint64_t g_tc_bytes = 0;
static uint64_t g_tc_hits = 0;
static uint64_t g_tc_misses = 0;
static uint64_t g_tc_gen = 0;
constexpr uint64_t kMaxMaskBytes = 64ull * 1024ull * 1024ull;

static uint64_t tc_entry_bytes(const TextCacheEntry &e) {
    return (uint64_t)sizeof(TextCacheEntry) + e.key.font.size() + e.key.text.size() + e.mask.size();
}

static void tc_evict_locked() {
    while (!g_tc_lru.empty() && (g_tc_lru.size() > kTextCacheMaxEntries || g_tc_bytes > kTextCacheMaxBytes)) {
        auto &back = g_tc_lru.back();
        g_tc_bytes = (g_tc_bytes >= back.bytes) ? (g_tc_bytes - back.bytes) : 0;
        g_tc_map.erase(back.key);
        g_tc_lru.pop_back();
    }
}

static void tc_invalidate() {
    std::lock_guard<std::mutex> l(g_tc_mu);
    g_tc_map.clear();
    g_tc_lru.clear();
    g_tc_bytes = 0;
    g_tc_gen++;
}

static size_t resolve_mask_cap(const MwText *t, A cap_arg) {
    if (!t || !t->mask) return 0;
    return (cap_arg > 0) ? (size_t)cap_arg : 0;
}

static A handle_text_cached(MwText *t, A cap_arg) {
    if (!t || !t->text || !std::isfinite(t->size) || t->size < 0.0f) return 0;
    size_t cap = resolve_mask_cap(t, cap_arg);
    size_t tlen = strnlen(t->text, kTextCacheMaxTextLen + 1);
    if (tlen > kTextCacheMaxTextLen) {
        return hc_ui_hotkey(UI_TEXT, (A)(uintptr_t)t, (A)cap, 0, 0, 0);
    }
    TextCacheKey key;
    key.font = t->font ? t->font : "";
    key.text.assign(t->text, tlen);
    double dpx = (double)t->size + 0.5;
    key.px = dpx < 1.0 ? 1 : (dpx > 4096.0 ? 4096 : (int)dpx);
    key.weight = t->weight ? t->weight : 400u;
    key.flags = t->flags & (UI_TEXT_ITALIC | UI_TEXT_MONO);

    uint64_t gen = 0;
    {
        std::lock_guard<std::mutex> l(g_tc_mu);
        gen = g_tc_gen;
        auto it = g_tc_map.find(key);
        if (it != g_tc_map.end()) {
            auto lit = it->second;
            g_tc_lru.splice(g_tc_lru.begin(), g_tc_lru, lit);
            if (!t->mask) {
                t->width = lit->width; t->ascent = lit->ascent; t->descent = lit->descent;
                t->w = lit->w; t->h = lit->h; t->pad = lit->pad;
                g_tc_hits++;
                return 1;
            }
            if (lit->has_mask) {
                t->width = lit->width; t->ascent = lit->ascent; t->descent = lit->descent;
                t->w = lit->w; t->h = lit->h; t->pad = lit->pad;
                if (!lit->mask.empty()) {
                    if (cap < lit->mask.size()) return -2;
                    memcpy(t->mask, lit->mask.data(), lit->mask.size());
                }
                g_tc_hits++;
                return 1;
            }
        }
        g_tc_misses++;
    }

    A r = hc_ui_hotkey(UI_TEXT, (A)(uintptr_t)t, (A)cap, 0, 0, 0);
    if (r != 1) return r;

    uint64_t mask_sz64 = (t->mask && t->w && t->h) ? (uint64_t)t->w * (uint64_t)t->h : 0;
    if (mask_sz64 > kTextCacheMaxBytes / 4) return r;
    size_t mask_sz = (size_t)mask_sz64;

    std::lock_guard<std::mutex> l(g_tc_mu);
    /* Discard result from cache if UI_FONT_ADD invalidated the cache concurrently */
    if (g_tc_gen != gen) return r;
    auto it = g_tc_map.find(key);
    if (it != g_tc_map.end()) {
        auto lit = it->second;
        g_tc_lru.splice(g_tc_lru.begin(), g_tc_lru, lit);
        lit->width = t->width; lit->ascent = t->ascent; lit->descent = t->descent;
        lit->w = t->w; lit->h = t->h; lit->pad = t->pad;
        if (t->mask && !lit->has_mask) {
            g_tc_bytes = (g_tc_bytes >= lit->bytes) ? (g_tc_bytes - lit->bytes) : 0;
            lit->has_mask = true;
            if (mask_sz) lit->mask.assign(t->mask, t->mask + mask_sz);
            else lit->mask.clear();
            lit->bytes = tc_entry_bytes(*lit);
            g_tc_bytes += lit->bytes;
            tc_evict_locked();
        }
    } else {
        TextCacheEntry e;
        e.key = key;
        e.width = t->width; e.ascent = t->ascent; e.descent = t->descent;
        e.w = t->w; e.h = t->h; e.pad = t->pad;
        e.has_mask = (t->mask != nullptr);
        if (mask_sz) e.mask.assign(t->mask, t->mask + mask_sz);
        e.bytes = tc_entry_bytes(e);
        g_tc_lru.push_front(std::move(e));
        g_tc_map[g_tc_lru.front().key] = g_tc_lru.begin();
        g_tc_bytes += g_tc_lru.front().bytes;
        tc_evict_locked();
    }
    return r;
}

static void fill_text_cache_stats(MwMemStats *o) {
    std::lock_guard<std::mutex> l(g_tc_mu);
    o->text_cache_entries = (uint32_t)g_tc_lru.size();
    o->text_cache_bytes = g_tc_bytes;
    o->text_cache_hits = g_tc_hits;
    o->text_cache_misses = g_tc_misses;
}

#ifdef _WIN32

struct MwPmcEx {
    DWORD cb;
    DWORD PageFaultCount;
    SIZE_T PeakWorkingSetSize;
    SIZE_T WorkingSetSize;
    SIZE_T QuotaPeakPagedPoolUsage;
    SIZE_T QuotaPagedPoolUsage;
    SIZE_T QuotaPeakNonPagedPoolUsage;
    SIZE_T QuotaNonPagedPoolUsage;
    SIZE_T PagefileUsage;
    SIZE_T PeakPagefileUsage;
    SIZE_T PrivateUsage;
};

static A handle_mem_stats(MwMemStats *o) {
    if (!o) return 0;
    memset(o, 0, sizeof *o);
    o->is_arm64 = g_guest_arm ? 1u : 0u;

    typedef BOOL(WINAPI *gpmi_t)(HANDLE, void *, DWORD);
    static gpmi_t gpmi = []() -> gpmi_t {
        if (auto p = (gpmi_t)GetProcAddress(GetModuleHandleW(L"kernel32.dll"), "K32GetProcessMemoryInfo")) return p;
        if (HMODULE m = LoadLibraryW(L"psapi.dll")) return (gpmi_t)GetProcAddress(m, "GetProcessMemoryInfo");
        return nullptr;
    }();
    if (gpmi) {
        MwPmcEx pmc{};
        pmc.cb = sizeof pmc;
        if (gpmi(GetCurrentProcess(), &pmc, sizeof pmc)) {
            o->working_set = (uint64_t)pmc.WorkingSetSize;
            o->peak_working_set = (uint64_t)pmc.PeakWorkingSetSize;
            o->private_bytes = (uint64_t)pmc.PrivateUsage;
            o->flags |= MW_MEM_HAS_WS | MW_MEM_HAS_PRIV_BYTES;
        }
    }

    /* Non-overlapping virtual memory breakdown: every committed byte lands in exactly one bucket. */
    SYSTEM_INFO si{};
    GetSystemInfo(&si);
    o->cpu_cores = si.dwNumberOfProcessors ? (uint32_t)si.dwNumberOfProcessors : 1u;
    uintptr_t addr = 0;
    uintptr_t max_addr = (uintptr_t)si.lpMaximumApplicationAddress;
    MEMORY_BASIC_INFORMATION mbi{};
    while (addr < max_addr && VirtualQuery((void *)addr, &mbi, sizeof mbi) == sizeof mbi) {
        if (mbi.RegionSize == 0) break;
        if (mbi.State == MEM_RESERVE) {
            o->vm_reserved += (uint64_t)mbi.RegionSize;
        } else if (mbi.State == MEM_COMMIT) {
            o->vm_committed += (uint64_t)mbi.RegionSize;
            if (mbi.Type == MEM_IMAGE) {
                o->image_mapped_bytes += (uint64_t)mbi.RegionSize;
            } else if (mbi.Type == MEM_MAPPED) {
                o->shared_mapped_bytes += (uint64_t)mbi.RegionSize;
            } else {
                DWORD p = mbi.Protect & 0xFF;
                bool is_exec = (p == PAGE_EXECUTE || p == PAGE_EXECUTE_READ ||
                                p == PAGE_EXECUTE_READWRITE || p == PAGE_EXECUTE_WRITECOPY);
                if (is_exec) o->exec_jit_bytes += (uint64_t)mbi.RegionSize;
                else o->private_data_bytes += (uint64_t)mbi.RegionSize;
            }
        }
        uintptr_t next = (uintptr_t)mbi.BaseAddress + mbi.RegionSize;
        if (next <= addr) break;
        addr = next;
    }
    o->flags |= MW_MEM_HAS_VM_BREAKDOWN;

    FILETIME ft_c{}, ft_e{}, ft_k{}, ft_u{};
    if (GetProcessTimes(GetCurrentProcess(), &ft_c, &ft_e, &ft_k, &ft_u)) {
        ULARGE_INTEGER k{}, u{};
        k.LowPart = ft_k.dwLowDateTime; k.HighPart = ft_k.dwHighDateTime;
        u.LowPart = ft_u.dwLowDateTime; u.HighPart = ft_u.dwHighDateTime;
        o->cpu_kernel_ns = k.QuadPart * 100ull;
        o->cpu_user_ns = u.QuadPart * 100ull;
        o->flags |= MW_MEM_HAS_CPU_TIME;
    }

    fill_text_cache_stats(o);
    host_thread_mem_stats(o);
    if (g_guest_arm) arm64_mem_stats(o);
    return 1;
}

#else

static uint64_t parse_proc_kb(const char *path, const char *key) {
    FILE *fp = fopen(path, "r");
    if (!fp) return 0;
    char line[256];
    size_t klen = strlen(key);
    uint64_t val = 0;
    while (fgets(line, sizeof line, fp)) {
        if (!strncmp(line, key, klen)) {
            const char *p = line + klen;
            while (*p == ' ' || *p == '\t') p++;
            val = strtoull(p, nullptr, 10) * 1024ull;
            break;
        }
    }
    fclose(fp);
    return val;
}

static A handle_mem_stats(MwMemStats *o) {
    if (!o) return 0;
    memset(o, 0, sizeof *o);
    o->is_arm64 = g_guest_arm ? 1u : 0u;
    long ncpu = sysconf(_SC_NPROCESSORS_ONLN);
    o->cpu_cores = ncpu > 0 ? (uint32_t)ncpu : 1u;

    uint64_t rss = parse_proc_kb("/proc/self/status", "VmRSS:");
    uint64_t hwm = parse_proc_kb("/proc/self/status", "VmHWM:");
    uint64_t anon = parse_proc_kb("/proc/self/status", "RssAnon:");
    if (rss) {
        o->working_set = rss;
        o->peak_working_set = hwm ? hwm : rss;
        o->flags |= MW_MEM_HAS_WS;
    }
    if (anon) {
        o->private_bytes = anon;
        o->flags |= MW_MEM_HAS_PRIV_BYTES;
    }
    uint64_t pc = parse_proc_kb("/proc/self/smaps_rollup", "Private_Clean:");
    uint64_t pd = parse_proc_kb("/proc/self/smaps_rollup", "Private_Dirty:");
    uint64_t sc = parse_proc_kb("/proc/self/smaps_rollup", "Shared_Clean:");
    uint64_t sd = parse_proc_kb("/proc/self/smaps_rollup", "Shared_Dirty:");
    if (pc + pd > 0) {
        o->private_ws = pc + pd;
        o->flags |= MW_MEM_HAS_PRIV_WS;
    }
    o->shared_mapped_bytes = sc + sd;

    if (FILE *fp = fopen("/proc/self/maps", "r")) {
        char line[512];
        while (fgets(line, sizeof line, fp)) {
            unsigned long long lo = 0, hi = 0;
            char perms[8] = {0};
            if (sscanf(line, "%llx-%llx %7s", &lo, &hi, perms) != 3 || hi <= lo) continue;
            uint64_t sz = (uint64_t)(hi - lo);
            bool has_path = strchr(line, '/') != nullptr;
            bool is_exec = perms[2] == 'x';
            if (perms[0] == '-' && perms[1] == '-' && perms[2] == '-') {
                o->vm_reserved += sz;
            } else {
                o->vm_committed += sz;
                if (has_path) o->image_mapped_bytes += sz;
                else if (is_exec) o->exec_jit_bytes += sz;
                else o->private_data_bytes += sz;
            }
        }
        fclose(fp);
        o->flags |= MW_MEM_HAS_VM_BREAKDOWN;
    }

#if defined(__GLIBC__) && (__GLIBC__ > 2 || (__GLIBC__ == 2 && __GLIBC_MINOR__ >= 33))
    struct mallinfo2 mi = mallinfo2();
    o->alloc_in_use = (uint64_t)mi.uordblks;
    o->alloc_retained = (uint64_t)mi.fordblks;
    o->flags |= MW_MEM_HAS_ALLOCATOR;
#endif

    struct rusage ru{};
    if (getrusage(RUSAGE_SELF, &ru) == 0) {
        o->cpu_user_ns = (uint64_t)ru.ru_utime.tv_sec * 1000000000ull + (uint64_t)ru.ru_utime.tv_usec * 1000ull;
        o->cpu_kernel_ns = (uint64_t)ru.ru_stime.tv_sec * 1000000000ull + (uint64_t)ru.ru_stime.tv_usec * 1000ull;
        o->flags |= MW_MEM_HAS_CPU_TIME;
    }

    fill_text_cache_stats(o);
    host_thread_mem_stats(o);
    if (g_guest_arm) arm64_mem_stats(o);
    return 1;
}

#endif

} /* namespace */

static A handle_membarrier(A query_only) {
    static std::atomic<int> state{-1}; /* -1 = uninitialized, 0 = unavailable, 1 = available */
    int st = state.load(std::memory_order_acquire);
    if (st < 0) {
        int ok = 0;
#ifdef _WIN32
        /* FlushProcessWriteBuffers is kernel-guaranteed on native Windows. Under Wine it may be a stub
         * that does not issue a Linux membarrier IPI, so report 0 under Wine to enable safe reader fences. */
        HMODULE ntdll = GetModuleHandleA("ntdll.dll");
        bool is_wine = ntdll && GetProcAddress(ntdll, "wine_get_version") != nullptr;
        ok = is_wine ? 0 : 1;
#else
        long caps = syscall(SYS_membarrier, MEMBARRIER_CMD_QUERY, 0, 0);
        if (caps >= 0 && (caps & MEMBARRIER_CMD_PRIVATE_EXPEDITED) &&
            (caps & MEMBARRIER_CMD_REGISTER_PRIVATE_EXPEDITED)) {
            if (syscall(SYS_membarrier, MEMBARRIER_CMD_REGISTER_PRIVATE_EXPEDITED, 0, 0) == 0)
                ok = 1;
        }
#endif
        state.store(ok, std::memory_order_release);
        st = ok;
    }
    if (query_only) return st;
    if (!st) return 0;
#ifdef _WIN32
    FlushProcessWriteBuffers();
    return 1;
#else
    return syscall(SYS_membarrier, MEMBARRIER_CMD_PRIVATE_EXPEDITED, 0, 0) == 0 ? 1 : 0;
#endif
}

HCABI A hc_ui(A op, A a, A b, A c, A d, A e) {
    if (op == UI_MEMBARRIER) {
        return handle_membarrier(a);
    }
    if (op == UI_MEM_STATS) {
        return handle_mem_stats((MwMemStats *)a);
    }
    if (op == UI_TEXT) {
        return handle_text_cached((MwText *)a, b);
    }
    if (op == UI_FONT_ADD) {
        A r = hc_ui_hotkey(op, a, b, c, d, e);
        if (r > 0) tc_invalidate();
        return r;
    }
    if (op == UI_WINDOW_SET && b == UI_W_SHOW && c == 0) {
        A r = hc_ui_hotkey(op, a, b, c, d, e);
        /* Clear hidden/reusable window pixels (retaining <=2 MB capacity, freeing oversized buffers);
         * UI_W_CLOSE releases backing storage unconditionally inside the host window destructor. */
        hc_ui_base(UI_PRESENT, a, 0, 0, 0, 0);
        return r;
    }
    return hc_ui_hotkey(op, a, b, c, d, e);
}
