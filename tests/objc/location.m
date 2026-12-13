/* location.m: CoreLocation with the location SCION_LOCATION sets (40.4168,-3.7038, 25 m, 650 m up): a one-shot request,
 * continuous updates, distances, archiving, and the geocoder's "no result". With the argument "off" (and
 * SCION_LOCATION=off) the app is denied. Prints LOCATION OK. */
#import <Foundation/Foundation.h>
#import <CoreLocation/CoreLocation.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

static int fails;
#define CHECK(c, ...) do { if (!(c)) { printf("FAIL line %d: ", __LINE__); printf(__VA_ARGS__); printf("\n"); fails++; } } while (0)

@interface Del : NSObject <CLLocationManagerDelegate>
@property int auths, updates; @property (strong) CLLocation *last; @property (strong) NSError *error;
@end
@implementation Del
- (void)locationManagerDidChangeAuthorization:(CLLocationManager *)m { self.auths++; }
- (void)locationManager:(CLLocationManager *)m didUpdateLocations:(NSArray<CLLocation *> *)l { self.updates++; self.last = l.lastObject; }
- (void)locationManager:(CLLocationManager *)m didFailWithError:(NSError *)e { self.error = e; }
@end

static void spin(BOOL (^done)(void)) {
    for (int i = 0; i < 100 && !done(); i++) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        BOOL off = argc > 1 && !strcmp(argv[1], "off");
        CLLocationManager *m = [CLLocationManager new];
        Del *d = [Del new];
        m.delegate = d;
        spin(^{ return (BOOL)(d.auths > 0); });
        CHECK(d.auths == 1, "the delegate hears the authorization once (%d)", d.auths);
        if (off) {
            CHECK(m.authorizationStatus == kCLAuthorizationStatusDenied && ![CLLocationManager locationServicesEnabled], "denied without a location");
            [m requestLocation];
            spin(^{ return (BOOL)(d.error != nil); });
            CHECK([d.error.domain isEqualToString:kCLErrorDomain] && d.error.code == kCLErrorDenied && !d.updates, "requestLocation fails: denied (%ld)", (long)d.error.code);
            printf(fails ? "LOCATION FAIL\n" : "LOCATION OK\n");
            return fails;
        }
        CHECK(m.authorizationStatus == kCLAuthorizationStatusAuthorizedAlways && [CLLocationManager locationServicesEnabled], "authorized");

        [m requestLocation];
        spin(^{ return (BOOL)(d.updates > 0 || d.error); });
        CLLocation *l = d.last;
        CHECK(d.updates == 1 && fabs(l.coordinate.latitude - 40.4168) < 1e-9 && fabs(l.coordinate.longitude + 3.7038) < 1e-9, "requestLocation (%d: %s)", d.updates, l.description.UTF8String);
        CHECK(l.horizontalAccuracy == 25 && l.altitude == 650 && fabs([l.timestamp timeIntervalSinceNow]) < 60, "accuracy, altitude, time");
        CHECK([m.location.timestamp isEqual:l.timestamp], "the manager keeps the last location");

        d.updates = 0;
        [m startUpdatingLocation];
        spin(^{ return (BOOL)(d.updates > 0); });
        [m stopUpdatingLocation];
        CHECK(d.updates >= 1, "startUpdatingLocation delivers (%d)", d.updates);

        CLLocation *madrid = [[CLLocation alloc] initWithLatitude:40.4168 longitude:-3.7038];
        CLLocation *barcelona = [[CLLocation alloc] initWithLatitude:41.3874 longitude:2.1686];
        double km = [madrid distanceFromLocation:barcelona] / 1000;
        CHECK(km > 500 && km < 510, "Madrid to Barcelona: %.1f km", km);
        CHECK(CLLocationCoordinate2DIsValid(l.coordinate) && !CLLocationCoordinate2DIsValid(kCLLocationCoordinate2DInvalid), "coordinates are checked");

        NSData *arch = [NSKeyedArchiver archivedDataWithRootObject:l requiringSecureCoding:YES error:nil];
        CLLocation *back = [NSKeyedUnarchiver unarchivedObjectOfClass:[CLLocation class] fromData:arch error:nil];
        CHECK(back && back.coordinate.latitude == l.coordinate.latitude && back.altitude == 650, "archived and back");

        __block NSError *ge = nil;
        [[CLGeocoder new] reverseGeocodeLocation:madrid completionHandler:^(NSArray *p, NSError *e) { ge = e; }];
        spin(^{ return (BOOL)(ge != nil); });
        CHECK(ge.code == kCLErrorGeocodeFoundNoResult, "the geocoder finds nothing (%ld)", (long)ge.code);
        printf(fails ? "LOCATION FAIL\n" : "LOCATION OK\n");
    }
    return fails;
}
