// libFuzzer target: the Mach-O loader (src/dyld.cpp) on generated files: load commands, segments and sections, the export
// trie, rebase/bind opcodes and chained fixups, written into a heap copy of the image. tests/fuzz/run.sh
#include "../../src/scion.h"
#include <stdexcept>

bool g_trace = false;
struct Refused : std::runtime_error { using std::runtime_error::runtime_error; };
void die(const char *m) { throw Refused(m); }   // link_image stops a malformed program this way
static const uint8_t *g_data; static size_t g_size;
const uint8_t *host_map_file(const std::string &, size_t *size) {
    *size = g_size;
    uint8_t *p = (uint8_t *)malloc(g_size ? g_size : 1);
    if (!p) return nullptr;
    if (g_size) memcpy(p, g_data, g_size);
    return p;
}
void host_unmap_file(const uint8_t *p, size_t) { free((void *)p); }
bool host_map_segment(void *, uint64_t, const std::string &, uint64_t) { return false; }
void *image_alloc(uint64_t, uint64_t len) { return len <= (64u << 20) ? calloc(1, len) : nullptr; }
uint64_t call_guest(uint64_t, const uint64_t *, int) { return 0; }

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *d, size_t n) {
    g_data = d; g_size = n;
    for (uint32_t cpu : {0u, CPU_ARM64}) {
        Image *im = map_image("fuzz", cpu);
        if (!im) continue;
        try {
            link_image(*im);
            if (im->file || im->file_size || im->mh || im->di || im->chained || im->exports) abort();
            (void)im->mh_rt();
            patch_gs_tsd(*im, 1);
        } catch (const Refused &) {}
        g_images.clear(); g_missing.clear();
        free(im->base); delete im;
    }
    return 0;
}
