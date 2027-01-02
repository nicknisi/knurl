#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#import <CoreImage/CoreImage.h>
#import <CoreMediaIO/CoreMediaIO.h>
#import <IOKit/IOKitLib.h>
#import <SystemExtensions/SystemExtensions.h>
#import "pipeline.h"
#import "preview.h"
#import "update.h"
#import "uvc.h"
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <os/lock.h>
#include <signal.h>
#include <stdatomic.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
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

// AVFoundation doesn't expose USB serial numbers directly. Look up each USB
// device in IOKit by its exact (VendorID, ProductID, locationID) so identical
// models with distinct hardware serials (such as two Studio Displays) each get
// a stable, port-independent usb:vid:pid:serial ID. When a single physical USB
// camera has no serial (such as Insta360 Link 2C), assign a port-independent
// usb:vid:pid ID so moving USB-C/Thunderbolt ports never duplicates it.
static void usbLookup(NSMutableDictionary<NSString *, NSString *> *byLoc,
                      NSMutableDictionary<NSString *, NSString *> *byModel) {
    io_iterator_t iter;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iter))
        return;
    NSMutableDictionary<NSString *, NSNumber *> *modelCount = [NSMutableDictionary dictionary];
    io_object_t service;
    while ((service = IOIteratorNext(iter))) {
        CFMutableDictionaryRef properties = NULL;
        if (!IORegistryEntryCreateCFProperties(service, &properties, NULL, 0)) {
            NSDictionary *p = CFBridgingRelease(properties);
            NSNumber *vidN = p[@"idVendor"];
            NSNumber *pidN = p[@"idProduct"];
            if ([vidN isKindOfClass:NSNumber.class] && [pidN isKindOfClass:NSNumber.class]) {
                unsigned vid = vidN.unsignedIntValue;
                unsigned pid = pidN.unsignedIntValue;
                NSString *model = [NSString stringWithFormat:@"VendorID_%u ProductID_%u", vid, pid];
                modelCount[model] = @([modelCount[model] integerValue] + 1);
                NSString *serial = p[@"USB Serial Number"];
                BOOL hasSerial = [serial isKindOfClass:NSString.class] && serial.length > 0;
                NSString *key = hasSerial
                    ? [NSString stringWithFormat:@"usb:%04x:%04x:%@", vid, pid, hex(serial)]
                    : [NSString stringWithFormat:@"usb:%04x:%04x", vid, pid];
                NSNumber *locN = p[@"locationID"];
                if (hasSerial && [locN isKindOfClass:NSNumber.class]) {
                    NSString *locKey = [NSString stringWithFormat:@"%@:%u", model, locN.unsignedIntValue];
                    byLoc[locKey] = key;
                }
                if (byModel[model]) byModel[model] = @"";
                else byModel[model] = key;
            }
        }
        IOObjectRelease(service);
    }
    IOObjectRelease(iter);
    for (NSString *model in modelCount) {
        if ([modelCount[model] integerValue] > 1) byModel[model] = @"";
    }
}

static NSDictionary<NSString *, AVCaptureDevice *> *inventory(void) {
    NSArray *types = @[AVCaptureDeviceTypeBuiltInWideAngleCamera, AVCaptureDeviceTypeExternal];
    NSArray *devices = [AVCaptureDeviceDiscoverySession discoverySessionWithDeviceTypes:types
                           mediaType:AVMediaTypeVideo position:AVCaptureDevicePositionUnspecified].devices;
    NSMutableDictionary<NSString *, NSString *> *byLoc = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *byModel = [NSMutableDictionary dictionary];
    usbLookup(byLoc, byModel);
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    NSMutableSet *duplicates = [NSMutableSet set];
    for (AVCaptureDevice *dev in devices) {
        if (!dev.connected || dev.suspended || !dev.uniqueID.length || dev.transportType == 'virt' ||
            (dev.transportType != 'usb ' && ![dev.deviceType isEqual:AVCaptureDeviceTypeBuiltInWideAngleCamera])) continue;
        NSString *key = nil;
        NSRange prefix = [dev.modelID rangeOfString:@"VendorID_"];
        if (dev.transportType == 'usb ' && prefix.location != NSNotFound) {
            NSString *model = [dev.modelID substringFromIndex:prefix.location];
            uint32_t loc = 0;
            if (kn_uvc_location_from_unique_id(dev.uniqueID.UTF8String, &loc)) {
                key = byLoc[[NSString stringWithFormat:@"%@:%u", model, loc]];
            }
            if (!key.length) key = byModel[model];
        }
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
            AVCaptureDevice *dev = devices[key];
            NSString *name = [[dev.localizedName componentsSeparatedByCharactersInSet:
                                NSCharacterSet.controlCharacterSet] componentsJoinedByString:@" "];
            NSString *alias = @"";
            // Studio Displays report BuiltInWideAngleCamera but use USB transport.
            if (dev.transportType != 'usb ' && [dev.deviceType isEqual:AVCaptureDeviceTypeBuiltInWideAngleCamera]) alias = @"builtin";
            else if ([key hasPrefix:@"usb:"]) alias = [@"mac:" stringByAppendingString:hex(dev.uniqueID)];
            int n = snprintf((char *)data + used, capacity - used, "%s\t%s\t%s\n",
                             key.UTF8String, name.UTF8String, alias.UTF8String);
            if (n < 0 || (size_t)n >= capacity - used) return -1;
            used += (size_t)n;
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

static const struct { int w; int h; const char *label; } kFormats[3] = {
    { 1280, 720, "720p" },
    { 1920, 1080, "1080p" },
    { 3840, 2160, "4K" },
};

static int requestedFormatIndex(void) {
    NSString *fmt = property(device, 'knrf');
    if (!fmt) return 0; // Backwards-compatible with older 720p-only extension
    int idx = fmt.intValue;
    return (idx >= 0 && idx < 3) ? idx : 1;
}

static CMTime supportedDuration(AVCaptureDeviceFormat *fmt, int fps) {
    for (AVFrameRateRange *r in fmt.videoSupportedFrameRateRanges) {
        // A fixed-rate UVC mode may report 60.00 fps but reject exactly 1/60.
        if (r.minFrameRate <= fps * 1.0011 && r.maxFrameRate >= fps * 0.9989) {
            return CMTimeMaximum(r.minFrameDuration, CMTimeMinimum(r.maxFrameDuration, CMTimeMake(1, fps)));
        }
    }
    return kCMTimeInvalid;
}

static int selectDeviceFormat(AVCaptureDevice *physical, int targetW, int targetH, int requestedFPS) {
    AVCaptureDeviceFormat *bestMeet = nil;
    int fps = 30;
    int64_t bestMeetArea = INT64_MAX;
    double bestMeetRatioDiff = 1e9;
    AVCaptureDeviceFormat *bestMax = nil;
    int64_t bestMaxArea = 0;
    double targetRatio = (double)targetW / (double)targetH;

    for (AVCaptureDeviceFormat *fmt in physical.formats) {
        CMVideoDimensions d = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription);
        if (d.width <= 0 || d.height <= 0) continue;
        bool fast = requestedFPS == 60 && targetW <= 1920 && targetH <= 1080 &&
                    d.width >= targetW && d.height >= targetH && CMTIME_IS_VALID(supportedDuration(fmt, 60));
        if (!fast && !CMTIME_IS_VALID(supportedDuration(fmt, 30))) continue;
        int64_t area = (int64_t)d.width * (int64_t)d.height;
        double ratioDiff = fabs(((double)d.width / (double)d.height) - targetRatio);
        if (d.width >= targetW && d.height >= targetH) {
            int rate = fast ? 60 : 30;
            if (rate > fps || (rate == fps && (area < bestMeetArea || (area == bestMeetArea && ratioDiff < bestMeetRatioDiff)))) {
                fps = rate;
                bestMeet = fmt;
                bestMeetArea = area;
                bestMeetRatioDiff = ratioDiff;
            }
        }
        if (area > bestMaxArea) {
            bestMax = fmt;
            bestMaxArea = area;
        }
    }

    AVCaptureDeviceFormat *chosen = bestMeet ?: bestMax;
    if (!chosen) return 30;
    @try {
        physical.activeFormat = chosen;
        CMTime frameDuration = supportedDuration(chosen, fps);
        physical.activeVideoMinFrameDuration = frameDuration;
        physical.activeVideoMaxFrameDuration = frameDuration;
    } @catch (NSException *exception) {
        fprintf(stderr, "Knurl Camera: capture format rejected: %s\n", exception.reason.UTF8String);
        return 0;
    }
    return fps;
}

@interface Sender : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate> {
    CMSimpleQueueRef queue;
    CVPixelBufferPoolRef pool;
    KnPipeline *pipeline;
}
@property(atomic) uint64_t lastFrame;
@property(nonatomic) int formatIndex;
@property(nonatomic) int requestedFPS;
@property(nonatomic) int fps;
@property(nonatomic, strong) AVCaptureSession *session;
@property(nonatomic, strong) dispatch_queue_t delivery;
- (instancetype)initWithFormatIndex:(int)fmtIndex pipeline:(KnPipeline *)pipe;
@end

// CoreMediaIO returns NULL queue when queueAlteredProc is NULL on macOS 15+.
static void sinkQueueAltered(CMIOStreamID stream, void *token, void *refCon) {
    (void)stream; (void)token; (void)refCon;
}

static void syncSinkFormat(int fmtIndex) {
    if (!sink || fmtIndex < 0 || fmtIndex >= 3) return;
    CMVideoFormatDescriptionRef desc = NULL;
    if (CMVideoFormatDescriptionCreate(NULL, kCVPixelFormatType_32BGRA,
                                       kFormats[fmtIndex].w, kFormats[fmtIndex].h,
                                       NULL, &desc) == 0 && desc) {
        CMIOObjectPropertyAddress a = {
            kCMIOStreamPropertyFormatDescription,
            kCMIOObjectPropertyScopeGlobal,
            kCMIOObjectPropertyElementMain
        };
        CMIOObjectSetPropertyData(sink, &a, 0, NULL, sizeof(desc), &desc);
        CFRelease(desc);
    }
}

@implementation Sender
- (instancetype)initWithFormatIndex:(int)fmtIndex pipeline:(KnPipeline *)pipe {
    if (!(self = [super init])) return nil;
    if (fmtIndex < 0 || fmtIndex >= 3) fmtIndex = 0;
    self.formatIndex = fmtIndex;
    pipeline = pipe;
    int w = kFormats[fmtIndex].w;
    int h = kFormats[fmtIndex].h;
    syncSinkFormat(fmtIndex);
    NSDictionary *attrs = @{
        (id)kCVPixelBufferWidthKey: @(w),
        (id)kCVPixelBufferHeightKey: @(h),
        (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
        (id)kCVPixelBufferIOSurfacePropertiesKey: @{}
    };
    CVReturn poolErr = CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)attrs, &pool);
    OSStatus qErr = poolErr ? 0 : CMIOStreamCopyBufferQueue(sink, sinkQueueAltered, NULL, &queue);
    if (poolErr || qErr || !queue) {
        fprintf(stderr, "Knurl Camera: sink queue failed (pool=%d cmio=%d queue=%p)\n",
                (int)poolErr, (int)qErr, (void *)queue);
        return nil;
    }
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
        // Cap pooled buffers at 4 so 4K 32BGRA stays bounded (~130 MB).
        NSDictionary *limit = @{(id)kCVPixelBufferPoolAllocationThresholdKey: @4};
        if (!original || CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(NULL, pool,
              (__bridge CFDictionaryRef)limit, &pixel)) return;
        bool ok = pipeline ? kn_pipeline_render(pipeline, original, pixel) : false;
        if (ok) {
            CMVideoFormatDescriptionRef format = NULL;
            if (!CMVideoFormatDescriptionCreateForImageBuffer(NULL, pixel, &format)) {
                CMSampleTimingInfo timing = {CMTimeMake(1, self.fps), CMClockGetTime(CMClockGetHostTimeClock()), kCMTimeInvalid};
                CMSampleBufferRef frame = NULL;
                if (!CMSampleBufferCreateReadyWithImageBuffer(NULL, pixel, format, &timing, &frame)) {
                    // CMIO consumes the reference on successful enqueue.
                    if (CMSimpleQueueEnqueue(queue, frame)) CFRelease(frame);
                    else self.lastFrame = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                }
                CFRelease(format);
            }
        }
        CVPixelBufferRelease(pixel);
    }
}
@end

static Sender *sender;
static KnPipeline *sharedPipeline;
static KnUvcDevice *activeUvc;
static os_unfair_lock stateLock = OS_UNFAIR_LOCK_INIT;
static dispatch_queue_t uvcStateQueue;
static NSString *activeCamID;
static NSString *activeCamName;
static int activeFmtIndexCached;
static NSString *lastUvcJson;
static NSDictionary *savedPipelineDict;
static NSString *watchedConfigPath;
static time_t watchedMtime;
static ino_t watchedIno;
static atomic_bool reloadRequested;
static int ipcListenFd = -1;
static char ipcSocketPath[PATH_MAX];
static dispatch_source_t ipcAcceptSource;
static dispatch_queue_t ipcQueue;
static dispatch_semaphore_t ipcClosedSem;
static id connectObserver;
static id disconnectObserver;
static volatile sig_atomic_t denied;
static pid_t parent;
int32_t kn_menu(void);

static dispatch_queue_t uvcQueue(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ uvcStateQueue = dispatch_queue_create("knurl.camera.uvc_state", DISPATCH_QUEUE_SERIAL); });
    return uvcStateQueue;
}

static void ensurePipeline(void) {
    if (!sharedPipeline) sharedPipeline = kn_pipeline_create();
}

static NSDictionary *mergeDict(NSDictionary *base, NSDictionary *patch) {
    NSMutableDictionary *out = [NSMutableDictionary dictionaryWithDictionary:base ?: @{}];
    for (id key in patch) {
        id val = patch[key];
        if ([val isKindOfClass:NSDictionary.class] && [out[key] isKindOfClass:NSDictionary.class]) {
            out[key] = mergeDict(out[key], val);
        } else if (val == NSNull.null) {
            [out removeObjectForKey:key];
        } else {
            out[key] = val;
        }
    }
    return out;
}

static void applyPipelineDict(NSDictionary *dict) {
    ensurePipeline();
    if (!dict) return;
    NSData *data = [NSJSONSerialization dataWithJSONObject:dict options:0 error:nil];
    if (!data) return;
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (json) kn_pipeline_configure(sharedPipeline, json.UTF8String);
}

static NSString *queryControlsJsonForTarget(NSString *targetID, NSString **resolvedID, NSString **resolvedName) {
    NSDictionary<NSString *, AVCaptureDevice *> *devs = inventory();
    os_unfair_lock_lock(&stateLock);
    NSString *curID = activeCamID;
    os_unfair_lock_unlock(&stateLock);

    AVCaptureDevice *chosen = nil;
    NSString *chosenKey = nil;
    if (targetID.length) {
        chosenKey = targetID;
        chosen = devs[targetID];
        if (!chosen) {
            if (resolvedID) *resolvedID = targetID;
            if (resolvedName) *resolvedName = @"";
            return @"{}";
        }
    } else if (curID.length && devs[curID]) {
        chosenKey = curID;
        chosen = devs[curID];
    } else {
        for (NSString *k in [devs.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            AVCaptureDevice *d = devs[k];
            if (d.transportType == 'usb ') {
                chosenKey = k;
                chosen = d;
                break;
            }
        }
    }
    if (resolvedID) *resolvedID = chosenKey ?: @"";
    if (resolvedName) *resolvedName = chosen.localizedName ?: @"";
    if (!chosen) return @"{}";

    __block NSString *result = @"{}";
    NSString *uniqueID = chosen.uniqueID;
    dispatch_sync(uvcQueue(), ^{
        char buf[16384];
        os_unfair_lock_lock(&stateLock);
        NSString *liveID = activeCamID;
        os_unfair_lock_unlock(&stateLock);
        if (activeUvc && liveID && [liveID isEqualToString:chosenKey]) {
            int32_t n = kn_uvc_controls_json(activeUvc, buf, sizeof(buf));
            if (n > 0) result = [[NSString alloc] initWithBytes:buf length:(NSUInteger)n encoding:NSUTF8StringEncoding] ?: @"{}";
            return;
        }
        uint32_t loc = 0;
        if (!kn_uvc_location_from_unique_id(uniqueID.UTF8String, &loc)) return;
        KnUvcDevice *tmp = kn_uvc_open(loc);
        if (!tmp) return;
        int32_t n = kn_uvc_controls_json(tmp, buf, sizeof(buf));
        kn_uvc_close(tmp);
        if (n > 0) result = [[NSString alloc] initWithBytes:buf length:(NSUInteger)n encoding:NSUTF8StringEncoding] ?: @"{}";
    });
    return result;
}

static void applyUvcLivePatch(NSDictionary *uvcPatch, NSString *targetID) {
    if (![uvcPatch isKindOfClass:NSDictionary.class] || !uvcPatch.count) return;
    NSData *data = [NSJSONSerialization dataWithJSONObject:uvcPatch options:0 error:nil];
    if (!data) return;
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!json) return;
    dispatch_sync(uvcQueue(), ^{
        os_unfair_lock_lock(&stateLock);
        NSString *liveID = activeCamID;
        os_unfair_lock_unlock(&stateLock);
        if (activeUvc && (!targetID.length || [targetID isEqualToString:liveID])) {
            kn_uvc_apply_json(activeUvc, json.UTF8String);
            return;
        }
        NSDictionary<NSString *, AVCaptureDevice *> *devs = inventory();
        AVCaptureDevice *chosen = targetID.length ? devs[targetID] : nil;
        if (!chosen) return;
        uint32_t loc = 0;
        if (!kn_uvc_location_from_unique_id(chosen.uniqueID.UTF8String, &loc)) return;
        KnUvcDevice *tmp = kn_uvc_open(loc);
        if (!tmp) return;
        kn_uvc_apply_json(tmp, json.UTF8String);
        kn_uvc_close(tmp);
    });
}

static void handleIpcClient(int fd) {
    @autoreleasepool {
        uid_t euid = (uid_t)-1;
        gid_t egid = (gid_t)-1;
        if (getpeereid(fd, &euid, &egid) != 0 || euid != getuid()) {
            close(fd);
            return;
        }
        int one = 1;
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
        struct timeval tv = { .tv_sec = 0, .tv_usec = 250000 };
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

        char buf[65536];
        size_t used = 0;
        while (used < sizeof(buf) - 1) {
            ssize_t r = read(fd, buf + used, sizeof(buf) - 1 - used);
            if (r <= 0) break;
            used += (size_t)r;
            if (memchr(buf, '\n', used)) break;
        }
        buf[used] = 0;

        NSString *reply = @"{\"ok\":false}\n";
        NSData *reqData = [NSData dataWithBytes:buf length:used];
        NSDictionary *req = [NSJSONSerialization JSONObjectWithData:reqData options:0 error:nil];
        if ([req isKindOfClass:NSDictionary.class]) {
            NSString *cmd = req[@"cmd"];
            if ([cmd isEqualToString:@"reload"]) {
                atomic_store(&reloadRequested, true);
                reply = @"{\"ok\":true}\n";
            } else if ([cmd isEqualToString:@"clear_preview"]) {
                os_unfair_lock_lock(&stateLock);
                NSDictionary *base = savedPipelineDict;
                os_unfair_lock_unlock(&stateLock);
                if (base) applyPipelineDict(base);
                reply = @"{\"ok\":true}\n";
            } else if ([cmd isEqualToString:@"preview_patch"]) {
                NSDictionary *pipePatch = req[@"pipeline"];
                if ([pipePatch isKindOfClass:NSDictionary.class]) {
                    os_unfair_lock_lock(&stateLock);
                    NSDictionary *base = savedPipelineDict;
                    os_unfair_lock_unlock(&stateLock);
                    applyPipelineDict(mergeDict(base, pipePatch));
                }
                NSDictionary *uvcPatch = req[@"uvc"];
                if ([uvcPatch isKindOfClass:NSDictionary.class]) {
                    NSString *target = [req[@"camera_id"] isKindOfClass:NSString.class] ? req[@"camera_id"] : nil;
                    applyUvcLivePatch(uvcPatch, target);
                }
                reply = @"{\"ok\":true}\n";
            } else if ([cmd isEqualToString:@"get_state"]) {
                NSString *target = [req[@"camera_id"] isKindOfClass:NSString.class] ? req[@"camera_id"] : nil;
                NSString *cid = nil, *cname = nil;
                NSString *uvcJson = queryControlsJsonForTarget(target, &cid, &cname);
                id uvcObj = [NSJSONSerialization JSONObjectWithData:[uvcJson dataUsingEncoding:NSUTF8StringEncoding]
                                                            options:0 error:nil] ?: @{};
                os_unfair_lock_lock(&stateLock);
                NSString *liveID = activeCamID ?: @"";
                NSString *liveName = activeCamName ?: @"";
                int fmtIdx = activeFmtIndexCached;
                os_unfair_lock_unlock(&stateLock);
                if (fmtIdx < 0 || fmtIdx >= 3) fmtIdx = 0;
                NSDictionary *state = @{
                    @"ok": @YES,
                    @"active_camera_id": liveID,
                    @"active_camera_name": liveName,
                    @"queried_camera_id": cid ?: @"",
                    @"queried_camera_name": cname ?: @"",
                    @"format": [NSString stringWithUTF8String:kFormats[fmtIdx].label],
                    @"width": @(kFormats[fmtIdx].w),
                    @"height": @(kFormats[fmtIdx].h),
                    @"uvc": uvcObj,
                };
                NSData *outData = [NSJSONSerialization dataWithJSONObject:state options:0 error:nil];
                if (outData) {
                    NSMutableData *line = [outData mutableCopy];
                    [line appendBytes:"\n" length:1];
                    reply = [[NSString alloc] initWithData:line encoding:NSUTF8StringEncoding] ?: reply;
                }
            }
        }
        NSData *replyBytes = [reply dataUsingEncoding:NSUTF8StringEncoding];
        if (replyBytes.length) {
            const uint8_t *p = replyBytes.bytes;
            size_t left = replyBytes.length;
            while (left > 0) {
                ssize_t w = write(fd, p, left);
                if (w <= 0) break;
                p += w;
                left -= (size_t)w;
            }
        }
        close(fd);
    }
}

static void startIpcServer(void) {
    if (ipcListenFd >= 0) return;
    const char *dir = getenv("TMPDIR");
    if (!dir || *dir != '/') dir = "/tmp";
    int n = snprintf(ipcSocketPath, sizeof(ipcSocketPath), "%s/knurl-cam-%u.sock", dir, (unsigned)getuid());
    if (n <= 0 || (size_t)n >= sizeof(ipcSocketPath)) { ipcSocketPath[0] = 0; return; }
    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    if ((size_t)n >= sizeof(addr.sun_path)) { ipcSocketPath[0] = 0; return; }
    addr.sun_family = AF_UNIX;
    memcpy(addr.sun_path, ipcSocketPath, (size_t)n + 1);

    // Only unlink a stale socket; never hijack an actively listening worker.
    struct stat st;
    if (lstat(ipcSocketPath, &st) == 0) {
        if (!S_ISSOCK(st.st_mode) || st.st_uid != getuid()) { ipcSocketPath[0] = 0; return; }
        int probe = socket(AF_UNIX, SOCK_STREAM, 0);
        if (probe >= 0) {
            fcntl(probe, F_SETFL, O_NONBLOCK);
            int cr = connect(probe, (struct sockaddr *)&addr, sizeof(addr));
            int err = errno;
            close(probe);
            if (cr == 0 || err == EINPROGRESS || err == EAGAIN) {
                ipcSocketPath[0] = 0;
                return;
            }
            if (err == ECONNREFUSED) unlink(ipcSocketPath);
        }
    }

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) { ipcSocketPath[0] = 0; return; }
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    fcntl(fd, F_SETFL, O_NONBLOCK);
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        close(fd);
        ipcSocketPath[0] = 0;
        return;
    }
    if (chmod(ipcSocketPath, 0600) != 0 || listen(fd, 8) != 0) {
        close(fd);
        unlink(ipcSocketPath);
        ipcSocketPath[0] = 0;
        return;
    }
    ipcListenFd = fd;
    ipcQueue = dispatch_queue_create("knurl.camera.ipc", DISPATCH_QUEUE_SERIAL);
    ipcClosedSem = dispatch_semaphore_create(0);
    ipcAcceptSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, ipcQueue);
    int listenCopy = fd;
    dispatch_semaphore_t sem = ipcClosedSem;
    dispatch_source_set_cancel_handler(ipcAcceptSource, ^{
        close(listenCopy);
        dispatch_semaphore_signal(sem);
    });
    dispatch_source_set_event_handler(ipcAcceptSource, ^{
        for (;;) {
            int client = accept(listenCopy, NULL, NULL);
            if (client < 0) break;
            fcntl(client, F_SETFD, FD_CLOEXEC);
            handleIpcClient(client);
        }
    });
    dispatch_resume(ipcAcceptSource);
}

static void stopIpcServer(void) {
    if (ipcAcceptSource) {
        dispatch_source_cancel(ipcAcceptSource);
        if (ipcClosedSem) dispatch_semaphore_wait(ipcClosedSem, DISPATCH_TIME_FOREVER);
        if (ipcQueue) dispatch_sync(ipcQueue, ^{});
        ipcAcceptSource = nil;
        ipcClosedSem = nil;
        ipcListenFd = -1;
    } else if (ipcListenFd >= 0) {
        close(ipcListenFd);
        ipcListenFd = -1;
    }
    if (ipcSocketPath[0]) {
        unlink(ipcSocketPath);
        ipcSocketPath[0] = 0;
    }
    ipcQueue = nil;
}

static void startHotplugObservers(void) {
    if (connectObserver) return;
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    connectObserver = [nc addObserverForName:AVCaptureDeviceWasConnectedNotification object:nil queue:nil
                                  usingBlock:^(NSNotification *note) { (void)note; atomic_store(&reloadRequested, true); }];
    disconnectObserver = [nc addObserverForName:AVCaptureDeviceWasDisconnectedNotification object:nil queue:nil
                                     usingBlock:^(NSNotification *note) { (void)note; atomic_store(&reloadRequested, true); }];
}

static void stopHotplugObservers(void) {
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    if (connectObserver) { [nc removeObserver:connectObserver]; connectObserver = nil; }
    if (disconnectObserver) { [nc removeObserver:disconnectObserver]; disconnectObserver = nil; }
}

void kn_cam_watch(const uint8_t *path, size_t n) {
    @autoreleasepool {
        watchedConfigPath = n ? [[NSString alloc] initWithBytes:path length:n encoding:NSUTF8StringEncoding] : nil;
        struct stat st;
        if (watchedConfigPath.length && stat(watchedConfigPath.UTF8String, &st) == 0) {
            watchedMtime = st.st_mtime;
            watchedIno = st.st_ino;
        } else {
            watchedMtime = 0;
            watchedIno = 0;
        }
    }
}

void kn_cam_configure(const uint8_t *json, size_t n) {
    @autoreleasepool {
        if (!json || !n) return;
        NSData *data = [NSData dataWithBytes:json length:n];
        NSDictionary *root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![root isKindOfClass:NSDictionary.class]) return;
        NSDictionary *pipeDict = root[@"pipeline"];
        if ([pipeDict isKindOfClass:NSDictionary.class]) {
            os_unfair_lock_lock(&stateLock);
            savedPipelineDict = pipeDict;
            os_unfair_lock_unlock(&stateLock);
            applyPipelineDict(pipeDict);
        }
        NSDictionary *uvcDict = root[@"uvc"];
        if ([uvcDict isKindOfClass:NSDictionary.class] && uvcDict.count) {
            NSData *uvcData = [NSJSONSerialization dataWithJSONObject:uvcDict options:NSJSONWritingSortedKeys error:nil];
            NSString *uvcStr = uvcData ? [[NSString alloc] initWithData:uvcData encoding:NSUTF8StringEncoding] : nil;
            if (uvcStr) {
                dispatch_sync(uvcQueue(), ^{
                    if (activeUvc && ![uvcStr isEqualToString:lastUvcJson]) {
                        kn_uvc_apply_json(activeUvc, uvcStr.UTF8String);
                        lastUvcJson = uvcStr;
                    }
                });
            }
        }
    }
}

int32_t kn_cam_start(const uint8_t *mode, size_t n) {
    @autoreleasepool {
        if ((n == 4 && !memcmp(mode, "menu", 4)) || (n == 13 && !memcmp(mode, "menu-settings", 13))) return kn_menu();
        if (n == 7 && !memcmp(mode, "preview", 7)) return kn_cam_preview();
        if (n == 12 && !memcmp(mode, "update-check", 12)) return kn_update_cli(false);
        if (n == 14 && !memcmp(mode, "update-install", 14)) return kn_update_cli(true);
        if (n == 8 && !memcmp(mode, "controls", 8)) {
            NSString *cid = nil, *cname = nil;
            NSString *uvcJson = queryControlsJsonForTarget(watchedConfigPath, &cid, &cname);
            id uvcObj = [NSJSONSerialization JSONObjectWithData:[uvcJson dataUsingEncoding:NSUTF8StringEncoding]
                                                        options:0 error:nil] ?: @{};
            NSDictionary *out = @{
                @"camera_id": cid ?: @"",
                @"camera_name": cname ?: @"",
                @"uvc": uvcObj,
            };
            NSData *bytes = [NSJSONSerialization dataWithJSONObject:out options:NSJSONWritingSortedKeys error:nil];
            if (!bytes) return -1;
            fwrite(bytes.bytes, 1, bytes.length, stdout);
            fputc('\n', stdout);
            fflush(stdout);
            return 0;
        }
        signal(SIGINT, interrupted);
        signal(SIGTERM, interrupted);
        if ((n == 7 && !memcmp(mode, "managed", 7)) || (n == 14 && !memcmp(mode, "desktop-camera", 14)))
            parent = getppid();
        if (parent || (n == 3 && !memcmp(mode, "run", 3))) {
            if (!findCamera()) {
                fprintf(stderr, "Knurl Camera isn't available. Run knurl camera install and approve the extension first.\n");
                return -1;
            }
            ensurePipeline();
            startHotplugObservers();
            startIpcServer();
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

void kn_cam_stop(void);
bool kn_cam_open(const uint8_t *data, size_t n, int32_t requestedFPS);

int32_t kn_cam_tick(void) {
    @autoreleasepool {
        double slice = sender ? 0.05 : 0.2;
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:slice]];
        if (stopping || (parent && getppid() != parent)) return -1;
        if (watchedConfigPath.length) {
            struct stat st;
            if (stat(watchedConfigPath.UTF8String, &st) == 0 &&
                (st.st_mtime != watchedMtime || st.st_ino != watchedIno)) {
                watchedMtime = st.st_mtime;
                watchedIno = st.st_ino;
                atomic_store(&reloadRequested, true);
            }
        }
        NSString *state = property(device, 'knrq');
        if (!state) {
            if (sender) return 0;
            if (!findCamera()) return 0;
            state = property(device, 'knrq');
            if (!state) { fprintf(stderr, "Knurl Camera: incompatible camera extension\n"); return -2; }
        }
        if (![state isEqual:@"1"]) return 0;
        if (sender) {
            int wantFmt = requestedFormatIndex();
            if (wantFmt != sender.formatIndex) {
                os_unfair_lock_lock(&stateLock);
                NSString *reopenKey = activeCamID;
                NSDictionary *base = savedPipelineDict;
                os_unfair_lock_unlock(&stateLock);
                int requestedFPS = sender.requestedFPS;
                kn_cam_stop();
                if (reopenKey.length && kn_cam_open((const uint8_t *)reopenKey.UTF8String, reopenKey.length, requestedFPS)) {
                    if (base) applyPipelineDict(base);
                    return 3;
                } else {
                    return 2;
                }
            }
            if (!sender.session.running ||
                clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - sender.lastFrame > 3000000000ULL) return 2;
        }
        if (atomic_exchange(&reloadRequested, false)) return 3;
        return 1;
    }
}

bool kn_cam_open(const uint8_t *data, size_t n, int32_t requestedFPS) {
    @autoreleasepool {
        NSString *key = [[NSString alloc] initWithBytes:data length:n encoding:NSUTF8StringEncoding];
        AVCaptureDevice *physical = inventory()[key];
        if (!physical || physical.suspended || physical.inUseByAnotherApplication) return false;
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
        ensurePipeline();
        int fmtIdx = requestedFormatIndex();
        AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:physical error:nil];
        AVCaptureSession *session = [AVCaptureSession new];
        [session beginConfiguration];
        if (!input || ![session canAddInput:input]) { [session commitConfiguration]; return false; }
        [session addInput:input];
        AVCaptureVideoDataOutput *output = [AVCaptureVideoDataOutput new];
        output.videoSettings = @{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA)};
        output.alwaysDiscardsLateVideoFrames = YES;
        Sender *next = [[Sender alloc] initWithFormatIndex:fmtIdx pipeline:sharedPipeline];
        if (!next || ![session canAddOutput:output]) { [session commitConfiguration]; return false; }
        next.delivery = dispatch_queue_create("knurl.video", DISPATCH_QUEUE_SERIAL);
        [session addOutput:output];
        next.requestedFPS = requestedFPS;
        int rate = requestedFPS == 60 && property(device, 'knfp') ? 60 : 30;
        NSError *err = nil;
        if (![physical lockForConfiguration:&err]) {
            [session commitConfiguration];
            fprintf(stderr, "Knurl Camera: cannot configure capture: %s\n", err.localizedDescription.UTF8String);
            return false;
        }
        // Keep the lock through startup or AVFoundation can reset 60 fps to 25.
        @try {
            next.fps = selectDeviceFormat(physical, kFormats[fmtIdx].w, kFormats[fmtIdx].h, rate);
            if (!next.fps && rate == 60) {
                next.fps = selectDeviceFormat(physical, kFormats[fmtIdx].w, kFormats[fmtIdx].h, 30);
            }
            [session commitConfiguration];
            if (!next.fps) return false;
            [session startRunning];
        } @finally {
            [physical unlockForConfiguration];
        }
        OSStatus startErr = CMIODeviceStartStream(device, sink);
        if (startErr) {
            [session stopRunning];
            fprintf(stderr, "Knurl Camera: start sink stream failed (%d)\n", (int)startErr);
            return false;
        }
        next.lastFrame = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        [output setSampleBufferDelegate:next queue:next.delivery];
        next.session = session;
        sender = next;
        os_unfair_lock_lock(&stateLock);
        activeCamID = key;
        activeCamName = physical.localizedName;
        activeFmtIndexCached = fmtIdx;
        os_unfair_lock_unlock(&stateLock);
        BOOL isUsb = physical.transportType == 'usb ';
        NSString *uidStr = physical.uniqueID;
        dispatch_sync(uvcQueue(), ^{
            lastUvcJson = nil;
            if (activeUvc) { kn_uvc_close(activeUvc); activeUvc = NULL; }
            if (isUsb) {
                uint32_t loc = 0;
                if (kn_uvc_location_from_unique_id(uidStr.UTF8String, &loc)) {
                    activeUvc = kn_uvc_open(loc);
                }
            }
        });
        return true;
    }
}

void kn_cam_stop(void) {
    @autoreleasepool {
        dispatch_sync(uvcQueue(), ^{
            if (activeUvc) { kn_uvc_close(activeUvc); activeUvc = NULL; }
            lastUvcJson = nil;
        });
        os_unfair_lock_lock(&stateLock);
        activeCamID = nil;
        activeCamName = nil;
        os_unfair_lock_unlock(&stateLock);
        if (!sender) return;
        [sender.session stopRunning];
        AVCaptureVideoDataOutput *out = (AVCaptureVideoDataOutput *)sender.session.outputs.firstObject;
        [out setSampleBufferDelegate:nil queue:NULL];
        dispatch_sync(sender.delivery, ^{});
        CMIODeviceStopStream(device, sink);
        sender = nil;
    }
}

void kn_cam_close(void) {
    stopHotplugObservers();
    stopIpcServer();
    kn_cam_stop();
    if (sharedPipeline) {
        kn_pipeline_destroy(sharedPipeline);
        sharedPipeline = NULL;
    }
    os_unfair_lock_lock(&stateLock);
    savedPipelineDict = nil;
    os_unfair_lock_unlock(&stateLock);
}
