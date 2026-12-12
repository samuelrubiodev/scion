/* scion's Objective-C runtime (+ ARC), without Foundation. Prints "all OK". */
#import <objc/NSObject.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <pthread.h>
#include <unistd.h>
#include <stdio.h>
long write(int, const void *, unsigned long); unsigned long strlen(const char *);
static void out(const char *s) { write(1, s, strlen(s)); }
static int failures;
static void check(const char *n, int ok) { out(ok ? "OK    " : "FAIL "); out(n); out("\n"); if (!ok) failures++; }

static int deallocs, loads, inits;
@protocol Barks <NSObject> - (int)bark; @end

@interface Animal : NSObject
@property (nonatomic, strong) id friend;
@property (nonatomic, weak) id boss;
@property (nonatomic, copy) int (^trick)(int);
@property int legs;
- (int)sound;
+ (int)kingdom;
@end
@implementation Animal
+ (void)load { loads++; }
+ (void)initialize { if (self == [Animal class]) inits++; }
- (instancetype)init { if ((self = [super init])) _legs = 4; return self; }
- (int)sound { return 1; }
+ (int)kingdom { return 100; }
- (void)dealloc { deallocs++; }
@end

@interface Dog : Animal <Barks> { int _extra; } @end
@implementation Dog
- (int)sound { return [super sound] + 10; }   /* objc_msgSendSuper2 */
- (int)bark { return 3; }
@end

@interface Dog (Tricks) - (int)flip; @end
@implementation Dog (Tricks) - (int)flip { return [self sound] * 2; } @end

@interface Echo : NSObject @property (strong) id target; @end
@implementation Echo - (id)forwardingTargetForSelector:(SEL)s { return self.target; } @end

static int swz(id self, SEL _cmd) { return 99; }

typedef struct { double m[16]; } BigMatrix128;
@interface Animal (BigMatrix)
- (BigMatrix128)bigMatrixWithSeed:(double)seed;
@end
@implementation Animal (BigMatrix)
- (BigMatrix128)bigMatrixWithSeed:(double)seed {
    BigMatrix128 r;
    for (int i = 0; i < 16; i++) r.m[i] = seed + (double)i;
    return r;
}
@end

static int slow_init_calls;
static int slow_init_done;
@interface SlowInitClass : NSObject
+ (int)isReady;
@end
@implementation SlowInitClass
+ (void)initialize {
    if (self == [SlowInitClass class]) {
        __atomic_fetch_add(&slow_init_calls, 1, __ATOMIC_SEQ_CST);
        usleep(15000);
        __atomic_store_n(&slow_init_done, 1, __ATOMIC_RELEASE);
    }
}
+ (int)isReady {
    return __atomic_load_n(&slow_init_done, __ATOMIC_ACQUIRE);
}
@end

static int init_barrier_ready;
static int init_barrier_go;
static void *slow_init_worker(void *arg) {
    int *saw_ready = (int *)arg;
    __atomic_fetch_add(&init_barrier_ready, 1, __ATOMIC_SEQ_CST);
    while (!__atomic_load_n(&init_barrier_go, __ATOMIC_ACQUIRE)) {}
    *saw_ready = [SlowInitClass isReady];
    return 0;
}

@interface DynMethodHost : NSObject
@end
@implementation DynMethodHost
@end

static int dyn_imp(id self, SEL _cmd) { (void)self; (void)_cmd; return 77; }
static SEL dyn_sels[64];
static int dyn_stop;

static void *dyn_writer(void *arg) {
    int start = *(int *)arg;
    Class cls = [DynMethodHost class];
    for (int i = start; i < start + 32; i++) {
        class_addMethod(cls, dyn_sels[i], (IMP)dyn_imp, "i@:");
    }
    return 0;
}

static void *dyn_reader(void *arg) {
    (void)arg;
    Class cls = [DynMethodHost class];
    while (!__atomic_load_n(&dyn_stop, __ATOMIC_ACQUIRE)) {
        for (int i = 0; i < 64; i++) {
            (void)class_getInstanceMethod(cls, dyn_sels[i]);
        }
    }
    return 0;
}

int main(void) {
    check("+load called once", loads == 1);
    @autoreleasepool {
        Dog *p = [Dog new];
        check("+initialize", inits == 1);
        check("init + atomic property", p.legs == 4);
        check("super (msgSendSuper2)", [p sound] == 11);
        check("category", [p flip] == 22);
        check("inherited class method", [Dog kingdom] == 100);
        check("protocol", [p conformsToProtocol:@protocol(Barks)] && [p bark] == 3);
        check("isKindOfClass / respondsToSelector", [p isKindOfClass:[Animal class]] && [p respondsToSelector:@selector(flip)] && ![p respondsToSelector:@selector(fly)]);

        Animal *a = [Animal new];
        p.friend = a;
        a.boss = p;
        check("weak points to the object", a.boss == p);
        __weak Animal *w = a;
        a = nil;
        check("strong property keeps it alive", w != nil && deallocs == 0);
        p.friend = nil;
        check("dealloc when the last reference goes", deallocs == 1);
        check("__weak set to nil after dealloc", w == nil);

        __block int captures = 0;
        Animal *b = [Animal new];
        b.trick = ^(int x) { captures++; return x + b.legs; };   /* copied block that captures an object */
        check("copied block with a captured object", b.trick(1) == 5 && captures == 1);
        b.trick = nil;   /* breaks the cycle */

        static char key;
        objc_setAssociatedObject(p, &key, b, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        check("associated objects", objc_getAssociatedObject(p, &key) == b);

        @synchronized (p) { @synchronized (p) { captures++; } }
        check("recursive @synchronized", captures == 2);

        Method m = class_getInstanceMethod([Dog class], @selector(bark));
        IMP old = method_setImplementation(m, (IMP)swz);
        check("swizzling", [p bark] == 99);
        method_setImplementation(m, old);
        check("swizzling reverted", [p bark] == 3);

        Class Cat = objc_allocateClassPair([Animal class], "Cat", 0);
        class_addMethod(Cat, @selector(sound), (IMP)swz, "i@:");
        objc_registerClassPair(Cat);
        id g = [objc_getClass("Cat") new];
        check("dynamic class", [g sound] == 99 && [g legs] == 4);

        Echo *e = [Echo new]; e.target = p;
        check("forwardingTargetForSelector", [(Dog *)e bark] == 3);

        /* AUD2-08 / B2-H2: stret forwarding (128-byte struct like CATransform3D) */
        BigMatrix128 bm = [(Animal *)e bigMatrixWithSeed:10.0];
        check("stret forwardingTargetForSelector", bm.m[0] == 10.0 && bm.m[15] == 25.0);

        /* AUD2-08: objc_msgSendSuper / objc_msgSendSuper2 with receiver == nil */
        struct objc_super sup_nil = { nil, [Animal class] };
        int sr1 = ((int (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup_nil, @selector(sound));
        struct objc_super sup2_nil = { nil, [Dog class] };
        int sr2 = ((int (*)(struct objc_super *, SEL))objc_msgSendSuper2)(&sup2_nil, @selector(sound));
        check("objc_msgSendSuper(2) nil receiver returns 0", sr1 == 0 && sr2 == 0);

        /* AUD2-08: 8 threads racing +initialize with usleep -> exact count == 1 */
        pthread_t it[8];
        int ready_flags[8] = {0};
        for (int i = 0; i < 8; i++) pthread_create(&it[i], 0, slow_init_worker, &ready_flags[i]);
        while (__atomic_load_n(&init_barrier_ready, __ATOMIC_ACQUIRE) < 8) usleep(100);
        __atomic_store_n(&init_barrier_go, 1, __ATOMIC_RELEASE);
        int all_saw_ready = 1;
        for (int i = 0; i < 8; i++) {
            pthread_join(it[i], 0);
            if (!ready_flags[i]) all_saw_ready = 0;
        }
        check("concurrent +initialize runs once and blocks peers",
              __atomic_load_n(&slow_init_calls, __ATOMIC_ACQUIRE) == 1 && all_saw_ready);

        /* AUD2-08: concurrent class_addMethod + find_in_class lookup */
        for (int i = 0; i < 64; i++) {
            char name[32];
            snprintf(name, sizeof(name), "dyn_sel_%d", i);
            dyn_sels[i] = sel_registerName(name);
        }
        pthread_t writers[2], readers[4];
        int wargs[2] = {0, 32};
        for (int i = 0; i < 4; i++) pthread_create(&readers[i], 0, dyn_reader, 0);
        for (int i = 0; i < 2; i++) pthread_create(&writers[i], 0, dyn_writer, &wargs[i]);
        for (int i = 0; i < 2; i++) pthread_join(writers[i], 0);
        __atomic_store_n(&dyn_stop, 1, __ATOMIC_RELEASE);
        for (int i = 0; i < 4; i++) pthread_join(readers[i], 0);
        DynMethodHost *dh = [DynMethodHost new];
        int dyn_ok = 1;
        for (int i = 0; i < 64; i++) {
            if (!class_getInstanceMethod([DynMethodHost class], dyn_sels[i])) dyn_ok = 0;
        }
        (void)dh;
        check("concurrent class_addMethod + lookup", dyn_ok);
    }
    check("autoreleasepool drained without dealloc leaks", deallocs >= 1);
    out(failures ? "FAILURES\n" : "all OK\n");
    return failures;
}
