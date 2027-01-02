#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreMediaIO/CoreMediaIO.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <os/lock.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

static NSString *const kKnurlVirtualUID = @"E537B72D-8598-4CE1-B75F-413E825DE0D1";
enum { KN_PREV_W = 640, KN_PREV_H = 360, KN_PREV_BYTES = KN_PREV_W * KN_PREV_H * 4 };

bool kn_gui_preview_inventory_changed(void) {
    static atomic_bool changed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (NSString *name in @[AVCaptureDeviceWasConnectedNotification, AVCaptureDeviceWasDisconnectedNotification]) {
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil
                usingBlock:^(NSNotification *note) { (void)note; atomic_store(&changed, true); }];
        }
    });
    return atomic_exchange(&changed, false);
}

// Render src CVPixelBuffer into a top-left origin 640x360 BGRA8 bitmap (for GPU upload_external).
static bool kn_render_preview_bitmap(CIContext *ctx, CGColorSpaceRef srgb, CVPixelBufferRef src,
                                     uint8_t *dst, size_t dstLen, bool *isBlackOut) {
    if (!ctx || !srgb || !src || !dst || dstLen < KN_PREV_BYTES) return false;
    CIImage *img = [CIImage imageWithCVPixelBuffer:src];
    CGRect ext = img.extent;
    if (ext.size.width <= 0.0 || ext.size.height <= 0.0) return false;
    if (ext.origin.x != 0.0 || ext.origin.y != 0.0) {
        img = [img imageByApplyingTransform:CGAffineTransformMakeTranslation(-ext.origin.x, -ext.origin.y)];
    }
    CGFloat scale = MAX((CGFloat)KN_PREV_W / ext.size.width, (CGFloat)KN_PREV_H / ext.size.height);
    CGFloat sw = ext.size.width * scale;
    CGFloat sh = ext.size.height * scale;
    CGFloat tx = ((CGFloat)KN_PREV_W - sw) * 0.5;
    CGFloat ty = ((CGFloat)KN_PREV_H - sh) * 0.5;
    // Core Image maps top-left CVPixelBuffer row 0 cleanly back to top-left bitmap row 0.
    CGAffineTransform fit = CGAffineTransformMakeTranslation(tx, ty);
    fit = CGAffineTransformScale(fit, scale, scale);
    CIImage *scaled = [[img imageByApplyingTransform:fit]
        imageByCroppingToRect:CGRectMake(0.0, 0.0, (CGFloat)KN_PREV_W, (CGFloat)KN_PREV_H)];
    [ctx render:scaled
       toBitmap:dst
       rowBytes:KN_PREV_W * 4
         bounds:CGRectMake(0.0, 0.0, (CGFloat)KN_PREV_W, (CGFloat)KN_PREV_H)
         format:kCIFormatBGRA8
     colorSpace:srgb];
    if (isBlackOut) {
        // Sample 5 points (center + 4 quadrants) to detect pure black fallback frames.
        const int xs[5] = { KN_PREV_W / 2, KN_PREV_W / 4, 3 * KN_PREV_W / 4, KN_PREV_W / 4, 3 * KN_PREV_W / 4 };
        const int ys[5] = { KN_PREV_H / 2, KN_PREV_H / 4, KN_PREV_H / 4, 3 * KN_PREV_H / 4, 3 * KN_PREV_H / 4 };
        bool allBlack = true;
        for (int i = 0; i < 5; i++) {
            const uint8_t *px = dst + ((size_t)ys[i] * KN_PREV_W + (size_t)xs[i]) * 4;
            if (px[0] > 4 || px[1] > 4 || px[2] > 4) { allBlack = false; break; }
        }
        *isBlackOut = allBlack;
    }
    return true;
}

static bool cmioGetProp(CMIOObjectID obj, UInt32 sel, UInt32 scope, void *val, UInt32 size) {
    CMIOObjectPropertyAddress a = { sel, scope, kCMIOObjectPropertyElementMain };
    UInt32 used = 0;
    return !CMIOObjectGetPropertyData(obj, &a, 0, NULL, size, &used, val) && used == size;
}

static NSString *cmioGetString(CMIOObjectID obj, UInt32 sel) {
    CFStringRef val = NULL;
    if (!cmioGetProp(obj, sel, kCMIOObjectPropertyScopeGlobal, &val, sizeof(val)) || !val) return nil;
    return CFBridgingRelease(val);
}

static CMIODeviceID findKnurlCmioDevice(void) {
    CMIOObjectPropertyAddress a = { kCMIOHardwarePropertyDevices, kCMIOObjectPropertyScopeGlobal, 0 };
    UInt32 size = 0;
    if (CMIOObjectGetPropertyDataSize(kCMIOObjectSystemObject, &a, 0, NULL, &size) || !size || size > 4096)
        return kCMIOObjectUnknown;
    CMIODeviceID ids[1024];
    if (!cmioGetProp(kCMIOObjectSystemObject, a.mSelector, a.mScope, ids, size)) return kCMIOObjectUnknown;
    for (size_t i = 0; i < size / sizeof(*ids); i++) {
        if ([cmioGetString(ids[i], kCMIODevicePropertyDeviceUID) isEqualToString:kKnurlVirtualUID])
            return ids[i];
    }
    return kCMIOObjectUnknown;
}

static uint32_t knurlReaderCount(CMIODeviceID dev) {
    if (dev == kCMIOObjectUnknown) return 0;
    NSString *s = cmioGetString(dev, 'knrc');
    return s.length ? (uint32_t)MAX(0, s.intValue) : 0;
}

static AVCaptureDevice *findKnurlCaptureDevice(void) {
    AVCaptureDeviceDiscoverySession *disc = [AVCaptureDeviceDiscoverySession
        discoverySessionWithDeviceTypes:@[AVCaptureDeviceTypeExternal]
                              mediaType:AVMediaTypeVideo
                               position:AVCaptureDevicePositionUnspecified];
    for (AVCaptureDevice *d in disc.devices) {
        if ([d.uniqueID isEqualToString:kKnurlVirtualUID]) return d;
    }
    return [AVCaptureDevice deviceWithUniqueID:kKnurlVirtualUID];
}

static uint32_t supportedResMask(AVCaptureDevice *dev) {
    if (!dev) return 0;
    uint32_t mask = 0;
    for (AVCaptureDeviceFormat *f in dev.formats) {
        CMVideoDimensions d = CMVideoFormatDescriptionGetDimensions(f.formatDescription);
        if (d.width == 1280 && d.height == 720) mask |= 1u;
        else if (d.width == 1920 && d.height == 1080) mask |= 2u;
        else if (d.width == 3840 && d.height == 2160) mask |= 4u;
    }
    return mask;
}

@interface KnGuiPreview : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate> {
@public
    os_unfair_lock _lock;
    uint8_t *_staging;
    uint8_t *_scratch;
    uint64_t _seq;
    uint32_t _status; // 0=stopped 1=waiting 2=live 3=not_installed 4=no_permission
    uint32_t _streamW;
    uint32_t _streamH;
    uint32_t _resMask;
    bool _isBlack;
    CMIODeviceID _cmioDev;
    CIContext *_ci;
    CGColorSpaceRef _srgb;
}
@property(nonatomic, strong) AVCaptureSession *session;
@property(nonatomic, strong) AVCaptureDevice *device;
@property(nonatomic, strong) dispatch_queue_t queue;
@end

@implementation KnGuiPreview
- (instancetype)init {
    if (!(self = [super init])) return nil;
    _lock = OS_UNFAIR_LOCK_INIT;
    _staging = (uint8_t *)calloc(1, KN_PREV_BYTES);
    _scratch = (uint8_t *)calloc(1, KN_PREV_BYTES);
    _ci = [CIContext contextWithOptions:@{kCIContextCacheIntermediates: @NO}];
    _srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    _cmioDev = kCMIOObjectUnknown;
    if (!_staging || !_scratch || !_ci || !_srgb) return nil;
    return self;
}
- (void)dealloc {
    free(_staging);
    free(_scratch);
    if (_srgb) CGColorSpaceRelease(_srgb);
}
- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)sample
       fromConnection:(AVCaptureConnection *)connection {
    (void)output; (void)connection;
    @autoreleasepool {
        CVPixelBufferRef pb = CMSampleBufferGetImageBuffer(sample);
        if (!pb) return;
        uint32_t sw = (uint32_t)CVPixelBufferGetWidth(pb);
        uint32_t sh = (uint32_t)CVPixelBufferGetHeight(pb);
        bool black = false;
        if (!kn_render_preview_bitmap(_ci, _srgb, pb, _scratch, KN_PREV_BYTES, &black)) return;
        os_unfair_lock_lock(&_lock);
        memcpy(_staging, _scratch, KN_PREV_BYTES);
        _seq += 1;
        _status = 2;
        _streamW = sw;
        _streamH = sh;
        _isBlack = black;
        os_unfair_lock_unlock(&_lock);
    }
}
@end

static KnGuiPreview *gPreview;

bool kn_gui_preview_start(void) {
    @autoreleasepool {
        if (gPreview && gPreview.session.running) return true;
        if (!gPreview) gPreview = [KnGuiPreview new];
        if (!gPreview) return false;

        AVAuthorizationStatus auth = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo];
        if (auth == AVAuthorizationStatusDenied || auth == AVAuthorizationStatusRestricted) {
            os_unfair_lock_lock(&gPreview->_lock);
            gPreview->_status = 4;
            os_unfair_lock_unlock(&gPreview->_lock);
            return false;
        }
        if (auth == AVAuthorizationStatusNotDetermined) {
            os_unfair_lock_lock(&gPreview->_lock);
            gPreview->_status = 4;
            os_unfair_lock_unlock(&gPreview->_lock);
            [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL granted) {
                if (granted) dispatch_async(dispatch_get_main_queue(), ^{ kn_gui_preview_start(); });
            }];
            return false;
        }

        AVCaptureDevice *dev = findKnurlCaptureDevice();
        if (!dev) {
            os_unfair_lock_lock(&gPreview->_lock);
            gPreview->_status = 3;
            gPreview->_resMask = 0;
            os_unfair_lock_unlock(&gPreview->_lock);
            return false;
        }

        AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:dev error:nil];
        if (!input) {
            os_unfair_lock_lock(&gPreview->_lock);
            gPreview->_status = 3;
            os_unfair_lock_unlock(&gPreview->_lock);
            return false;
        }

        AVCaptureSession *session = [AVCaptureSession new];
        AVCaptureVideoDataOutput *output = [AVCaptureVideoDataOutput new];
        output.videoSettings = @{(id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA)};
        output.alwaysDiscardsLateVideoFrames = YES;

        [session beginConfiguration];
        if (![session canAddInput:input] || ![session canAddOutput:output]) {
            [session commitConfiguration];
            return false;
        }
        [session addInput:input];
        dispatch_queue_t q = dispatch_queue_create("knurl.gui.preview", DISPATCH_QUEUE_SERIAL);
        [output setSampleBufferDelegate:gPreview queue:q];
        [session addOutput:output];
        [session commitConfiguration];

        CMVideoDimensions d = CMVideoFormatDescriptionGetDimensions(dev.activeFormat.formatDescription);
        os_unfair_lock_lock(&gPreview->_lock);
        gPreview->_status = 1;
        gPreview->_streamW = (uint32_t)d.width;
        gPreview->_streamH = (uint32_t)d.height;
        gPreview->_resMask = supportedResMask(dev);
        gPreview->_cmioDev = findKnurlCmioDevice();
        gPreview->_isBlack = true;
        os_unfair_lock_unlock(&gPreview->_lock);

        gPreview.device = dev;
        gPreview.queue = q;
        gPreview.session = session;
        [session startRunning];
        return true;
    }
}

void kn_gui_preview_stop(void) {
    @autoreleasepool {
        if (!gPreview) return;
        AVCaptureSession *s = gPreview.session;
        dispatch_queue_t q = gPreview.queue;
        gPreview.session = nil;
        gPreview.device = nil;
        gPreview.queue = nil;
        if (s) {
            [s stopRunning];
            AVCaptureVideoDataOutput *out = (AVCaptureVideoDataOutput *)s.outputs.firstObject;
            [out setSampleBufferDelegate:nil queue:NULL];
            if (q) dispatch_sync(q, ^{});
        }
        os_unfair_lock_lock(&gPreview->_lock);
        gPreview->_status = 0;
        gPreview->_isBlack = false;
        os_unfair_lock_unlock(&gPreview->_lock);
    }
}

// meta_out: status, streamW, streamH, shared, resMask, isBlack, actual fps.
int32_t kn_gui_preview_poll(uint8_t *out_bgra, size_t cap,
                            uint64_t *seq_io, size_t seq_len,
                            uint32_t *meta_out, size_t meta_len) {
    @autoreleasepool {
        if (!gPreview) {
            if (meta_out && meta_len >= 7) memset(meta_out, 0, sizeof(uint32_t) * 7);
            return 0;
        }
        if (gPreview->_cmioDev == kCMIOObjectUnknown) gPreview->_cmioDev = findKnurlCmioDevice();
        uint32_t shared = knurlReaderCount(gPreview->_cmioDev) > 1 ? 1u : 0u;
        if (meta_out && meta_len >= 7) meta_out[6] = cmioGetString(gPreview->_cmioDev, 'knfp').intValue;
        int32_t copied = 0;
        os_unfair_lock_lock(&gPreview->_lock);
        if (meta_out && meta_len >= 6) {
            meta_out[0] = gPreview->_status;
            meta_out[1] = gPreview->_streamW;
            meta_out[2] = gPreview->_streamH;
            meta_out[3] = shared;
            meta_out[4] = gPreview->_resMask;
            meta_out[5] = gPreview->_isBlack ? 1u : 0u;
        }
        if (gPreview->_status == 2 && out_bgra && cap >= KN_PREV_BYTES &&
            seq_io && seq_len >= 1 && gPreview->_seq != *seq_io) {
            memcpy(out_bgra, gPreview->_staging, KN_PREV_BYTES);
            *seq_io = gPreview->_seq;
            copied = 1;
        }
        os_unfair_lock_unlock(&gPreview->_lock);
        return copied;
    }
}

bool kn_gui_preview_set_res(int32_t idx) {
    @autoreleasepool {
        if (!gPreview || !gPreview.device || idx < 0 || idx > 2) return false;
        if (knurlReaderCount(gPreview->_cmioDev) > 1) return false;
        static const int dims[3][2] = { {1280, 720}, {1920, 1080}, {3840, 2160} };
        int tw = dims[idx][0], th = dims[idx][1];
        AVCaptureDevice *dev = gPreview.device;
        AVCaptureDeviceFormat *target = nil;
        for (AVCaptureDeviceFormat *f in dev.formats) {
            CMVideoDimensions d = CMVideoFormatDescriptionGetDimensions(f.formatDescription);
            if (d.width == tw && d.height == th) { target = f; break; }
        }
        if (!target) return false;
        NSError *err = nil;
        if (![dev lockForConfiguration:&err]) return false;
        dev.activeFormat = target;
        [dev unlockForConfiguration];
        os_unfair_lock_lock(&gPreview->_lock);
        gPreview->_streamW = (uint32_t)tw;
        gPreview->_streamH = (uint32_t)th;
        os_unfair_lock_unlock(&gPreview->_lock);
        return true;
    }
}

// Native macOS NSOpenPanel file picker for overlays, background images, and .cube LUTs.
// Shortens paths under $HOME to ~/... for portable dotfiles. Returns UTF-8 byte count or -1 if cancelled.
int32_t kn_gui_pick_file(const uint8_t *kind, size_t kn, uint8_t *out, size_t cap) {
    @autoreleasepool {
        if (!kind || !kn || !out || cap < 2) return -1;
        NSString *k = [[NSString alloc] initWithBytes:kind length:kn encoding:NSUTF8StringEncoding];
        NSOpenPanel *panel = [NSOpenPanel openPanel];
        panel.canChooseFiles = YES;
        panel.canChooseDirectories = NO;
        panel.allowsMultipleSelection = NO;

        NSString *home = NSHomeDirectory();
        NSString *hintDir = nil;
        if ([k isEqualToString:@"overlay"]) {
            panel.message = @"Choose an overlay image (PNG or SVG)";
            panel.allowedContentTypes = @[UTTypePNG, UTTypeSVG, UTTypeJPEG, UTTypeWebP];
            hintDir = [home stringByAppendingPathComponent:@".config/knurl/overlays"];
        } else if ([k isEqualToString:@"background"]) {
            panel.message = @"Choose a background image";
            panel.allowedContentTypes = @[UTTypePNG, UTTypeJPEG, UTTypeWebP, UTTypeHEIC];
        } else if ([k isEqualToString:@"lut"]) {
            panel.message = @"Choose a .cube 3D LUT file";
            UTType *cubeType = [UTType typeWithFilenameExtension:@"cube"];
            if (cubeType) panel.allowedContentTypes = @[cubeType];
            hintDir = [home stringByAppendingPathComponent:@".config/knurl/luts"];
        }
        if (hintDir && [NSFileManager.defaultManager fileExistsAtPath:hintDir]) {
            panel.directoryURL = [NSURL fileURLWithPath:hintDir];
        }

        NSModalResponse resp = [panel runModal];
        if (resp != NSModalResponseOK || !panel.URL) return -1;
        NSString *chosen = panel.URL.path;
        NSString *homeSlash = [home stringByAppendingString:@"/"];
        if ([chosen hasPrefix:homeSlash]) {
            chosen = [@"~/" stringByAppendingString:[chosen substringFromIndex:homeSlash.length]];
        }
        NSData *utf8 = [chosen dataUsingEncoding:NSUTF8StringEncoding];
        if (!utf8 || utf8.length >= cap) return -1;
        memcpy(out, utf8.bytes, utf8.length);
        out[utf8.length] = 0;
        return (int32_t)utf8.length;
    }
}

// Probe intrinsic pixel/point dimensions for an overlay image without decoding full raster pixels.
// Matches camera/pipeline.m's tilde expansion, 32 MB limit, SVG NSImage sizing, and CGImageSource dimensions.
bool kn_gui_preview_image_size(const uint8_t *path, size_t n, uint32_t *wh_out, size_t wh_len) {
    @autoreleasepool {
        if (!path || !n || !wh_out || wh_len < 2) return false;
        NSString *raw = [[NSString alloc] initWithBytes:path length:n encoding:NSUTF8StringEncoding];
        if (!raw.length) return false;
        NSString *expanded = [raw stringByExpandingTildeInPath];
        NSDictionary<NSFileAttributeKey, id> *attrs =
            [NSFileManager.defaultManager attributesOfItemAtPath:expanded error:nil];
        if (!attrs || ![attrs[NSFileType] isEqualToString:NSFileTypeRegular]) return false;
        unsigned long long fsize = [attrs[NSFileSize] unsignedLongLongValue];
        if (fsize == 0 || fsize > 32ULL * 1024ULL * 1024ULL) return false;

        if ([[expanded.pathExtension lowercaseString] isEqualToString:@"svg"]) {
            NSData *data = [NSData dataWithContentsOfFile:expanded];
            if (!data.length) return false;
            NSImage *img = [[NSImage alloc] initWithData:data];
            if (!img) return false;
            NSSize sz = img.size;
            if (sz.width <= 0.0 || sz.height <= 0.0) return false;
            wh_out[0] = (uint32_t)MAX(1.0, round(sz.width));
            wh_out[1] = (uint32_t)MAX(1.0, round(sz.height));
            return true;
        }

        NSURL *url = [NSURL fileURLWithPath:expanded];
        CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
        if (!src) return false;
        NSDictionary *props = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(src, 0, NULL));
        CFRelease(src);
        if (!props) return false;
        double w = [props[(id)kCGImagePropertyPixelWidth] doubleValue];
        double h = [props[(id)kCGImagePropertyPixelHeight] doubleValue];
        if (w <= 0.0 || h <= 0.0) return false;
        wh_out[0] = (uint32_t)MAX(1.0, round(w));
        wh_out[1] = (uint32_t)MAX(1.0, round(h));
        return true;
    }
}

static os_unfair_lock gUpdLock = OS_UNFAIR_LOCK_INIT;
static bool gUpdRunning = false;
static bool gUpdDone = false;
static NSData *gUpdResult = nil;

static NSString *guiAppBundlePath(void) {
    NSString *bundle = NSBundle.mainBundle.bundlePath;
    if ([bundle hasSuffix:@".app"]) return bundle.stringByResolvingSymlinksInPath;
    NSString *exe = NSProcessInfo.processInfo.arguments.firstObject;
    if (!exe.length) return nil;
    NSString *resolved = exe.stringByResolvingSymlinksInPath;
    NSString *macOS = resolved.stringByDeletingLastPathComponent;
    NSString *contents = macOS.stringByDeletingLastPathComponent;
    NSString *app = contents.stringByDeletingLastPathComponent;
    if ([macOS.lastPathComponent isEqualToString:@"MacOS"] &&
        [contents.lastPathComponent isEqualToString:@"Contents"] &&
        [app hasSuffix:@".app"]) {
        return app;
    }
    return nil;
}

int32_t kn_gui_update_version(uint8_t *out, size_t cap) {
    @autoreleasepool {
        if (!out || cap < 2) return 0;
        NSString *app = guiAppBundlePath();
        if (!app.length) return 0;
        NSString *plist = [app stringByAppendingPathComponent:@"Contents/Info.plist"];
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:plist] error:NULL];
        NSString *ver = info[@"CFBundleShortVersionString"];
        if (![ver isKindOfClass:NSString.class] || !ver.length) return 0;
        NSData *utf8 = [ver dataUsingEncoding:NSUTF8StringEncoding];
        if (!utf8 || utf8.length >= cap) return 0;
        memcpy(out, utf8.bytes, utf8.length);
        out[utf8.length] = 0;
        return (int32_t)utf8.length;
    }
}

bool kn_gui_update_start(bool install) {
    @autoreleasepool {
        NSString *app = guiAppBundlePath();
        if (!app.length) return false;
        NSString *helper = [app stringByAppendingPathComponent:@"Contents/MacOS/KnurlDesktop"];
        if (![NSFileManager.defaultManager isExecutableFileAtPath:helper]) return false;

        os_unfair_lock_lock(&gUpdLock);
        if (gUpdRunning) {
            os_unfair_lock_unlock(&gUpdLock);
            return false;
        }
        gUpdRunning = true;
        gUpdDone = false;
        gUpdResult = nil;
        os_unfair_lock_unlock(&gUpdLock);

        NSString *mode = install ? @"update-install" : @"update-check";
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSTask *task = [NSTask new];
            task.executableURL = [NSURL fileURLWithPath:helper];
            task.arguments = @[mode];
            task.standardInput = NSFileHandle.fileHandleWithNullDevice;
            NSPipe *outPipe = [NSPipe pipe];
            task.standardOutput = outPipe;
            task.standardError = NSFileHandle.fileHandleWithNullDevice;
            NSData *data = nil;
            NSError *err = nil;
            if ([task launchAndReturnError:&err]) {
                data = outPipe.fileHandleForReading.readDataToEndOfFile;
                [task waitUntilExit];
            }
            os_unfair_lock_lock(&gUpdLock);
            gUpdResult = data;
            gUpdDone = true;
            gUpdRunning = false;
            os_unfair_lock_unlock(&gUpdLock);
        });
        return true;
    }
}

int32_t kn_gui_update_poll(uint8_t *out, size_t cap) {
    @autoreleasepool {
        os_unfair_lock_lock(&gUpdLock);
        if (gUpdRunning) {
            os_unfair_lock_unlock(&gUpdLock);
            return 0;
        }
        if (!gUpdDone) {
            os_unfair_lock_unlock(&gUpdLock);
            return -1;
        }
        NSData *data = gUpdResult;
        gUpdResult = nil;
        gUpdDone = false;
        os_unfair_lock_unlock(&gUpdLock);
        if (!data.length || !out || data.length > cap) return -1;
        memcpy(out, data.bytes, data.length);
        return (int32_t)data.length;
    }
}

bool kn_gui_update_open_url(const uint8_t *url, size_t n) {
    @autoreleasepool {
        if (!url || !n || n > 1024) return false;
        NSString *s = [[NSString alloc] initWithBytes:url length:n encoding:NSUTF8StringEncoding];
        if (![s hasPrefix:@"https://github.com/nicknisi/knurl/"]) return false;
        NSURL *u = [NSURL URLWithString:s];
        return u && [NSWorkspace.sharedWorkspace openURL:u];
    }
}

bool kn_gui_update_relaunch(const uint8_t *config, size_t n) {
    @autoreleasepool {
        NSString *app = guiAppBundlePath();
        if (!app.length) return false;
        NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
        NSString *desktopPath = [[app stringByAppendingPathComponent:@"Contents/MacOS/KnurlDesktop"] stringByResolvingSymlinksInPath];
        BOOL desktopRunning = NO;
        if (bundleID.length) {
            for (NSRunningApplication *running in [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleID]) {
                if ([running.executableURL.path.stringByResolvingSymlinksInPath isEqualToString:desktopPath]) {
                    desktopRunning = YES;
                    break;
                }
            }
        }
        if (desktopRunning) {
            [NSDistributedNotificationCenter.defaultCenter
                postNotificationName:@"com.github.nicknisi.knurl.relaunch"
                              object:app
                            userInfo:nil
                  deliverImmediately:YES];
            return true;
        }
        // Standalone knurl-gui without the menu bar app running: launch the new editor directly.
        NSString *guiPath = [app stringByAppendingPathComponent:@"Contents/MacOS/knurl-gui"];
        NSTask *task = [NSTask new];
        task.executableURL = [NSURL fileURLWithPath:guiPath];
        if (config && n) {
            NSString *cfg = [[NSString alloc] initWithBytes:config length:n encoding:NSUTF8StringEncoding];
            if (cfg.length) task.arguments = @[cfg];
        }
        task.standardInput = NSFileHandle.fileHandleWithNullDevice;
        NSError *err = nil;
        return [task launchAndReturnError:&err];
    }
}
