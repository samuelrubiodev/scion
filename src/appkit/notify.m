/* notify.m — UserNotifications (local notifications: always authorized; a request is delivered when its trigger fires:
 * the host shows it — a balloon/toast on Windows, notify-send on Linux — and it is written to the log) and
 * NSHapticFeedbackManager (no trackpad to drive). */
#import "internal.h"
#import <UserNotifications/UserNotifications.h>
#include <stdio.h>

/* ======================================================================= UserNotifications */
@implementation UNNotificationSound { @public NSString *_name; }
+ (UNNotificationSound *)defaultSound { return [self soundNamed:@"default"]; }
+ (instancetype)soundNamed:(NSString *)n { UNNotificationSound *s = [[self new] autorelease]; s->_name = [n copy]; return s; }
- (void)dealloc { [_name release]; [super dealloc]; }
- (id)copyWithZone:(NSZone *)z { return [self retain]; }
@end

@implementation UNNotificationContent {
@protected
    NSString *_title, *_subtitle, *_body, *_thread, *_category; NSNumber *_badge; UNNotificationSound *_sound; NSDictionary *_info;
}
- (void)dealloc {
    [_title release]; [_subtitle release]; [_body release]; [_thread release]; [_category release];
    [_badge release]; [_sound release]; [_info release]; [super dealloc];
}
- (NSString *)title { return _title ?: @""; }
- (NSString *)subtitle { return _subtitle ?: @""; }
- (NSString *)body { return _body ?: @""; }
- (NSString *)threadIdentifier { return _thread ?: @""; }
- (NSString *)categoryIdentifier { return _category ?: @""; }
- (NSNumber *)badge { return _badge; }
- (UNNotificationSound *)sound { return _sound; }
- (NSDictionary *)userInfo { return _info ?: @{}; }
- (id)_mwCopyAs:(Class)c {
    UNNotificationContent *n = [c new];
    n->_title = [_title copy]; n->_subtitle = [_subtitle copy]; n->_body = [_body copy]; n->_thread = [_thread copy];
    n->_category = [_category copy]; n->_badge = [_badge copy]; n->_sound = [_sound retain]; n->_info = [_info copy];
    return n;
}
- (id)copyWithZone:(NSZone *)z { return [self _mwCopyAs:[UNNotificationContent class]]; }
- (id)mutableCopyWithZone:(NSZone *)z { return [self _mwCopyAs:[UNMutableNotificationContent class]]; }
@end
@implementation UNMutableNotificationContent
#define SET(name, ivar) - (void)name:(id)v { id o = ivar; ivar = [v copy]; [o release]; }
SET(setTitle, _title) SET(setSubtitle, _subtitle) SET(setBody, _body) SET(setThreadIdentifier, _thread)
SET(setCategoryIdentifier, _category) SET(setBadge, _badge) SET(setUserInfo, _info)
#undef SET
- (void)setSound:(UNNotificationSound *)s { [_sound release]; _sound = [s retain]; }
@end

@implementation UNNotificationTrigger
- (BOOL)repeats { return NO; }
- (id)copyWithZone:(NSZone *)z { return [self retain]; }
@end
@implementation UNTimeIntervalNotificationTrigger { NSTimeInterval _t; BOOL _repeats; }
+ (instancetype)triggerWithTimeInterval:(NSTimeInterval)t repeats:(BOOL)r {
    UNTimeIntervalNotificationTrigger *x = [[self new] autorelease]; x->_t = t; x->_repeats = r; return x;
}
- (NSTimeInterval)timeInterval { return _t; }
- (BOOL)repeats { return _repeats; }
@end

@implementation UNNotificationRequest { NSString *_id; UNNotificationContent *_content; UNNotificationTrigger *_trigger; }
+ (instancetype)requestWithIdentifier:(NSString *)i content:(UNNotificationContent *)c trigger:(UNNotificationTrigger *)t {
    UNNotificationRequest *r = [[self new] autorelease];
    r->_id = [i copy]; r->_content = [c copy]; r->_trigger = [t retain];
    return r;
}
- (void)dealloc { [_id release]; [_content release]; [_trigger release]; [super dealloc]; }
- (NSString *)identifier { return _id; }
- (UNNotificationContent *)content { return _content; }
- (UNNotificationTrigger *)trigger { return _trigger; }
- (id)copyWithZone:(NSZone *)z { return [self retain]; }
@end
@implementation UNNotification { NSDate *_date; UNNotificationRequest *_request; }
- (instancetype)_mwInitWithRequest:(UNNotificationRequest *)r { if ((self = [super init])) { _request = [r retain]; _date = [NSDate new]; } return self; }
- (void)dealloc { [_date release]; [_request release]; [super dealloc]; }
- (NSDate *)date { return _date; }
- (UNNotificationRequest *)request { return _request; }
- (id)copyWithZone:(NSZone *)z { return [self retain]; }
@end

@implementation UNNotificationSettings
- (UNAuthorizationStatus)authorizationStatus { return UNAuthorizationStatusAuthorized; }
- (UNNotificationSetting)soundSetting { return UNNotificationSettingEnabled; }
- (UNNotificationSetting)badgeSetting { return UNNotificationSettingEnabled; }
- (UNNotificationSetting)alertSetting { return UNNotificationSettingEnabled; }
- (UNNotificationSetting)notificationCenterSetting { return UNNotificationSettingEnabled; }
- (id)copyWithZone:(NSZone *)z { return [self retain]; }
@end

/* completion handlers run on a background queue, as Apple's do */
static void mw_later(void (^b)(void)) { dispatch_async(dispatch_get_global_queue(0, 0), b); }
@implementation UNUserNotificationCenter { NSMutableArray *_pending, *_delivered; id _delegate; }
@synthesize delegate = _delegate;
+ (UNUserNotificationCenter *)currentNotificationCenter {
    static UNUserNotificationCenter *c;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [self new]; c->_pending = [NSMutableArray new]; c->_delivered = [NSMutableArray new]; });
    return c;
}
- (void)requestAuthorizationWithOptions:(UNAuthorizationOptions)o completionHandler:(void (^)(BOOL, NSError *))h {
    if (h) { h = [[h copy] autorelease]; mw_later(^{ h(YES, nil); }); }
}
- (void)getNotificationSettingsWithCompletionHandler:(void (^)(UNNotificationSettings *))h {
    if (h) { h = [[h copy] autorelease]; mw_later(^{ h([[UNNotificationSettings new] autorelease]); }); }
}
- (void)_mwDeliver:(UNNotificationRequest *)r {
    @synchronized (self) {
        if (![_pending containsObject:r]) return;   /* removed before it fired */
        [_pending removeObject:r];
        UNNotification *n = [[UNNotification alloc] _mwInitWithRequest:r];
        [_delivered addObject:n]; [n release];
    }
    UNNotificationContent *c = r.content;
    fprintf(stderr, "[notification] %s%s%s%s%s\n", c.title.UTF8String, c.subtitle.length ? " — " : "", c.subtitle.UTF8String,
            c.body.length ? ": " : "", c.body.UTF8String);
    NSString *body = c.subtitle.length ? [NSString stringWithFormat:@"%@\n%@", c.subtitle, c.body] : c.body;
    NSString *app = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleName"] ?: [[NSProcessInfo processInfo] processName];
    ui(UI_NOTIFY, U(c.title.UTF8String), U(body.UTF8String), U(app.UTF8String), 0, 0);
}
- (void)addNotificationRequest:(UNNotificationRequest *)r withCompletionHandler:(void (^)(NSError *))h {
    @synchronized (self) {   /* a request with the same identifier replaces the pending one */
        for (UNNotificationRequest *p in [[_pending copy] autorelease]) if ([p.identifier isEqual:r.identifier]) [_pending removeObject:p];
        [_pending addObject:r];
    }
    NSTimeInterval t = [r.trigger isKindOfClass:[UNTimeIntervalNotificationTrigger class]] ? ((UNTimeIntervalNotificationTrigger *)r.trigger).timeInterval : 0;
    [r retain];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self _mwDeliver:r]; [r release]; });
    if (h) { h = [[h copy] autorelease]; mw_later(^{ h(nil); }); }
}
- (void)getPendingNotificationRequestsWithCompletionHandler:(void (^)(NSArray *))h {
    NSArray *a; @synchronized (self) { a = [[_pending copy] autorelease]; }
    h = [[h copy] autorelease]; mw_later(^{ h(a); });
}
- (void)getDeliveredNotificationsWithCompletionHandler:(void (^)(NSArray *))h {
    NSArray *a; @synchronized (self) { a = [[_delivered copy] autorelease]; }
    h = [[h copy] autorelease]; mw_later(^{ h(a); });
}
- (void)removePendingNotificationRequestsWithIdentifiers:(NSArray *)ids {
    @synchronized (self) { [_pending filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(UNNotificationRequest *r, NSDictionary *b) { return ![ids containsObject:r.identifier]; }]]; }
}
- (void)removeAllPendingNotificationRequests { @synchronized (self) { [_pending removeAllObjects]; } }
- (void)removeDeliveredNotificationsWithIdentifiers:(NSArray *)ids {
    @synchronized (self) { [_delivered filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(UNNotification *n, NSDictionary *b) { return ![ids containsObject:n.request.identifier]; }]]; }
}
- (void)removeAllDeliveredNotifications { @synchronized (self) { [_delivered removeAllObjects]; } }
- (void)setNotificationCategories:(NSSet *)c { }
- (void)setBadgeCount:(NSInteger)n withCompletionHandler:(void (^)(NSError *))h {
    /* ponytail: no Dock badge to set */
    if (h) { h = [[h copy] autorelease]; mw_later(^{ h(nil); }); }
}
@end

/* tests: the last notification the host was asked to show, "title\nbody" */
int mw_notify_test_last(char *buf, int cap) { return (int)ui(UI_TEST, 9, U(buf), (uint64_t)cap, 0, 0); }

/* ======================================================================= NSHapticFeedbackManager */
@interface _MWHapticPerformer : NSObject <NSHapticFeedbackPerformer> @end
@implementation _MWHapticPerformer
- (void)performFeedbackPattern:(NSHapticFeedbackPattern)p performanceTime:(NSHapticFeedbackPerformanceTime)t { }
@end
@implementation NSHapticFeedbackManager
+ (id<NSHapticFeedbackPerformer>)defaultPerformer { static _MWHapticPerformer *p; if (!p) p = [_MWHapticPerformer new]; return p; }
@end
