/* bench.m: micro-benchmarks of the paths apps hit most (docs/performance.md). Prints "name ns/op". Built as a guest
 * (x86_64, arm64) by tests/build.sh and, for the C parts, natively as a baseline (-DNATIVE). An argument picks a group:
 * cpu, malloc, sys, lock, thread, tls, objc, fnd, gcd. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <fcntl.h>
#include <pthread.h>
#include <sys/time.h>
#ifndef NATIVE
#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#endif

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e9 + t.tv_nsec; }
static volatile long sink;
#define BENCH(name, n, ...) do { double t0 = now(); for (long i = 0; i < (n); i++) { __VA_ARGS__; } double t = now() - t0; \
    printf("%-28s %10.1f ns/op\n", name, t / (n)); fflush(stdout); } while (0)

static long fib(long n) { return n < 2 ? n : fib(n - 1) + fib(n - 2); }
static void *nop(void *a) { return a; }

#ifndef NATIVE
@interface B : NSObject { @public long x; } - (long)inc; @end
@implementation B - (long)inc { return ++x; } @end
#endif

int main(int argc, char **argv) {
    const char *only = argc > 1 ? argv[1] : NULL;
#define ON(s) (!only || strstr(s, only))
    if (ON("cpu")) {
        double t0 = now(); sink = fib(32); printf("%-28s %10.1f ms\n", "cpu fib(32)", (now() - t0) / 1e6);
        static unsigned char buf[1 << 20]; for (int i = 0; i < (int)sizeof buf; i++) buf[i] = i * 31;
        t0 = now(); unsigned h = 0; for (int r = 0; r < 50; r++) for (int i = 0; i < (int)sizeof buf; i++) h = h * 33 + buf[i];
        sink = h; printf("%-28s %10.1f ms\n", "cpu hash 50 MB", (now() - t0) / 1e6);
        t0 = now(); for (int r = 0; r < 200; r++) memcpy(buf, buf + 4096, sizeof buf - 4096);
        printf("%-28s %10.1f ms\n", "cpu memcpy 200 MB", (now() - t0) / 1e6);
    }
    if (ON("malloc")) BENCH("malloc+free 64 B", 2000000, { void *p = malloc(64); sink += (long)p; free(p); });
    if (ON("malloc")) BENCH("malloc+free 4 KB", 1000000, { void *p = malloc(4096); sink += (long)p; free(p); });
    if (ON("sys")) BENCH("getpid", 1000000, sink += getpid());
    if (ON("sys")) BENCH("gettimeofday", 1000000, { struct timeval tv; gettimeofday(&tv, 0); sink += tv.tv_usec; });
    if (ON("sys")) BENCH("clock_gettime", 1000000, sink += (long)now());
    if (ON("sys")) { int fd = open("/dev/null", O_WRONLY); char c = 0; BENCH("write 1 B", 300000, sink += write(fd, &c, 1)); close(fd); }
    if (ON("sys")) { char b[4096]; BENCH("open+read 4K+close", 50000, { int fd = open(argv[0], O_RDONLY); sink += read(fd, b, sizeof b); close(fd); }); }
    if (ON("lock")) { pthread_mutex_t m = PTHREAD_MUTEX_INITIALIZER; BENCH("mutex lock+unlock", 5000000, { pthread_mutex_lock(&m); pthread_mutex_unlock(&m); }); }
    if (ON("thread")) BENCH("pthread create+join", 5000, { pthread_t t; pthread_create(&t, 0, nop, 0); pthread_join(t, 0); });
    if (ON("tls")) { static __thread long tl; BENCH("thread-local ++", 10000000, tl++); sink = tl; }
#ifndef NATIVE
    @autoreleasepool {
        B *b = [B new]; id o = b;
        if (ON("objc")) BENCH("objc_msgSend (cached)", 10000000, sink += [o inc]);
        if (ON("objc")) BENCH("retain+release", 10000000, { [o retain]; [o release]; });
        if (ON("objc")) BENCH("alloc+init+release", 2000000, { B *x = [[B alloc] init]; [x release]; });
        if (ON("objc")) BENCH("autorelease (pool 100)", 2000000, { if (i % 100 == 0) { @autoreleasepool { for (int k = 0; k < 100; k++) [[o retain] autorelease]; } } });
        if (ON("objc")) BENCH("respondsToSelector", 5000000, sink += [o respondsToSelector:@selector(inc)]);
        if (ON("fnd")) BENCH("NSString stringWithFormat", 300000, { @autoreleasepool { sink += [[NSString stringWithFormat:@"%d %@ %.2f", (int)i, @"x", 1.5] length]; } });
        if (ON("fnd")) { NSMutableDictionary *d = [NSMutableDictionary new]; for (int k = 0; k < 1000; k++) d[@(k)] = @(k);
            BENCH("NSDictionary lookup", 3000000, sink += (long)d[@(i % 1000)]); [d release]; }
        if (ON("fnd")) BENCH("NSMutableArray add 1000", 3000, { @autoreleasepool { NSMutableArray *a = [NSMutableArray array]; for (int k = 0; k < 1000; k++) [a addObject:o]; sink += a.count; } });
        if (ON("fnd")) { NSString *s = @"hello world, this is a string"; BENCH("NSString isEqual/hash", 3000000, sink += [s isEqualToString:@"hello world, this is a strinG"] + [s hash]); }
        if (ON("fnd")) { NSData *j = [@"{\"a\":[1,2,3,{\"b\":\"c\"}],\"d\":1.5,\"e\":true}" dataUsingEncoding:NSUTF8StringEncoding];
            BENCH("JSON parse small", 100000, { @autoreleasepool { sink += (long)[NSJSONSerialization JSONObjectWithData:j options:0 error:0]; } }); }
        if (ON("gcd")) { dispatch_queue_t q = dispatch_queue_create("b", 0);
            BENCH("dispatch_sync serial", 1000000, dispatch_sync(q, ^{ sink++; })); }
        if (ON("gcd")) { dispatch_group_t g = dispatch_group_create(); dispatch_queue_t gq = dispatch_get_global_queue(0, 0);
            BENCH("dispatch_group_async", 200000, dispatch_group_async(g, gq, ^{ __sync_fetch_and_add(&sink, 1); })); dispatch_group_wait(g, DISPATCH_TIME_FOREVER); }
        [b release];
    }
#endif
    return 0;
}
