/* stubs.c — parts of libSystem (and of the C frameworks scion does not provide) that apps import but rarely need to work:
 * OSAtomic, fts, statfs, Mach messaging, asl, compiler-rt odds and ends; and Tcl, xar, bzip2, zlib's uncompress, Disk
 * Arbitration, Authorization, Service Management, Security transforms and the Carbon File Manager, which answer "not
 * available" so the app takes its error path. Compiled against the Darwin SDK headers for the struct layouts. */
#include <stdint.h>
#include <stdio.h>
#include <stdarg.h>
#include <stdlib.h>
#include <pthread.h>
#include <stdatomic.h>
#include <string.h>
#include <errno.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/mount.h>
#include <sys/time.h>
#include "uibridge.h"

extern int64_t _scion_ui(int op, uint64_t a, uint64_t b, uint64_t c, uint64_t d, uint64_t e);

/* ---------------- OSAtomic (deprecated on macOS, still imported by older code) ---------------- */
int32_t OSAtomicAdd32(int32_t v, volatile int32_t *p) { return __atomic_add_fetch(p, v, __ATOMIC_SEQ_CST); }
int32_t OSAtomicAdd32Barrier(int32_t v, volatile int32_t *p) { return __atomic_add_fetch(p, v, __ATOMIC_SEQ_CST); }
int64_t OSAtomicAdd64(int64_t v, volatile int64_t *p) { return __atomic_add_fetch(p, v, __ATOMIC_SEQ_CST); }
int64_t OSAtomicAdd64Barrier(int64_t v, volatile int64_t *p) { return __atomic_add_fetch(p, v, __ATOMIC_SEQ_CST); }
int32_t OSAtomicIncrement32(volatile int32_t *p) { return __atomic_add_fetch(p, 1, __ATOMIC_SEQ_CST); }
int32_t OSAtomicIncrement32Barrier(volatile int32_t *p) { return __atomic_add_fetch(p, 1, __ATOMIC_SEQ_CST); }
int32_t OSAtomicDecrement32(volatile int32_t *p) { return __atomic_sub_fetch(p, 1, __ATOMIC_SEQ_CST); }
int32_t OSAtomicDecrement32Barrier(volatile int32_t *p) { return __atomic_sub_fetch(p, 1, __ATOMIC_SEQ_CST); }
int64_t OSAtomicIncrement64(volatile int64_t *p) { return __atomic_add_fetch(p, 1, __ATOMIC_SEQ_CST); }
int64_t OSAtomicIncrement64Barrier(volatile int64_t *p) { return __atomic_add_fetch(p, 1, __ATOMIC_SEQ_CST); }
int64_t OSAtomicDecrement64(volatile int64_t *p) { return __atomic_sub_fetch(p, 1, __ATOMIC_SEQ_CST); }
int64_t OSAtomicDecrement64Barrier(volatile int64_t *p) { return __atomic_sub_fetch(p, 1, __ATOMIC_SEQ_CST); }
_Bool OSAtomicCompareAndSwap32(int32_t o, int32_t n, volatile int32_t *p) { return __atomic_compare_exchange_n(p, &o, n, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST); }
_Bool OSAtomicCompareAndSwap32Barrier(int32_t o, int32_t n, volatile int32_t *p) { return OSAtomicCompareAndSwap32(o, n, p); }
_Bool OSAtomicCompareAndSwap64(int64_t o, int64_t n, volatile int64_t *p) { return __atomic_compare_exchange_n(p, &o, n, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST); }
_Bool OSAtomicCompareAndSwap64Barrier(int64_t o, int64_t n, volatile int64_t *p) { return OSAtomicCompareAndSwap64(o, n, p); }
_Bool OSAtomicCompareAndSwapPtr(void *o, void *n, void *volatile *p) { return __atomic_compare_exchange_n(p, &o, n, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST); }
_Bool OSAtomicCompareAndSwapPtrBarrier(void *o, void *n, void *volatile *p) { return OSAtomicCompareAndSwapPtr(o, n, p); }
_Bool OSAtomicCompareAndSwapLong(long o, long n, volatile long *p) { return __atomic_compare_exchange_n(p, &o, n, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST); }
_Bool OSAtomicCompareAndSwapLongBarrier(long o, long n, volatile long *p) { return OSAtomicCompareAndSwapLong(o, n, p); }
int32_t OSAtomicOr32(uint32_t v, volatile int32_t *p) { return (int32_t)__atomic_or_fetch(p, v, __ATOMIC_SEQ_CST); }
int32_t OSAtomicAnd32(uint32_t v, volatile int32_t *p) { return (int32_t)__atomic_and_fetch(p, v, __ATOMIC_SEQ_CST); }
void OSMemoryBarrier(void) { __atomic_thread_fence(__ATOMIC_SEQ_CST); }
/* the lock-free LIFO queue: a spin lock is enough (ponytail: not lock-free) */
typedef struct { void *head; long gen; } mw_queue;
static volatile int q_lock;
void OSAtomicEnqueue(mw_queue *q, void *e, size_t off) {
    while (__atomic_exchange_n(&q_lock, 1, __ATOMIC_ACQUIRE)) {}
    *(void **)((char *)e + off) = q->head; q->head = e;
    __atomic_store_n(&q_lock, 0, __ATOMIC_RELEASE);
}
void *OSAtomicDequeue(mw_queue *q, size_t off) {
    while (__atomic_exchange_n(&q_lock, 1, __ATOMIC_ACQUIRE)) {}
    void *e = q->head; if (e) q->head = *(void **)((char *)e + off);
    __atomic_store_n(&q_lock, 0, __ATOMIC_RELEASE);
    return e;
}

/* ---------------- file system ---------------- */
int statfs(const char *p, struct statfs *s) {   /* the SDK names it statfs$INODE64 on x86_64 */
    memset(s, 0, sizeof *s);
    s->f_bsize = 4096; s->f_iosize = 1 << 20; s->f_blocks = 1ull << 28; s->f_bfree = s->f_bavail = 1ull << 27; /* as statvfs */
    s->f_files = s->f_ffree = 1u << 30; s->f_flags = MNT_LOCAL;
    strcpy(s->f_fstypename, "apfs"); strcpy(s->f_mntonname, "/"); strcpy(s->f_mntfromname, "/dev/disk1s1");
    return 0;
}
int fstatfs(int fd, struct statfs *s) { return statfs("/", s); }
/* ponytail: fts walks nothing; add a real walker when an app depends on it */
void *fts_open_i(char *const *paths, int opts, int (*cmp)(const void **, const void **)) __asm__("_fts_open$INODE64");
void *fts_open_i(char *const *paths, int opts, int (*cmp)(const void **, const void **)) { errno = ENOSYS; return 0; }
void *fts_read_i(void *f) __asm__("_fts_read$INODE64");
void *fts_read_i(void *f) { return 0; }
int fts_close_i(void *f) __asm__("_fts_close$INODE64");
int fts_close_i(void *f) { return 0; }
#if defined(__arm64__)
void *fts_open(char *const *paths, int opts, int (*cmp)(const void **, const void **)) { errno = ENOSYS; return 0; }
void *fts_read(void *f) { return 0; }
int fts_close(void *f) { return 0; }
#endif
int fchown(int fd, uid_t u, gid_t g) { return 0; }   /* Windows ownership is not mapped */
int lchown(const char *p, uid_t u, gid_t g) { return 0; }
int lchmod(const char *p, mode_t m) { return chmod(p, m); }
int futimes(int fd, const struct timeval t[2]) { return 0; }
char *devname_r(dev_t d, mode_t t, char *buf, int n) { return 0; }
int fileport_makefd(unsigned port) { errno = ENOSYS; return -1; }

/* ---------------- C library odds and ends ---------------- */
extern char **NXArgv;
static const char *progname;
const char *getprogname(void) {
    if (progname) return progname;
    const char *p = NXArgv && NXArgv[0] ? NXArgv[0] : "scion", *s = p;
    for (; *p; p++) if (*p == '/' || *p == '\\') s = p + 1;
    return s;
}
void setprogname(const char *n) { progname = n; }
int strcoll(const char *a, const char *b) { return strcmp(a, b); }
static void vwarn_(const char *f, va_list ap, int err) {
    fprintf(stderr, "%s: ", getprogname());
    if (f) vfprintf(stderr, f, ap);
    if (err >= 0) fprintf(stderr, "%s%s", f ? ": " : "", strerror(err));
    fputc('\n', stderr);
}
void warn(const char *f, ...) { int e = errno; va_list ap; va_start(ap, f); vwarn_(f, ap, e); va_end(ap); }
void warnx(const char *f, ...) { va_list ap; va_start(ap, f); vwarn_(f, ap, -1); va_end(ap); }
void vwarn(const char *f, va_list ap) { vwarn_(f, ap, errno); }
void vwarnx(const char *f, va_list ap) { vwarn_(f, ap, -1); }
/* hsearch-style tables of BSD's <hash.h>: not provided */
void *hash_create(int n) { return 0; }
void *hash_search(void *t, const char *k, void *d, void *r) { return 0; }
/* long double helpers (x86_64: 80-bit; arm64: same as double) */
long double ldexpl(long double x, int e) {
    while (e > 1000) { x *= 0x1p1000L; e -= 1000; }
    while (e < -1000) { x *= 0x1p-1000L; e += 1000; }
    return x * (long double)__builtin_ldexp(1.0, e);
}
#if defined(__x86_64__)
long double __floatuntixf(unsigned __int128 v) { return (long double)(uint64_t)(v >> 64) * 0x1p64L + (long double)(uint64_t)v; }
float __extendhfsf2(_Float16 h) {   /* half to float, from the bits */
    uint16_t b; memcpy(&b, &h, 2);
    uint32_t s = (uint32_t)(b & 0x8000) << 16, e = (b >> 10) & 0x1f, m = b & 0x3ff, r;
    if (e == 0x1f) r = s | 0x7f800000 | (m << 13);
    else if (e) r = s | ((e + 112) << 23) | (m << 13);
    else if (!m) r = s;
    else { e = 113; while (!(m & 0x400)) { m <<= 1; e--; } r = s | (e << 23) | ((m & 0x3ff) << 13); }
    float f; memcpy(&f, &r, 4); return f;
}
#endif

/* ---------------- Mach messaging and asl: no Mach ports here ---------------- */
typedef struct { unsigned char mig_vers, if_vers, reserved1, mig_encoding, int_rep, char_rep, float_rep, reserved2; } NDR_record_t;
NDR_record_t NDR_record = {0, 0, 0, 0, 1, 0, 0, 0};
const char *mach_error_string(int e) { return e ? "(os/kern) failure" : "(os/kern) successful"; }
int mach_msg(void *m, int opt, unsigned ss, unsigned rs, unsigned rn, unsigned to, unsigned notify) { return 0x10000003; } /* MACH_SEND_INVALID_DEST */
int mach_msg_send(void *m) { return 0x10000003; }
void mach_msg_destroy(void *m) {}
int mach_port_allocate(unsigned task, unsigned right, unsigned *name) { if (name) *name = 0; return 5; } /* KERN_FAILURE */
int mach_port_insert_right(unsigned task, unsigned name, unsigned poly, unsigned type) { return 5; }
unsigned mig_get_reply_port(void) { return 0; }
void mig_put_reply_port(unsigned p) {}
void mig_dealloc_reply_port(unsigned p) {}
int mig_strncpy(char *d, const char *s, int n) { if (n <= 0) return 0; int i = 0; for (; i < n - 1 && s[i]; i++) d[i] = s[i]; d[i] = 0; return i; }
void *asl_open(const char *ident, const char *facility, uint32_t opts) { return (void *)1; }
void *asl_new(uint32_t type) { return (void *)1; }
int asl_set(void *m, const char *k, const char *v) { return 0; }
int asl_send(void *c, void *m) { return 0; }
void asl_free(void *m) {}
void asl_close(void *c) {}
int asl_log(void *c, void *m, int level, const char *f, ...) { va_list ap; va_start(ap, f); vfprintf(stderr, f, ap); va_end(ap); fputc('\n', stderr); return 0; }

/* ---------------- zlib, bzip2, xar: archives the app may open; reported as unreadable ---------------- */
int uncompress(unsigned char *d, unsigned long *dn, const unsigned char *s, unsigned long sn) { return -3; } /* Z_DATA_ERROR */
void *BZ2_bzReadOpen(int *err, void *f, int verbosity, int small, void *unused, int nunused) { if (err) *err = -6; return 0; } /* BZ_IO_ERROR */
int BZ2_bzRead(int *err, void *b, void *buf, int n) { if (err) *err = -6; return 0; }
void BZ2_bzReadClose(int *err, void *b) { if (err) *err = 0; }
void *xar_open(const char *file, int32_t flags) { return 0; }
int xar_close(void *x) { return 0; }
void *xar_iter_new(void) { return 0; }
void *xar_file_first(void *x, void *i) { return 0; }
void *xar_file_next(void *i) { return 0; }
char *xar_get_path(void *f) { return 0; }
int32_t xar_extract_tofile(void *x, void *f, const char *p) { return -1; }
int32_t xar_prop_get(void *f, const char *k, const char **v) { if (v) *v = 0; return -1; }
void *xar_subdoc_first(void *x) { return 0; }
void *xar_subdoc_next(void *s) { return 0; }
const char *xar_subdoc_name(void *s) { return 0; }
int32_t xar_subdoc_prop_get(void *s, const char *k, const char **v) { if (v) *v = 0; return -1; }

/* ---------------- Tcl: no interpreter (scripts that need one report an error) ---------------- */
void *Tcl_CreateInterp(void) { return 0; }
void Tcl_DeleteInterp(void *i) {}
int Tcl_Init(void *i) { return 1; } /* TCL_ERROR */
int Tcl_Eval(void *i, const char *s) { return 1; }
int Tcl_EvalFile(void *i, const char *f) { return 1; }
int Tcl_EvalObjEx(void *i, void *o, int f) { return 1; }
const char *Tcl_GetStringResult(void *i) { return "Tcl is not available in scion"; }
void *Tcl_CreateObjCommand(void *i, const char *n, void *p, void *d, void *del) { return 0; }
int Tcl_GetCommandInfo(void *i, const char *n, void *info) { return 0; }
char *Tcl_Alloc(unsigned n) { return malloc(n); }
char *Tcl_Realloc(char *p, unsigned n) { return realloc(p, n); }
void Tcl_Free(char *p) { free(p); }
void TclFreeObj(void *o) {}
void Tcl_AddErrorInfo(void *i, const char *m) {}
void *Tcl_NewStringObj(const char *s, int n) { return 0; }
void *Tcl_NewIntObj(int v) { return 0; }
void *Tcl_NewWideIntObj(long long v) { return 0; }
void *Tcl_NewDoubleObj(double v) { return 0; }
void *Tcl_NewBooleanObj(int v) { return 0; }
void *Tcl_NewByteArrayObj(const unsigned char *b, int n) { return 0; }
void *Tcl_ObjPrintf(const char *f, ...) { return 0; }
void Tcl_AppendToObj(void *o, const char *s, int n) {}
void Tcl_AppendPrintfToObj(void *o, const char *f, ...) {}
void Tcl_SetObjResult(void *i, void *o) {}
void Tcl_WrongNumArgs(void *i, int n, void *const *objv, const char *m) {}
char *Tcl_GetString(void *o) { return ""; }
char *Tcl_GetStringFromObj(void *o, int *n) { if (n) *n = 0; return ""; }
unsigned char *Tcl_GetByteArrayFromObj(void *o, int *n) { if (n) *n = 0; return 0; }
int Tcl_GetIntFromObj(void *i, void *o, int *v) { return 1; }
int Tcl_GetLongFromObj(void *i, void *o, long *v) { return 1; }
int Tcl_GetDoubleFromObj(void *i, void *o, double *v) { return 1; }
int Tcl_DictObjGet(void *i, void *d, void *k, void **v) { if (v) *v = 0; return 1; }
void *Tcl_GetReturnOptions(void *i, int r) { return 0; }
void Tcl_GetTime(void *t) { struct timeval tv; gettimeofday(&tv, 0); ((long *)t)[0] = tv.tv_sec; ((long *)t)[1] = tv.tv_usec; }
void Tcl_LimitSetTime(void *i, void *t) {}
void Tcl_LimitTypeSet(void *i, int t) {}
void Tcl_SetErrno(int e) { errno = e; }

/* ---------------- Disk Arbitration, Authorization, Service Management, Security, Carbon File Manager ---------------- */
void *DASessionCreate(const void *alloc) { return 0; }
void DASessionScheduleWithRunLoop(void *s, void *rl, const void *mode) {}
void DASessionUnscheduleFromRunLoop(void *s, void *rl, const void *mode) {}
void DARegisterDiskAppearedCallback(void *s, const void *m, void *cb, void *ctx) {}
void DARegisterDiskDisappearedCallback(void *s, const void *m, void *cb, void *ctx) {}
void DAUnregisterCallback(void *s, void *cb, void *ctx) {}
const void *DADiskCopyDescription(void *d) { return 0; }
const char *DADiskGetBSDName(void *d) { return 0; }
enum { errAuthorizationDenied = -60005, errSecUnimplemented = -4, fnfErr = -43 };
int AuthorizationCreate(const void *r, const void *e, uint32_t f, void **a) { if (a) *a = 0; return errAuthorizationDenied; }
int AuthorizationFree(void *a, uint32_t f) { return 0; }
int AuthorizationCopyRights(void *a, const void *r, const void *e, uint32_t f, void **out) { if (out) *out = 0; return errAuthorizationDenied; }
int AuthorizationMakeExternalForm(void *a, void *ext) { return errAuthorizationDenied; }
int AuthorizationExecuteWithPrivileges(void *a, const char *tool, uint32_t o, char *const *args, void **pipe) { return errAuthorizationDenied; }
_Bool SMJobBless(const void *domain, const void *label, void *auth, void **err) { if (err) *err = 0; return 0; }
_Bool SMJobRemove(const void *domain, const void *label, void *auth, _Bool wait, void **err) { if (err) *err = 0; return 0; }
const void *SMJobCopyDictionary(const void *domain, const void *label) { return 0; }
int SecStaticCodeCreateWithPath(const void *url, uint32_t f, void **code) { if (code) *code = 0; return errSecUnimplemented; }
int SecStaticCodeCheckValidityWithErrors(void *code, uint32_t f, void *req, void **err) { if (err) *err = 0; return errSecUnimplemented; }
int SecCodeCopySigningInformation(void *code, uint32_t f, const void **info) { if (info) *info = 0; return errSecUnimplemented; }
int SecCodeCopyDesignatedRequirement(void *code, uint32_t f, void **req) { if (req) *req = 0; return errSecUnimplemented; }
int SecRequirementCopyString(void *req, uint32_t f, const void **s) { if (s) *s = 0; return errSecUnimplemented; }
int SecItemImport(const void *data, const void *ext, void *fmt, void *type, uint32_t f, const void *params, void *kc, const void **out) { if (out) *out = 0; return errSecUnimplemented; }
void *SecDigestTransformCreate(const void *type, long len, void **err) { if (err) *err = 0; return 0; }
void *SecVerifyTransformCreate(void *key, const void *sig, void **err) { if (err) *err = 0; return 0; }
void *SecTransformCreateReadTransformWithReadStream(void *stream) { return 0; }
void *SecTransformCreateGroupTransform(void) { return 0; }
void *SecTransformConnectTransforms(void *a, const void *an, void *b, const void *bn, void *g, void **err) { if (err) *err = 0; return 0; }
const void *SecTransformExecute(void *t, void **err) { if (err) *err = 0; return 0; }
int FSPathMakeRefWithOptions(const unsigned char *path, uint32_t o, void *ref, _Bool *isdir) { return fnfErr; }
int FSGetCatalogInfo(const void *ref, uint32_t which, void *info, void *name, void *spec, void *parent) { return fnfErr; }
int FSCopyObjectSync(const void *src, const void *dst, const void *name, void *target, uint32_t o) { return fnfErr; }
void FSEventStreamSetDispatchQueue(void *s, void *q) {}

/* ---------------- @available checks (compiler-rt's __isPlatformVersionAtLeast): scion is macOS 14.6 ---------------- */
_Bool _availability_version_check(uint32_t count, const void *versions) {
    const struct { uint32_t platform, version; } *v = versions;   /* version = major << 16 | minor << 8 | patch */
    for (uint32_t i = 0; i < count; i++)
        if (v[i].platform == 1 /* macOS */) return v[i].version <= ((14u << 16) | (6u << 8));
    return 1;
}

/* ---------------- os_log: the unified log is not kept (ponytail: decode the format buffer if logs are needed) ---------------- */
/* log objects are Objective-C objects (Swift's OSLog is the class OS_os_log): libobjc sets their isa when it loads */
struct mw_os_log { void *isa; void *pad[3]; };
struct mw_os_log _os_log_default, _os_log_disabled, g_os_log_dummy;
void _scion_os_log_set_class(void *c) { _os_log_default.isa = _os_log_disabled.isa = g_os_log_dummy.isa = c; }
void *os_log_create(const char *subsystem, const char *category) { return &g_os_log_dummy; }
_Bool os_log_type_enabled(void *log, uint8_t type) { return 0; }
void _os_log_impl(void *dso, void *log, uint8_t type, const char *fmt, uint8_t *buf, uint32_t size) {}
void _os_log_error_impl(void *dso, void *log, uint8_t type, const char *fmt, uint8_t *buf, uint32_t size) {}
void _os_log_debug_impl(void *dso, void *log, uint8_t type, const char *fmt, uint8_t *buf, uint32_t size) {}
void _os_log_fault_impl(void *dso, void *log, uint8_t type, const char *fmt, uint8_t *buf, uint32_t size) {}
char *xar_get_safe_path(void *f) { return 0; }

/* ---------------- Carbon events, global hot keys, and Text Input Sources ---------------- */
typedef struct { uint32_t signature; uint32_t id; } MwCarbonHotKeyID;
typedef struct { uint32_t eventClass; uint32_t eventKind; } MwCarbonEventTypeSpec;
typedef int (*MwCarbonEventHandlerUPP)(void *nextHandler, void *event, void *userData);

typedef struct {
    int active;
    MwCarbonEventHandlerUPP fn;
    void *user;
    int wants_hotkey_pressed;
    int wants_hotkey_released;
} MwCarbonHandler;

typedef struct {
    int active;
    uint32_t host_id;
    uint32_t key;
    uint32_t ui_mods;
    MwCarbonHotKeyID hk_id;
} MwCarbonHotKey;

typedef struct {
    uint32_t event_class;
    uint32_t event_kind;
    MwCarbonHotKeyID hk_id;
} MwCarbonEvent;

#define MW_MAX_CARBON_HANDLERS 32
#define MW_MAX_CARBON_HOTKEYS 64
#define MW_EVENT_CLASS_KEYBOARD 0x6B657962u /* 'keyb' */
#define MW_EVENT_HOTKEY_PRESSED 5u
#define MW_EVENT_HOTKEY_RELEASED 6u
#define MW_EVENT_PARAM_DIRECT_OBJ 0x2D2D2D2Du /* '----' */
#define MW_TYPE_EVENT_HOTKEY_ID 0x686B6964u /* 'hkid' */

static char g_event_target[16];
static pthread_mutex_t g_carbon_mu = PTHREAD_MUTEX_INITIALIZER;
static MwCarbonHandler g_carbon_handlers[MW_MAX_CARBON_HANDLERS];
static MwCarbonHotKey g_carbon_hotkeys[MW_MAX_CARBON_HOTKEYS];
static uint32_t g_next_host_hk_id = 1;
static _Atomic int g_active_hk_count = 0;
static int g_kb_diag_init = -1;

static int kb_diag_on(void) {
    if (g_kb_diag_init < 0) {
        const char *v = getenv("SCION_KB_DIAG");
        g_kb_diag_init = (v && v[0] && strcmp(v, "0") != 0) ? 1 : 0;
    }
    return g_kb_diag_init;
}

static uint32_t carbon_mods_to_ui(uint32_t cm) {
    uint32_t um = 0;
    if (cm & (1u << 8))  um |= UI_MOD_COMMAND; /* cmdKey */
    if (cm & (1u << 9))  um |= UI_MOD_SHIFT;   /* shiftKey */
    if (cm & (1u << 11)) um |= UI_MOD_OPTION;  /* optionKey */
    if (cm & (1u << 12)) um |= UI_MOD_CONTROL; /* controlKey */
    return um;
}

void *GetEventDispatcherTarget(void) { return g_event_target; }
void *GetApplicationEventTarget(void) { return g_event_target; }

static void apply_event_specs(MwCarbonHandler *slot, unsigned long n, const void *types, int add) {
    const MwCarbonEventTypeSpec *sp = (const MwCarbonEventTypeSpec *)types;
    if (!sp) return;
    for (unsigned long i = 0; i < n; i++) {
        if (sp[i].eventClass == MW_EVENT_CLASS_KEYBOARD && sp[i].eventKind == MW_EVENT_HOTKEY_PRESSED)
            slot->wants_hotkey_pressed = add;
        if (sp[i].eventClass == MW_EVENT_CLASS_KEYBOARD && sp[i].eventKind == MW_EVENT_HOTKEY_RELEASED)
            slot->wants_hotkey_released = add;
    }
}

int InstallEventHandler(void *target, void *handler, unsigned long n, const void *types, void *user, void **out) {
    (void)target;
    if (!handler) return -50;
    pthread_mutex_lock(&g_carbon_mu);
    for (int i = 0; i < MW_MAX_CARBON_HANDLERS; i++) {
        if (!g_carbon_handlers[i].active) {
            memset(&g_carbon_handlers[i], 0, sizeof(MwCarbonHandler));
            g_carbon_handlers[i].active = 1;
            g_carbon_handlers[i].fn = (MwCarbonEventHandlerUPP)handler;
            g_carbon_handlers[i].user = user;
            apply_event_specs(&g_carbon_handlers[i], n, types, 1);
            int wp = g_carbon_handlers[i].wants_hotkey_pressed;
            int wr = g_carbon_handlers[i].wants_hotkey_released;
            if (out) *out = &g_carbon_handlers[i];
            pthread_mutex_unlock(&g_carbon_mu);
            if (kb_diag_on()) {
                fprintf(stderr, "[kb-diag] InstallEventHandler slot=%d pressed=%d released=%d\n", i, wp, wr);
                fflush(stderr);
            }
            return 0;
        }
    }
    pthread_mutex_unlock(&g_carbon_mu);
    return -108; /* memFullErr */
}

int RemoveEventHandler(void *h) {
    MwCarbonHandler *slot = (MwCarbonHandler *)h;
    if (slot >= g_carbon_handlers && slot < g_carbon_handlers + MW_MAX_CARBON_HANDLERS) {
        pthread_mutex_lock(&g_carbon_mu);
        int was_active = slot->active;
        slot->active = 0;
        slot->fn = 0;
        slot->user = 0;
        pthread_mutex_unlock(&g_carbon_mu);
        return was_active ? 0 : -50;
    }
    return -50;
}

int AddEventTypesToHandler(void *h, unsigned long n, const void *types) {
    MwCarbonHandler *slot = (MwCarbonHandler *)h;
    if (slot >= g_carbon_handlers && slot < g_carbon_handlers + MW_MAX_CARBON_HANDLERS) {
        pthread_mutex_lock(&g_carbon_mu);
        int ok = slot->active;
        if (ok) apply_event_specs(slot, n, types, 1);
        pthread_mutex_unlock(&g_carbon_mu);
        return ok ? 0 : -50;
    }
    return -50;
}

int RemoveEventTypesFromHandler(void *h, unsigned long n, const void *types) {
    MwCarbonHandler *slot = (MwCarbonHandler *)h;
    if (slot >= g_carbon_handlers && slot < g_carbon_handlers + MW_MAX_CARBON_HANDLERS) {
        pthread_mutex_lock(&g_carbon_mu);
        int ok = slot->active;
        if (ok) apply_event_specs(slot, n, types, 0);
        pthread_mutex_unlock(&g_carbon_mu);
        return ok ? 0 : -50;
    }
    return -50;
}

/* ServiceManagement: no launchd jobs, login items cannot be set */
const void *SMCopyAllJobDictionaries(const void *domain) { return 0; }
unsigned char SMJobSubmit(const void *domain, const void *job, const void *auth, void **error) { if (error) *error = 0; return 0; }
unsigned char SMLoginItemSetEnabled(const void *identifier, unsigned char enabled) { return 0; }

int RegisterEventHotKey(uint32_t key, uint32_t mods, uint64_t id, void *target, uint32_t opts, void **out) {
    uint32_t ui_mods = carbon_mods_to_ui(mods);
    MwCarbonHotKeyID hkid;
    hkid.signature = (uint32_t)(id & 0xFFFFFFFFu);
    hkid.id = (uint32_t)(id >> 32);

    /* Reject duplicate active/pending registration and reserve slot atomically under g_carbon_mu */
    pthread_mutex_lock(&g_carbon_mu);
    for (int i = 0; i < MW_MAX_CARBON_HOTKEYS; i++) {
        if (g_carbon_hotkeys[i].active && g_carbon_hotkeys[i].key == key && g_carbon_hotkeys[i].ui_mods == ui_mods) {
            uint32_t ex_host = g_carbon_hotkeys[i].host_id;
            MwCarbonHotKeyID ex_hk = g_carbon_hotkeys[i].hk_id;
            int active_now = atomic_load_explicit(&g_active_hk_count, memory_order_acquire);
            pthread_mutex_unlock(&g_carbon_mu);
            if (kb_diag_on()) {
                fprintf(stderr, "[kb-diag] RegisterEventHotKey conflict key=0x%x mods=0x%x existing_host_id=%u sig=0x%08x id=%u active=%d -> -9878\n",
                        key, ui_mods, ex_host, ex_hk.signature, ex_hk.id, active_now);
                fflush(stderr);
            }
            return -9878; /* eventHotKeyExistsErr */
        }
    }

    int free_idx = -1;
    for (int i = 0; i < MW_MAX_CARBON_HOTKEYS; i++) {
        if (!g_carbon_hotkeys[i].active) { free_idx = i; break; }
    }
    if (free_idx < 0) { pthread_mutex_unlock(&g_carbon_mu); return -108; }

    uint32_t host_id = g_next_host_hk_id++;
    if (host_id == 0) host_id = g_next_host_hk_id++;
    g_carbon_hotkeys[free_idx].active = 2; /* pending host registration */
    g_carbon_hotkeys[free_idx].host_id = host_id;
    g_carbon_hotkeys[free_idx].key = key;
    g_carbon_hotkeys[free_idx].ui_mods = ui_mods;
    g_carbon_hotkeys[free_idx].hk_id = hkid;
    pthread_mutex_unlock(&g_carbon_mu);

    int64_t r = _scion_ui(UI_HOTKEY, (uint64_t)host_id, 1, (uint64_t)key, (uint64_t)ui_mods, 0);
    pthread_mutex_lock(&g_carbon_mu);
    if (r <= 0) {
        g_carbon_hotkeys[free_idx].active = 0;
        pthread_mutex_unlock(&g_carbon_mu);
        if (kb_diag_on()) {
            fprintf(stderr, "[kb-diag] RegisterEventHotKey host rejected id=%u key=0x%x mods=0x%x r=%lld\n",
                    host_id, key, ui_mods, (long long)r);
            fflush(stderr);
        }
        if (r == -2) return -4;    /* unimpErr: unsupported environment (e.g. Wayland/headless) */
        return (r < 0) ? -50 : -9878;
    }

    g_carbon_hotkeys[free_idx].active = 1;
    int active_after = atomic_fetch_add_explicit(&g_active_hk_count, 1, memory_order_release) + 1;
    if (out) *out = &g_carbon_hotkeys[free_idx];
    pthread_mutex_unlock(&g_carbon_mu);
    if (kb_diag_on()) {
        fprintf(stderr, "[kb-diag] RegisterEventHotKey ok host_id=%u sig=0x%08x id=%u key=0x%x mods=0x%x active=%d\n",
                host_id, hkid.signature, hkid.id, key, ui_mods, active_after);
        fflush(stderr);
    }
    return 0;
}

int UnregisterEventHotKey(void *ref) {
    MwCarbonHotKey *slot = (MwCarbonHotKey *)ref;
    if (slot >= g_carbon_hotkeys && slot < g_carbon_hotkeys + MW_MAX_CARBON_HOTKEYS) {
        pthread_mutex_lock(&g_carbon_mu);
        if (slot->active != 1) {
            int st = slot->active;
            pthread_mutex_unlock(&g_carbon_mu);
            if (kb_diag_on()) {
                fprintf(stderr, "[kb-diag] UnregisterEventHotKey inactive ref=%p state=%d -> -50\n", ref, st);
                fflush(stderr);
            }
            return -50;
        }
        uint32_t host_id = slot->host_id;
        uint32_t key = slot->key;
        uint32_t ui_mods = slot->ui_mods;
        MwCarbonHotKeyID hkid = slot->hk_id;
        slot->active = 0;
        slot->host_id = 0;
        int active_after = atomic_fetch_sub_explicit(&g_active_hk_count, 1, memory_order_release) - 1;
        pthread_mutex_unlock(&g_carbon_mu);
        _scion_ui(UI_HOTKEY, (uint64_t)host_id, 0, 0, 0, 0);
        if (kb_diag_on()) {
            fprintf(stderr, "[kb-diag] UnregisterEventHotKey host_id=%u sig=0x%08x id=%u key=0x%x mods=0x%x active=%d\n",
                    host_id, hkid.signature, hkid.id, key, ui_mods, active_after);
            fflush(stderr);
        }
        return 0;
    }
    if (kb_diag_on()) {
        fprintf(stderr, "[kb-diag] UnregisterEventHotKey invalid ref=%p -> -50\n", ref);
        fflush(stderr);
    }
    return -50;
}

uint32_t _scion_hotkey_host_id(void *ref) {
    MwCarbonHotKey *slot = (MwCarbonHotKey *)ref;
    if (slot >= g_carbon_hotkeys && slot < g_carbon_hotkeys + MW_MAX_CARBON_HOTKEYS) {
        pthread_mutex_lock(&g_carbon_mu);
        uint32_t id = (slot->active == 1) ? slot->host_id : 0;
        pthread_mutex_unlock(&g_carbon_mu);
        return id;
    }
    return 0;
}

void _scion_dispatch_hotkey(uint32_t host_id) {
    MwCarbonEvent ev;
    int found = 0;
    MwCarbonHandler snap[MW_MAX_CARBON_HANDLERS];
    int nsnap = 0;

    pthread_mutex_lock(&g_carbon_mu);
    for (int i = 0; i < MW_MAX_CARBON_HOTKEYS; i++) {
        if (g_carbon_hotkeys[i].active == 1 && g_carbon_hotkeys[i].host_id == host_id) {
            ev.event_class = MW_EVENT_CLASS_KEYBOARD;
            ev.event_kind = MW_EVENT_HOTKEY_PRESSED;
            ev.hk_id = g_carbon_hotkeys[i].hk_id;
            found = 1;
            break;
        }
    }
    if (found) {
        for (int i = 0; i < MW_MAX_CARBON_HANDLERS; i++) {
            if (g_carbon_handlers[i].active && g_carbon_handlers[i].wants_hotkey_pressed && g_carbon_handlers[i].fn) {
                snap[nsnap++] = g_carbon_handlers[i];
            }
        }
    }
    pthread_mutex_unlock(&g_carbon_mu);

    if (!found) return;
    if (kb_diag_on()) {
        fprintf(stderr, "[kb-diag] DispatchHotKey host_id=%u sig=0x%08x id=%u\n",
                host_id, ev.hk_id.signature, ev.hk_id.id);
        fflush(stderr);
    }
    /* Invoke external callbacks with g_carbon_mu unlocked to permit reentrant register/unregister/remove. */
    for (int i = 0; i < nsnap; i++) {
        snap[i].fn(0, &ev, snap[i].user);
    }
}

void _scion_drain_hotkeys(void) {
    if (atomic_load_explicit(&g_active_hk_count, memory_order_acquire) <= 0) return;
    for (int n = 0; n < 16; n++) {
        int64_t id = _scion_ui(UI_HOTKEY, 0, 2, 0, 0, 0);
        if (id <= 0) break;
        _scion_dispatch_hotkey((uint32_t)id);
    }
}

uint32_t GetEventClass(void *e) {
    return e ? ((const MwCarbonEvent *)e)->event_class : 0;
}

uint32_t GetEventKind(void *e) {
    return e ? ((const MwCarbonEvent *)e)->event_kind : 0;
}

int GetEventParameter(void *e, uint32_t name, uint32_t type, uint32_t *outType, unsigned long size, unsigned long *outSize, void *out) {
    if (!e) return -50; /* paramErr */
    const MwCarbonEvent *ev = (const MwCarbonEvent *)e;
    if (name != MW_EVENT_PARAM_DIRECT_OBJ) return -9870; /* eventParameterNotFoundErr */
    if (type != 0 && type != MW_TYPE_EVENT_HOTKEY_ID) return -9870; /* eventParameterNotFoundErr */
    if (outType) *outType = MW_TYPE_EVENT_HOTKEY_ID;
    if (outSize) *outSize = sizeof(MwCarbonHotKeyID);
    if (out) {
        if (size < sizeof(MwCarbonHotKeyID)) return -50; /* paramErr: caller buffer too small; zero bytes written */
        memcpy(out, &ev->hk_id, sizeof(MwCarbonHotKeyID));
    }
    return 0;
}

int CopySymbolicHotKeys(const void **out) { if (out) *out = 0; return -50; }

/* ---------------- Text Input Sources (TIS) & host-backed UCKeyTranslate ---------------- */
#define MW_UCKL_MAGIC 0x53434B4Cu /* 'SCKL' */
typedef struct {
    uint16_t keyLayoutHeaderFormat;    /* 0x0002 */
    uint16_t keyLayoutDataVersion;     /* 0 */
    uint32_t keyLayoutFeatureInfoOffset;
    uint32_t keyboardTypeCount;        /* 1 */
    uint32_t scion_magic;              /* MW_UCKL_MAGIC */
    uint64_t layout_id;                /* host layout handle/id */
    uint32_t kbd_type;                 /* 40=ANSI, 41=ISO, 42=JIS */
    uint32_t is_ascii_capable;
    char source_id[128];
} MwUCKeyboardLayoutBlob;

typedef void *(*MwTisCreateFn)(int kind);
typedef void *(*MwTisPropFn)(void *src, const void *key);
static MwTisCreateFn g_tis_create_fn;
static MwTisPropFn g_tis_prop_fn;

/* Initialized to real CFStringRef constants by AppKit (+load) via _scion_register_tis_hooks */
const void *kTISPropertyUnicodeKeyLayoutData = 0;
const void *kTISPropertyInputSourceID = 0;
const void *kTISPropertyLocalizedName = 0;
const void *kTISPropertyInputSourceCategory = 0;
const void *kTISPropertyInputSourceType = 0;
const void *kTISPropertyInputSourceIsASCIICapable = 0;
const void *kTISPropertyInputSourceIsEnabled = 0;
const void *kTISPropertyInputSourceIsSelected = 0;

void _scion_register_tis_hooks(MwTisCreateFn create_fn, MwTisPropFn prop_fn, const void *const *keys, int nkeys) {
    pthread_mutex_lock(&g_carbon_mu);
    g_tis_create_fn = create_fn;
    g_tis_prop_fn = prop_fn;
    if (keys && nkeys >= 8) {
        kTISPropertyUnicodeKeyLayoutData = keys[0];
        kTISPropertyInputSourceID = keys[1];
        kTISPropertyLocalizedName = keys[2];
        kTISPropertyInputSourceCategory = keys[3];
        kTISPropertyInputSourceType = keys[4];
        kTISPropertyInputSourceIsASCIICapable = keys[5];
        kTISPropertyInputSourceIsEnabled = keys[6];
        kTISPropertyInputSourceIsSelected = keys[7];
    }
    pthread_mutex_unlock(&g_carbon_mu);
}

static void *tis_create_locked(int kind) {
    pthread_mutex_lock(&g_carbon_mu);
    MwTisCreateFn fn = g_tis_create_fn;
    pthread_mutex_unlock(&g_carbon_mu);
    return fn ? fn(kind) : 0;
}
void *TISCopyCurrentKeyboardInputSource(void) { return tis_create_locked(0); }
void *TISCopyCurrentKeyboardLayoutInputSource(void) { return tis_create_locked(1); }
void *TISCopyCurrentASCIICapableKeyboardLayoutInputSource(void) { return tis_create_locked(2); }
void *TISGetInputSourceProperty(void *src, const void *key) {
    if (!src || !key) return 0;
    pthread_mutex_lock(&g_carbon_mu);
    MwTisPropFn fn = g_tis_prop_fn;
    pthread_mutex_unlock(&g_carbon_mu);
    return fn ? fn(src, key) : 0;
}

/* UCKeyTranslate delegates to the host OS keyboard layout (Windows ToUnicodeEx / Linux X11 XKB)
 * using the layout_id embedded in Scion's UCKeyboardLayout descriptor.
 * ponytail: Raw external binary 'uchr' tables not created by Scion's TIS cannot yet be decoded
 * directly; UCKeyTranslate returns paramErr (-50) for them instead of substituting a hardcoded map. */
int UCKeyTranslate(const void *layout, uint16_t code, uint16_t action, uint32_t mods, uint32_t kbd, uint32_t opts, uint32_t *dead, unsigned long max, unsigned long *len, uint16_t *out) {
    if (len) *len = 0;
    if (!layout || action > 3 || (max > 0 && !out)) return -50; /* paramErr */

    const MwUCKeyboardLayoutBlob *blob = (const MwUCKeyboardLayoutBlob *)layout;
    if (blob->keyLayoutHeaderFormat != 0x0002u || blob->scion_magic != MW_UCKL_MAGIC) {
        return -50; /* paramErr: unrecognized or corrupted UCKeyboardLayout */
    }

    MwKeyTranslate req;
    memset(&req, 0, sizeof(req));
    req.layout_id = blob->layout_id;
    req.mac_keycode = code;
    req.key_action = action;
    req.carbon_mods = mods;
    req.options = opts;
    req.dead_state = dead ? *dead : 0;

    int64_t r = _scion_ui(UI_KEYBOARD, 1, (uint64_t)(uintptr_t)&req, 0, 0, 0);
    if (r <= 0) return -50;

    if (dead) *dead = req.dead_state;
    unsigned long n = req.out_len;
    if (n > max) n = max;
    for (unsigned long i = 0; i < n; i++) out[i] = req.out_utf16[i];
    if (len) *len = n;
    return 0;
}

uint8_t LMGetKbdType(void) {
    MwKeyLayoutInfo info;
    if (_scion_ui(UI_KEYBOARD, 0, (uint64_t)(uintptr_t)&info, 0, 0, 0) == 1 && info.kbd_type) {
        return (uint8_t)info.kbd_type;
    }
    return 40; /* ANSI fallback if host display is unavailable */
}

/* ---------------- Launch Services: no login items, no default handlers ---------------- */
const void *kLSSharedFileListSessionLoginItems = "com.apple.LSSharedFileList.SessionLoginItems";
const void *kLSSharedFileListGlobalLoginItems = "com.apple.LSSharedFileList.GlobalLoginItems";
const void *kLSSharedFileListItemLast = "kLSSharedFileListItemLast";
const void *kLSSharedFileListItemBeforeFirst = "kLSSharedFileListItemBeforeFirst";
void *LSSharedFileListCreate(const void *alloc, const void *type, const void *opts) { return 0; }
const void *LSSharedFileListCopySnapshot(void *list, uint32_t *seed) { if (seed) *seed = 0; return 0; }
void *LSSharedFileListInsertItemURL(void *list, void *after, const void *name, void *icon, void *url, void *props, const void *clear) { return 0; }
const void *LSSharedFileListItemCopyResolvedURL(void *item, uint32_t flags, void **err) { if (err) *err = 0; return 0; }
int LSSharedFileListItemRemove(void *list, void *item) { return -50; }
const void *LSCopyDefaultRoleHandlerForContentType(const void *type, uint32_t role) { return 0; }
const void *LSCopyDefaultHandlerForURLScheme(const void *scheme) { return 0; }
