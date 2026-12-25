// Gives a hosted Mac a Retina (2x) main display, so photographs of the Mac app come out as sharp as on a real one: a
// hosted Mac draws at 1x. CoreGraphics' virtual display is private API, so this is for CI only and never ships.
//
//   clang -fobjc-arc -framework Foundation -framework CoreGraphics retina-display.m -o retina-display
//   ./retina-display <width in points> <height in points> &     # the display lasts as long as the process
//
// Prints "ready" once the display is the main one at 2x; exits 1, saying why, if that can't be had.
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)rate;
@end
@interface CGVirtualDisplaySettings : NSObject
@property(nonatomic) unsigned int hiDPI;
@property(nonatomic, strong) NSArray<CGVirtualDisplayMode *> *modes;
@end
@interface CGVirtualDisplayDescriptor : NSObject
@property(nonatomic, strong) dispatch_queue_t queue;
@property(nonatomic, copy) NSString *name;
@property(nonatomic) unsigned int maxPixelsWide, maxPixelsHigh, vendorID, productID, serialNum;
@property(nonatomic) CGSize sizeInMillimeters;
@end
@interface CGVirtualDisplay : NSObject
@property(nonatomic, readonly) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

static int fail(NSString *why) {
    fprintf(stderr, "%s\n", why.UTF8String);
    return 1;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 3) return fail(@"usage: retina-display <width> <height>");
        unsigned int width = atoi(argv[1]), height = atoi(argv[2]);
        for (NSString *name in @[@"CGVirtualDisplay", @"CGVirtualDisplayMode", @"CGVirtualDisplaySettings", @"CGVirtualDisplayDescriptor"]) {
            if (!NSClassFromString(name)) return fail([name stringByAppendingString:@" is not on this macOS"]);
        }
        CGVirtualDisplayDescriptor *descriptor = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
        descriptor.queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
        descriptor.name = @"Retina capture";
        descriptor.maxPixelsWide = width * 2;
        descriptor.maxPixelsHigh = height * 2;
        descriptor.sizeInMillimeters = CGSizeMake(width * 0.2, height * 0.2);
        descriptor.vendorID = 0x5350;
        descriptor.productID = 1;
        descriptor.serialNum = 1;
        CGVirtualDisplay *display = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:descriptor];
        if (!display) return fail(@"macOS would not create a virtual display");
        Class Mode = NSClassFromString(@"CGVirtualDisplayMode");
        CGVirtualDisplaySettings *settings = [NSClassFromString(@"CGVirtualDisplaySettings") new];
        settings.hiDPI = 1;
        settings.modes = @[[[Mode alloc] initWithWidth:width * 2 height:height * 2 refreshRate:60],
                           [[Mode alloc] initWithWidth:width height:height refreshRate:60]];
        if (![display applySettings:settings]) return fail(@"the virtual display refused its settings");
        [NSThread sleepForTimeInterval:3];

        NSDictionary *all = @{(__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes: @YES};
        NSArray *modes = CFBridgingRelease(CGDisplayCopyAllDisplayModes(display.displayID, (__bridge CFDictionaryRef)all));
        CGDisplayModeRef wanted = NULL;
        for (id mode in modes) {
            CGDisplayModeRef each = (__bridge CGDisplayModeRef)mode;
            printf("mode %zux%zu points, %zux%zu pixels\n", CGDisplayModeGetWidth(each), CGDisplayModeGetHeight(each),
                   CGDisplayModeGetPixelWidth(each), CGDisplayModeGetPixelHeight(each));
            if (CGDisplayModeGetWidth(each) == width && CGDisplayModeGetPixelWidth(each) == width * 2) wanted = each;
        }
        if (!wanted) return fail(@"the virtual display has no 2x mode at that size");

        CGDirectDisplayID old = CGMainDisplayID();
        CGDisplayConfigRef change;
        CGBeginDisplayConfiguration(&change);
        CGConfigureDisplayWithDisplayMode(change, display.displayID, wanted, NULL);
        CGConfigureDisplayOrigin(change, display.displayID, 0, 0);
        if (old != display.displayID) CGConfigureDisplayOrigin(change, old, (int32_t)width, 0);
        CGError error = CGCompleteDisplayConfiguration(change, kCGConfigureForSession);
        if (error != kCGErrorSuccess) return fail([NSString stringWithFormat:@"macOS refused the arrangement (%d)", error]);
        [NSThread sleepForTimeInterval:3];
        if (CGMainDisplayID() != display.displayID) return fail(@"the virtual display did not become the main one");
        printf("ready\n");
        fflush(stdout);
        [[NSRunLoop currentRunLoop] addPort:[NSPort port] forMode:NSDefaultRunLoopMode];
        [[NSRunLoop currentRunLoop] run];
    }
    return 0;
}
