/* scion: CoreLocation, in AppKit.dylib. The location is the host's (SCION_LOCATION, or its location service: GeoClue
   on Linux); an app is authorized when the host has a location service. No geocoding, heading, regions or visits. */
#pragma once
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
typedef double CLLocationDegrees, CLLocationAccuracy, CLLocationSpeed, CLLocationDirection, CLLocationDistance;
typedef struct { CLLocationDegrees latitude, longitude; } CLLocationCoordinate2D;
FOUNDATION_EXPORT const CLLocationAccuracy kCLLocationAccuracyBestForNavigation, kCLLocationAccuracyBest,
    kCLLocationAccuracyNearestTenMeters, kCLLocationAccuracyHundredMeters, kCLLocationAccuracyKilometer,
    kCLLocationAccuracyThreeKilometers, kCLLocationAccuracyReduced;
FOUNDATION_EXPORT const CLLocationDistance kCLDistanceFilterNone;
FOUNDATION_EXPORT const CLLocationCoordinate2D kCLLocationCoordinate2DInvalid;
FOUNDATION_EXPORT NSString *const kCLErrorDomain;
FOUNDATION_EXPORT CLLocationCoordinate2D CLLocationCoordinate2DMake(CLLocationDegrees latitude, CLLocationDegrees longitude);
FOUNDATION_EXPORT BOOL CLLocationCoordinate2DIsValid(CLLocationCoordinate2D coord);
typedef NS_ENUM(NSInteger, CLError) { kCLErrorLocationUnknown = 0, kCLErrorDenied = 1, kCLErrorNetwork = 2, kCLErrorGeocodeFoundNoResult = 8 };
typedef NS_ENUM(int, CLAuthorizationStatus) {
    kCLAuthorizationStatusNotDetermined = 0, kCLAuthorizationStatusRestricted, kCLAuthorizationStatusDenied,
    kCLAuthorizationStatusAuthorizedAlways, kCLAuthorizationStatusAuthorizedWhenInUse,
};
typedef NS_ENUM(NSInteger, CLAccuracyAuthorization) { CLAccuracyAuthorizationFullAccuracy = 0, CLAccuracyAuthorizationReducedAccuracy };

@interface CLLocation : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithLatitude:(CLLocationDegrees)latitude longitude:(CLLocationDegrees)longitude;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate altitude:(CLLocationDistance)altitude
                horizontalAccuracy:(CLLocationAccuracy)hAccuracy verticalAccuracy:(CLLocationAccuracy)vAccuracy timestamp:(NSDate *)timestamp;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate altitude:(CLLocationDistance)altitude
                horizontalAccuracy:(CLLocationAccuracy)hAccuracy verticalAccuracy:(CLLocationAccuracy)vAccuracy
                            course:(CLLocationDirection)course speed:(CLLocationSpeed)speed timestamp:(NSDate *)timestamp;
@property (readonly) CLLocationCoordinate2D coordinate;
@property (readonly) CLLocationDistance altitude;
@property (readonly) CLLocationAccuracy horizontalAccuracy, verticalAccuracy;
@property (readonly) CLLocationDirection course;
@property (readonly) CLLocationSpeed speed;
@property (readonly, copy) NSDate *timestamp;
- (CLLocationDistance)distanceFromLocation:(CLLocation *)location;
@end

@class CLLocationManager;
@protocol CLLocationManagerDelegate <NSObject>
@optional
- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray<CLLocation *> *)locations;
- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error;
- (void)locationManagerDidChangeAuthorization:(CLLocationManager *)manager;
- (void)locationManager:(CLLocationManager *)manager didChangeAuthorizationStatus:(CLAuthorizationStatus)status;
@end

@interface CLLocationManager : NSObject
+ (BOOL)locationServicesEnabled;
+ (CLAuthorizationStatus)authorizationStatus;
@property (readonly) CLAuthorizationStatus authorizationStatus;
@property (readonly) CLAccuracyAuthorization accuracyAuthorization;
@property (weak, nullable) id<CLLocationManagerDelegate> delegate;
@property CLLocationAccuracy desiredAccuracy;
@property CLLocationDistance distanceFilter;
@property (readonly, copy, nullable) CLLocation *location;
- (void)requestWhenInUseAuthorization;
- (void)requestAlwaysAuthorization;
- (void)startUpdatingLocation;
- (void)stopUpdatingLocation;
- (void)requestLocation;
@end

@class CLPlacemark;
typedef void (^CLGeocodeCompletionHandler)(NSArray<CLPlacemark *> *_Nullable placemarks, NSError *_Nullable error);
@interface CLPlacemark : NSObject <NSCopying, NSSecureCoding>
@property (readonly, copy, nullable) CLLocation *location;
@property (readonly, copy, nullable) NSString *name, *locality, *country, *ISOcountryCode;
@end
@interface CLGeocoder : NSObject
- (void)reverseGeocodeLocation:(CLLocation *)location completionHandler:(CLGeocodeCompletionHandler)completionHandler;
- (void)geocodeAddressString:(NSString *)addressString completionHandler:(CLGeocodeCompletionHandler)completionHandler;
- (void)cancelGeocode;
@property (readonly, getter=isGeocoding) BOOL geocoding;
@end
NS_ASSUME_NONNULL_END
