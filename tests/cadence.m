// Opt-in hardware check. Read the virtual device, never the physical source.
#import <AVFoundation/AVFoundation.h>
#include <assert.h>
#include <math.h>
#include <stdio.h>

@interface Meter : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate> {
@public
    int frames, changed, nonblack;
    size_t width, height;
    CMTime first, last;
    uint32_t previous[8][12];
}
@end

@implementation Meter
- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)sample
       fromConnection:(AVCaptureConnection *)connection {
    (void)output; (void)connection;
    CVPixelBufferRef image = CMSampleBufferGetImageBuffer(sample);
    assert(image && CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_32BGRA);
    width = CVPixelBufferGetWidth(image);
    height = CVPixelBufferGetHeight(image);
    assert(!CVPixelBufferLockBaseAddress(image, kCVPixelBufferLock_ReadOnly));
    const uint8_t *base = CVPixelBufferGetBaseAddress(image);
    size_t stride = CVPixelBufferGetBytesPerRow(image);
    bool different = false, visible = false;
    for (int y = 0; y < 8; ++y) {
        const uint32_t *row = (const uint32_t *)(base + ((y + 1) * height / 9) * stride);
        for (int x = 0; x < 12; ++x) {
            uint32_t rgb = row[(x + 1) * width / 13] & 0xffffff;
            different |= rgb != previous[y][x];
            visible |= (rgb & 0xf0f0f0) != 0;
            previous[y][x] = rgb;
        }
    }
    CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
    last = CMSampleBufferGetPresentationTimeStamp(sample);
    if (!frames) first = last;
    frames++;
    changed += different;
    nonblack += visible;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 3) {
            fprintf(stderr, "usage: cadence WIDTH FPS\n");
            return 2;
        }
        int width = atoi(argv[1]), fps = atoi(argv[2]);
        AVCaptureDevice *device = [AVCaptureDevice deviceWithUniqueID:@"E537B72D-8598-4CE1-B75F-413E825DE0D1"];
        assert(device);
        AVCaptureSession *session = [AVCaptureSession new];
        AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:device error:nil];
        assert(input && [session canAddInput:input]);
        [session addInput:input];
        AVCaptureVideoDataOutput *output = [AVCaptureVideoDataOutput new];
        output.videoSettings = @{(id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA)};
        Meter *meter = [Meter new];
        dispatch_queue_t queue = dispatch_queue_create("knurl.cadence", DISPATCH_QUEUE_SERIAL);
        [output setSampleBufferDelegate:meter queue:queue];
        [session addOutput:output];
        [session startRunning];
        assert([device lockForConfiguration:nil]);
        for (AVCaptureDeviceFormat *format in device.formats) {
            if (CMVideoFormatDescriptionGetDimensions(format.formatDescription).width == width) {
                device.activeFormat = format;
                break;
            }
        }
        [device unlockForConfiguration];
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:3]];
        dispatch_sync(queue, ^{ meter->frames = meter->changed = meter->nonblack = 0; });
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:3]];
        [session stopRunning];
        [output setSampleBufferDelegate:nil queue:NULL];
        dispatch_sync(queue, ^{});
        assert(meter->frames > 1);
        double seconds = CMTimeGetSeconds(CMTimeSubtract(meter->last, meter->first));
        double rate = (meter->frames - 1) / seconds;
        printf("%zux%zu: %.2f fps from timestamps, %d frames, %d nonblack, %d changed\n",
               meter->width, meter->height, rate, meter->frames, meter->nonblack, meter->changed);
        return meter->width == (size_t)width && meter->height == (size_t)width * 9 / 16 &&
               seconds > 2.5 && fabs(rate - fps) < 2 && meter->nonblack > meter->frames * .95 &&
               meter->changed > meter->frames * .8 ? 0 : 1;
    }
}
