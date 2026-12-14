#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

extern int counter;
int add(int);
__thread int tls_var = 7; /* TLV in the executable */

struct mh64 { uint32_t magic, cputype, cpusub, filetype, ncmds, sizeofcmds, flags, reserved; };
struct seg64 {
    uint32_t cmd, cmdsize;
    char segname[16];
    uint64_t vmaddr, vmsize, fileoff, filesize;
    uint32_t maxprot, initprot, nsects, flags;
};
struct dyldinfo {
    uint32_t cmd, cmdsize, rebase_off, rebase_size, bind_off, bind_size,
             weak_off, weak_size, lazy_off, lazy_size, export_off, export_size;
};
struct linkedit { uint32_t cmd, cmdsize, off, size; };

static int write_buf(const char *path, const void *buf, size_t n) {
    FILE *f = fopen(path, "wb");
    if (!f) return -1;
    size_t w = fwrite(buf, 1, n, f);
    fclose(f);
    return w == n ? 0 : -1;
}

static void put32(uint8_t *p, uint32_t v) { memcpy(p, &v, 4); }
static void put16(uint8_t *p, uint16_t v) { memcpy(p, &v, 2); }
static void put64(uint8_t *p, uint64_t v) { memcpy(p, &v, 8); }

static void build_dyldinfo_macho(uint8_t *buf, uint32_t cpu,
                                 const uint8_t *reb, uint32_t reb_sz,
                                 const uint8_t *bnd, uint32_t bnd_sz) {
    memset(buf, 0, 0x4000);
    struct mh64 h = {0xfeedfacfu, cpu, 3, 6, 2, (uint32_t)(sizeof(struct seg64) + sizeof(struct dyldinfo)), 0, 0};
    memcpy(buf, &h, sizeof h);
    struct seg64 seg;
    memset(&seg, 0, sizeof seg);
    seg.cmd = 0x19; seg.cmdsize = sizeof(struct seg64);
    memcpy(seg.segname, "__TEXT", 6);
    seg.vmaddr = 0; seg.vmsize = 0x4000; seg.fileoff = 0; seg.filesize = 0x4000;
    seg.maxprot = 7; seg.initprot = 7;
    memcpy(buf + sizeof h, &seg, sizeof seg);
    struct dyldinfo di;
    memset(&di, 0, sizeof di);
    di.cmd = 0x80000022u; di.cmdsize = sizeof(struct dyldinfo);
    di.rebase_off = 0x1000; di.rebase_size = reb_sz;
    di.bind_off = 0x2000; di.bind_size = bnd_sz;
    memcpy(buf + sizeof h + sizeof seg, &di, sizeof di);
    if (reb_sz) memcpy(buf + 0x1000, reb, reb_sz);
    if (bnd_sz) memcpy(buf + 0x2000, bnd, bnd_sz);
}

static void build_chained_multi_macho(uint8_t *buf, uint32_t cpu, uint16_t ps0,
                                      const uint16_t *ov, size_t nov,
                                      uint64_t slot1, uint64_t slot2) {
    memset(buf, 0, 0x4000);
    /* Minimal export trie exporting "_s1" -> 0x100, "_s2" -> 0x200, "_mh" -> 0x0 */
    static const uint8_t trie[] = {
        /* node 0 (root): term=0, 3 children */
        0x00, 0x03,
        '_','m','h',0x00, 0x11,   /* -> offset 0x11 (17) */
        '_','s','1',0x00, 0x15,   /* -> offset 0x15 (21) */
        '_','s','2',0x00, 0x1a,   /* -> offset 0x1a (26) */
        /* offset 17: _mh: term_len=2 (flags=0, off=0), 0 children */
        0x02, 0x00, 0x00, 0x00,
        /* offset 21: _s1: term_len=3 (flags=0, off=0x100 -> 0x80 0x02), 0 children */
        0x03, 0x00, 0x80, 0x02, 0x00,
        /* offset 26: _s2: term_len=3 (flags=0, off=0x200 -> 0x80 0x04), 0 children */
        0x03, 0x00, 0x80, 0x04, 0x00
    };
    struct mh64 h = {0xfeedfacfu, cpu, 3, 6, 3,
                     (uint32_t)(sizeof(struct seg64) + 2 * sizeof(struct linkedit)), 0, 0};
    memcpy(buf, &h, sizeof h);
    struct seg64 seg;
    memset(&seg, 0, sizeof seg);
    seg.cmd = 0x19; seg.cmdsize = sizeof(struct seg64);
    memcpy(seg.segname, "__TEXT", 6);
    seg.vmaddr = 0; seg.vmsize = 0x4000; seg.fileoff = 0; seg.filesize = 0x4000;
    seg.maxprot = 7; seg.initprot = 7;
    memcpy(buf + sizeof h, &seg, sizeof seg);

    put64(buf + 0x100, slot1);
    put64(buf + 0x200, slot2);

    uint32_t cf_off = 0x2000;
    uint8_t *cf = buf + cf_off;
    uint32_t starts_off = 32;
    uint32_t seg_info_off = 8;
    uint32_t si_size = (uint32_t)(22 + 2 + nov * 2);
    uint32_t imports_off = (starts_off + seg_info_off + si_size + 3u) & ~3u;
    uint32_t symbols_off = imports_off;
    uint32_t total_size = symbols_off + 4;

    put32(cf + 0, 0);
    put32(cf + 4, starts_off);
    put32(cf + 8, imports_off);
    put32(cf + 12, symbols_off);
    put32(cf + 16, 0);
    put32(cf + 20, 1);

    uint8_t *st = cf + starts_off;
    put32(st + 0, 1);
    put32(st + 4, seg_info_off);

    uint8_t *si = st + seg_info_off;
    put32(si + 0, si_size);
    put16(si + 4, 0x1000);
    put16(si + 6, 6); /* DYLD_CHAINED_PTR_64_OFFSET */
    put64(si + 8, 0);
    put32(si + 16, 0);
    put16(si + 20, 1);
    put16(si + 22, ps0);
    for (size_t i = 0; i < nov; i++) put16(si + 24 + i * 2, ov[i]);

    struct linkedit le_cf = {0x80000034u, sizeof(struct linkedit), cf_off, total_size};
    struct linkedit le_ex = {0x80000033u, sizeof(struct linkedit), 0x3000, (uint32_t)sizeof(trie)};
    memcpy(buf + sizeof h + sizeof seg, &le_cf, sizeof le_cf);
    memcpy(buf + sizeof h + sizeof seg + sizeof le_cf, &le_ex, sizeof le_ex);
    memcpy(buf + 0x3000, trie, sizeof trie);
}

static int test_dyld_security(void) {
    const uint32_t native_cpu =
#if defined(__aarch64__)
        0x0100000cu;
#else
        0x01000007u;
#endif
    const uint32_t wrong_cpu = (native_cpu == 0x0100000cu) ? 0x01000007u : 0x0100000cu;
    uint8_t buf[0x4000];
    char path[256];
    int pid = (int)getpid();

    /* 1. dlopen on truncated file must return NULL + dlerror() without killing the process */
    snprintf(path, sizeof path, "/tmp/scion_dyld_trunc_%d.dylib", pid);
    uint8_t trunc[16] = {0xcf, 0xfa, 0xed, 0xfe, 0x07, 0x00, 0x00, 0x01};
    if (write_buf(path, trunc, sizeof trunc) != 0) return 1;
    void *h = dlopen(path, RTLD_NOW);
    const char *err = dlerror();
    unlink(path);
    if (h != NULL || err == NULL) { fprintf(stderr, "FAIL: truncated dlopen\n"); return 1; }

    /* 2. dlopen on wrong-architecture Mach-O must return NULL + dlerror() */
    snprintf(path, sizeof path, "/tmp/scion_dyld_arch_%d.dylib", pid);
    build_dyldinfo_macho(buf, wrong_cpu, NULL, 0, NULL, 0);
    if (write_buf(path, buf, sizeof buf) != 0) return 2;
    h = dlopen(path, RTLD_NOW);
    err = dlerror();
    unlink(path);
    if (h != NULL || err == NULL) { fprintf(stderr, "FAIL: wrong-arch dlopen\n"); return 2; }

    /* 3. do_rebase 0x80 with skip = 0xFFFFFFFFFFFFFFF8 must abort cleanly */
    snprintf(path, sizeof path, "/tmp/scion_dyld_reb_%d.dylib", pid);
    static const uint8_t reb[] = {
        0x20, 0x80, 0x02, 0x80, 0x05,
        0xf8, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01, 0x00
    };
    build_dyldinfo_macho(buf, native_cpu, reb, sizeof reb, NULL, 0);
    if (write_buf(path, buf, sizeof buf) != 0) return 3;
    h = dlopen(path, RTLD_NOW);
    err = dlerror();
    unlink(path);
    if (h != NULL || err == NULL) { fprintf(stderr, "FAIL: rebase skip overflow\n"); return 3; }

    /* 4. do_bind 0xC0 with skip = 0xFFFFFFFFFFFFFFF8 must abort cleanly */
    snprintf(path, sizeof path, "/tmp/scion_dyld_bnd_%d.dylib", pid);
    static const uint8_t bnd[] = {
        0x70, 0x80, 0x02, 0x41, '_', 'x', 0x00, 0xC0, 0x05,
        0xf8, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01, 0x00
    };
    build_dyldinfo_macho(buf, native_cpu, NULL, 0, bnd, sizeof bnd);
    if (write_buf(path, buf, sizeof buf) != 0) return 4;
    h = dlopen(path, RTLD_NOW);
    err = dlerror();
    unlink(path);
    if (h != NULL || err == NULL) { fprintf(stderr, "FAIL: bind skip overflow\n"); return 4; }

    /* 5. Malformed DYLD_CHAINED_PTR_START_MULTI (unterminated & OOB index) */
    snprintf(path, sizeof path, "/tmp/scion_dyld_munterm_%d.dylib", pid);
    uint16_t ov_bad[] = {0x0100, 0x0200};
    build_chained_multi_macho(buf, native_cpu, 0x8001, ov_bad, 2, 0x1234, 0x5678);
    if (write_buf(path, buf, sizeof buf) != 0) return 5;
    h = dlopen(path, RTLD_NOW);
    err = dlerror();
    unlink(path);
    if (h != NULL || err == NULL) { fprintf(stderr, "FAIL: unterminated MULTI\n"); return 5; }

    snprintf(path, sizeof path, "/tmp/scion_dyld_moob_%d.dylib", pid);
    uint16_t ov_one[] = {0x8100};
    build_chained_multi_macho(buf, native_cpu, 0x8005, ov_one, 1, 0x1234, 0x5678);
    if (write_buf(path, buf, sizeof buf) != 0) return 6;
    h = dlopen(path, RTLD_NOW);
    err = dlerror();
    unlink(path);
    if (h != NULL || err == NULL) { fprintf(stderr, "FAIL: OOB MULTI\n"); return 6; }

    /* 6. Valid DYLD_CHAINED_PTR_START_MULTI rebases both chains on page 0 */
    snprintf(path, sizeof path, "/tmp/scion_dyld_mok_%d.dylib", pid);
    uint16_t ov_ok[] = {0x0100, 0x8200};
    build_chained_multi_macho(buf, native_cpu, 0x8001, ov_ok, 2, 0x1234, 0x5678);
    if (write_buf(path, buf, sizeof buf) != 0) return 7;
    h = dlopen(path, RTLD_NOW);
    if (!h) { fprintf(stderr, "FAIL: valid MULTI dlopen: %s\n", dlerror()); unlink(path); return 7; }
    uint64_t mh_addr = (uint64_t)dlsym(h, "mh");
    uint64_t *s1 = (uint64_t *)dlsym(h, "s1");
    uint64_t *s2 = (uint64_t *)dlsym(h, "s2");
    unlink(path);
    if (!mh_addr || !s1 || !s2 || *s1 != mh_addr + 0x1234 || *s2 != mh_addr + 0x5678) {
        fprintf(stderr, "FAIL: valid MULTI rebase values mismatch\n");
        return 7;
    }

    /* 7. Post-link introspection (dladdr) must work after im->file is released */
    Dl_info dli;
    memset(&dli, 0, sizeof dli);
    if (!dladdr((void *)s1, &dli) || (uint64_t)dli.dli_fbase != mh_addr || !dli.dli_fname || !dli.dli_sname || strcmp(dli.dli_sname, "s1") != 0) {
        fprintf(stderr, "FAIL: dladdr after file release\n");
        return 8;
    }

    /* 8. Repeated map_image + rollback_dl failure paths must not corrupt image state */
    for (int iter = 0; iter < 16; iter++) {
        snprintf(path, sizeof path, "/tmp/scion_dyld_fail_%d_%d.dylib", pid, iter);
        if (iter & 1) {
            build_dyldinfo_macho(buf, native_cpu, reb, sizeof reb, NULL, 0);
            if (write_buf(path, buf, sizeof buf) != 0) return 9;
        } else {
            if (write_buf(path, trunc, sizeof trunc) != 0) return 9;
        }
        void *fh = dlopen(path, RTLD_NOW);
        const char *fe = dlerror();
        unlink(path);
        if (fh != NULL || fe == NULL) {
            fprintf(stderr, "FAIL: repeated failed dlopen iter=%d\n", iter);
            return 9;
        }
    }
    /* Existing loaded image must still resolve cleanly after rollbacks */
    memset(&dli, 0, sizeof dli);
    if (!dladdr((void *)s2, &dli) || (uint64_t)dli.dli_fbase != mh_addr || !dli.dli_sname || strcmp(dli.dli_sname, "s2") != 0) {
        fprintf(stderr, "FAIL: dladdr after rollback_dl loop\n");
        return 10;
    }
    return 0;
}

int main(void) {
    counter += tls_var - 7; /* 40 */
    int r = add(0);         /* 40 + 2 = 42 */
    if (r != 42 || test_dyld_security() != 0) {
        write(1, "dylib FAIL\n", 11);
        return 1;
    }
    write(1, "dylib @rpath OK\n", 16);
    return r;
}
