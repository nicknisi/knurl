#import "../camera/mac.m"
#include <assert.h>

// Exercise the actual device setters without needing a camera on CI.
@interface TestDevice : NSObject
@property CMVideoFormatDescriptionRef formatDescription;
@property CMTime minFrameDuration, maxFrameDuration;
@property CMTime activeVideoMinFrameDuration, activeVideoMaxFrameDuration;
@end

@implementation TestDevice
- (NSArray *)formats { return @[self]; }
- (NSArray *)videoSupportedFrameRateRanges { return @[self]; }
- (double)minFrameRate { return 1 / CMTimeGetSeconds(self.maxFrameDuration); }
- (double)maxFrameRate { return 1 / CMTimeGetSeconds(self.minFrameDuration); }
- (void)setActiveFormat:(id)format { assert(format == self); }
@end

int main(void) {
    @autoreleasepool {
        TestDevice *dev = [TestDevice new];
        CMVideoFormatDescriptionRef format = NULL;
        assert(!CMVideoFormatDescriptionCreate(NULL, kCVPixelFormatType_32BGRA, 1920, 1080, NULL, &format));
        dev.formatDescription = format;
        // The Link 2C reports 30.00 fps, but rejects 1/30.
        CMTime link = CMTimeMake(1000000, 30000030);
        dev.minFrameDuration = dev.maxFrameDuration = link;
        assert(selectDeviceFormat((id)dev, 1920, 1080, 60) == 30);
        assert(CMTimeCompare(dev.activeVideoMinFrameDuration, link) == 0);
        assert(CMTimeCompare(dev.activeVideoMaxFrameDuration, link) == 0);
        dev.minFrameDuration = CMTimeMake(1, 60);
        dev.maxFrameDuration = CMTimeMake(1, 24);
        assert(selectDeviceFormat((id)dev, 1920, 1080, 30) == 30);
        assert(CMTimeCompare(dev.activeVideoMinFrameDuration, CMTimeMake(1, 30)) == 0);
        assert(CMTimeCompare(dev.activeVideoMaxFrameDuration, CMTimeMake(1, 30)) == 0);
        assert(selectDeviceFormat((id)dev, 3840, 2160, 60) == 30);
        assert(selectDeviceFormat((id)dev, 1280, 720, 60) == 60);
        CMTime fast = CMTimeMake(1000000, 60000240);
        dev.minFrameDuration = dev.maxFrameDuration = fast;
        assert(selectDeviceFormat((id)dev, 1920, 1080, 60) == 60);
        assert(CMTimeCompare(dev.activeVideoMinFrameDuration, fast) == 0);
        assert(CMTimeCompare(dev.activeVideoMaxFrameDuration, fast) == 0);
        CFRelease(format);
        puts("Camera fixed and continuous capture timing passed");
    }
}
