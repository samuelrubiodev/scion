/* ui_hotkey.cpp — host-side global hotkey bridge (UI_HOTKEY) and real keyboard layout/translation
 * bridge (UI_KEYBOARD) for Windows and Linux.
 *
 * Global hotkeys:
 * - Windows: Win32 RegisterHotKey / UnregisterHotKey on a dedicated HWND_MESSAGE thread (zero polling).
 * - Linux X11: Real X11 XGrabKey / XUngrabKey on a dedicated poll()-blocked X11 event thread.
 * - Linux Wayland / headless (no X11): Returns -2 (unsupported) instead of faking success.
 *   ponytail: Native Wayland global shortcuts require xdg-desktop-portal GlobalShortcuts over D-Bus;
 *   adding that portal backend can be plugged into handle_hotkey_op() without changing guest APIs.
 *
 * Keyboard layout & translation (UI_KEYBOARD):
 * - Windows: Uses GetKeyboardLayout, GetLocaleInfoW, MapVirtualKeyExW (physical scan code -> VK),
 *   and ToUnicodeEx with Shift, CapsLock, Option/AltGr, and dead-key handling.
 * - Linux X11: Uses XKB (XkbGetState, XkbGetNames, XkbKeycodeToKeysym) via already-linked libX11,
 *   supporting Shift, CapsLock, AltGr (ISO Level 3), Unicode keysyms, and dead-key composition. */
#include "scion.h"
#include "uibridge.h"
#include <atomic>
#include <deque>
#include <map>
#include <mutex>

#ifndef _WIN32
#include <X11/Xlib.h>
#include <X11/XKBlib.h>
#include <X11/keysym.h>
#include <errno.h>
#include <poll.h>
#include <thread>
#endif

namespace {

struct ActiveHotKey {
    uint32_t mac_key;
    uint32_t ui_mods;
#ifndef _WIN32
    uint32_t x_keycode;
    uint32_t x_mods;
#endif
};

/* Immortal heap-allocated state: never destroyed by C++ static destructors so a
 * background thread (even in a pathological WAIT_TIMEOUT shutdown) can never touch
 * a destroyed std::mutex, std::map, or std::deque. */
struct HkState {
    std::mutex mu;
    std::mutex init_mu;
    std::map<uint32_t, ActiveHotKey> active;
    std::deque<uint32_t> fired;
    std::atomic<bool> shutting_down{false};
    std::once_flag atexit_once;
};

static HkState &hk_state() {
    static HkState *s = new HkState();
    return *s;
}

static bool kb_diag_on() {
    static int on = -1;
    if (on < 0) {
        const char *v = getenv("SCION_KB_DIAG");
        on = (v && v[0] && strcmp(v, "0") != 0) ? 1 : 0;
    }
    return on != 0;
}

/* Physical macOS virtual key code (kVK_*) -> AT/PS2 Set-1 scan code / Linux evdev keycode.
 * Identical on both Windows (MapVirtualKeyExW MAPVK_VSC_TO_VK_EX) and Linux (X11 keycode = evdev + 8)
 * for all main-block keys, including kVK_ISO_Section (0x0A -> 0x56 / KEY_102ND). */
static uint32_t mac_to_scancode(uint32_t k) {
    switch (k) {
        /* Number row */
        case 0x32: return 0x29; /* Grave / ES º */
        case 0x12: return 0x02; case 0x13: return 0x03; case 0x14: return 0x04; case 0x15: return 0x05;
        case 0x17: return 0x06; case 0x16: return 0x07; case 0x1A: return 0x08; case 0x1C: return 0x09;
        case 0x19: return 0x0A; case 0x1D: return 0x0B;
        case 0x1B: return 0x0C; /* Minus / ES ' */
        case 0x18: return 0x0D; /* Equal / ES ¡ */
        case 0x33: return 0x0E; /* Backspace */
        /* Top letter row */
        case 0x30: return 0x0F; /* Tab */
        case 0x0C: return 0x10; /* Q / FR A */
        case 0x0D: return 0x11; /* W / FR Z */
        case 0x0E: return 0x12; /* E */
        case 0x0F: return 0x13; /* R */
        case 0x11: return 0x14; /* T */
        case 0x10: return 0x15; /* Y / DE Z */
        case 0x20: return 0x16; /* U */
        case 0x22: return 0x17; /* I */
        case 0x1F: return 0x18; /* O */
        case 0x23: return 0x19; /* P */
        case 0x21: return 0x1A; /* [ / ES ` */
        case 0x1E: return 0x1B; /* ] / ES + */
        case 0x24: return 0x1C; /* Return */
        /* Home row */
        case 0x00: return 0x1E; /* A / FR Q */
        case 0x01: return 0x1F; /* S */
        case 0x02: return 0x20; /* D */
        case 0x03: return 0x21; /* F */
        case 0x05: return 0x22; /* G */
        case 0x04: return 0x23; /* H */
        case 0x26: return 0x24; /* J */
        case 0x28: return 0x25; /* K */
        case 0x25: return 0x26; /* L */
        case 0x29: return 0x27; /* ; / ES ñ / FR m */
        case 0x27: return 0x28; /* ' / ES ´ */
        case 0x2A: return 0x2B; /* \ / ES ç */
        /* Bottom row */
        case 0x0A: return 0x56; /* kVK_ISO_Section / ES < > / DE < > */
        case 0x06: return 0x2C; /* Z / FR W / DE Y */
        case 0x07: return 0x2D; /* X */
        case 0x08: return 0x2E; /* C */
        case 0x09: return 0x2F; /* V */
        case 0x0B: return 0x30; /* B */
        case 0x2D: return 0x31; /* N */
        case 0x2E: return 0x32; /* M / FR , */
        case 0x2B: return 0x33; /* , */
        case 0x2F: return 0x34; /* . */
        case 0x2C: return 0x35; /* / / ES - */
        /* Space & Escape */
        case 0x31: return 0x39; /* Space */
        case 0x35: return 0x01; /* Escape */
        /* Function keys */
        case 0x7A: return 0x3B; case 0x78: return 0x3C; case 0x63: return 0x3D; case 0x76: return 0x3E;
        case 0x60: return 0x3F; case 0x61: return 0x40; case 0x62: return 0x41; case 0x64: return 0x42;
        case 0x65: return 0x43; case 0x6D: return 0x44; case 0x67: return 0x57; case 0x6F: return 0x58;
        /* Keypad */
        case 0x52: return 0x52; case 0x53: return 0x4F; case 0x54: return 0x50; case 0x55: return 0x51;
        case 0x56: return 0x4B; case 0x57: return 0x4C; case 0x58: return 0x4D; case 0x59: return 0x47;
        case 0x5B: return 0x48; case 0x5C: return 0x49; case 0x41: return 0x53; case 0x43: return 0x37;
        case 0x45: return 0x4E; case 0x4E: return 0x4A;
        default: return 0;
    }
}

#ifdef _WIN32

#ifndef MOD_NOREPEAT
#define MOD_NOREPEAT 0x4000
#endif

static const UINT WM_HK_REG   = WM_APP + 1;
static const UINT WM_HK_UNREG = WM_APP + 2;
static const UINT WM_HK_QUIT  = WM_APP + 3;

struct WinHkReq {
    uint32_t id;
    UINT mods;
    UINT vk;
    DWORD err;
};

static std::atomic<HWND> g_hk_hwnd{nullptr};
static HANDLE g_hk_thread = nullptr;
static DWORD g_hk_tid = 0;
static HANDLE g_hk_ready = nullptr;

static std::mutex &win_kbd_mu() {
    static std::mutex *m = new std::mutex();
    return *m;
}

static UINT mac_to_vk_fallback(uint32_t k) {
    switch (k) {
        case 0x24: return VK_RETURN;   case 0x30: return VK_TAB;
        case 0x31: return VK_SPACE;    case 0x33: return VK_BACK;
        case 0x35: return VK_ESCAPE;   case 0x75: return VK_DELETE;
        case 0x73: return VK_HOME;     case 0x77: return VK_END;
        case 0x74: return VK_PRIOR;    case 0x79: return VK_NEXT;
        case 0x7B: return VK_LEFT;     case 0x7C: return VK_RIGHT;
        case 0x7D: return VK_DOWN;     case 0x7E: return VK_UP;
        case 0x7A: return VK_F1;  case 0x78: return VK_F2;  case 0x63: return VK_F3;  case 0x76: return VK_F4;
        case 0x60: return VK_F5;  case 0x61: return VK_F6;  case 0x62: return VK_F7;  case 0x64: return VK_F8;
        case 0x65: return VK_F9;  case 0x6D: return VK_F10; case 0x67: return VK_F11; case 0x6F: return VK_F12;
        case 0x69: return VK_F13; case 0x6B: return VK_F14; case 0x71: return VK_F15; case 0x6A: return VK_F16;
        case 0x40: return VK_F17; case 0x4F: return VK_F18; case 0x50: return VK_F19; case 0x5A: return VK_F20;
        case 0x4B: return VK_DIVIDE;   case 0x4C: return VK_RETURN;
        default: return 0;
    }
}

static UINT mac_to_vk_for_hkl(uint32_t mac_key, HKL hkl) {
    uint32_t sc = mac_to_scancode(mac_key);
    if (sc != 0) {
        UINT vk = MapVirtualKeyExW(sc, MAPVK_VSC_TO_VK_EX, hkl);
        if (vk != 0) return vk;
    }
    return mac_to_vk_fallback(mac_key);
}

static UINT ui_mods_to_win(uint32_t m) {
    UINT wm = MOD_NOREPEAT;
    if (m & UI_MOD_CONTROL) wm |= MOD_CONTROL;
    if (m & UI_MOD_OPTION)  wm |= MOD_ALT;
    if (m & UI_MOD_SHIFT)   wm |= MOD_SHIFT;
    if (m & UI_MOD_COMMAND) wm |= MOD_WIN;
    return wm;
}

static LRESULT CALLBACK hk_wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    switch (msg) {
        case WM_HK_REG: {
            WinHkReq *req = reinterpret_cast<WinHkReq *>(lp);
            SetLastError(0);
            BOOL ok = RegisterHotKey(hwnd, static_cast<int>(req->id), req->mods, req->vk);
            req->err = ok ? 0 : GetLastError();
            return ok ? 1 : 0;
        }
        case WM_HK_UNREG: {
            return UnregisterHotKey(hwnd, static_cast<int>(wp)) ? 1 : 0;
        }
        case WM_HOTKEY: {
            HkState &st = hk_state();
            if (st.shutting_down.load(std::memory_order_acquire)) return 0;
            uint32_t id = static_cast<uint32_t>(wp);
            {
                std::lock_guard<std::mutex> lk(st.mu);
                st.fired.push_back(id);
            }
            if (kb_diag_on()) {
                fprintf(stderr, "[kb-diag] host WM_HOTKEY fired id=%u\n", id);
                fflush(stderr);
            }
            if (!st.shutting_down.load(std::memory_order_acquire)) {
                hc_ui_base(UI_WAKE, 0, 0, 0, 0, 0);
            }
            return 0;
        }
        case WM_HK_QUIT: {
            HkState &st = hk_state();
            std::vector<uint32_t> ids;
            {
                std::lock_guard<std::mutex> lk(st.mu);
                for (const auto &kv : st.active) ids.push_back(kv.first);
                st.active.clear();
            }
            for (uint32_t id : ids) UnregisterHotKey(hwnd, static_cast<int>(id));
            g_hk_hwnd.store(nullptr, std::memory_order_release);
            DestroyWindow(hwnd);
            PostQuitMessage(0);
            return 0;
        }
        default:
            return DefWindowProcW(hwnd, msg, wp, lp);
    }
}

static DWORD WINAPI hk_thread_proc(LPVOID) {
    HINSTANCE inst = GetModuleHandleW(nullptr);
    WNDCLASSW wc = {};
    wc.lpfnWndProc = hk_wndproc;
    wc.hInstance = inst;
    wc.lpszClassName = L"ScionHotKeyMsgWindow";
    RegisterClassW(&wc);

    HWND hw = CreateWindowExW(0, wc.lpszClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, inst, nullptr);
    g_hk_hwnd.store(hw, std::memory_order_release);
    if (g_hk_ready) SetEvent(g_hk_ready);
    if (!hw) return 1;

    MSG msg;
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    g_hk_hwnd.store(nullptr, std::memory_order_release);
    return 0;
}

static void hk_cleanup() {
    HkState &st = hk_state();
    HWND hw = nullptr;
    HANDLE th = nullptr;
    DWORD tid = 0;
    HANDLE ready = nullptr;
    {
        std::lock_guard<std::mutex> lk(st.init_mu);
        st.shutting_down.store(true, std::memory_order_release);
        hw = g_hk_hwnd.exchange(nullptr, std::memory_order_acq_rel);
        th = g_hk_thread;
        tid = g_hk_tid;
        g_hk_thread = nullptr;
        g_hk_tid = 0;
        ready = g_hk_ready;
    }
    if (hw) {
        if (!PostMessageW(hw, WM_HK_QUIT, 0, 0) && tid != 0) {
            PostThreadMessageW(tid, WM_QUIT, 0, 0);
        }
    } else if (tid != 0) {
        PostThreadMessageW(tid, WM_QUIT, 0, 0);
    }
    bool joined = true;
    if (th) {
        DWORD wr = WaitForSingleObject(th, 2000);
        if (wr != WAIT_OBJECT_0) {
            joined = false;
            if (kb_diag_on()) {
                fprintf(stderr, "[kb-diag] host hotkey thread join incomplete (wr=%lu, err=%lu); immortal state kept alive\n",
                        static_cast<unsigned long>(wr), static_cast<unsigned long>(GetLastError()));
                fflush(stderr);
            }
        }
        CloseHandle(th);
    }
    /* Only close g_hk_ready when the thread has definitely exited; otherwise keep it
     * open so a delayed hk_thread_proc cannot signal a closed handle. */
    if (joined && ready) {
        std::lock_guard<std::mutex> lk(st.init_mu);
        if (g_hk_ready == ready) {
            CloseHandle(ready);
            g_hk_ready = nullptr;
        }
    }
}

static bool hk_ensure_thread() {
    HkState &st = hk_state();
    std::lock_guard<std::mutex> lk(st.init_mu);
    if (st.shutting_down.load(std::memory_order_acquire)) return false;
    if (g_hk_hwnd.load(std::memory_order_acquire)) return true;
    if (!g_hk_ready) g_hk_ready = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (!g_hk_ready) return false;
    ResetEvent(g_hk_ready);
    DWORD tid = 0;
    g_hk_thread = CreateThread(nullptr, 0, hk_thread_proc, nullptr, 0, &tid);
    if (!g_hk_thread) return false;
    g_hk_tid = tid;
    WaitForSingleObject(g_hk_ready, 5000);
    if (g_hk_hwnd.load(std::memory_order_acquire)) {
        std::call_once(st.atexit_once, []() { atexit(hk_cleanup); });
        return true;
    }
    /* Thread failed to create message window: wait briefly and release handle. */
    WaitForSingleObject(g_hk_thread, 2000);
    CloseHandle(g_hk_thread);
    g_hk_thread = nullptr;
    g_hk_tid = 0;
    return false;
}

static HKL win_active_hkl() {
    /* Query the foreground window's thread HKL so runtime keyboard layout switches
     * (Win+Space / taskbar) are observed even from a headless guest thread. */
    HWND fg = GetForegroundWindow();
    if (fg) {
        DWORD tid = GetWindowThreadProcessId(fg, nullptr);
        if (tid) {
            HKL hkl = GetKeyboardLayout(tid);
            if (hkl) return hkl;
        }
    }
    return GetKeyboardLayout(0);
}

static A handle_hotkey_op(A a, A b, A c, A d) {
    HkState &st = hk_state();
    uint32_t id = static_cast<uint32_t>(a);
    int op = static_cast<int>(b);
    uint32_t mac_key = static_cast<uint32_t>(c);
    uint32_t ui_mods = static_cast<uint32_t>(d);

    if (op == 2) {
        std::lock_guard<std::mutex> lk(st.mu);
        if (st.fired.empty()) return 0;
        uint32_t fired = st.fired.front();
        st.fired.pop_front();
        return static_cast<A>(fired);
    }

    if (op == 0) {
        bool had = false;
        size_t active_before = 0, active_after = 0;
        {
            std::lock_guard<std::mutex> lk(st.mu);
            active_before = st.active.size();
            had = (st.active.erase(id) > 0);
            active_after = st.active.size();
            for (auto it = st.fired.begin(); it != st.fired.end(); ) {
                if (*it == id) it = st.fired.erase(it);
                else ++it;
            }
        }
        LRESULT unreg_ok = 0;
        HWND hw = g_hk_hwnd.load(std::memory_order_acquire);
        if (had && hw && !st.shutting_down.load(std::memory_order_acquire)) {
            unreg_ok = SendMessageW(hw, WM_HK_UNREG, static_cast<WPARAM>(id), 0);
        }
        if (kb_diag_on()) {
            fprintf(stderr, "[kb-diag] host hotkey unregister id=%u had=%d win32_ok=%lld active=%zu->%zu\n",
                    id, had ? 1 : 0, static_cast<long long>(unreg_ok), active_before, active_after);
            fflush(stderr);
        }
        return had ? 1 : 0;
    }

    if (op == 1) {
        if (id == 0) return -1;
        if (st.shutting_down.load(std::memory_order_acquire)) return 0;
        UINT vk = 0;
        {
            /* Serialize Win32/Wine keyboard queries with handle_keyboard_op(); release
             * before acquiring st.mu or st.init_mu so no two locks are ever nested. */
            std::lock_guard<std::mutex> klk(win_kbd_mu());
            HKL hkl = win_active_hkl();
            vk = mac_to_vk_for_hkl(mac_key, hkl);
        }
        if (vk == 0) return -1;
        {
            std::lock_guard<std::mutex> lk(st.mu);
            for (const auto &kv : st.active) {
                if (kv.second.mac_key == mac_key && kv.second.ui_mods == ui_mods) return 0;
            }
        }
        if (!hk_ensure_thread()) return 0;
        HWND hw = g_hk_hwnd.load(std::memory_order_acquire);
        if (!hw || st.shutting_down.load(std::memory_order_acquire)) return 0;
        WinHkReq req = { id, ui_mods_to_win(ui_mods), vk, 0 };
        LRESULT ok = SendMessageW(hw, WM_HK_REG, 0, reinterpret_cast<LPARAM>(&req));
        if (!ok) {
            if (kb_diag_on()) {
                fprintf(stderr, "[kb-diag] host RegisterHotKey failed id=%u mac_key=0x%x vk=0x%x mods=0x%x err=%lu\n",
                        id, mac_key, vk, req.mods, static_cast<unsigned long>(req.err));
                fflush(stderr);
            }
            return 0;
        }
        size_t active_after = 0;
        {
            std::lock_guard<std::mutex> lk(st.mu);
            st.active[id] = { mac_key, ui_mods };
            active_after = st.active.size();
        }
        if (kb_diag_on()) {
            fprintf(stderr, "[kb-diag] host RegisterHotKey ok id=%u mac_key=0x%x vk=0x%x mods=0x%x active=%zu\n",
                    id, mac_key, vk, req.mods, active_after);
            fflush(stderr);
        }
        return 1;
    }

    return -1;
}

/* ---- Windows real keyboard layout & ToUnicodeEx translation ---- */
static void win_fill_keystate(BYTE ks[256], uint32_t carbon_mods) {
    memset(ks, 0, 256);
    if (carbon_mods & 0x02u) ks[VK_SHIFT] = 0x80;     /* shiftKey >> 8 */
    if (carbon_mods & 0x04u) ks[VK_CAPITAL] = 0x01;   /* alphaLock >> 8 */
    if (carbon_mods & 0x08u) {                        /* optionKey >> 8 -> AltGr (3rd level on ISO) */
        ks[VK_CONTROL] = 0x80;
        ks[VK_MENU] = 0x80;
    } else if (carbon_mods & 0x10u) {                 /* controlKey >> 8 */
        ks[VK_CONTROL] = 0x80;
    }
}

static A handle_keyboard_op(A op, A ptr) {
    /* Serialize Win32/Wine keyboard layout & ToUnicodeEx queries across guest threads. */
    std::lock_guard<std::mutex> klk(win_kbd_mu());
    if (op == 0 || op == 2) {
        MwKeyLayoutInfo *out = reinterpret_cast<MwKeyLayoutInfo *>(ptr);
        if (!out) return -1;
        memset(out, 0, sizeof(*out));

        auto fill_win_hkl = [](HKL hkl, MwKeyLayoutInfo *dst) {
            memset(dst, 0, sizeof(*dst));
            WORD langid = LOWORD(reinterpret_cast<uintptr_t>(hkl));
            WORD primary = PRIMARYLANGID(langid);
            dst->layout_id = static_cast<uint64_t>(reinterpret_cast<uintptr_t>(hkl));

            if (primary == LANG_JAPANESE) dst->kbd_type = 42;
            else if (primary == LANG_SPANISH || primary == LANG_FRENCH || primary == LANG_GERMAN ||
                     primary == LANG_ITALIAN || primary == LANG_PORTUGUESE || primary == LANG_DUTCH ||
                     primary == LANG_SWEDISH || primary == LANG_DANISH || primary == LANG_NORWEGIAN ||
                     primary == LANG_FINNISH || primary == LANG_POLISH || primary == LANG_CZECH ||
                     langid == 0x0809 /* en-GB */) {
                dst->kbd_type = 41;
            } else {
                dst->kbd_type = 40;
            }

            BYTE ks[256] = {0};
            WCHAR probe[4] = {0};
            UINT vkA = MapVirtualKeyExW(0x1E, MAPVK_VSC_TO_VK_EX, hkl);
            int pr = vkA ? ToUnicodeEx(vkA, 0x1E, ks, probe, 4, 0x04, hkl) : 0;
            dst->is_ascii_capable = (pr == 1 && probe[0] >= 0x20 && probe[0] <= 0x7E) ? 1 : 0;

            const char *known_id = nullptr;
            switch (langid) {
                case 0x0409: known_id = "com.apple.keylayout.US"; break;
                case 0x0809: known_id = "com.apple.keylayout.British"; break;
                case 0x040A: case 0x0C0A: known_id = "com.apple.keylayout.Spanish-ISO"; break;
                case 0x080A: known_id = "com.apple.keylayout.LatinAmerican"; break;
                case 0x040C: known_id = "com.apple.keylayout.French"; break;
                case 0x0407: known_id = "com.apple.keylayout.German"; break;
                case 0x0410: known_id = "com.apple.keylayout.Italian"; break;
                case 0x0416: case 0x0816: known_id = "com.apple.keylayout.Portuguese"; break;
                default: break;
            }
            if (known_id) {
                snprintf(dst->source_id, sizeof(dst->source_id), "%s", known_id);
            } else {
                snprintf(dst->source_id, sizeof(dst->source_id), "org.scion.keylayout.win32.%04x", (unsigned)langid);
            }

            WCHAR wname[128] = {0};
            if (GetLocaleInfoW(MAKELCID(langid, SORT_DEFAULT), LOCALE_SLOCALIZEDDISPLAYNAME, wname, 128) > 0) {
                WideCharToMultiByte(CP_UTF8, 0, wname, -1, dst->localized_name, sizeof(dst->localized_name), nullptr, nullptr);
            } else {
                snprintf(dst->localized_name, sizeof(dst->localized_name), "Keyboard (%04x)", (unsigned)langid);
            }
        };

        HKL active = win_active_hkl();
        if (!active) return 0;
        fill_win_hkl(active, out);
        if (op == 0 || out->is_ascii_capable) return 1;

        /* op == 2 (TISCopyCurrentASCIICapableKeyboardLayoutInputSource): active layout is non-ASCII.
         * Enumerate real installed Windows keyboard layouts via GetKeyboardLayoutList and pick the first ASCII-capable one. */
        int n = GetKeyboardLayoutList(0, nullptr);
        if (n > 0) {
            std::vector<HKL> list(static_cast<size_t>(n));
            int got = GetKeyboardLayoutList(n, list.data());
            for (int i = 0; i < got; i++) {
                if (!list[i] || list[i] == active) continue;
                MwKeyLayoutInfo cand{};
                fill_win_hkl(list[i], &cand);
                if (cand.is_ascii_capable) {
                    *out = cand;
                    return 1;
                }
            }
        }
        memset(out, 0, sizeof(*out));
        return 0;
    }

    if (op == 1) {
        MwKeyTranslate *req = reinterpret_cast<MwKeyTranslate *>(ptr);
        if (!req) return -1;
        req->out_len = 0;

        HKL hkl = req->layout_id ? reinterpret_cast<HKL>(static_cast<uintptr_t>(req->layout_id)) : win_active_hkl();
        if (!hkl) return 0;

        uint32_t sc = mac_to_scancode(req->mac_keycode);
        UINT vk = mac_to_vk_for_hkl(req->mac_keycode, hkl);
        if (vk == 0) {
            req->dead_state = 0;
            return 1; /* modifier or unmapped physical key -> empty string */
        }

        BYTE ks[256];
        win_fill_keystate(ks, req->carbon_mods);
        bool no_dead = ((req->options & 1u) != 0) || (req->key_action == 3);
        WCHAR buf[8] = {0};

        if (no_dead || req->dead_state == 0) {
            /* Flag 0x04 (Win10 1607+) translates without mutating the kernel dead-key buffer.
             * For dead keys, ToUnicodeEx returns -1 and places the spacing diacritic in buf[0]. */
            int n = ToUnicodeEx(vk, sc, ks, buf, 8, 0x04u, hkl);
            if (n == -1) {
                if (no_dead) {
                    if (buf[0] != 0) {
                        req->out_len = 1;
                        req->out_utf16[0] = buf[0];
                    }
                    req->dead_state = 0;
                } else {
                    req->dead_state = (vk & 0xFFFFu) | ((sc & 0xFFu) << 16) | ((req->carbon_mods & 0xFFu) << 24);
                    req->out_len = 0;
                }
                return 1;
            }
            if (n > 0) {
                req->out_len = (n > 8) ? 8u : static_cast<uint32_t>(n);
                for (uint32_t i = 0; i < req->out_len; i++) req->out_utf16[i] = buf[i];
            }
            req->dead_state = 0;
            return 1;
        }

        /* Stateful dead-key composition (!no_dead && req->dead_state != 0):
         * Already serialized by win_kbd_mu() above; always leave kernel dead-key state clear. */
        uint32_t d_vk = req->dead_state & 0xFFFFu;
        uint32_t d_sc = (req->dead_state >> 16) & 0xFFu;
        uint32_t d_mods = (req->dead_state >> 24) & 0xFFu;
        BYTE d_ks[256];
        win_fill_keystate(d_ks, d_mods);
        WCHAR tmp[4] = {0};
        ToUnicodeEx(d_vk, d_sc, d_ks, tmp, 4, 0, hkl);
        req->dead_state = 0;

        int n = ToUnicodeEx(vk, sc, ks, buf, 8, 0, hkl);
        if (n == -1) {
            WCHAR dummy[4] = {0};
            BYTE empty_ks[256] = {0};
            ToUnicodeEx(VK_SPACE, 0x39, empty_ks, dummy, 4, 0, hkl);
            req->dead_state = (vk & 0xFFFFu) | ((sc & 0xFFu) << 16) | ((req->carbon_mods & 0xFFu) << 24);
            req->out_len = 0;
            return 1;
        }
        if (n > 0) {
            req->out_len = (n > 8) ? 8u : static_cast<uint32_t>(n);
            for (uint32_t i = 0; i < req->out_len; i++) req->out_utf16[i] = buf[i];
        }
        return 1;
    }

    return -1;
}

#else /* Linux host (X11 / XKB) */

static std::mutex &x11_kbd_mu() {
    static std::mutex *m = new std::mutex();
    return *m;
}
static Display *g_x11_kbd_dpy = nullptr;

extern "C" unsigned long scion_x11_begin_error_capture(Display *dpy);
extern "C" int scion_x11_end_error_capture(Display *dpy, unsigned long serial);

static int g_xkb_ev_base = -1;
static bool g_xkb_events_selected = false;

static Display *x11_kbd_display() {
    if (!g_x11_kbd_dpy) {
        const char *disp = getenv("DISPLAY");
        if (disp && disp[0]) g_x11_kbd_dpy = XOpenDisplay(disp);
        if (g_x11_kbd_dpy) {
            int op = 0, ev = 0, err = 0, maj = XkbMajorVersion, min = XkbMinorVersion;
            if (XkbQueryExtension(g_x11_kbd_dpy, &op, &ev, &err, &maj, &min)) {
                g_xkb_ev_base = ev;
                XkbSelectEvents(g_x11_kbd_dpy, XkbUseCoreKbd,
                                XkbNewKeyboardNotifyMask | XkbMapNotifyMask | XkbStateNotifyMask,
                                XkbNewKeyboardNotifyMask | XkbMapNotifyMask | XkbStateNotifyMask);
                g_xkb_events_selected = true;
            }
        }
    }
    return g_x11_kbd_dpy;
}

/* On-demand drain of pending XKB/MappingNotify events (zero background polling). */
static void x11_kbd_refresh_if_changed(Display *dpy) {
    if (!dpy) return;
    bool need_reload = false;
    while (XPending(dpy) > 0) {
        XEvent ev;
        XNextEvent(dpy, &ev);
        if (ev.type == MappingNotify) {
            XRefreshKeyboardMapping(&ev.xmapping);
        } else if (g_xkb_events_selected && ev.type == g_xkb_ev_base) {
            XkbEvent *xev = reinterpret_cast<XkbEvent *>(&ev);
            if (xev->any.xkb_type == XkbMapNotify) {
                XkbRefreshKeyboardMapping(&xev->map);
            } else if (xev->any.xkb_type == XkbNewKeyboardNotify) {
                need_reload = true;
            }
        }
    }
    if (need_reload) {
        XkbDescPtr d = XkbGetMap(dpy, XkbAllClientInfoMask, XkbUseCoreKbd);
        if (d) XkbFreeKeyboard(d, 0, True);
        XMappingEvent fake{};
        fake.type = MappingNotify;
        fake.display = dpy;
        fake.request = MappingKeyboard;
        XRefreshKeyboardMapping(&fake);
    }
}

static uint32_t keysym_to_unicode(KeySym ks) {
    if (ks == NoSymbol) return 0;
    if ((ks >= 0x0020 && ks <= 0x007E) || (ks >= 0x00A0 && ks <= 0x00FF)) return static_cast<uint32_t>(ks);
    if ((ks & 0xFF000000u) == 0x01000000u) return static_cast<uint32_t>(ks & 0x00FFFFFFu);
    switch (ks) {
        case XK_Return: case XK_KP_Enter: return '\r';
        case XK_Tab: return '\t';
        case XK_BackSpace: return '\b';
        case XK_Escape: return 0x1B;
        case XK_EuroSign: return 0x20AC;
        case XK_KP_0: return '0'; case XK_KP_1: return '1'; case XK_KP_2: return '2'; case XK_KP_3: return '3';
        case XK_KP_4: return '4'; case XK_KP_5: return '5'; case XK_KP_6: return '6'; case XK_KP_7: return '7';
        case XK_KP_8: return '8'; case XK_KP_9: return '9'; case XK_KP_Decimal: return '.';
        case XK_KP_Add: return '+'; case XK_KP_Subtract: return '-'; case XK_KP_Multiply: return '*';
        case XK_KP_Divide: return '/'; case XK_KP_Equal: return '=';
        default: return 0;
    }
}

static uint32_t dead_keysym_spacing(KeySym ks) {
    switch (ks) {
        case XK_dead_acute: return 0x00B4;      /* ´ */
        case XK_dead_grave: return '`';
        case XK_dead_circumflex: return '^';
        case XK_dead_diaeresis: return 0x00A8;  /* ¨ */
        case XK_dead_tilde: return '~';
        default: return 0;
    }
}

static uint32_t compose_dead(uint32_t dead_ks, uint32_t ch) {
    if (ch == ' ') return dead_keysym_spacing(dead_ks);
    if (dead_ks == XK_dead_acute) {
        switch (ch) {
            case 'a': return 0xE1; case 'e': return 0xE9; case 'i': return 0xED; case 'o': return 0xF3; case 'u': return 0xFA;
            case 'A': return 0xC1; case 'E': return 0xC9; case 'I': return 0xCD; case 'O': return 0xD3; case 'U': return 0xDA;
            default: return 0;
        }
    }
    if (dead_ks == XK_dead_grave) {
        switch (ch) {
            case 'a': return 0xE0; case 'e': return 0xE8; case 'i': return 0xEC; case 'o': return 0xF2; case 'u': return 0xF9;
            case 'A': return 0xC0; case 'E': return 0xC8; case 'I': return 0xCC; case 'O': return 0xD2; case 'U': return 0xD9;
            default: return 0;
        }
    }
    if (dead_ks == XK_dead_circumflex) {
        switch (ch) {
            case 'a': return 0xE2; case 'e': return 0xEA; case 'i': return 0xEE; case 'o': return 0xF4; case 'u': return 0xFB;
            case 'A': return 0xC2; case 'E': return 0xCA; case 'I': return 0xCE; case 'O': return 0xD4; case 'U': return 0xDB;
            default: return 0;
        }
    }
    if (dead_ks == XK_dead_diaeresis) {
        switch (ch) {
            case 'a': return 0xE4; case 'e': return 0xEB; case 'i': return 0xEF; case 'o': return 0xF6; case 'u': return 0xFC;
            case 'A': return 0xC4; case 'E': return 0xCB; case 'I': return 0xCF; case 'O': return 0xD6; case 'U': return 0xDC;
            default: return 0;
        }
    }
    if (dead_ks == XK_dead_tilde) {
        switch (ch) {
            case 'a': return 0xE3; case 'n': return 0xF1; case 'o': return 0xF5;
            case 'A': return 0xC3; case 'N': return 0xD1; case 'O': return 0xD5;
            default: return 0;
        }
    }
    return 0;
}

static A handle_keyboard_op(A op, A ptr) {
    std::lock_guard<std::mutex> lk(x11_kbd_mu());
    Display *dpy = x11_kbd_display();
    if (!dpy) return 0; /* headless / no X11 display */
    x11_kbd_refresh_if_changed(dpy);

    if (op == 0 || op == 2) {
        MwKeyLayoutInfo *out = reinterpret_cast<MwKeyLayoutInfo *>(ptr);
        if (!out) return -1;
        memset(out, 0, sizeof(*out));

        XkbStateRec st = {};
        unsigned active_group = 0;
        if (XkbGetState(dpy, XkbUseCoreKbd, &st) == Success) active_group = st.group;

        XkbDescPtr desc = XkbGetMap(dpy, 0, XkbUseCoreKbd);
        if (desc) XkbGetNames(dpy, XkbGroupNamesMask, desc);

        auto fill_x11_group = [&](unsigned grp, MwKeyLayoutInfo *dst) -> bool {
            memset(dst, 0, sizeof(*dst));
            std::string gname = "X11";
            bool has_name = false;
            if (desc && desc->names && grp < XkbNumKbdGroups && desc->names->groups[grp] != None) {
                char *nm = XGetAtomName(dpy, desc->names->groups[grp]);
                if (nm) { gname = nm; XFree(nm); has_name = true; }
            }
            KeySym ksA = XkbKeycodeToKeysym(dpy, static_cast<KeyCode>(0x1E + 8), grp, 0);
            if (!has_name && ksA == NoSymbol) return false;
            uint32_t uA = keysym_to_unicode(ksA);

            uint64_t h = 1469598103934665603ULL ^ grp;
            for (unsigned char ch : gname) { h ^= ch; h *= 1099511628211ULL; }
            dst->layout_id = (h & ~0x3ULL) | (grp & 0x3ULL);
            dst->kbd_type = (gname.find("Spanish") != std::string::npos || gname.find("French") != std::string::npos ||
                             gname.find("German") != std::string::npos || gname.find("UK") != std::string::npos) ? 41 : 40;
            dst->is_ascii_capable = (uA >= 0x20 && uA <= 0x7E) ? 1 : 0;
            snprintf(dst->source_id, sizeof(dst->source_id), "org.scion.keylayout.x11.%u", grp);
            snprintf(dst->localized_name, sizeof(dst->localized_name), "%s", gname.c_str());
            return true;
        };

        fill_x11_group(active_group, out);
        if (op == 0 || out->is_ascii_capable) {
            if (desc) XkbFreeKeyboard(desc, 0, True);
            return 1;
        }

        for (unsigned g = 0; g < XkbNumKbdGroups; g++) {
            if (g == active_group) continue;
            MwKeyLayoutInfo cand{};
            if (fill_x11_group(g, &cand) && cand.is_ascii_capable) {
                *out = cand;
                if (desc) XkbFreeKeyboard(desc, 0, True);
                return 1;
            }
        }
        if (desc) XkbFreeKeyboard(desc, 0, True);
        memset(out, 0, sizeof(*out));
        return 0;
    }

    if (op == 1) {
        MwKeyTranslate *req = reinterpret_cast<MwKeyTranslate *>(ptr);
        if (!req) return -1;
        req->out_len = 0;

        uint32_t ev = mac_to_scancode(req->mac_keycode);
        if (ev == 0) {
            if (req->mac_keycode == 0x4B) ev = 0x62; /* KP_Divide */
            else if (req->mac_keycode == 0x4C) ev = 0x60; /* KP_Enter */
            else { req->dead_state = 0; return 1; }
        }
        KeyCode xkc = static_cast<KeyCode>(ev + 8);
        unsigned group = 0;
        if (req->layout_id) {
            group = static_cast<unsigned>(req->layout_id & 0x3ULL);
        } else {
            XkbStateRec st = {};
            if (XkbGetState(dpy, XkbUseCoreKbd, &st) == Success) group = st.group;
        }

        bool shift = (req->carbon_mods & 0x02u) != 0;
        bool caps = (req->carbon_mods & 0x04u) != 0;
        bool altgr = (req->carbon_mods & 0x08u) != 0;
        int level = (altgr ? 2 : 0) + (shift ? 1 : 0);

        KeySym ks = XkbKeycodeToKeysym(dpy, xkc, group, level);
        if (ks == NoSymbol && altgr) ks = XkbKeycodeToKeysym(dpy, xkc, group, shift ? 1 : 0);
        if (ks == NoSymbol && shift) ks = XkbKeycodeToKeysym(dpy, xkc, group, 0);

        uint32_t dead_sp = dead_keysym_spacing(ks);
        bool no_dead = ((req->options & 1u) != 0) || (req->key_action == 3);
        if (dead_sp != 0) {
            if (no_dead) {
                req->out_utf16[0] = static_cast<uint16_t>(dead_sp);
                req->out_len = 1;
                req->dead_state = 0;
            } else {
                req->dead_state = static_cast<uint32_t>(ks);
                req->out_len = 0;
            }
            return 1;
        }

        uint32_t ch = keysym_to_unicode(ks);
        if (ch == 0) { req->dead_state = 0; return 1; }

        /* Apply CapsLock to alphabetic characters when Shift is not inverting it */
        if (caps && !altgr) {
            if (!shift && ch >= 'a' && ch <= 'z') ch -= 32;
            else if (shift && ch >= 'A' && ch <= 'Z') ch += 32;
        }

        if (!no_dead && req->dead_state != 0) {
            uint32_t comp = compose_dead(req->dead_state, ch);
            uint32_t prev_sp = dead_keysym_spacing(req->dead_state);
            req->dead_state = 0;
            if (comp != 0) {
                req->out_utf16[0] = static_cast<uint16_t>(comp);
                req->out_len = 1;
                return 1;
            } else if (prev_sp != 0) {
                req->out_utf16[0] = static_cast<uint16_t>(prev_sp);
                req->out_utf16[1] = static_cast<uint16_t>(ch);
                req->out_len = 2;
                return 1;
            }
        }

        if (ch <= 0xFFFFu) {
            req->out_utf16[0] = static_cast<uint16_t>(ch);
            req->out_len = 1;
        } else {
            uint32_t u = ch - 0x10000u;
            req->out_utf16[0] = static_cast<uint16_t>(0xD800u | (u >> 10));
            req->out_utf16[1] = static_cast<uint16_t>(0xDC00u | (u & 0x3FFu));
            req->out_len = 2;
        }
        return 1;
    }

    return -1;
}

/* ---- Linux X11 real global hotkeys (XGrabKey / XUngrabKey; honest error on Wayland / headless) ---- */
static Display *g_x11_hk_dpy = nullptr;
static int g_x11_wake_pipe[2] = {-1, -1};
static std::atomic<bool> g_x11_hk_running{false};
static std::thread *g_x11_hk_thread = nullptr;


static uint32_t ui_mods_to_x11(uint32_t m) {
    uint32_t xm = 0;
    if (m & UI_MOD_CONTROL) xm |= ControlMask;
    if (m & UI_MOD_OPTION)  xm |= Mod1Mask;
    if (m & UI_MOD_SHIFT)   xm |= ShiftMask;
    if (m & UI_MOD_COMMAND) xm |= Mod4Mask;
    return xm;
}

static bool is_wayland_session() {
    const char *wd = getenv("WAYLAND_DISPLAY");
    return wd && wd[0] != '\0';
}

static void x11_hk_thread_fn(int x11_fd, int wake_fd) {
    HkState &st = hk_state();
    while (g_x11_hk_running.load(std::memory_order_acquire)) {
        struct pollfd fds[2];
        fds[0].fd = x11_fd;
        fds[0].events = POLLIN;
        fds[1].fd = wake_fd;
        fds[1].events = POLLIN;
        int pr = poll(fds, 2, -1);
        if (pr < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (pr == 0) continue;
        if (fds[1].revents & POLLIN) {
            char buf[32];
            (void)read(wake_fd, buf, sizeof(buf));
        }
        if (fds[0].revents & (POLLERR | POLLHUP | POLLNVAL)) break;
        if (!g_x11_hk_running.load(std::memory_order_acquire)) break;
        bool woke = false;
        {
            std::lock_guard<std::mutex> lk(st.mu);
            while (g_x11_hk_dpy && XPending(g_x11_hk_dpy) > 0) {
                XEvent ev;
                XNextEvent(g_x11_hk_dpy, &ev);
                if (ev.type == KeyPress) {
                    uint32_t kc = ev.xkey.keycode;
                    uint32_t mod_st = ev.xkey.state & (ControlMask | Mod1Mask | ShiftMask | Mod4Mask);
                    for (const auto &kv : st.active) {
                        if (kv.second.x_keycode == kc && kv.second.x_mods == mod_st) {
                            st.fired.push_back(kv.first);
                            if (kb_diag_on()) {
                                fprintf(stderr, "[kb-diag] host X11 KeyPress hotkey fired id=%u\n", kv.first);
                                fflush(stderr);
                            }
                            woke = true;
                            break;
                        }
                    }
                }
            }
        }
        if (woke && !st.shutting_down.load(std::memory_order_acquire)) {
            hc_ui_base(UI_WAKE, 0, 0, 0, 0, 0);
        }
    }
}

static void x11_hk_cleanup() {
    HkState &st = hk_state();
    std::thread *th = nullptr;
    {
        std::lock_guard<std::mutex> lk(st.init_mu);
        st.shutting_down.store(true, std::memory_order_release);
        g_x11_hk_running.store(false, std::memory_order_release);
        if (g_x11_wake_pipe[1] >= 0) { char c = 1; (void)write(g_x11_wake_pipe[1], &c, 1); }
        th = g_x11_hk_thread;
        g_x11_hk_thread = nullptr;
    }
    if (th) {
        if (th->joinable()) th->join();
        delete th;
    }
    std::lock_guard<std::mutex> lk(st.mu);
    if (g_x11_hk_dpy) {
        Window root = DefaultRootWindow(g_x11_hk_dpy);
        static const unsigned lock_masks[4] = {0, LockMask, Mod2Mask, LockMask | Mod2Mask};
        for (const auto &kv : st.active) {
            for (unsigned lm : lock_masks) {
                XUngrabKey(g_x11_hk_dpy, static_cast<int>(kv.second.x_keycode), kv.second.x_mods | lm, root);
            }
        }
        st.active.clear();
        XCloseDisplay(g_x11_hk_dpy);
        g_x11_hk_dpy = nullptr;
    }
    if (g_x11_wake_pipe[0] >= 0) { close(g_x11_wake_pipe[0]); g_x11_wake_pipe[0] = -1; }
    if (g_x11_wake_pipe[1] >= 0) { close(g_x11_wake_pipe[1]); g_x11_wake_pipe[1] = -1; }
}

static bool x11_hk_ensure_thread() {
    HkState &st = hk_state();
    std::lock_guard<std::mutex> lk(st.init_mu);
    if (st.shutting_down.load(std::memory_order_acquire)) return false;
    if (g_x11_hk_dpy) return true;
    const char *disp = getenv("DISPLAY");
    if (!disp || !disp[0]) return false;
    g_x11_hk_dpy = XOpenDisplay(disp);
    if (!g_x11_hk_dpy) return false;
    if (pipe(g_x11_wake_pipe) != 0) { XCloseDisplay(g_x11_hk_dpy); g_x11_hk_dpy = nullptr; return false; }
    g_x11_hk_running.store(true, std::memory_order_release);
    int x11_fd = ConnectionNumber(g_x11_hk_dpy);
    int wake_fd = g_x11_wake_pipe[0];
    g_x11_hk_thread = new std::thread(x11_hk_thread_fn, x11_fd, wake_fd);
    std::call_once(st.atexit_once, []() { atexit(x11_hk_cleanup); });
    return true;
}

static A handle_hotkey_op(A a, A b, A c, A d) {
    HkState &st = hk_state();
    uint32_t id = static_cast<uint32_t>(a);
    int op = static_cast<int>(b);
    uint32_t mac_key = static_cast<uint32_t>(c);
    uint32_t ui_mods = static_cast<uint32_t>(d);

    if (op == 2) {
        std::lock_guard<std::mutex> lk(st.mu);
        if (st.fired.empty()) return 0;
        uint32_t fired = st.fired.front();
        st.fired.pop_front();
        return static_cast<A>(fired);
    }

    if (op == 0) {
        ActiveHotKey old{};
        bool had = false;
        size_t active_before = 0, active_after = 0;
        {
            std::lock_guard<std::mutex> lk(st.mu);
            active_before = st.active.size();
            auto it = st.active.find(id);
            if (it != st.active.end()) {
                old = it->second;
                st.active.erase(it);
                had = true;
            }
            active_after = st.active.size();
            for (auto fit = st.fired.begin(); fit != st.fired.end(); ) {
                if (*fit == id) fit = st.fired.erase(fit);
                else ++fit;
            }
            if (had && g_x11_hk_dpy && !st.shutting_down.load(std::memory_order_acquire)) {
                Window root = DefaultRootWindow(g_x11_hk_dpy);
                static const unsigned lock_masks[4] = {0, LockMask, Mod2Mask, LockMask | Mod2Mask};
                for (unsigned lm : lock_masks) {
                    XUngrabKey(g_x11_hk_dpy, static_cast<int>(old.x_keycode), old.x_mods | lm, root);
                }
                XFlush(g_x11_hk_dpy);
            }
        }
        if (kb_diag_on()) {
            fprintf(stderr, "[kb-diag] host XUngrabKey id=%u had=%d active=%zu->%zu\n",
                    id, had ? 1 : 0, active_before, active_after);
            fflush(stderr);
        }
        return had ? 1 : 0;
    }

    if (op == 1) {
        if (id == 0) return -1;
        if (st.shutting_down.load(std::memory_order_acquire)) return 0;
        /* Honest rejection on native Wayland sessions where X11 XGrabKey cannot capture global shortcuts */
        if (is_wayland_session()) {
            if (kb_diag_on()) {
                fprintf(stderr, "[kb-diag] host hotkey unsupported on Wayland (requires GlobalShortcuts portal)\n");
                fflush(stderr);
            }
            return -2;
        }
        uint32_t ev = mac_to_scancode(mac_key);
        if (ev == 0) return -1;
        uint32_t xkc = ev + 8;
        uint32_t xmods = ui_mods_to_x11(ui_mods);

        if (!x11_hk_ensure_thread()) return -2;

        std::lock_guard<std::mutex> lk(st.mu);
        if (!g_x11_hk_dpy || st.shutting_down.load(std::memory_order_acquire)) return 0;
        for (const auto &kv : st.active) {
            if (kv.second.mac_key == mac_key && kv.second.ui_mods == ui_mods) return 0;
        }

        Window root = DefaultRootWindow(g_x11_hk_dpy);
        static const unsigned lock_masks[4] = {0, LockMask, Mod2Mask, LockMask | Mod2Mask};
        unsigned long cap_serial = scion_x11_begin_error_capture(g_x11_hk_dpy);
        for (unsigned lm : lock_masks) {
            XGrabKey(g_x11_hk_dpy, static_cast<int>(xkc), xmods | lm, root, False, GrabModeAsync, GrabModeAsync);
        }
        int grab_err = scion_x11_end_error_capture(g_x11_hk_dpy, cap_serial);

        if (grab_err != 0) {
            for (unsigned lm : lock_masks) {
                XUngrabKey(g_x11_hk_dpy, static_cast<int>(xkc), xmods | lm, root);
            }
            XFlush(g_x11_hk_dpy);
            if (kb_diag_on()) {
                fprintf(stderr, "[kb-diag] host XGrabKey failed (err=%d) id=%u mac_key=0x%x\n",
                        grab_err, id, mac_key);
                fflush(stderr);
            }
            return 0;
        }

        st.active[id] = { mac_key, ui_mods, xkc, xmods };
        if (g_x11_wake_pipe[1] >= 0) { char ch = 1; (void)write(g_x11_wake_pipe[1], &ch, 1); }
        if (kb_diag_on()) {
            fprintf(stderr, "[kb-diag] host XGrabKey ok id=%u mac_key=0x%x xkc=%u xmods=0x%x\n",
                    id, mac_key, xkc, xmods);
            fflush(stderr);
        }
        return 1;
    }

    return -1;
}

#endif

} /* namespace */

HCABI A hc_ui(A op, A a, A b, A c, A d, A e) {
    if (op == UI_HOTKEY) {
        return handle_hotkey_op(a, b, c, d);
    }
    if (op == UI_KEYBOARD) {
        return handle_keyboard_op(a, b);
    }
    if (op == UI_TEST && a == 6) {
        uint32_t id = static_cast<uint32_t>(b);
        bool ok = false;
        {
            HkState &st = hk_state();
            std::lock_guard<std::mutex> lk(st.mu);
            if (st.active.count(id) > 0) {
                st.fired.push_back(id);
                ok = true;
            }
        }
        if (ok) {
            if (kb_diag_on()) {
                fprintf(stderr, "[kb-diag] host UI_TEST(6) trigger hotkey id=%u\n", id);
                fflush(stderr);
            }
            hc_ui_base(UI_WAKE, 0, 0, 0, 0, 0);
            return 1;
        }
        return 0;
    }
    return hc_ui_base(op, a, b, c, d, e);
}
