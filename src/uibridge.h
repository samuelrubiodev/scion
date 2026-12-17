/* uibridge.h — the boundary between the guest's AppKit / GameController / AudioToolbox and the host (scion.exe):
 *     int64_t ui(op, a, b, c, d, e)        (hostcall HC_ui)
 * Plain C structs, identical on both sides. Screen coordinates are host pixels, top-left origin; the guest converts to
 * Cocoa points (bottom-left origin) with the screen's scale. Windows live on a host UI thread with its own message
 * loop; their events are queued and the guest takes them with UI_NEXT_EVENT. */
#pragma once
#include <stdint.h>

enum {
    UI_NEXT_EVENT = 1,   /* MwEvent *out, timeout_ns (-1 forever, 0 poll) -> 1 event, 0 none */
    UI_WAKE,             /* wakes a waiting UI_NEXT_EVENT (returns 0 to it) */
    UI_WINDOW_CREATE,    /* const MwWindowDesc* -> window id (> 0) */
    UI_WINDOW_SET,       /* id, what (UI_W_*), a, b, c */
    UI_WINDOW_INFO,      /* id, MwWindowInfo* out */
    UI_WINDOW_HWND,      /* id -> HWND */
    UI_SCREEN,           /* index, MwScreen* out -> number of screens */
    UI_MENU,             /* const MwMenuItem *items, count: the menu bar of every window */
    UI_MENU_STATE,       /* const MwMenuItem *items, count: checks / enabled / titles (answer to UI_EV_MENU_OPEN) */
    UI_CURSOR,           /* op (0 hide, 1 show, 2 warp x y, 3 associate (b = 0 detaches: relative deltas only)), x, y */
    UI_MOUSE_POS,        /* int32_t out[2] (screen pixels) -> buttons bitmask */
    UI_PAD,              /* index 0..3, MwPad* out -> 1 connected */
    UI_RUMBLE,           /* index, low motor 0..65535, high motor 0..65535 */
    UI_PAD_INJECT,       /* index, const MwPad* (0: unplug): a virtual controller, for tests */
    UI_AUDIO_OPEN,       /* sample rate, channels -> stream id (float32 interleaved; always succeeds: no device = null sink) */
    UI_AUDIO_WRITE,      /* id, const float*, frames -> frames queued (blocks until there is room) */
    UI_AUDIO_CTL,        /* id, op (0 start, 1 stop, 2 close, 3 queued frames, 4 device rate, 5 is null sink) */
    UI_VSYNC_WAIT,       /* -> waits for the next display refresh (DwmFlush), returns the refresh rate in mHz */
    UI_ALERT,            /* const char *title, const char *text, style (0 info, 1 warning, 2 critical), buttons (1-3) -> 0.. */
    UI_INJECT,           /* id, msg, wparam, lparam: posts a raw Win32 message to the window (tests) */
    UI_CLIPBOARD,        /* op (0 get -> char* malloc'd by host, freed with UI_FREE; 1 set text) , text */
    UI_FREE,             /* pointer returned by the host */
    UI_FILE_DIALOG,      /* const MwFileDialog* -> char* (malloc'd, UI_FREE): chosen Darwin paths, one per line; 0 = cancelled */
    UI_POPUP_MENU,       /* window id, x, y (client pixels), const MwMenuItem *items, count -> chosen item id, 0 = none */
    UI_TEST,             /* tests: what (1 next file dialog answer: paths or "" = cancel, 2 next popup answer: item id,
                            3 read back window b's pixels into MwImage *c -> 1, 4 click status item b with button c -> 1 if it
                            exists, 5 status item b's icon into MwImage *c -> 1, 6 trigger hotkey b -> 1 if registered,
                            7 real X11 pointer hit-test at screen (b, c) -> window id or 0, -2 if unsupported,
                            8 X11 input-shape rect count, 9 the last UI_NOTIFY as "title\nbody" into char *b,
                            capacity c -> 1 if there was one, 10 the last UI_OPEN as "how target" into char *b, capacity c -> 1 if
                            there was one; with b NULL, later UI_OPENs only record (tests); Linux, whose menus Scion draws: 11 where
                            menu item b shows, int32_t c[4] = x, y, w, h screen pixels -> 1 (bar titles always; items while their
                            menu is open; a context menu's items as 1 << 20 + id), 12 real pointer input through XTest: move to
                            b, c and click button d (1 left, 3 right; 0: move only) -> 1, 0 without XTest; 13 status item b through D-Bus, op c:
                            0 icon size (w | h << 16), 1 Activate, 2 ContextMenu, 3 its menu's layout as text into char *d,
                            capacity e, 4 click its menu's item d -> -1 when not on the bus, 0 on hosts without D-Bus), value */
    UI_RAW_NEXT,         /* MwRaw *out, timeout_ns: raw keyboard/mouse input (GCKeyboard, GCMouse) while the app is in front */
    UI_RAW_INJECT,       /* const MwRaw*: a synthetic raw event (tests) */
    UI_TEXT,             /* MwText*, b = mask_cap bytes (required >0 when mask != 0; 0 rejected with -2): measures (mask == 0) or renders into mask -> 1 ok, -2 buffer too small, 0 fail */
    UI_IMAGE_DECODE,     /* const void *data, size, MwImage *out (pixels malloc'd by the host, UI_FREE) -> 1 ok */
    UI_IMAGE_ENCODE,     /* const MwImage*, type (UI_IMG_*), float quality, uint64_t *size out -> data (malloc'd, UI_FREE) | 0 */
    UI_PRESENT,          /* window id, const MwImage* (0: none): the window's client area shows these pixels (non-Metal windows) */
    UI_STATUS_ITEM,      /* id (> 0), op (1 set, 0 remove), const MwImage *icon (0: keep), const char *tooltip (0: keep):
                            an icon in the notification area (NSStatusItem); clicks come back as UI_EV_STATUS */
    UI_FONT_ADD,         /* const char *path (a TrueType/OpenType file or collection), char *names out, cap -> faces added (their
                            PostScript names, one per line, in names), -1: not a font file */
    UI_HOTKEY,           /* id (> 0), op (1 register, 0 unregister, 2 poll fired id), mac_keycode, ui_modifiers -> 1/id ok, 0 conflict/none, -1 invalid, -2 unsupported */
    UI_KEYBOARD,         /* op (0 query active MwKeyLayoutInfo*, 1 translate MwKeyTranslate*, 2 query ASCII-capable MwKeyLayoutInfo*) -> 1 ok, 0 fail/unavailable, -1 invalid */
    UI_MEM_STATS,        /* MwMemStats *out -> 1 ok, 0 unsupported */
    UI_MEMBARRIER,       /* op (0 execute, 1 query_only) -> 1 process-wide barrier active, 0 fallback needed */
    UI_NOTIFY,           /* const char *title, const char *body, const char *app: a notification from the system (Windows: a balloon,
                            a toast on 10/11, from the app's notification-area icon; Linux: notify-send) -> 1 */
    UI_OPEN,             /* const char *target, int how: 0 opens a URL, or a file or folder (a path), with the host's default
                            program; 1 shows a path in the file manager (Explorer selects it; Linux opens its folder) -> 1 started */
    UI_STATUS_MENU,      /* id, const MwMenuItem *items, count (0: none): status item id's menu, for the desktop to show
                            (Linux: com.canonical.dbusmenu on D-Bus; ids are the guest's) -> 1, 0 when the host shows none */
    UI_OP_COUNT
};

/* window style (NSWindowStyleMask values) */
enum { UI_STYLE_TITLED = 1, UI_STYLE_CLOSABLE = 2, UI_STYLE_MINIATURIZABLE = 4, UI_STYLE_RESIZABLE = 8, UI_STYLE_NOMENU = 16 /* panels and modal windows: no menu bar */ };

typedef struct {
    int32_t x, y, w, h;      /* content rect, screen pixels (x/y < -30000: center) */
    uint32_t style;
    uint32_t visible;
    const char *title;
} MwWindowDesc;

enum {
    UI_W_TITLE = 1,     /* const char* */
    UI_W_FRAME,         /* x, y, w|h<<32: content rect in screen pixels */
    UI_W_SHOW,          /* 0 hide, 1 show, 2 show + activate (key) */
    UI_W_CLOSE,         /* destroys the window */
    UI_W_MINIMIZE,      /* 1 minimize, 0 restore */
    UI_W_FULLSCREEN,    /* 1 enter, 0 exit */
    UI_W_MIN_SIZE,      /* w, h content pixels */
    UI_W_MAX_SIZE,      /* w, h */
    UI_W_ASPECT,        /* w, h (0, 0 = free) */
    UI_W_STYLE,         /* style mask */
    UI_W_CURSOR_HIDDEN, /* 1 hides the cursor over this window's content */
    UI_W_TRANSPARENT,   /* 1: per-pixel alpha (what UI_PRESENT shows is blended over the desktop; clear pixels let clicks through) */
    UI_W_IGNORES_MOUSE, /* 1: mouse events pass through to windows underneath */
};

typedef struct {
    int32_t x, y, w, h;          /* content rect, screen pixels */
    int32_t fx, fy, fw, fh;      /* whole window (frame) */
    uint32_t dpi;                /* 96 = scale 1 */
    uint32_t key, visible, minimized, fullscreen, zoomed;
} MwWindowInfo;

typedef struct {
    int32_t x, y, w, h;          /* monitor, screen pixels */
    int32_t vx, vy, vw, vh;      /* work area (without the taskbar) */
    uint32_t dpi, primary;
    uint32_t refresh_mhz;
    char name[64];
} MwScreen;

enum {
    UI_EV_KEY_DOWN = 1, UI_EV_KEY_UP, UI_EV_FLAGS,              /* keyboard */
    UI_EV_MOUSE_DOWN, UI_EV_MOUSE_UP, UI_EV_MOUSE_MOVE,         /* button: 0 left, 1 right, 2 other (+ number) */
    UI_EV_SCROLL, UI_EV_MOUSE_ENTER, UI_EV_MOUSE_EXIT,
    UI_EV_RESIZE,           /* x, y = client size pixels, a = dpi */
    UI_EV_MOVE,
    UI_EV_FOCUS,            /* a = 1 became key, 0 resigned */
    UI_EV_CLOSE_REQUEST,    /* the user asked to close the window */
    UI_EV_MINIMIZE,         /* a = 1 minimized, 0 restored */
    UI_EV_FULLSCREEN,       /* a = 1 entered, 0 left */
    UI_EV_MENU,             /* a = menu item id */
    UI_EV_MENU_OPEN,        /* a menu is about to show: answer with UI_MENU_STATE */
    UI_EV_DPI,              /* a = new dpi */
    UI_EV_QUIT,             /* system shutdown / logoff */
    UI_EV_STATUS,           /* a = status item id, button (0 left, 1 right; its UI_STATUS_MENU: 2 about to open (answer
                               with UI_STATUS_MENU), 3 item b chosen, 4 closed); x, y, dx, dy = the icon's rect, screen pixels */
    UI_EV_HOTKEY,           /* a = registered hotkey id */
};

/* NSEventModifierFlags */
enum { UI_MOD_CAPS = 1 << 16, UI_MOD_SHIFT = 1 << 17, UI_MOD_CONTROL = 1 << 18, UI_MOD_OPTION = 1 << 19, UI_MOD_COMMAND = 1 << 20,
       UI_MOD_NUMPAD = 1 << 21, UI_MOD_FUNCTION = 1 << 23 };

typedef struct {
    uint32_t type, window;
    uint64_t time_ns;           /* monotonic */
    int32_t x, y;               /* mouse: client pixels, top-left origin */
    float dx, dy;               /* mouse move: delta (pixels); scroll: lines (precise when b = 1) */
    uint32_t keycode;           /* Mac virtual key code (kVK_*) */
    uint32_t modifiers;         /* NSEventModifierFlags */
    uint32_t button, clicks;
    uint32_t a, b;              /* per type (see above); key: a = repeat */
    char chars[16];             /* UTF-8, key events */
    char chars_nomod[16];       /* characters ignoring modifiers except Shift */
} MwEvent;

typedef struct {
    int32_t id;                 /* > 0: sent back in UI_EV_MENU */
    int32_t level;              /* 0 top-level (menu bar entry), 1 inside it, 2 ... */
    uint32_t flags;             /* UI_MI_* */
    uint32_t key_modifiers;     /* key equivalent modifiers (NSEventModifierFlags) */
    const char *title;          /* UTF-8 */
    const char *key;            /* key equivalent ("q", "," ...), "" none */
} MwMenuItem;
enum { UI_MI_SEPARATOR = 1, UI_MI_DISABLED = 2, UI_MI_CHECKED = 4, UI_MI_SUBMENU = 8 };

enum { UI_FD_SAVE = 1, UI_FD_FILES = 2, UI_FD_DIRS = 4, UI_FD_MULTIPLE = 8, UI_FD_CREATE_DIRS = 16, UI_FD_HIDDEN = 32 };
typedef struct {
    uint32_t flags, window;          /* UI_FD_*; owner window id (0: none) */
    const char *title, *button;      /* UTF-8, may be 0 */
    const char *directory, *filename;/* initial folder (Darwin path), proposed name */
    const char *types;               /* allowed extensions separated by ';' ("png;jpg"), 0 = any */
} MwFileDialog;

enum { UI_RAW_KEY = 1, UI_RAW_MOVE, UI_RAW_BUTTON, UI_RAW_SCROLL };
typedef struct {
    uint32_t type;              /* UI_RAW_* */
    uint32_t code;              /* key: HID usage (page 7); button: 0 left, 1 right, 2 middle, 3.. extra */
    int32_t down;
    float dx, dy;               /* move: counts, y down; scroll: notches, y up */
    uint64_t time_ns;
} MwRaw;

/* text: one line, UTF-8; sizes in pixels. The mask's origin is the left end of the baseline at (pad, ascent). */
enum { UI_TEXT_ITALIC = 1, UI_TEXT_MONO = 2 };
typedef struct {
    const char *font;           /* PostScript or family name (".AppleSystemUIFont", "Menlo-Regular", "Helvetica-Bold"...) */
    const char *text;
    float size;                 /* em size, pixels */
    uint32_t weight;            /* 100..900 (400 regular, 700 bold) */
    uint32_t flags;             /* UI_TEXT_* */
    float width, ascent, descent;   /* out: advance width, line metrics */
    uint32_t w, h, pad;         /* out: mask size (pad pixels on each side) */
    uint8_t *mask;              /* in (rendering): w * h bytes, row 0 = top */
} MwText;

/* images: 32-bit BGRA, premultiplied alpha, row 0 = top, rows of w * 4 bytes */
enum { UI_IMG_PNG, UI_IMG_JPEG, UI_IMG_BMP, UI_IMG_TIFF, UI_IMG_GIF };
typedef struct { uint32_t w, h; void *pixels; } MwImage;

typedef struct {
    uint32_t buttons;           /* UI_PAD_* */
    float lx, ly, rx, ry;       /* -1..1, y up */
    float lt, rt;               /* 0..1 */
    char name[48];
    uint32_t has_rumble;
} MwPad;
enum {
    UI_PAD_A = 1, UI_PAD_B = 2, UI_PAD_X = 4, UI_PAD_Y = 8, UI_PAD_LB = 16, UI_PAD_RB = 32, UI_PAD_LS = 64, UI_PAD_RS = 128,
    UI_PAD_MENU = 256, UI_PAD_VIEW = 512, UI_PAD_UP = 1024, UI_PAD_DOWN = 2048, UI_PAD_LEFT = 4096, UI_PAD_RIGHT = 8192,
    UI_PAD_HOME = 16384,
};

/* Host keyboard layout metadata & key translation (UI_KEYBOARD) */
typedef struct {
    uint64_t layout_id;         /* opaque host layout handle/identifier (Windows HKL, Linux X11 XKB group hash) */
    uint32_t kbd_type;          /* macOS LMGetKbdType(): 40 = ANSI, 41 = ISO, 42 = JIS */
    uint32_t is_ascii_capable;  /* 1 if layout produces ASCII letters, 0 otherwise */
    char source_id[128];        /* UTF-8 input source ID */
    char localized_name[128];   /* UTF-8 host-localized display name */
} MwKeyLayoutInfo;

typedef struct {
    uint64_t layout_id;         /* 0 = active layout, or layout_id from MwKeyLayoutInfo */
    uint16_t mac_keycode;       /* physical macOS virtual keycode (kVK_*) */
    uint16_t key_action;        /* 0=Down, 1=Up, 2=AutoKey, 3=Display */
    uint32_t carbon_mods;       /* Carbon modifierKeyState (shiftKey>>8 = 2, alphaLock>>8 = 4, optionKey>>8 = 8, controlKey>>8 = 16, cmdKey>>8 = 1) */
    uint32_t options;           /* bit 0: kUCKeyTranslateNoDeadKeysMask */
    uint32_t dead_state;        /* in/out dead-key state */
    uint32_t out_len;           /* out: UTF-16 code units written (0..8) */
    uint16_t out_utf16[8];      /* out: UTF-16 code units */
} MwKeyTranslate;

/* Host process memory, CPU, and ARM64 JIT telemetry (UI_MEM_STATS; opt-in via SCION_MEM_PROF=1) */
enum {
    MW_MEM_HAS_WS          = 1u << 0,
    MW_MEM_HAS_PRIV_WS     = 1u << 1,
    MW_MEM_HAS_PRIV_BYTES  = 1u << 2,
    MW_MEM_HAS_VM_BREAKDOWN= 1u << 3,
    MW_MEM_HAS_ALLOCATOR   = 1u << 4,
    MW_MEM_HAS_CPU_TIME    = 1u << 5,
    MW_MEM_HAS_JIT         = 1u << 6,
    MW_MEM_HAS_THREADS     = 1u << 7,
};

typedef struct {
    uint32_t flags;               /* MW_MEM_HAS_* bitmask of metrics actually measured on this host */
    uint32_t is_arm64;            /* 1 if guest is ARM64 (Dynarmic), 0 if x86_64 */
    uint64_t working_set;         /* Resident / Working Set bytes (Windows WorkingSetSize, Linux VmRSS) */
    uint64_t peak_working_set;    /* Peak resident bytes (Windows PeakWorkingSetSize, Linux VmHWM) */
    uint64_t private_ws;          /* Private Working Set bytes (Linux smaps_rollup Private_Clean+Private_Dirty) */
    uint64_t private_bytes;       /* Private committed bytes (Windows PrivateUsage; Linux RssAnon) */
    uint64_t vm_reserved;         /* Reserved-only virtual memory bytes (non-overlapping with vm_committed) */
    uint64_t vm_committed;        /* Committed virtual memory bytes (sum of mutually exclusive buckets below) */
    uint64_t private_data_bytes;  /* Committed private non-exec bytes (heaps, stacks, guest allocs) */
    uint64_t exec_jit_bytes;      /* Committed private executable bytes (JIT code caches) */
    uint64_t shared_mapped_bytes; /* Committed MEM_MAPPED / shared file-backed bytes */
    uint64_t image_mapped_bytes;  /* Committed MEM_IMAGE / executable & library mapping bytes */
    uint64_t alloc_in_use;        /* Host allocator bytes currently in use (Linux mallinfo2 uordblks) */
    uint64_t alloc_retained;      /* Host allocator bytes freed but retained (Linux mallinfo2 fordblks) */
    uint64_t cpu_user_ns;         /* Process user CPU time in nanoseconds */
    uint64_t cpu_kernel_ns;       /* Process kernel/system CPU time in nanoseconds */
    uint32_t cpu_cores;           /* Logical CPU count on host (>= 1) */
    uint32_t text_cache_entries;  /* Host UI_TEXT LRU cache entry count */
    uint64_t text_cache_bytes;    /* Host UI_TEXT LRU cache total bytes */
    uint64_t text_cache_hits;     /* Host UI_TEXT LRU cache hits */
    uint64_t text_cache_misses;   /* Host UI_TEXT LRU cache misses */
    /* ARM64 Dynarmic JIT metrics (valid when MW_MEM_HAS_JIT is set) */
    uint32_t jit_created;         /* Total Dynarmic::A64::Jit instances created */
    uint32_t jit_spare;           /* Currently spare/reusable JIT instances */
    uint64_t jit_cfg_cache_bytes; /* Configured code_cache_size per JIT instance */
    uint64_t jit_inv_log;         /* Code invalidation log entries */
    uint64_t jit_aliases;         /* Active vm_remap alias count */
    uint64_t jit_callbacks;       /* Total slow callbacks (jit_mem_cb + jit_interp_fb) */
    uint64_t jit_code_reads;      /* Instruction fetch reads for JIT compilation */
    uint64_t jit_mem_cb;          /* Slow memory read/write callbacks (excluding code_reads & interp_fb insn fetch) */
    uint64_t jit_interp_fb;       /* InterpreterFallback traps (LSE/RCPC/PAC emulation) */
    uint64_t jit_ex_writes;       /* Exclusive write (LL/SC CAS) callbacks */
    uint64_t jit_svcs;            /* Hostcall SVC invocations */
    uint32_t jit_detail_count;    /* Number of valid entries in jit_detail[] (up to 8) */
    uint32_t jit_detail_pad;
    struct {
        uint64_t mem_cb;
        uint64_t interp_fb;
        uint64_t ex_writes;
        uint64_t svcs;
        uint64_t code_reads;
    } jit_detail[8];
    /* Host thread lifecycle & handle telemetry (valid when MW_MEM_HAS_THREADS is set) */
    uint32_t thr_live;               /* Currently starting/running guest threads (including main) */
    uint32_t thr_joinable_exited;    /* Terminated joinable threads awaiting join/detach */
    uint32_t thr_detached_active;    /* Active detached threads */
    uint32_t thr_slots_total;        /* Total g_threads slot capacity */
    uint32_t thr_slots_free;         /* Recyclable free slots in g_threads */
    uint32_t thr_peak_live;          /* High-water mark of live threads */
    uint32_t thr_os_handles;         /* OS process handle count (Windows) or /proc/self/task count (Linux) */
    uint32_t thr_pad;
    uint64_t thr_created_total;      /* Cumulative guest threads created (excluding main) */
    uint64_t thr_reaped_total;       /* Cumulative guest threads fully reaped */
    uint64_t thr_reused_slots;       /* Cumulative g_threads slot reuses */
    uint64_t thr_create_failures;    /* Cumulative thread creation failures */
    uint64_t thr_stack_bytes_active; /* Active tracked guest stack bytes */
    /* Additional ARM64 JIT reuse telemetry (valid when MW_MEM_HAS_JIT is set) */
    uint32_t jit_active;             /* Currently active Dynarmic::A64::Jit instances */
    uint32_t jit_peak_active;        /* High-water mark of simultaneously active JIT instances */
    uint64_t jit_reused;             /* Cumulative ArmEnv reuses from g_spare */
} MwMemStats;
