// Throwaway for spoonjoy-apple#767. Loaded into the unchanged app by the walk. A GitHub-hosted simulator gets no push
// token from Apple, so this answers the app's request for one with a made-up token, and writes down each push request
// the app sends to Spoonjoy and what the server answered. The app's own code is untouched.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <UserNotifications/UserNotifications.h>

static void note(NSString *text) {
    const char *path = getenv("SEE_WIRE");
    if (!path) return;
    FILE *file = fopen(path, "a");
    if (!file) return;
    NSISO8601DateFormatter *clock = [NSISO8601DateFormatter new];
    fprintf(file, "[%s] %s\n", [clock stringFromDate:NSDate.date].UTF8String, text.UTF8String);
    fclose(file);
}

static void answer(NSURLSessionTask *task, NSString *what, int left) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_global_queue(0, 0), ^{
        if (task.state == NSURLSessionTaskStateCompleted || left == 0) {
            NSInteger status = [task.response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)task.response).statusCode : 0;
            note([NSString stringWithFormat:@"%@ -> %ld %@", what, (long)status, task.error.localizedDescription ?: @""]);
        } else {
            answer(task, what, left - 1);
        }
    });
}

static void openNotificationSettings(CFNotificationCenterRef c, void *o, CFNotificationName n, const void *x, CFDictionaryRef i) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIApplication.sharedApplication openURL:[NSURL URLWithString:UIApplicationOpenNotificationSettingsURLString] options:@{} completionHandler:^(BOOL ok) {
            note([NSString stringWithFormat:@"opened this app's page in System Settings: %d", ok]);
        }];
    });
}

__attribute__((constructor)) static void start(void) {
    note([NSString stringWithFormat:@"stand-in loaded into %@ %@", NSBundle.mainBundle.bundleIdentifier, NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"]]);
    Method push = class_getInstanceMethod(UIApplication.class, @selector(registerForRemoteNotifications));
    method_setImplementation(push, imp_implementationWithBlock(^(UIApplication *app) {
        unsigned char bytes[32];
        for (int i = 0; i < 32; i++) bytes[i] = (unsigned char)(i + 1);
        NSData *token = [NSData dataWithBytes:bytes length:32];
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL listens = [app.delegate respondsToSelector:@selector(application:didRegisterForRemoteNotificationsWithDeviceToken:)];
            note([NSString stringWithFormat:@"app asked for a push token; app takes the answer: %d", listens]);
            [app.delegate application:app didRegisterForRemoteNotificationsWithDeviceToken:token];
        });
    }));
    Method ask = class_getInstanceMethod(UNUserNotificationCenter.class, @selector(requestAuthorizationWithOptions:completionHandler:));
    void (*asked)(id, SEL, UNAuthorizationOptions, id) = (void *)method_getImplementation(ask);
    method_setImplementation(ask, imp_implementationWithBlock(^(id center, UNAuthorizationOptions options, id done) {
        note(@"app asked iOS for permission");
        asked(center, @selector(requestAuthorizationWithOptions:completionHandler:), options, done);
    }));
    NSURLSessionTask *sample = [NSURLSession.sharedSession dataTaskWithURL:[NSURL URLWithString:@"http://localhost/"]];
    Method resume = class_getInstanceMethod(object_getClass(sample), @selector(resume));
    void (*resumed)(id, SEL) = (void *)method_getImplementation(resume);
    method_setImplementation(resume, imp_implementationWithBlock(^(NSURLSessionTask *task) {
        NSURLRequest *request = task.originalRequest;
        if ([request.URL.path containsString:@"apns-devices"] || [request.URL.path containsString:@"revoke"] || [request.URL.path containsString:@"logout"]) {
            NSString *body = @"";
            if ([request.URL.path containsString:@"apns-devices"] && request.HTTPBody) {
                NSMutableDictionary *sent = [([NSJSONSerialization JSONObjectWithData:request.HTTPBody options:0 error:nil] ?: @{}) mutableCopy];
                body = [NSString stringWithFormat:@"platform %@, environment %@", sent[@"platform"], sent[@"environment"]];
            }
            NSString *what = [NSString stringWithFormat:@"%@ %@ %@", request.HTTPMethod, request.URL.path, body];
            note([@"sent " stringByAppendingString:what]);
            answer(task, what, 60);
        }
        resumed(task, @selector(resume));
    }));
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, openNotificationSettings, CFSTR("see.openNotificationSettings"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
}
