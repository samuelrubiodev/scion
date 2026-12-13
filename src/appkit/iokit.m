/* IOKit: the I/O Registry holds no services here (no SMC, no accelerators, no Bluetooth controller), so lookups
 * find nothing and opening fails as on a machine without that hardware. Power sources are real: the host's
 * battery and mains state (PROC_STATS) in IOPowerSources' dictionaries. */
#import <Foundation/Foundation.h>
#include "../hostcalls.h"
int64_t _scion_stats(struct dstats *s);

typedef uint32_t io_object_t;
enum { kIOReturnSuccess = 0, kIOReturnUnsupported = (int)0xe00002c7, kIOReturnNotFound = (int)0xe00002f0 };
const uint32_t kIOMasterPortDefault = 0, kIOMainPortDefault = 0;

CFMutableDictionaryRef IOServiceMatching(const char *name) {
    return (CFMutableDictionaryRef)[@{ @"IOProviderClass": @(name ?: "") } mutableCopy];
}
CFMutableDictionaryRef IOServiceNameMatching(const char *name) {
    return (CFMutableDictionaryRef)[@{ @"IONameMatch": @(name ?: "") } mutableCopy];
}
/* the matching dictionary is consumed */
io_object_t IOServiceGetMatchingService(uint32_t port, CFDictionaryRef m) { if (m) CFRelease(m); return 0; }
int IOServiceGetMatchingServices(uint32_t port, CFDictionaryRef m, io_object_t *it) { if (m) CFRelease(m); *it = 0; return kIOReturnSuccess; }
io_object_t IOIteratorNext(io_object_t it) { return 0; }
int IOObjectRelease(io_object_t o) { return kIOReturnSuccess; }
int IOObjectRetain(io_object_t o) { return kIOReturnSuccess; }
int IOServiceOpen(io_object_t s, uint32_t task, uint32_t type, io_object_t *c) { *c = 0; return kIOReturnNotFound; }
int IOServiceClose(io_object_t c) { return kIOReturnSuccess; }
int IOConnectCallStructMethod(io_object_t c, uint32_t sel, const void *in, size_t inn, void *out, size_t *outn) { return kIOReturnUnsupported; }
int IORegistryEntryCreateCFProperties(io_object_t e, CFMutableDictionaryRef *p, CFAllocatorRef a, uint32_t opt) { *p = NULL; return kIOReturnNotFound; }
CFTypeRef IORegistryEntryCreateCFProperty(io_object_t e, CFStringRef key, CFAllocatorRef a, uint32_t opt) { return NULL; }
int IOPMCopyCPUPowerStatus(CFDictionaryRef *d) { *d = NULL; return kIOReturnNotFound; }
int IOPMGetThermalWarningLevel(uint32_t *level) { return kIOReturnNotFound; }   /* "not published" */

/* IOPowerSources: the info blob is the list of sources itself, each source its description */
CFTypeRef IOPSCopyPowerSourcesInfo(void) {
    struct dstats s; memset(&s, 0, sizeof s);
    _scion_stats(&s);
    NSMutableArray *a = [NSMutableArray array];
    if (s.bat_percent >= 0)
        [a addObject:@{ @"Name": @"InternalBattery-0", @"Type": @"InternalBattery", @"Transport Type": @"Internal",
                        @"Is Present": @YES, @"Current Capacity": @(s.bat_percent), @"Max Capacity": @100,
                        @"Is Charging": @(s.bat_charging != 0), @"Is Charged": @(s.bat_ac && s.bat_percent >= 100),
                        @"Power Source State": s.bat_ac ? @"AC Power" : @"Battery Power",
                        @"Time to Empty": @(s.bat_ac || s.bat_minutes < 0 ? -1 : s.bat_minutes), @"Time to Full Charge": @-1,
                        @"BatteryHealth": @"Good" }];
    return (CFTypeRef)[a copy];
}
CFArrayRef IOPSCopyPowerSourcesList(CFTypeRef blob) { return blob ? (CFArrayRef)CFRetain(blob) : NULL; }
CFDictionaryRef IOPSGetPowerSourceDescription(CFTypeRef blob, CFTypeRef ps) { return (CFDictionaryRef)ps; }
CFStringRef IOPSGetProvidingPowerSourceType(CFTypeRef blob) {
    struct dstats s; memset(&s, 0, sizeof s);
    _scion_stats(&s);
    return (CFStringRef)(s.bat_percent < 0 || s.bat_ac ? @"AC Power" : @"Battery Power");
}

/* the Swift overlay (libswiftIOKit): kIOReturnNotPrivileged as an Int32 getter (no arguments, so the C convention) */
int32_t mw_kIOReturnNotPrivileged(void) __asm__("_$s5IOKit22kIOReturnNotPrivilegeds5Int32Vvg");
int32_t mw_kIOReturnNotPrivileged(void) { return (int32_t)0xe00002c1; }
