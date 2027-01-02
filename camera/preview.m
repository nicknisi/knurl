#import "preview.h"

#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreMediaIO/CoreMediaIO.h>
#import <QuartzCore/QuartzCore.h>
#include <math.h>
#include <signal.h>

static NSString *const virtualID = @"E537B72D-8598-4CE1-B75F-413E825DE0D1";

static NSColor *bgColor(void) {
    return [NSColor colorWithSRGBRed:0x10 / 255.0 green:0x15 / 255.0 blue:0x1e / 255.0 alpha:1.0];
}

static NSColor *barColor(void) {
    return [NSColor colorWithSRGBRed:0x14 / 255.0 green:0x1a / 255.0 blue:0x25 / 255.0 alpha:1.0];
}

static bool cmioGet(CMIOObjectID obj, UInt32 selector, UInt32 scope, void *value, UInt32 size) {
    CMIOObjectPropertyAddress a = {selector, scope, kCMIOObjectPropertyElementMain};
    UInt32 used = 0;
    return !CMIOObjectGetPropertyData(obj, &a, 0, NULL, size, &used, value) && used == size;
}

static NSString *cmioString(CMIOObjectID obj, UInt32 selector) {
    CFStringRef value = NULL;
    if (!cmioGet(obj, selector, kCMIOObjectPropertyScopeGlobal, &value, sizeof(value)) || !value) return nil;
    return CFBridgingRelease(value);
}

static CMIODeviceID findCMIODevice(void) {
    CMIOObjectPropertyAddress a = {kCMIOHardwarePropertyDevices, kCMIOObjectPropertyScopeGlobal, kCMIOObjectPropertyElementMain};
    UInt32 size = 0;
    if (CMIOObjectGetPropertyDataSize(kCMIOObjectSystemObject, &a, 0, NULL, &size) ||
        !size || size > 4096) return kCMIOObjectUnknown;
    CMIODeviceID ids[1024];
    if (!cmioGet(kCMIOObjectSystemObject, a.mSelector, a.mScope, ids, size)) return kCMIOObjectUnknown;
    for (size_t i = 0; i < size / sizeof(*ids); i++) {
        if ([cmioString(ids[i], kCMIODevicePropertyDeviceUID) isEqualToString:virtualID]) return ids[i];
    }
    return kCMIOObjectUnknown;
}

static NSInteger readReaderCount(CMIODeviceID dev) {
    if (dev == kCMIOObjectUnknown) return 0;
    CMIOObjectPropertyAddress a = {'knrc', kCMIOObjectPropertyScopeGlobal, kCMIOObjectPropertyElementMain};
    if (!CMIOObjectHasProperty(dev, &a)) return 0;
    CFTypeRef value = NULL;
    UInt32 used = 0;
    if (CMIOObjectGetPropertyData(dev, &a, 0, NULL, sizeof(value), &used, &value) ||
        used != sizeof(value) || !value) return 0;
    id obj = CFBridgingRelease(value);
    if ([obj isKindOfClass:NSString.class]) return [(NSString *)obj integerValue];
    if ([obj isKindOfClass:NSNumber.class]) return [(NSNumber *)obj integerValue];
    return 0;
}

@interface KnurlPreviewView : NSView
@property(nonatomic, strong) AVCaptureVideoPreviewLayer *previewLayer;
@end

@implementation KnurlPreviewView
- (void)layout {
    [super layout];
    if (!self.previewLayer) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.previewLayer.frame = self.bounds;
    [CATransaction commit];
}
@end

@interface KnurlPreview : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) KnurlPreviewView *videoView;
@property(nonatomic, strong) NSTextField *placeholderLabel;
@property(nonatomic, strong) NSTextField *statusLabel;
@property(nonatomic, strong) NSSegmentedControl *resolutionControl;
@property(nonatomic, strong) AVCaptureSession *session;
@property(nonatomic, strong) AVCaptureDevice *device;
@property(nonatomic) CMIODeviceID cmioDevice;
@property(nonatomic, strong) NSTimer *timer;
@property(nonatomic, strong) dispatch_source_t sigintSource;
@property(nonatomic, strong) dispatch_source_t sigtermSource;
@property(nonatomic) BOOL stopped;
- (void)stopSession;
@end

@implementation KnurlPreview

- (void)buildMenu {
    NSMenu *mainMenu = [NSMenu new];

    NSMenuItem *appItem = [NSMenuItem new];
    NSMenu *appMenu = [NSMenu new];
    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"Quit Knurl Camera Preview"
                                                      action:@selector(quitPreview:)
                                               keyEquivalent:@"q"];
    quitItem.target = self;
    [appMenu addItem:quitItem];
    appItem.submenu = appMenu;
    [mainMenu addItem:appItem];

    NSMenuItem *fileItem = [NSMenuItem new];
    NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"Window"];
    NSMenuItem *closeItem = [[NSMenuItem alloc] initWithTitle:@"Close Window"
                                                       action:@selector(performClose:)
                                                keyEquivalent:@"w"];
    [fileMenu addItem:closeItem];
    fileItem.submenu = fileMenu;
    [mainMenu addItem:fileItem];

    NSApp.mainMenu = mainMenu;
}

- (void)buildWindow {
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                              NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 800, 486)
                                              styleMask:style
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    self.window.title = @"Knurl Camera Preview";
    self.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    self.window.backgroundColor = bgColor();
    self.window.contentMinSize = NSMakeSize(480, 306);
    self.window.releasedWhenClosed = NO;
    self.window.delegate = self;

    NSView *content = self.window.contentView;
    content.wantsLayer = YES;
    content.layer.backgroundColor = bgColor().CGColor;

    self.videoView = [KnurlPreviewView new];
    self.videoView.translatesAutoresizingMaskIntoConstraints = NO;
    self.videoView.wantsLayer = YES;
    self.videoView.layer.backgroundColor = bgColor().CGColor;
    [content addSubview:self.videoView];

    self.placeholderLabel = [NSTextField wrappingLabelWithString:@"Connecting to Knurl Camera..."];
    self.placeholderLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.placeholderLabel.alignment = NSTextAlignmentCenter;
    self.placeholderLabel.font = [NSFont systemFontOfSize:13 weight:NSFontWeightRegular];
    self.placeholderLabel.textColor = [NSColor colorWithSRGBRed:0x94 / 255.0 green:0xa3 / 255.0 blue:0xb8 / 255.0 alpha:1.0];
    self.placeholderLabel.maximumNumberOfLines = 0;
    [self.videoView addSubview:self.placeholderLabel];

    NSView *bar = [NSView new];
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    bar.wantsLayer = YES;
    bar.layer.backgroundColor = barColor().CGColor;
    [content addSubview:bar];

    NSView *separator = [NSView new];
    separator.translatesAutoresizingMaskIntoConstraints = NO;
    separator.wantsLayer = YES;
    separator.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.08].CGColor;
    [bar addSubview:separator];

    self.statusLabel = [NSTextField labelWithString:@"Waiting for Knurl Camera..."];
    self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.statusLabel.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium];
    self.statusLabel.textColor = [NSColor colorWithSRGBRed:0xcb / 255.0 green:0xd5 / 255.0 blue:0xe1 / 255.0 alpha:1.0];
    self.statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [bar addSubview:self.statusLabel];

    self.resolutionControl = [NSSegmentedControl segmentedControlWithLabels:@[@"720p", @"1080p", @"4K"]
                                                               trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                     target:self
                                                                     action:@selector(resolutionChanged:)];
    self.resolutionControl.translatesAutoresizingMaskIntoConstraints = NO;
    self.resolutionControl.controlSize = NSControlSizeSmall;
    self.resolutionControl.enabled = NO;
    self.resolutionControl.selectedSegment = -1;
    [bar addSubview:self.resolutionControl];

    [NSLayoutConstraint activateConstraints:@[
        [self.videoView.topAnchor constraintEqualToAnchor:content.topAnchor],
        [self.videoView.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [self.videoView.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [self.videoView.bottomAnchor constraintEqualToAnchor:bar.topAnchor],

        [self.placeholderLabel.centerXAnchor constraintEqualToAnchor:self.videoView.centerXAnchor],
        [self.placeholderLabel.centerYAnchor constraintEqualToAnchor:self.videoView.centerYAnchor],
        [self.placeholderLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.videoView.leadingAnchor constant:32],
        [self.placeholderLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.videoView.trailingAnchor constant:-32],

        [bar.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [bar.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [bar.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        [bar.heightAnchor constraintEqualToConstant:36],

        [separator.topAnchor constraintEqualToAnchor:bar.topAnchor],
        [separator.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor],
        [separator.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor],
        [separator.heightAnchor constraintEqualToConstant:1],

        [self.statusLabel.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:14],
        [self.statusLabel.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        [self.statusLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.resolutionControl.leadingAnchor constant:-12],

        [self.resolutionControl.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-12],
        [self.resolutionControl.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
    ]];

    [self.window center];
    [self.window makeKeyAndOrderFront:nil];
}

- (void)installSignals {
    signal(SIGINT, SIG_IGN);
    signal(SIGTERM, SIG_IGN);

    __weak typeof(self) weakSelf = self;
    self.sigintSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGINT, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(self.sigintSource, ^{
        [weakSelf quitPreview:nil];
    });
    dispatch_resume(self.sigintSource);

    self.sigtermSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(self.sigtermSource, ^{
        [weakSelf quitPreview:nil];
    });
    dispatch_resume(self.sigtermSource);
}

- (void)showPlaceholder:(NSString *)message {
    self.placeholderLabel.stringValue = message;
    self.placeholderLabel.hidden = NO;
    self.statusLabel.stringValue = @"Waiting for Knurl Camera...";
    self.resolutionControl.selectedSegment = -1;
    self.resolutionControl.enabled = NO;
}

- (AVCaptureDevice *)findKnurlDevice {
    AVCaptureDeviceDiscoverySession *discovery =
        [AVCaptureDeviceDiscoverySession discoverySessionWithDeviceTypes:@[AVCaptureDeviceTypeExternal]
                                                               mediaType:AVMediaTypeVideo
                                                                position:AVCaptureDevicePositionUnspecified];
    for (AVCaptureDevice *dev in discovery.devices) {
        if ([dev.uniqueID isEqualToString:virtualID]) return dev;
    }
    return [AVCaptureDevice deviceWithUniqueID:virtualID];
}

- (void)connect {
    if (self.stopped) return;
    AVCaptureDevice *dev = [self findKnurlDevice];
    if (!dev || !dev.connected) {
        [self showPlaceholder:@"Knurl Camera was not found.\n\nInstall it with `knurl camera install` and approve it in\nSystem Settings > General > Login Items & Extensions > Camera Extensions."];
        return;
    }

    NSError *err = nil;
    AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:dev error:&err];
    AVCaptureSession *session = [AVCaptureSession new];
    if (!input || ![session canAddInput:input]) {
        NSString *detail = err.localizedDescription ?: @"Could not open Knurl Camera input.";
        [self showPlaceholder:[NSString stringWithFormat:@"Unable to start Knurl Camera preview.\n\n%@", detail]];
        return;
    }
    [session addInput:input];

    AVCaptureVideoPreviewLayer *layer = [AVCaptureVideoPreviewLayer layerWithSession:session];
    layer.videoGravity = AVLayerVideoGravityResizeAspect;
    layer.frame = self.videoView.bounds;
    self.videoView.previewLayer = layer;
    [self.videoView.layer insertSublayer:layer atIndex:0];
    [self.videoView setNeedsLayout:YES];

    self.device = dev;
    self.session = session;
    self.cmioDevice = findCMIODevice();

    [session startRunning];
    self.placeholderLabel.hidden = YES;

    [self refreshStatus:nil];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                  target:self
                                                selector:@selector(refreshStatus:)
                                                userInfo:nil
                                                 repeats:YES];
}

- (void)checkAuthorizationAndConnect {
    AVAuthorizationStatus status = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo];
    if (status == AVAuthorizationStatusAuthorized) {
        [self connect];
        return;
    }
    if (status == AVAuthorizationStatusNotDetermined) {
        [self showPlaceholder:@"Requesting camera access..."];
        __weak typeof(self) weakSelf = self;
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL granted) {
            dispatch_async(dispatch_get_main_queue(), ^{
                KnurlPreview *strongSelf = weakSelf;
                if (!strongSelf || strongSelf.stopped) return;
                if (granted) [strongSelf connect];
                else [strongSelf showPlaceholder:@"Camera access was denied.\n\nAllow camera access in System Settings > Privacy & Security > Camera."];
            });
        }];
        return;
    }
    [self showPlaceholder:@"Camera access is not permitted.\n\nAllow camera access in System Settings > Privacy & Security > Camera."];
}

- (void)refreshStatus:(NSTimer *)timer {
    (void)timer;
    if (!self.session.running || !self.device || !self.device.connected) {
        self.statusLabel.stringValue = @"Waiting for Knurl Camera...";
        self.resolutionControl.selectedSegment = -1;
        self.resolutionControl.enabled = NO;
        return;
    }

    if (self.cmioDevice == kCMIOObjectUnknown) self.cmioDevice = findCMIODevice();
    BOOL shared = readReaderCount(self.cmioDevice) > 1;

    CMVideoDimensions dims = CMVideoFormatDescriptionGetDimensions(self.device.activeFormat.formatDescription);
    double fps = 0.0;
    CMTime minDur = self.device.activeVideoMinFrameDuration;
    if (CMTIME_IS_VALID(minDur) && minDur.value > 0 && minDur.timescale > 0) {
        fps = (double)minDur.timescale / (double)minDur.value;
    } else {
        AVFrameRateRange *range = self.device.activeFormat.videoSupportedFrameRateRanges.firstObject;
        if (range) fps = range.maxFrameRate;
    }

    NSString *status = fps > 0.0
        ? [NSString stringWithFormat:@"%d x %d \u00b7 %ld fps", dims.width, dims.height, lround(fps)]
        : [NSString stringWithFormat:@"%d x %d", dims.width, dims.height];
    if (shared) status = [status stringByAppendingString:@" (shared)"];
    self.statusLabel.stringValue = status;

    NSInteger seg = -1;
    if (dims.width == 1280 && dims.height == 720) seg = 0;
    else if (dims.width == 1920 && dims.height == 1080) seg = 1;
    else if (dims.width == 3840 && dims.height == 2160) seg = 2;
    self.resolutionControl.selectedSegment = seg;
    self.resolutionControl.enabled = !shared;
}

- (void)resolutionChanged:(NSSegmentedControl *)sender {
    if (!self.device || !self.session.running) return;
    if (self.cmioDevice == kCMIOObjectUnknown) self.cmioDevice = findCMIODevice();
    if (readReaderCount(self.cmioDevice) > 1) {
        [self refreshStatus:nil];
        return;
    }

    int32_t targetW = 0, targetH = 0;
    switch (sender.selectedSegment) {
        case 0: targetW = 1280; targetH = 720; break;
        case 1: targetW = 1920; targetH = 1080; break;
        case 2: targetW = 3840; targetH = 2160; break;
        default: [self refreshStatus:nil]; return;
    }

    AVCaptureDeviceFormat *match = nil;
    for (AVCaptureDeviceFormat *fmt in self.device.formats) {
        CMVideoDimensions d = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription);
        if (d.width == targetW && d.height == targetH) {
            match = fmt;
            break;
        }
    }

    if (match) {
        NSError *err = nil;
        if ([self.device lockForConfiguration:&err]) {
            self.device.activeFormat = match;
            [self.device unlockForConfiguration];
        }
    }
    [self refreshStatus:nil];
}

- (void)stopSession {
    self.stopped = YES;
    [self.timer invalidate];
    self.timer = nil;
    if (self.sigintSource) {
        dispatch_source_cancel(self.sigintSource);
        self.sigintSource = nil;
        signal(SIGINT, SIG_DFL);
    }
    if (self.sigtermSource) {
        dispatch_source_cancel(self.sigtermSource);
        self.sigtermSource = nil;
        signal(SIGTERM, SIG_DFL);
    }
    if (self.session) {
        if (self.session.running) [self.session stopRunning];
        for (AVCaptureInput *input in [self.session.inputs copy]) [self.session removeInput:input];
        self.videoView.previewLayer.session = nil;
        [self.videoView.previewLayer removeFromSuperlayer];
        self.videoView.previewLayer = nil;
        self.session = nil;
    }
    self.device = nil;
    self.cmioDevice = kCMIOObjectUnknown;
}

- (void)stopRunLoop {
    [self stopSession];
    [NSApp stop:nil];
    NSEvent *wakeup = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                         location:NSZeroPoint
                                    modifierFlags:0
                                        timestamp:0
                                     windowNumber:0
                                          context:nil
                                          subtype:0
                                            data1:0
                                            data2:0];
    [NSApp postEvent:wakeup atStart:YES];
}

- (void)quitPreview:(id)sender {
    (void)sender;
    [self stopRunLoop];
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    (void)note;
    self.cmioDevice = kCMIOObjectUnknown;
    [self buildMenu];
    [self buildWindow];
    [self installSignals];
    [NSApp activate];
    [self checkAuthorizationAndConnect];
}

- (void)windowWillClose:(NSNotification *)note {
    (void)note;
    [self stopRunLoop];
}

- (void)applicationWillTerminate:(NSNotification *)note {
    (void)note;
    [self stopSession];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return YES;
}
@end

int32_t kn_cam_preview(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        __attribute__((objc_precise_lifetime)) KnurlPreview *delegate = [KnurlPreview new];
        app.delegate = delegate;
        [app run];
        [delegate stopSession];
        app.delegate = nil;
        return 0;
    }
}
