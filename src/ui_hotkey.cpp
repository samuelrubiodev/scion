/* ui_hotkey.cpp — host-side global hotkey bridge (UI_HOTKEY) for Windows and Linux.
 * On Windows, hotkeys are registered via Win32 RegisterHotKey on a dedicated HWND_MESSAGE thread
 * so WM_HOTKEY is delivered even when all guest windows are hidden or unfocused, with zero polling.
 * On Linux, active hotkeys are tracked in-process with conflict detection and test trigger support. */
#include "scion.h"
#include "uibridge.h"
#include <deque>
#include <map>
#include <mutex>

namespace {

struct ActiveHotKey {
    uint32_t mac_key;
    uint32_t ui_mods;
};

static std::mutex g_hk_mu;
static std::map<uint32_t, ActiveHotKey> g_active;
static std::deque<uint32_t> g_fired;

static bool kb_diag_on() {
    static int on = -1;
    if (on < 0) {
        const char *v = getenv("SCION_KB_DIAG");
        on = (v && v[0] && strcmp(v, "0") != 0) ? 1 : 0;
    }
    return on != 0;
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

static std::mutex g_hk_init_mu;
static HWND g_hk_hwnd = nullptr;
static HANDLE g_hk_thread = nullptr;
static HANDLE g_hk_ready = nullptr;

static UINT mac_to_vk(uint32_t k) {
    switch (k) {
        /* ANSI letters */
        case 0x00: return 'A'; case 0x01: return 'S'; case 0x02: return 'D'; case 0x03: return 'F';
        case 0x04: return 'H'; case 0x05: return 'G'; case 0x06: return 'Z'; case 0x07: return 'X';
        case 0x08: return 'C'; case 0x09: return 'V'; case 0x0B: return 'B'; case 0x0C: return 'Q';
        case 0x0D: return 'W'; case 0x0E: return 'E'; case 0x0F: return 'R'; case 0x10: return 'Y';
        case 0x11: return 'T'; case 0x1F: return 'O'; case 0x20: return 'U'; case 0x22: return 'I';
        case 0x23: return 'P'; case 0x25: return 'L'; case 0x26: return 'J'; case 0x28: return 'K';
        case 0x2D: return 'N'; case 0x2E: return 'M';
        /* Digits */
        case 0x12: return '1'; case 0x13: return '2'; case 0x14: return '3'; case 0x15: return '4';
        case 0x17: return '5'; case 0x16: return '6'; case 0x1A: return '7'; case 0x1C: return '8';
        case 0x19: return '9'; case 0x1D: return '0';
        /* Punctuation */
        case 0x18: return VK_OEM_PLUS;   case 0x1B: return VK_OEM_MINUS;
        case 0x1E: return VK_OEM_6;      case 0x21: return VK_OEM_4;
        case 0x27: return VK_OEM_7;      case 0x29: return VK_OEM_1;
        case 0x2A: return VK_OEM_5;      case 0x2B: return VK_OEM_COMMA;
        case 0x2C: return VK_OEM_2;      case 0x2F: return VK_OEM_PERIOD;
        case 0x32: return VK_OEM_3;
        /* Control and navigation */
        case 0x24: return VK_RETURN;     case 0x30: return VK_TAB;
        case 0x31: return VK_SPACE;      case 0x33: return VK_BACK;
        case 0x35: return VK_ESCAPE;     case 0x75: return VK_DELETE;
        case 0x73: return VK_HOME;       case 0x77: return VK_END;
        case 0x74: return VK_PRIOR;      case 0x79: return VK_NEXT;
        case 0x7B: return VK_LEFT;       case 0x7C: return VK_RIGHT;
        case 0x7D: return VK_DOWN;       case 0x7E: return VK_UP;
        /* Function keys */
        case 0x7A: return VK_F1;  case 0x78: return VK_F2;  case 0x63: return VK_F3;  case 0x76: return VK_F4;
        case 0x60: return VK_F5;  case 0x61: return VK_F6;  case 0x62: return VK_F7;  case 0x64: return VK_F8;
        case 0x65: return VK_F9;  case 0x6D: return VK_F10; case 0x67: return VK_F11; case 0x6F: return VK_F12;
        case 0x69: return VK_F13; case 0x6B: return VK_F14; case 0x71: return VK_F15; case 0x6A: return VK_F16;
        case 0x40: return VK_F17; case 0x4F: return VK_F18; case 0x50: return VK_F19; case 0x5A: return VK_F20;
        /* Keypad */
        case 0x52: return VK_NUMPAD0; case 0x53: return VK_NUMPAD1; case 0x54: return VK_NUMPAD2;
        case 0x55: return VK_NUMPAD3; case 0x56: return VK_NUMPAD4; case 0x57: return VK_NUMPAD5;
        case 0x58: return VK_NUMPAD6; case 0x59: return VK_NUMPAD7; case 0x5B: return VK_NUMPAD8;
        case 0x5C: return VK_NUMPAD9; case 0x41: return VK_DECIMAL; case 0x43: return VK_MULTIPLY;
        case 0x45: return VK_ADD;     case 0x4B: return VK_DIVIDE;  case 0x4E: return VK_SUBTRACT;
        case 0x4C: return VK_RETURN;
        default: return 0;
    }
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
            uint32_t id = static_cast<uint32_t>(wp);
            {
                std::lock_guard<std::mutex> lk(g_hk_mu);
                g_fired.push_back(id);
            }
            if (kb_diag_on()) {
                fprintf(stderr, "[kb-diag] host WM_HOTKEY fired id=%u\n", id);
                fflush(stderr);
            }
            hc_ui_base(UI_WAKE, 0, 0, 0, 0, 0);
            return 0;
        }
        case WM_HK_QUIT: {
            std::vector<uint32_t> ids;
            {
                std::lock_guard<std::mutex> lk(g_hk_mu);
                for (const auto &kv : g_active) ids.push_back(kv.first);
                g_active.clear();
            }
            for (uint32_t id : ids) UnregisterHotKey(hwnd, static_cast<int>(id));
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

    g_hk_hwnd = CreateWindowExW(0, wc.lpszClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, inst, nullptr);
    SetEvent(g_hk_ready);
    if (!g_hk_hwnd) return 1;

    MSG msg;
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    g_hk_hwnd = nullptr;
    return 0;
}

static void hk_cleanup() {
    if (g_hk_hwnd) PostMessageW(g_hk_hwnd, WM_HK_QUIT, 0, 0);
}

static bool hk_ensure_thread() {
    std::lock_guard<std::mutex> lk(g_hk_init_mu);
    if (g_hk_hwnd) return true;
    if (!g_hk_ready) g_hk_ready = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (!g_hk_ready) return false;
    ResetEvent(g_hk_ready);
    g_hk_thread = CreateThread(nullptr, 0, hk_thread_proc, nullptr, 0, nullptr);
    if (!g_hk_thread) return false;
    WaitForSingleObject(g_hk_ready, 5000);
    if (g_hk_hwnd) atexit(hk_cleanup);
    return g_hk_hwnd != nullptr;
}

static A handle_hotkey_op(A a, A b, A c, A d) {
    uint32_t id = static_cast<uint32_t>(a);
    int op = static_cast<int>(b);
    uint32_t mac_key = static_cast<uint32_t>(c);
    uint32_t ui_mods = static_cast<uint32_t>(d);

    if (op == 2) { /* poll fired hotkey id */
        std::lock_guard<std::mutex> lk(g_hk_mu);
        if (g_fired.empty()) return 0;
        uint32_t fired = g_fired.front();
        g_fired.pop_front();
        return static_cast<A>(fired);
    }

    if (op == 0) { /* unregister */
        bool had = false;
        {
            std::lock_guard<std::mutex> lk(g_hk_mu);
            had = (g_active.erase(id) > 0);
        }
        if (had && g_hk_hwnd) SendMessageW(g_hk_hwnd, WM_HK_UNREG, static_cast<WPARAM>(id), 0);
        if (kb_diag_on()) {
            fprintf(stderr, "[kb-diag] host hotkey unregister id=%u had=%d\n", id, had ? 1 : 0);
            fflush(stderr);
        }
        return had ? 1 : 0;
    }

    if (op == 1) { /* register */
        if (id == 0) return -1;
        UINT vk = mac_to_vk(mac_key);
        if (vk == 0) {
            if (kb_diag_on()) {
                fprintf(stderr, "[kb-diag] host hotkey invalid mac_key=0x%x\n", mac_key);
                fflush(stderr);
            }
            return -1;
        }
        {
            std::lock_guard<std::mutex> lk(g_hk_mu);
            for (const auto &kv : g_active) {
                if (kv.second.mac_key == mac_key && kv.second.ui_mods == ui_mods) return 0;
            }
        }
        if (!hk_ensure_thread()) return 0;
        WinHkReq req = { id, ui_mods_to_win(ui_mods), vk, 0 };
        LRESULT ok = SendMessageW(g_hk_hwnd, WM_HK_REG, 0, reinterpret_cast<LPARAM>(&req));
        if (!ok) {
            if (kb_diag_on()) {
                fprintf(stderr, "[kb-diag] host RegisterHotKey failed id=%u mac_key=0x%x vk=0x%x mods=0x%x err=%lu\n",
                        id, mac_key, vk, req.mods, static_cast<unsigned long>(req.err));
                fflush(stderr);
            }
            return 0;
        }
        {
            std::lock_guard<std::mutex> lk(g_hk_mu);
            g_active[id] = { mac_key, ui_mods };
        }
        if (kb_diag_on()) {
            fprintf(stderr, "[kb-diag] host RegisterHotKey ok id=%u mac_key=0x%x vk=0x%x mods=0x%x\n",
                    id, mac_key, vk, req.mods);
            fflush(stderr);
        }
        return 1;
    }

    return -1;
}

#else /* Linux host */

static A handle_hotkey_op(A a, A b, A c, A d) {
    uint32_t id = static_cast<uint32_t>(a);
    int op = static_cast<int>(b);
    uint32_t mac_key = static_cast<uint32_t>(c);
    uint32_t ui_mods = static_cast<uint32_t>(d);

    if (op == 2) {
        std::lock_guard<std::mutex> lk(g_hk_mu);
        if (g_fired.empty()) return 0;
        uint32_t fired = g_fired.front();
        g_fired.pop_front();
        return static_cast<A>(fired);
    }

    if (op == 0) {
        std::lock_guard<std::mutex> lk(g_hk_mu);
        bool had = (g_active.erase(id) > 0);
        if (kb_diag_on()) {
            fprintf(stderr, "[kb-diag] host hotkey unregister id=%u had=%d\n", id, had ? 1 : 0);
            fflush(stderr);
        }
        return had ? 1 : 0;
    }

    if (op == 1) {
        if (id == 0 || mac_key > 0x7E) return -1;
        std::lock_guard<std::mutex> lk(g_hk_mu);
        for (const auto &kv : g_active) {
            if (kv.second.mac_key == mac_key && kv.second.ui_mods == ui_mods) return 0;
        }
        g_active[id] = { mac_key, ui_mods };
        if (kb_diag_on()) {
            fprintf(stderr, "[kb-diag] host hotkey register ok id=%u mac_key=0x%x mods=0x%x\n", id, mac_key, ui_mods);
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
    if (op == UI_TEST && a == 6) {
        uint32_t id = static_cast<uint32_t>(b);
        bool ok = false;
        {
            std::lock_guard<std::mutex> lk(g_hk_mu);
            if (g_active.count(id) > 0) {
                g_fired.push_back(id);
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
