/* ui_mem.cpp — Host process memory, CPU, and ARM64 JIT telemetry (UI_MEM_STATS)
 * and hidden/closed window backing-buffer cleanup wrapper around hc_ui_hotkey.
 * Opt-in telemetry: zero overhead unless UI_MEM_STATS is queried (SCION_MEM_PROF=1). */
#include "scion.h"
#include "uibridge.h"

#ifndef _WIN32
#include <malloc.h>
#include <sys/resource.h>
#endif

namespace {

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

    if (g_guest_arm) arm64_mem_stats(o);
    return 1;
}

#endif

} /* namespace */

HCABI A hc_ui(A op, A a, A b, A c, A d, A e) {
    if (op == UI_MEM_STATS) {
        return handle_mem_stats((MwMemStats *)a);
    }
    if (op == UI_WINDOW_SET && (b == UI_W_CLOSE || (b == UI_W_SHOW && c == 0))) {
        A r = hc_ui_hotkey(op, a, b, c, d, e);
        /* Release host pixel backing buffer for hidden/closed windows; showing always triggers a fresh render. */
        hc_ui_base(UI_PRESENT, a, 0, 0, 0, 0);
        return r;
    }
    return hc_ui_hotkey(op, a, b, c, d, e);
}
