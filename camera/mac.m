#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#import <CoreImage/CoreImage.h>
#import <CoreMediaIO/CoreMediaIO.h>
#import <IOKit/IOKitLib.h>
#import <SystemExtensions/SystemExtensions.h>
#include <signal.h>
#include <unistd.h>

static NSString *const extensionID = @"com.github.nicknisi.knurl.camera.extension";
static NSString *const virtualID = @"E537B72D-8598-4CE1-B75F-413E825DE0D1";
static volatile sig_atomic_t stopping;
static void interrupted(int sig) { (void)sig; stopping = 1; }

static NSString *hex(NSString *value) {
    NSData *data = [value dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char *bytes = data.bytes;
    NSMutableString *result = [NSMutableString string];
    for (NSUInteger i = 0; i < data.length; ++i) [result appendFormat:@"%02x", bytes[i]];
    return result;
}

// AVFoundation doesn't expose the USB serial. Only join the two inventories
// when exactly one physical device has this vendor/product pair.
static NSDictionary *serials(void) {
    io_iterator_t iter;
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iter))
        return result;
    io_object_t service;
    while ((service = IOIteratorNext(iter))) {
        CFMutableDictionaryRef properties = NULL;
        if (!IORegistryEntryCreateCFProperties(service, &properties, NULL, 0)) {
            NSDictionary *p = CFBridgingRelease(properties);
            NSString *model = [NSString stringWithFormat:@"VendorID_%@ ProductID_%@", p[@"idVendor"], p[@"idProduct"]];
            NSString *serial = p[@"USB Serial Number"];
            if (result[model] || ![serial isKindOfClass:NSString.class] || !serial.length) result[model] = @"";
            else result[model] = [NSString stringWithFormat:@"usb:%04x:%04x:%@",
                [p[@"idVendor"] unsignedIntValue], [p[@"idProduct"] unsignedIntValue], hex(serial)];
        }
        IOObjectRelease(service);
    }
    IOObjectRelease(iter);
    return result;
}

static NSDictionary<NSString *, AVCaptureDevice *> *inventory(void) {
    NSArray *types = @[AVCaptureDeviceTypeBuiltInWideAngleCamera, AVCaptureDeviceTypeExternal];
    NSArray *devices = [AVCaptureDeviceDiscoverySession discoverySessionWithDeviceTypes:types
                           mediaType:AVMediaTypeVideo position:AVCaptureDevicePositionUnspecified].devices;
    NSDictionary *usb = serials();
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    NSMutableSet *duplicates = [NSMutableSet set];
    for (AVCaptureDevice *dev in devices) {
        if (!dev.connected || !dev.uniqueID.length || dev.transportType == 'virt' ||
            (dev.transportType != 'usb ' && ![dev.deviceType isEqual:AVCaptureDeviceTypeBuiltInWideAngleCamera])) continue;
        NSString *key = nil;
        NSRange prefix = [dev.modelID rangeOfString:@"VendorID_"];
        if (dev.transportType == 'usb ' && prefix.location != NSNotFound)
            key = usb[[dev.modelID substringFromIndex:prefix.location]];
        if (!key.length) key = [@"mac:" stringByAppendingString:hex(dev.uniqueID)];
        if (result[key]) [duplicates addObject:key];
        result[key] = dev;
    }
    [result removeObjectsForKeys:duplicates.allObjects];
    return result;
}

int32_t kn_cam_inventory(uint8_t *data, size_t capacity) {
    @autoreleasepool {
        NSDictionary<NSString *, AVCaptureDevice *> *devices = inventory();
        size_t used = 0;
        for (NSString *key in [devices.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            NSString *name = [[devices[key].localizedName componentsSeparatedByCharactersInSet:
                                NSCharacterSet.controlCharacterSet] componentsJoinedByString:@" "];
            int n = snprintf((char *)data + used, capacity - used, "%s\t%s\n", key.UTF8String, name.UTF8String);
            if (n < 0 || (size_t)n >= capacity - used) return -1;
            used += n;
        }
        return (int32_t)used;
    }
}

@interface Activation : NSObject <OSSystemExtensionRequestDelegate>
@property(nonatomic) int result;
@end

@implementation Activation
- (void)requestNeedsUserApproval:(OSSystemExtensionRequest *)request {
    (void)request;
    fprintf(stderr, "Allow Knurl Camera in System Settings > General > Login Items & Extensions > Camera Extensions.\n");
}
- (OSSystemExtensionReplacementAction)request:(OSSystemExtensionRequest *)request
    actionForReplacingExtension:(OSSystemExtensionProperties *)old withExtension:(OSSystemExtensionProperties *)next {
    (void)request; (void)old; (void)next;
    return OSSystemExtensionReplacementActionReplace;
}
- (void)request:(OSSystemExtensionRequest *)request didFailWithError:(NSError *)error {
    (void)request;
    fprintf(stderr, "Knurl Camera: %s\n", error.localizedDescription.UTF8String);
    self.result = -1;
}
- (void)request:(OSSystemExtensionRequest *)request didFinishWithResult:(OSSystemExtensionRequestResult)result {
    (void)request;
    fprintf(stderr, "Knurl Camera: %s\n", result == OSSystemExtensionRequestCompleted ?
            "request completed" : "restart macOS to finish");
    self.result = 1;
}
@end

static bool get(CMIOObjectID obj, UInt32 selector, UInt32 scope, void *value, UInt32 size) {
    CMIOObjectPropertyAddress a = {selector, scope, kCMIOObjectPropertyElementMain};
    UInt32 used = 0;
    return !CMIOObjectGetPropertyData(obj, &a, 0, NULL, size, &used, value) && used == size;
}

static NSString *property(CMIOObjectID obj, UInt32 selector) {
    CFStringRef value = NULL;
    if (!get(obj, selector, kCMIOObjectPropertyScopeGlobal, &value, sizeof(value)) || !value) return nil;
    return CFBridgingRelease(value);
}

static CMIODeviceID device;
static CMIOStreamID sink;

static bool findCamera(void) {
    CMIOObjectPropertyAddress a = {kCMIOHardwarePropertyDevices, kCMIOObjectPropertyScopeGlobal, 0};
    UInt32 size = 0;
    if (CMIOObjectGetPropertyDataSize(kCMIOObjectSystemObject, &a, 0, NULL, &size) ||
        !size || size > 4096) return false;
    CMIODeviceID ids[1024];
    if (!get(kCMIOObjectSystemObject, a.mSelector, a.mScope, ids, size)) return false;
    for (size_t i = 0; i < size / sizeof(*ids); i++) {
        if (![property(ids[i], kCMIODevicePropertyDeviceUID) isEqual:virtualID]) continue;
        if (!get(ids[i], kCMIODevicePropertyStreams, kCMIODevicePropertyScopeOutput, &sink, sizeof(sink))) continue;
        device = ids[i];
        return true;
    }
    return false;
}

@interface Sender : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate> {
    CMSimpleQueueRef queue;
    CVPixelBufferPoolRef pool;
    CIContext *context;
}
@property(atomic) uint64_t lastFrame;
@property(nonatomic, strong) AVCaptureSession *session;
@property(nonatomic, strong) dispatch_queue_t delivery;
@end

@implementation Sender
- (instancetype)init {
    if (!(self = [super init])) return nil;
    NSDictionary *attrs = @{(id)kCVPixelBufferWidthKey:@1280, (id)kCVPixelBufferHeightKey:@720,
        (id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferIOSurfacePropertiesKey:@{}};
    if (CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)attrs, &pool) ||
        CMIOStreamCopyBufferQueue(sink, NULL, NULL, &queue) || !queue) return nil;
    context = [CIContext contextWithOptions:@{kCIContextCacheIntermediates:@NO}];
    self.lastFrame = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    return self;
}
- (void)dealloc {
    if (pool) CFRelease(pool);
    if (queue) CFRelease(queue);
}
- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)sample
       fromConnection:(AVCaptureConnection *)connection {
    (void)output; (void)connection;
    @autoreleasepool {
        if (CMSimpleQueueGetFullness(queue) >= 1) return;
        CVPixelBufferRef original = CMSampleBufferGetImageBuffer(sample), pixel = NULL;
        NSDictionary *limit = @{(id)kCVPixelBufferPoolAllocationThresholdKey:@6};
        if (!original || CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(NULL, pool,
              (__bridge CFDictionaryRef)limit, &pixel)) return;
        CIImage *image = [CIImage imageWithCVPixelBuffer:original];
        CGFloat scale = MAX(1280.0 / image.extent.size.width, 720.0 / image.extent.size.height);
        image = [image imageByApplyingTransform:CGAffineTransformMakeScale(scale, scale)];
        image = [image imageByApplyingTransform:CGAffineTransformMakeTranslation(640-CGRectGetMidX(image.extent),
                                                                                360-CGRectGetMidY(image.extent))];
        [context render:image toCVPixelBuffer:pixel];
        CMVideoFormatDescriptionRef format = NULL;
        if (!CMVideoFormatDescriptionCreateForImageBuffer(NULL, pixel, &format)) {
            CMSampleTimingInfo timing = {CMTimeMake(1, 30), CMClockGetTime(CMClockGetHostTimeClock()), kCMTimeInvalid};
            CMSampleBufferRef frame = NULL;
            if (!CMSampleBufferCreateReadyWithImageBuffer(NULL, pixel, format, &timing, &frame)) {
                // CMIO consumes the reference on successful enqueue.
                if (CMSimpleQueueEnqueue(queue, frame)) CFRelease(frame);
                else self.lastFrame = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            }
            CFRelease(format);
        }
        CVPixelBufferRelease(pixel);
    }
}
@end

static Sender *sender;
static volatile sig_atomic_t denied;
static pid_t parent;
int32_t kn_menu(void);

int32_t kn_cam_start(const uint8_t *mode, size_t n) {
    @autoreleasepool {
        if (n == 4 && !memcmp(mode, "menu", 4)) return kn_menu();
        signal(SIGINT, interrupted);
        signal(SIGTERM, interrupted);
        if ((n == 7 && !memcmp(mode, "managed", 7)) || (n == 14 && !memcmp(mode, "desktop-camera", 14)))
            parent = getppid();
        if (parent || (n == 3 && !memcmp(mode, "run", 3))) {
            if (!findCamera()) {
                fprintf(stderr, "Knurl Camera isn't available. Run knurl camera install and approve the extension first.\n");
                return -1;
            }
            if (!parent) fprintf(stderr, "Select Knurl Camera in your video app. Ctrl+C to stop.\n");
            return 1;
        }
        [NSApplication sharedApplication];
        Activation *delegate = [Activation new];
        OSSystemExtensionRequest *request = n == 7 && !memcmp(mode, "install", 7)
            ? [OSSystemExtensionRequest activationRequestForExtension:extensionID queue:dispatch_get_main_queue()]
            : [OSSystemExtensionRequest deactivationRequestForExtension:extensionID queue:dispatch_get_main_queue()];
        request.delegate = delegate;
        [OSSystemExtensionManager.sharedManager submitRequest:request];
        while (!delegate.result && !stopping)
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
        return delegate.result == 1 ? 0 : -1;
    }
}

int32_t kn_cam_tick(void) {
    @autoreleasepool {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.4]];
        if (stopping || (parent && getppid() != parent)) return -1;
        NSString *state = property(device, 'knrq');
        if (!state) {
            if (sender) return 0;
            if (!findCamera()) return 0;
            state = property(device, 'knrq');
            if (!state) { fprintf(stderr, "Knurl Camera: incompatible camera extension\n"); return -2; }
        }
        if (![state isEqual:@"1"]) return 0;
        if (sender && (!sender.session.running ||
            clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - sender.lastFrame > 3000000000ULL)) return 2;
        return 1;
    }
}

bool kn_cam_open(const uint8_t *data, size_t n) {
    @autoreleasepool {
        NSString *key = [[NSString alloc] initWithBytes:data length:n encoding:NSUTF8StringEncoding];
        AVCaptureDevice *physical = inventory()[key];
        if (!physical || physical.inUseByAnotherApplication) return false;
        AVAuthorizationStatus status = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo];
        if (status != AVAuthorizationStatusAuthorized) {
            if (!denied) {
                denied = 1;
                if (status == AVAuthorizationStatusNotDetermined)
                    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL granted) { (void)granted; }];
                fprintf(stderr, "Allow camera access in Privacy & Security > Camera.\n");
            }
            return false;
        }
        AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:physical error:nil];
        AVCaptureSession *session = [AVCaptureSession new];
        if (!input || ![session canAddInput:input]) return false;
        [session addInput:input];
        if ([session canSetSessionPreset:AVCaptureSessionPreset1280x720])
            session.sessionPreset = AVCaptureSessionPreset1280x720;
        AVCaptureVideoDataOutput *output = [AVCaptureVideoDataOutput new];
        output.videoSettings = @{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA)};
        output.alwaysDiscardsLateVideoFrames = YES;
        Sender *next = [Sender new];
        if (!next || ![session canAddOutput:output]) return false;
        next.delivery = dispatch_queue_create("knurl.video", DISPATCH_QUEUE_SERIAL);
        [output setSampleBufferDelegate:next queue:next.delivery];
        [session addOutput:output];
        if (CMIODeviceStartStream(device, sink)) return false;
        next.session = session;
        sender = next;
        [session startRunning];
        return true;
    }
}

void kn_cam_stop(void) {
    @autoreleasepool {
        if (!sender) return;
        [sender.session stopRunning];
        AVCaptureVideoDataOutput *out = (AVCaptureVideoDataOutput *)sender.session.outputs.firstObject;
        [out setSampleBufferDelegate:nil queue:NULL];
        dispatch_sync(sender.delivery, ^{});
        CMIODeviceStopStream(device, sink);
        sender = nil;
    }
}
void kn_cam_close(void) { kn_cam_stop(); }
