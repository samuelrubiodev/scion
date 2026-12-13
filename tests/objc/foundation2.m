/* More Foundation (JSON, NSRunLoop/NSTimer, notifications, NSOperationQueue, NSHashTable, NSNumberFormatter, NSSecureCoding/NIBArchive). Prints "FOUNDATION2 OK". */
#import <Foundation/Foundation.h>
#include <dirent.h>
#include <string.h>
#include <unistd.h>
int proc_listallpids(void *buf, int size); int proc_pidpath(int pid, void *buf, unsigned size);
int proc_pidinfo(int pid, int flavor, uint64_t arg, void *buf, int size);
#include <mach/mach.h>
#include <sys/sysctl.h>
#include <sys/resource.h>
int printf(const char *, ...);
static int fails;
#define CHECK(...) do { if (__VA_ARGS__) printf("ok   %s\n", #__VA_ARGS__); else { printf("FAIL %s (line %d)\n", #__VA_ARGS__, __LINE__); fails++; } } while (0)

@interface Listener : NSObject @property int hits; @property (copy) NSString *last; @end
@implementation Listener
- (void)notice:(NSNotification *)n { self.hits++; self.last = n.userInfo[@"k"]; }
- (void)tic:(NSTimer *)t { self.hits++; }
@end
@interface SelfRemover : NSObject @end   /* removes itself as an observer when it goes, as Swift deinits do */
@implementation SelfRemover - (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; } @end
@interface MyOp : NSOperation @property int *counter; @end
@implementation MyOp - (void)main { (*self.counter)++; } @end

@interface NSKeyedUnarchiver (ScionSecureCodingTest)
+ (nullable NSArray *)unarchivedArrayOfObjectsOfClass:(Class)cls fromData:(NSData *)data error:(NSError **)error;
+ (nullable NSDictionary *)unarchivedDictionaryWithKeysOfClass:(Class)keyCls objectsOfClass:(Class)valueCls fromData:(NSData *)data error:(NSError **)error;
@end

static NSString *str(NSData *d) { return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]; }

static void append_nib_varint(NSMutableData *d, uint64_t v) {
    uint8_t buf[10];
    int n = 0;
    do {
        buf[n++] = (uint8_t)(v & 0x7f);
        v >>= 7;
    } while (v && n < 9);
    buf[n - 1] |= 0x80;
    [d appendBytes:buf length:(NSUInteger)n];
}

static NSData *make_nib_archive(uint32_t nobj, uint32_t oobj, uint32_t nkey, uint32_t okey,
                                uint32_t nval, uint32_t oval, uint32_t ncls, uint32_t ocls,
                                NSData *body) {
    NSMutableData *d = [NSMutableData dataWithBytes:"NIBArchive" length:10];
    uint32_t h[10] = {1, 9, nobj, oobj, nkey, okey, nval, oval, ncls, ocls};
    [d appendBytes:h length:sizeof(h)];
    if (body) [d appendData:body];
    return d;
}

int main(void) {
    @autoreleasepool {
        /* the home folder as a URL */
        NSURL *home = [[NSFileManager defaultManager] homeDirectoryForCurrentUser];
        CHECK(home.isFileURL && [home.path isEqualToString:NSHomeDirectory()] && [home.absoluteString hasSuffix:@"/"]);
        /* the machine's memory and CPU time; this process's */
        uint64_t memsize = 0; size_t msz = 8;
        CHECK(sysctlbyname("hw.memsize", &memsize, &msz, NULL, 0) == 0 && memsize > (64ull << 20) && memsize == NSProcessInfo.processInfo.physicalMemory);
        unsigned vm[38]; mach_msg_type_number_t vmc = 38;
        CHECK(host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)vm, &vmc) == 0 && vmc == 38);
        double pages = (double)vm[0] + vm[1] + vm[2], page = (double)getpagesize();
        CHECK(pages * page > memsize * 0.8 && pages * page < memsize * 1.2);
        unsigned c0[4], c1[4]; mach_msg_type_number_t tc = 4;
        CHECK(host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, (host_info_t)c0, &tc) == 0 && tc == 4 && c0[0] + c0[1] + c0[2] > 0);
        volatile double spin = 0; for (int i = 0; i < 60000000; i++) spin += i * 0.5;
        tc = 4; host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, (host_info_t)c1, &tc);
        CHECK(c1[0] + c1[1] + c1[2] + c1[3] >= c0[0] + c0[1] + c0[2] + c0[3]);
        natural_t ncpu = 0; mach_msg_type_number_t pcnt = 0; processor_info_array_t per = NULL;
        CHECK(host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &ncpu, &per, &pcnt) == 0 && ncpu == NSProcessInfo.processInfo.processorCount && pcnt == ncpu * 4);
        uint64_t pti[12] = {0};
        CHECK(proc_pidinfo(getpid(), 4, 0, pti, sizeof pti) == 96 && pti[1] > (1u << 20) && pti[2] > 0);
        mach_task_basic_info_data_t tb; mach_msg_type_number_t tbc = MACH_TASK_BASIC_INFO_COUNT;
        CHECK(task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&tb, &tbc) == 0 && tb.resident_size > (1u << 20));
        double la[3] = {-1, -1, -1};
        CHECK(getloadavg(la, 3) == 3 && la[0] >= 0);
        host_basic_info_data_t hb; mach_msg_type_number_t hbc = HOST_BASIC_INFO_COUNT;
        CHECK(host_info(mach_host_self(), HOST_BASIC_INFO, (host_info_t)&hb, &hbc) == 0 && hbc == HOST_BASIC_INFO_COUNT && hb.max_mem == memsize && hb.logical_cpu == (int)ncpu);
        processor_set_name_t pset; struct processor_set_load_info pl; mach_msg_type_number_t plc = PROCESSOR_SET_LOAD_INFO_COUNT;
        CHECK(processor_set_default(mach_host_self(), &pset) == 0 && processor_set_statistics(pset, PROCESSOR_SET_LOAD_INFO, (processor_set_info_t)&pl, &plc) == 0 && pl.thread_count > 0);
        int mib[4]; size_t mibn = 4, ncpu2 = 0, nsz = sizeof ncpu2; int ncpu3 = 0; nsz = 4;
        CHECK(sysctlnametomib("hw.ncpu", mib, &mibn) == 0 && mibn == 2 && sysctl(mib, 2, &ncpu3, &nsz, NULL, 0) == 0 && ncpu3 == (int)ncpu);
        (void)ncpu2;
        pid_t me = 0;
        CHECK(pid_for_task(mach_task_self(), &me) == 0 && me == getpid());
        struct rusage ru;
        CHECK(getrusage(RUSAGE_SELF, &ru) == 0 && ru.ru_utime.tv_sec * 1000000 + ru.ru_utime.tv_usec > 0 && ru.ru_maxrss > 0);
        /* the volume's size and free space */
        NSDictionary *fs = [[NSFileManager defaultManager] attributesOfFileSystemForPath:NSHomeDirectory() error:NULL];
        CHECK([fs[NSFileSystemSize] unsignedLongLongValue] > 0 && [fs[NSFileSystemFreeSize] unsignedLongLongValue] <= [fs[NSFileSystemSize] unsignedLongLongValue]);
        CHECK([NSURLUbiquitousItemDownloadingStatusCurrent length] > 0);
        /* libproc sees this process; a rewound directory lists its entries again */
        int pids[4] = {0}; char path[1024];
        CHECK(proc_listallpids(pids, sizeof pids) == 1 && pids[0] == getpid());
        CHECK(proc_pidpath(getpid(), path, sizeof path) > 0 && strstr(path, "foundation2"));
        NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"rewind"];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
        {   /* NSFileHandle's throwing forms */
            NSString *f = [dir stringByAppendingPathComponent:@"handle"];
            [[NSFileManager defaultManager] createFileAtPath:f contents:nil attributes:nil];
            NSFileHandle *h = [NSFileHandle fileHandleForUpdatingAtPath:f];
            NSError *e = nil; unsigned long long off = 9;
            CHECK([h writeData:[@"hello" dataUsingEncoding:NSUTF8StringEncoding] error:&e] && [h getOffset:&off error:&e] && off == 5);
            CHECK([h seekToOffset:1 error:&e] && [[h readDataUpToLength:3 error:&e] isEqualToData:[@"ell" dataUsingEncoding:NSUTF8StringEncoding]]);
            CHECK([h truncateAtOffset:2 error:&e] && [h seekToOffset:0 error:&e] && [[h readDataToEndOfFileAndReturnError:&e] length] == 2);
            CHECK([h closeAndReturnError:&e] && !e);
        }
        [@"x" writeToFile:[dir stringByAppendingPathComponent:@"a"] atomically:NO encoding:NSUTF8StringEncoding error:NULL];
        DIR *dp = opendir(dir.fileSystemRepresentation); int first = 0, again = 0;
        while (readdir(dp)) first++;
        rewinddir(dp);
        while (readdir(dp)) again++;
        closedir(dp);
        CHECK(first > 0 && again == first);
        /* JSON: reading */
        NSData *d = [@"{\"name\":\"Ana\",\"age\":30,\"pi\":3.25,\"ok\":true,\"none\":null,\"list\":[1,\"two\",[3]],\"esc\":\"a\\\"b\\\\c\\u00f1\\ud83d\\ude00\\/\"}" dataUsingEncoding:NSUTF8StringEncoding];
        NSError *e = nil;
        NSDictionary *j = [NSJSONSerialization JSONObjectWithData:d options:0 error:&e];
        CHECK(j && [j[@"name"] isEqualToString:@"Ana"] && [j[@"age"] intValue] == 30 && [j[@"pi"] doubleValue] == 3.25);
        CHECK([j[@"ok"] boolValue] && j[@"none"] == [NSNull null] && [j[@"list"][2][0] intValue] == 3);
        CHECK([j[@"esc"] isEqualToString:@"a\"b\\cñ😀/"]);
        CHECK([NSJSONSerialization JSONObjectWithData:[@"{\"a\":}" dataUsingEncoding:NSUTF8StringEncoding] options:0 error:&e] == nil && e.code == 3840);
        CHECK([NSJSONSerialization JSONObjectWithData:[@"42" dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] == nil);
        CHECK([[NSJSONSerialization JSONObjectWithData:[@"42" dataUsingEncoding:NSUTF8StringEncoding] options:NSJSONReadingFragmentsAllowed error:nil] intValue] == 42);
        NSMutableDictionary *mut = [NSJSONSerialization JSONObjectWithData:[@"{\"a\":[1]}" dataUsingEncoding:NSUTF8StringEncoding] options:NSJSONReadingMutableContainers error:nil];
        [mut[@"a"] addObject:@2]; mut[@"b"] = @3;
        CHECK([mut[@"a"] count] == 2 && [mut[@"b"] intValue] == 3);
        /* JSON: writing */
        NSDictionary *o = @{@"b": @[@1, @2.5, @YES], @"a": @"x/y", @"c": @{}};
        CHECK([str([NSJSONSerialization dataWithJSONObject:o options:NSJSONWritingSortedKeys error:nil]) isEqualToString:@"{\"a\":\"x\\/y\",\"b\":[1,2.5,true],\"c\":{}}"]);
        CHECK([str([NSJSONSerialization dataWithJSONObject:@{@"k": @[@1]} options:NSJSONWritingPrettyPrinted error:nil]) isEqualToString:@"{\n  \"k\" : [\n    1\n  ]\n}"]);
        CHECK([str([NSJSONSerialization dataWithJSONObject:@[@"a/b"] options:NSJSONWritingWithoutEscapingSlashes error:nil]) isEqualToString:@"[\"a/b\"]"]);
        CHECK([NSJSONSerialization isValidJSONObject:o] && ![NSJSONSerialization isValidJSONObject:@[[NSObject new]]] && ![NSJSONSerialization isValidJSONObject:@"x"]);
        NSData *roundtrip = [NSJSONSerialization dataWithJSONObject:j options:0 error:nil];
        CHECK([[NSJSONSerialization JSONObjectWithData:roundtrip options:0 error:nil] isEqual:j]);

        /* NSTimer + NSRunLoop */
        __block int n = 0;
        NSTimer *t = [NSTimer scheduledTimerWithTimeInterval:0.01 repeats:YES block:^(NSTimer *x) { if (++n == 5) [x invalidate]; }];
        NSDate *t0 = [NSDate date];
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
        CHECK(n == 5 && !t.isValid && [[NSDate date] timeIntervalSinceDate:t0] >= 0.25);
        Listener *lst = [Listener new];
        [NSTimer scheduledTimerWithTimeInterval:0.02 target:lst selector:@selector(tic:) userInfo:nil repeats:NO];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        CHECK(lst.hits == 1);
        __block BOOL from_other = NO;
        dispatch_async(dispatch_get_global_queue(0, 0), ^{ dispatch_async(dispatch_get_main_queue(), ^{ from_other = YES; }); });
        for (int i = 0; i < 100 && !from_other; i++) [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        CHECK(from_other);
        __block BOOL performed = NO;
        [lst performSelector:@selector(tic:) withObject:nil afterDelay:0.01];
        [[NSRunLoop currentRunLoop] performBlock:^{ performed = YES; }];
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        CHECK(lst.hits == 2 && performed);
        /* CFRunLoopRun / CFRunLoopStop */
        [NSTimer scheduledTimerWithTimeInterval:0.02 repeats:NO block:^(NSTimer *x) { CFRunLoopStop(CFRunLoopGetMain()); }];
        CFRunLoopRun();
        CHECK(YES);

        /* notifications */
        Listener *a = [Listener new];
        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
        [nc addObserver:a selector:@selector(notice:) name:@"Event" object:nil];
        __block int blocks = 0;
        id tok = [nc addObserverForName:@"Event" object:nil queue:nil usingBlock:^(NSNotification *note) { blocks++; }];
        [nc postNotificationName:@"Event" object:nil userInfo:@{@"k": @"v1"}];
        [nc postNotificationName:@"Other" object:nil];
        [nc postNotificationName:@"Event" object:nc userInfo:@{@"k": @"v2"}];
        if (a.hits != 2 || blocks != 2 || ![a.last isEqualToString:@"v2"]) printf("hits=%d last=%s blocks=%d\n", a.hits, a.last.UTF8String, blocks);
        CHECK(a.hits == 2 && [a.last isEqualToString:@"v2"] && blocks == 2);
        [nc removeObserver:tok];
        [nc removeObserver:a];
        [nc postNotificationName:@"Event" object:nil];
        CHECK(a.hits == 2 && blocks == 2);
        @autoreleasepool { Listener *temp = [Listener new]; [nc addObserver:temp selector:@selector(notice:) name:@"Event" object:nil]; }
        [nc postNotificationName:@"Event" object:nil];   /* the observer is gone: must not crash (weak reference) */
        CHECK(YES);
        id tok2;
        @autoreleasepool {
            SelfRemover *held = [SelfRemover new];
            tok2 = [nc addObserverForName:@"Event" object:nil queue:nil usingBlock:^(NSNotification *note) { (void)held; }];
        }
        [nc removeObserver:tok2];   /* frees the block, whose object removes itself: no deadlock on the center's lock */
        CHECK(YES);

        /* NSOperationQueue */
        NSOperationQueue *q = [NSOperationQueue new];
        __block int sum = 0; NSLock *l = [NSLock new];
        for (int i = 1; i <= 100; i++) [q addOperationWithBlock:^{ [l lock]; sum += i; [l unlock]; }];
        [q waitUntilAllOperationsAreFinished];
        CHECK(sum == 5050 && q.operationCount == 0);
        NSOperationQueue *serial = [NSOperationQueue new]; serial.maxConcurrentOperationCount = 1;
        NSMutableString *order = [NSMutableString string];
        for (int i = 0; i < 5; i++) [serial addOperationWithBlock:^{ [order appendFormat:@"%d", i]; }];
        [serial waitUntilAllOperationsAreFinished];
        CHECK([order isEqualToString:@"01234"]);
        int cnt = 0; MyOp *op = [MyOp new]; op.counter = &cnt;
        __block BOOL completed = NO; op.completionBlock = ^{ completed = YES; };
        NSBlockOperation *after = [NSBlockOperation blockOperationWithBlock:^{}];
        [after addDependency:op];
        [q addOperations:@[after, op] waitUntilFinished:YES];
        for (int i = 0; i < 100 && !completed; i++) [NSThread sleepForTimeInterval:0.01];   /* completionBlock runs after the operation finishes, as on macOS */
        CHECK(cnt == 1 && op.isFinished && after.isFinished && completed);
        __block BOOL on_main = NO;
        [NSOperationQueue.mainQueue addOperationWithBlock:^{ on_main = [NSThread isMainThread]; }];
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        CHECK(on_main);

        /* weak NSHashTable */
        NSHashTable *h = [NSHashTable weakObjectsHashTable];
        NSObject *alive = [NSObject new];
        [h addObject:alive]; [h addObject:alive];
        @autoreleasepool { NSObject *dies = [NSObject new]; [h addObject:dies]; CHECK(h.count == 2); }
        CHECK(h.count == 1 && [h containsObject:alive] && h.allObjects.firstObject == alive);
        int iter = 0; for (id x in h) { (void)x; iter++; }
        CHECK(iter == 1);
        NSHashTable *strong = [NSHashTable hashTableWithOptions:NSPointerFunctionsStrongMemory];
        @autoreleasepool { [strong addObject:[NSObject new]]; }
        CHECK(strong.count == 1);

        /* NSNumberFormatter */
        NSNumberFormatter *nf = [NSNumberFormatter new]; nf.numberStyle = NSNumberFormatterDecimalStyle;
        CHECK([[nf stringFromNumber:@1234567] isEqualToString:@"1,234,567"] && [[nf stringFromNumber:@-1234.5] isEqualToString:@"-1,234.5"]);
        CHECK([[nf stringFromNumber:@0.1234] isEqualToString:@"0.123"] && [[nf numberFromString:@"1,234"] intValue] == 1234);
        CHECK([[NSNumberFormatter localizedStringFromNumber:@0.25 numberStyle:NSNumberFormatterPercentStyle] isEqualToString:@"25%"]);

        /* AUD2-11: NSSecureCoding enforcement on NSArray / NSDictionary unarchiving */
        NSError *scErr = nil;
        NSData *goodArrData = [NSKeyedArchiver archivedDataWithRootObject:@[@"alpha", @"beta"] requiringSecureCoding:YES error:&scErr];
        NSData *badArrData = [NSKeyedArchiver archivedDataWithRootObject:@[@"alpha", @42] requiringSecureCoding:YES error:&scErr];
        CHECK(goodArrData != nil && badArrData != nil);

        scErr = nil;
        NSArray *goodArr = [NSKeyedUnarchiver unarchivedArrayOfObjectsOfClass:[NSString class] fromData:goodArrData error:&scErr];
        CHECK(goodArr != nil && scErr == nil && [goodArr isEqualToArray:@[@"alpha", @"beta"]]);

        scErr = nil;
        NSArray *badArr = [NSKeyedUnarchiver unarchivedArrayOfObjectsOfClass:[NSString class] fromData:badArrData error:&scErr];
        CHECK(badArr == nil && scErr != nil);

        NSData *goodDictData = [NSKeyedArchiver archivedDataWithRootObject:@{@"k": @"v"} requiringSecureCoding:YES error:&scErr];
        NSData *badValDictData = [NSKeyedArchiver archivedDataWithRootObject:@{@"k": @99} requiringSecureCoding:YES error:&scErr];
        NSData *badKeyDictData = [NSKeyedArchiver archivedDataWithRootObject:@{@1: @"v"} requiringSecureCoding:YES error:&scErr];
        CHECK(goodDictData != nil && badValDictData != nil && badKeyDictData != nil);

        scErr = nil;
        NSDictionary *goodDict = [NSKeyedUnarchiver unarchivedDictionaryWithKeysOfClass:[NSString class] objectsOfClass:[NSString class] fromData:goodDictData error:&scErr];
        CHECK(goodDict != nil && scErr == nil && [goodDict isEqualToDictionary:@{@"k": @"v"}]);

        scErr = nil;
        NSDictionary *badValDict = [NSKeyedUnarchiver unarchivedDictionaryWithKeysOfClass:[NSString class] objectsOfClass:[NSString class] fromData:badValDictData error:&scErr];
        CHECK(badValDict == nil && scErr != nil);

        scErr = nil;
        NSDictionary *badKeyDict = [NSKeyedUnarchiver unarchivedDictionaryWithKeysOfClass:[NSString class] objectsOfClass:[NSString class] fromData:badKeyDictData error:&scErr];
        CHECK(badKeyDict == nil && scErr != nil);

        /* Direct NSKeyedUnarchiver decodeArrayOfObjectsOfClass / decodeDictionaryWithKeysOfClass */
        scErr = nil;
        NSKeyedUnarchiver *u1 = [[NSKeyedUnarchiver alloc] initForReadingFromData:badArrData error:&scErr];
        u1.requiresSecureCoding = YES;
        CHECK(u1 != nil && [u1 decodeArrayOfObjectsOfClass:[NSString class] forKey:NSKeyedArchiveRootObjectKey] == nil && u1.error != nil);

        scErr = nil;
        NSKeyedUnarchiver *u2 = [[NSKeyedUnarchiver alloc] initForReadingFromData:badValDictData error:&scErr];
        u2.requiresSecureCoding = YES;
        CHECK(u2 != nil && [u2 decodeDictionaryWithKeysOfClass:[NSString class] objectsOfClass:[NSString class] forKey:NSKeyedArchiveRootObjectKey] == nil && u2.error != nil);

        /* AUD2-11: NIBArchive varint overflow negative tests */
        /* Case 1: class extra = 0x4000000000000000 (extra * 4 wraps to 0 in uint64_t) */
        NSMutableData *clsOverflowBody = [NSMutableData data];
        append_nib_varint(clsOverflowBody, 0);                        /* len = 0 */
        append_nib_varint(clsOverflowBody, 0x4000000000000000ULL);    /* extra * 4 wraps to 0 */
        NSData *nibClsOverflow = make_nib_archive(0, 50, 0, 50, 0, 50, 1, 50, clsOverflowBody);
        scErr = nil;
        CHECK([[NSKeyedUnarchiver alloc] initForReadingFromData:nibClsOverflow error:&scErr] == nil && scErr != nil);

        /* Case 2: key length = max 63-bit varint (0x7FFFFFFFFFFFFFFF) */
        NSMutableData *keyOverflowBody = [NSMutableData data];
        append_nib_varint(keyOverflowBody, 0x7FFFFFFFFFFFFFFFULL);
        NSData *nibKeyOverflow = make_nib_archive(0, 50, 1, 50, 0, 50, 0, 50, keyOverflowBody);
        scErr = nil;
        CHECK([[NSKeyedUnarchiver alloc] initForReadingFromData:nibKeyOverflow error:&scErr] == nil && scErr != nil);

        /* Case 3: value bytes (type 8) length = max 63-bit varint */
        NSMutableData *valOverflowBody = [NSMutableData data];
        append_nib_varint(valOverflowBody, 1);                        /* key len = 1 */
        [valOverflowBody appendBytes:"k" length:1];                   /* key = "k" */
        uint32_t oval3 = 50 + (uint32_t)[valOverflowBody length];
        append_nib_varint(valOverflowBody, 0);                        /* key index 0 */
        uint8_t vtype8 = 8;
        [valOverflowBody appendBytes:&vtype8 length:1];               /* V_BYTES */
        append_nib_varint(valOverflowBody, 0x7FFFFFFFFFFFFFFFULL);    /* extreme bytes length */
        NSData *nibValOverflow = make_nib_archive(0, 50, 1, 50, 1, oval3, 0, 50, valOverflowBody);
        scErr = nil;
        CHECK([[NSKeyedUnarchiver alloc] initForReadingFromData:nibValOverflow error:&scErr] == nil && scErr != nil);

        /* Case 4: object table vi/vc extreme varints */
        NSMutableData *objOverflowBody = [NSMutableData data];
        append_nib_varint(objOverflowBody, 2);                        /* cls name len = 2 */
        append_nib_varint(objOverflowBody, 0);                        /* extra = 0 */
        [objOverflowBody appendBytes:"A\0" length:2];
        uint32_t oobj4 = 50 + (uint32_t)[objOverflowBody length];
        append_nib_varint(objOverflowBody, 0);                        /* ci = 0 */
        append_nib_varint(objOverflowBody, 0x7FFFFFFFFFFFFFFFULL);    /* vi extreme */
        append_nib_varint(objOverflowBody, 0x7FFFFFFFFFFFFFFFULL);    /* vc extreme */
        NSData *nibObjOverflow = make_nib_archive(1, oobj4, 0, 50, 0, 50, 1, 50, objOverflowBody);
        scErr = nil;
        CHECK([[NSKeyedUnarchiver alloc] initForReadingFromData:nibObjOverflow error:&scErr] == nil && scErr != nil);
    }
    printf(fails ? "FOUNDATION2: %d FAILURES\n" : "FOUNDATION2 OK\n", fails);
    return fails;
}
