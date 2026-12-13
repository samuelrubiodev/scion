/* location.m — CoreLocation: the host's location (PROC_LOCATION: SCION_LOCATION, or GeoClue on Linux). An app is
 * authorized when the host has a location service; updates are polled from it once a second, and the delegate hears
 * on the main queue. No geocoding (an error), heading, regions, beacons or visits. */
#import <Foundation/Foundation.h>
#import <CoreLocation/CoreLocation.h>
#include <math.h>
#include "../hostcalls.h"
int64_t _scion_location(struct dlocation *l, int timeout_ms);

const CLLocationAccuracy kCLLocationAccuracyBestForNavigation = -2, kCLLocationAccuracyBest = -1, kCLLocationAccuracyNearestTenMeters = 10,
    kCLLocationAccuracyHundredMeters = 100, kCLLocationAccuracyKilometer = 1000, kCLLocationAccuracyThreeKilometers = 3000,
    kCLLocationAccuracyReduced = 3000;
const CLLocationDistance kCLDistanceFilterNone = -1;
const CLLocationCoordinate2D kCLLocationCoordinate2DInvalid = {-180, -180};
NSString *const kCLErrorDomain = @"kCLErrorDomain";
CLLocationCoordinate2D CLLocationCoordinate2DMake(CLLocationDegrees lat, CLLocationDegrees lon) { CLLocationCoordinate2D c = {lat, lon}; return c; }
BOOL CLLocationCoordinate2DIsValid(CLLocationCoordinate2D c) { return fabs(c.latitude) <= 90 && fabs(c.longitude) <= 180; }

/* ======================================================================= CLLocation */
@implementation CLLocation {
    CLLocationCoordinate2D _c; CLLocationDistance _alt; CLLocationAccuracy _hacc, _vacc; CLLocationDirection _course;
    CLLocationSpeed _speed; NSDate *_time;
}
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)c altitude:(CLLocationDistance)alt horizontalAccuracy:(CLLocationAccuracy)h
                  verticalAccuracy:(CLLocationAccuracy)v course:(CLLocationDirection)course speed:(CLLocationSpeed)speed timestamp:(NSDate *)t {
    if (!(self = [super init])) return nil;
    _c = c; _alt = alt; _hacc = h; _vacc = v; _course = course; _speed = speed; _time = [t copy];
    return self;
}
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)c altitude:(CLLocationDistance)alt horizontalAccuracy:(CLLocationAccuracy)h
                  verticalAccuracy:(CLLocationAccuracy)v timestamp:(NSDate *)t {
    return [self initWithCoordinate:c altitude:alt horizontalAccuracy:h verticalAccuracy:v course:-1 speed:-1 timestamp:t];
}
- (instancetype)initWithLatitude:(CLLocationDegrees)lat longitude:(CLLocationDegrees)lon {
    return [self initWithCoordinate:CLLocationCoordinate2DMake(lat, lon) altitude:0 horizontalAccuracy:0 verticalAccuracy:-1 timestamp:[NSDate date]];
}
- (instancetype)init { return [self initWithLatitude:0 longitude:0]; }
- (void)dealloc { [_time release]; [super dealloc]; }
- (id)copyWithZone:(NSZone *)z { return [self retain]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)k {
    [k encodeDouble:_c.latitude forKey:@"kCLLocationCodingKeyCoordinateLatitude"]; [k encodeDouble:_c.longitude forKey:@"kCLLocationCodingKeyCoordinateLongitude"];
    [k encodeDouble:_alt forKey:@"kCLLocationCodingKeyAltitude"]; [k encodeDouble:_hacc forKey:@"kCLLocationCodingKeyHorizontalAccuracy"];
    [k encodeDouble:_vacc forKey:@"kCLLocationCodingKeyVerticalAccuracy"]; [k encodeDouble:_course forKey:@"kCLLocationCodingKeyCourse"];
    [k encodeDouble:_speed forKey:@"kCLLocationCodingKeySpeed"]; [k encodeObject:_time forKey:@"kCLLocationCodingKeyTimestamp"];
}
- (instancetype)initWithCoder:(NSCoder *)k {
    return [self initWithCoordinate:CLLocationCoordinate2DMake([k decodeDoubleForKey:@"kCLLocationCodingKeyCoordinateLatitude"], [k decodeDoubleForKey:@"kCLLocationCodingKeyCoordinateLongitude"])
                           altitude:[k decodeDoubleForKey:@"kCLLocationCodingKeyAltitude"] horizontalAccuracy:[k decodeDoubleForKey:@"kCLLocationCodingKeyHorizontalAccuracy"]
                   verticalAccuracy:[k decodeDoubleForKey:@"kCLLocationCodingKeyVerticalAccuracy"] course:[k decodeDoubleForKey:@"kCLLocationCodingKeyCourse"]
                              speed:[k decodeDoubleForKey:@"kCLLocationCodingKeySpeed"] timestamp:[k decodeObjectOfClass:[NSDate class] forKey:@"kCLLocationCodingKeyTimestamp"] ?: [NSDate date]];
}
- (CLLocationCoordinate2D)coordinate { return _c; }
- (CLLocationDistance)altitude { return _alt; }
- (CLLocationAccuracy)horizontalAccuracy { return _hacc; }
- (CLLocationAccuracy)verticalAccuracy { return _vacc; }
- (CLLocationDirection)course { return _course; }
- (CLLocationSpeed)speed { return _speed; }
- (NSDate *)timestamp { return _time; }
/* along the surface of a sphere of the Earth's mean radius (haversine) */
- (CLLocationDistance)distanceFromLocation:(CLLocation *)o {
    double r = M_PI / 180, la1 = _c.latitude * r, la2 = o.coordinate.latitude * r, dla = la2 - la1, dlo = (o.coordinate.longitude - _c.longitude) * r;
    double h = sin(dla / 2) * sin(dla / 2) + cos(la1) * cos(la2) * sin(dlo / 2) * sin(dlo / 2);
    return 2 * 6371008.8 * asin(fmin(1, sqrt(h)));
}
- (NSString *)description {
    return [NSString stringWithFormat:@"<%+.8f,%+.8f> +/- %.2fm (speed %.2f mps / course %.2f) @ %@", _c.latitude, _c.longitude, _hacc, _speed, _course, _time];
}
@end

/* ======================================================================= CLLocationManager */
static CLLocation *host_location(int timeout_ms, int64_t *err) {
    struct dlocation l;
    *err = _scion_location(&l, timeout_ms);
    if (*err) return nil;
    return [[[CLLocation alloc] initWithCoordinate:CLLocationCoordinate2DMake(l.lat, l.lon) altitude:l.alt horizontalAccuracy:l.hacc
                                  verticalAccuracy:l.vacc course:l.course speed:l.speed timestamp:[NSDate dateWithTimeIntervalSince1970:l.time_ms / 1000.0]] autorelease];
}
/* a location service there? Asked once (no wait for a fix) */
static CLAuthorizationStatus host_status(void) {
    static int s = -1;
    if (s < 0) { int64_t e; host_location(0, &e); s = e == -D_EACCES ? kCLAuthorizationStatusDenied : kCLAuthorizationStatusAuthorizedAlways; }
    return (CLAuthorizationStatus)s;
}

@implementation CLLocationManager {
    id _delegate;   /* not retained */
    CLLocation *_last;
    CLLocationAccuracy _accuracy; CLLocationDistance _filter;
    unsigned _generation;   /* bumped by stop: a running update loop sees it and ends */
    BOOL _updating;
}
+ (BOOL)locationServicesEnabled { return host_status() != kCLAuthorizationStatusDenied; }
+ (CLAuthorizationStatus)authorizationStatus { return host_status(); }
- (instancetype)init {
    if (!(self = [super init])) return nil;
    _accuracy = kCLLocationAccuracyBest; _filter = kCLDistanceFilterNone;
    [self retain];
    dispatch_async(dispatch_get_main_queue(), ^{ [self _mwAuthorizationChanged]; [self release]; });   /* as on a Mac: once, after creation */
    return self;
}
- (void)dealloc { [_last release]; [super dealloc]; }
- (id)delegate { return _delegate; }
- (void)setDelegate:(id)d { _delegate = d; }
- (CLAuthorizationStatus)authorizationStatus { return host_status(); }
- (CLAccuracyAuthorization)accuracyAuthorization { return CLAccuracyAuthorizationFullAccuracy; }
- (CLLocationAccuracy)desiredAccuracy { return _accuracy; }
- (void)setDesiredAccuracy:(CLLocationAccuracy)a { _accuracy = a; }
- (CLLocationDistance)distanceFilter { return _filter; }
- (void)setDistanceFilter:(CLLocationDistance)f { _filter = f; }
- (CLLocation *)location { @synchronized(self) { return [[_last retain] autorelease]; } }
- (void)requestWhenInUseAuthorization { [self retain]; dispatch_async(dispatch_get_main_queue(), ^{ [self _mwAuthorizationChanged]; [self release]; }); }
- (void)requestAlwaysAuthorization { [self requestWhenInUseAuthorization]; }
- (void)_mwAuthorizationChanged {
    id d = _delegate;
    if ([d respondsToSelector:@selector(locationManagerDidChangeAuthorization:)]) [d locationManagerDidChangeAuthorization:self];
    else if ([d respondsToSelector:@selector(locationManager:didChangeAuthorizationStatus:)]) [d locationManager:self didChangeAuthorizationStatus:host_status()];
}
/* on the main queue: a new location (kept, and told unless it moved less than the distance filter), or an error */
- (void)_mwDeliver:(CLLocation *)l error:(int64_t)e force:(BOOL)force {
    id d = _delegate;
    if (l) {
        CLLocation *prev = self.location;
        @synchronized(self) { [_last release]; _last = [l retain]; }
        if (!force && prev && _filter > 0 && [l distanceFromLocation:prev] < _filter) return;
        if ([d respondsToSelector:@selector(locationManager:didUpdateLocations:)]) [d locationManager:self didUpdateLocations:@[l]];
    } else if ([d respondsToSelector:@selector(locationManager:didFailWithError:)])
        [d locationManager:self didFailWithError:[NSError errorWithDomain:kCLErrorDomain code:e == -D_EACCES ? kCLErrorDenied : kCLErrorLocationUnknown userInfo:nil]];
}
- (void)requestLocation {
    [self retain];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        int64_t e; CLLocation *l = [host_location(10000, &e) retain];
        dispatch_async(dispatch_get_main_queue(), ^{ [self _mwDeliver:l error:e force:YES]; [l release]; [self release]; });
    });
}
- (void)startUpdatingLocation {
    unsigned gen;
    @synchronized(self) { if (_updating) return; _updating = YES; gen = _generation; }
    [self retain];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        for (BOOL first = YES;; first = NO) {
            @synchronized(self) { if (_generation != gen) break; }
            int64_t e; CLLocation *l = [host_location(10000, &e) retain];
            BOOL report = l || first || e == -D_EACCES;   /* "unknown" is told once, as on a Mac it can be ignored */
            if (report) dispatch_async(dispatch_get_main_queue(), ^{
                BOOL live; @synchronized(self) { live = _generation == gen; }
                if (live) [self _mwDeliver:l error:e force:first];
                [l release];
            });
            else [l release];
            if (e == -D_EACCES) break;
            [NSThread sleepForTimeInterval:1];
        }
        @synchronized(self) { if (_generation == gen) _updating = NO; }
        [self release];
    });
}
- (void)stopUpdatingLocation { @synchronized(self) { _generation++; _updating = NO; } }
- (void)startMonitoringSignificantLocationChanges { [self startUpdatingLocation]; }
- (void)stopMonitoringSignificantLocationChanges { [self stopUpdatingLocation]; }
@end

/* ======================================================================= CLGeocoder, CLPlacemark */
@implementation CLPlacemark
- (id)copyWithZone:(NSZone *)z { return [self retain]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)k { }
- (instancetype)initWithCoder:(NSCoder *)k { return [self init]; }
- (CLLocation *)location { return nil; }
- (NSString *)name { return nil; }
- (NSString *)locality { return nil; }
- (NSString *)country { return nil; }
- (NSString *)ISOcountryCode { return nil; }
@end
/* ponytail: no geocoding service: every request ends with "no result" */
@implementation CLGeocoder
- (void)_mwNoResult:(CLGeocodeCompletionHandler)h {
    h = [h copy];
    dispatch_async(dispatch_get_main_queue(), ^{ h(nil, [NSError errorWithDomain:kCLErrorDomain code:kCLErrorGeocodeFoundNoResult userInfo:nil]); [h release]; });
}
- (void)reverseGeocodeLocation:(CLLocation *)l completionHandler:(CLGeocodeCompletionHandler)h { [self _mwNoResult:h]; }
- (void)reverseGeocodeLocation:(CLLocation *)l preferredLocale:(NSLocale *)loc completionHandler:(CLGeocodeCompletionHandler)h { [self _mwNoResult:h]; }
- (void)geocodeAddressString:(NSString *)s completionHandler:(CLGeocodeCompletionHandler)h { [self _mwNoResult:h]; }
- (void)cancelGeocode { }
- (BOOL)isGeocoding { return NO; }
@end
