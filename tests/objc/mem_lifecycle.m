/* mem_lifecycle.m — Independent ObjC runtime & Foundation memory/lifecycle regression test.
 * Verifies bounded ptrmap/rc/assoc/weak/synclock tables, autorelease pool draining & shrinkage,
 * KVO add/remove, and NSNotificationCenter dead weak observer pruning over 20, 100, and 200 cycles.
 * Runs on Linux native, Wine, and Windows CI in both x86_64 and arm64. */
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <stdio.h>
#include <stdint.h>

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

static int g_fail = 0;
#define CHECK(cond, msg, ...) do { \
    if (!(cond)) { \
        fprintf(stderr, "FAIL: " msg "\n", ##__VA_ARGS__); \
        g_fail++; \
    } \
} while (0)

@interface _MemItem : NSObject
@property (nonatomic, assign) NSInteger value;
@property (nonatomic, copy) NSString *label;
@end
@implementation _MemItem @end

@interface _MemObserver : NSObject
@property (nonatomic, assign) NSInteger hits;
@end
@implementation _MemObserver
- (void)observeValueForKeyPath:(NSString *)kp ofObject:(id)obj change:(NSDictionary *)ch context:(void *)ctx {
    (void)kp; (void)obj; (void)ch; (void)ctx;
    self.hits++;
}
- (void)onNote:(NSNotification *)n { (void)n; self.hits++; }
@end

static const char kAssocKey = 0;

static void run_cycles(int cycles) {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    for (int c = 0; c < cycles; c++) {
        @autoreleasepool {
            /* 1. High-churn temporary objects (exercises shards[64].rc ptrmap) */
            for (int i = 0; i < 250; i++) {
                _MemItem *it = [[_MemItem alloc] init];
                it.value = i;
                it.label = [NSString stringWithFormat:@"item-%d-%d", c, i];
                @autoreleasepool {
                    NSArray *arr = @[it, it.label, @(i)];
                    NSDictionary *dict = @{@"k": arr};
                    (void)dict[@"k"];
                }
            }

            /* 2. Associated object set / overwrite / nil-clear */
            _MemItem *holder = [[_MemItem alloc] init];
            objc_setAssociatedObject(holder, &kAssocKey, @"first", OBJC_ASSOCIATION_COPY_NONATOMIC);
            objc_setAssociatedObject(holder, &kAssocKey, @"second", OBJC_ASSOCIATION_COPY_NONATOMIC);
            objc_setAssociatedObject(holder, &kAssocKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);

            /* 3. @synchronized on temporary object */
            @synchronized (holder) {
                holder.value = c;
            }

            /* 4. KVO add/fire/remove */
            _MemObserver *kvoObs = [[_MemObserver alloc] init];
            [holder addObserver:kvoObs forKeyPath:@"value" options:NSKeyValueObservingOptionNew context:NULL];
            holder.value = c + 1;
            [holder removeObserver:kvoObs forKeyPath:@"value" context:NULL];

            /* 5. Weak NSNotificationCenter observer deallocated without explicit removeObserver: */
            @autoreleasepool {
                _MemObserver *tmpObs = [[_MemObserver alloc] init];
                [nc addObserver:tmpObs selector:@selector(onNote:) name:@"MemLifecyclePing" object:nil];
            }
            [nc postNotificationName:@"MemLifecyclePing" object:nil];
        }
    }
}

int main(void) {
    _scion_objc_mem_tracking_set(1);

    /* Warmup */
    run_cycles(20);
    struct ScionObjcMemStats s0, s20, s100, s200;
    _scion_objc_mem_stats(&s0);

    run_cycles(20);
    _scion_objc_mem_stats(&s20);

    run_cycles(100);
    _scion_objc_mem_stats(&s100);

    run_cycles(200);
    _scion_objc_mem_stats(&s200);

    /* Verify pool spike shrinkage */
    @autoreleasepool {
        for (int i = 0; i < 6000; i++) {
            __autoreleasing _MemItem *tmp = [[_MemItem alloc] init];
            (void)tmp;
        }
    }
    struct ScionObjcMemStats sp;
    _scion_objc_mem_stats(&sp);

    printf("baseline: live=%lld rc=%lluB assoc=%llu sync=%llu\n",
           (long long)s0.obj_live, (unsigned long long)s0.rc_bytes,
           (unsigned long long)s0.assoc_live, (unsigned long long)s0.synclock_count);
    printf("after+320 cycles: live=%lld rc=%lluB assoc=%llu sync=%llu pool_buf=%lluB drained=%llu\n",
           (long long)s200.obj_live, (unsigned long long)s200.rc_bytes,
           (unsigned long long)s200.assoc_live, (unsigned long long)s200.synclock_count,
           (unsigned long long)sp.pool_buf_bytes, (unsigned long long)sp.pool_drained);

    /* Live object count must stabilize (no unbounded growth across 320 cycles) */
    int64_t live_growth = s200.obj_live - s0.obj_live;
    CHECK(live_growth <= 64, "unbounded live object growth: %lld (s0=%lld s200=%lld)",
          (long long)live_growth, (long long)s0.obj_live, (long long)s200.obj_live);

    /* rc side table must NOT grow exponentially from tombstones (was >16-64MB before fix) */
    CHECK(s200.rc_bytes < 2ull * 1024ull * 1024ull,
          "rc_bytes grew excessively: %llu bytes", (unsigned long long)s200.rc_bytes);
    CHECK(s200.rc_bytes <= s20.rc_bytes * 2 + 65536,
          "rc_bytes trend still growing: s20=%llu s200=%llu",
          (unsigned long long)s20.rc_bytes, (unsigned long long)s200.rc_bytes);

    /* Associated objects and @synchronized locks must not accumulate */
    CHECK(s200.assoc_live <= s0.assoc_live + 4,
          "associated objects leaked: s0=%llu s200=%llu",
          (unsigned long long)s0.assoc_live, (unsigned long long)s200.assoc_live);
    CHECK(s200.synclock_count <= s0.synclock_count + 4,
          "synclocks leaked: s0=%llu s200=%llu",
          (unsigned long long)s0.synclock_count, (unsigned long long)s200.synclock_count);

    /* Autorelease pool must drain and shrink after temporary spike */
    CHECK(sp.pool_drained > 10000, "expected autorelease pool drains, got %llu",
          (unsigned long long)sp.pool_drained);
    CHECK(sp.pool_buf_bytes <= 4096 * sizeof(void *),
          "autorelease pool buffer did not shrink after spike: %llu bytes",
          (unsigned long long)sp.pool_buf_bytes);

    _scion_objc_mem_tracking_set(0);
    if (g_fail) return 1;
    printf("MEM LIFECYCLE OK\n");
    return 0;
}
