import CoreMediaIO
import CoreVideo
import Foundation

@main struct FrameTest {
    static func main() {
        let frames = Frames()
        let t = CMTime(value: 123, timescale: 30)
        let blank = frames.sample(nil, t)!
        precondition(blank.presentationTimeStamp == t && blank.duration == duration)
        let image = blank.imageBuffer!
        precondition(CVPixelBufferGetWidth(image) == 1280 && CVPixelBufferGetHeight(image) == 720)
        CVPixelBufferLockBaseAddress(image, .readOnly)
        let pixels = CVPixelBufferGetBaseAddress(image)!.assumingMemoryBound(to: UInt32.self)
        precondition(pixels[0] == 0xff000000 && pixels[719 * CVPixelBufferGetBytesPerRow(image) / 4 + 1279] == 0xff000000)
        CVPixelBufferUnlockBaseAddress(image, .readOnly)
        let sensor = Frames()
        precondition(frames.sample(sensor.black, t)!.imageBuffer === sensor.black)
        precondition(frames.sample(nil, t)!.imageBuffer === image)
        print("Camera sample timing, forwarding and black fallback passed")
    }
}
