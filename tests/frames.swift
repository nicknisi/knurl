import CoreMediaIO
import CoreVideo
import Foundation

private func verifyBlack(_ buffer: CVPixelBuffer, width: Int, height: Int) {
    precondition(CVPixelBufferGetWidth(buffer) == width && CVPixelBufferGetHeight(buffer) == height)
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    let stride = CVPixelBufferGetBytesPerRow(buffer) / 4
    let pixels = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt32.self)
    precondition(pixels[0] == 0xff000000)
    precondition(pixels[width - 1] == 0xff000000)
    precondition(pixels[(height - 1) * stride] == 0xff000000)
    precondition(pixels[(height - 1) * stride + (width - 1)] == 0xff000000)
    CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
}

@main struct FrameTest {
    static func main() throws {
        precondition(!isKnurlWriter(0))
        precondition(!isKnurlWriter(getpid()))
        let frames = Frames()
        let t = CMTime(value: 123, timescale: 30)

        // Initially no black buffers are allocated (lazy allocation)
        precondition(frames.blacks.allSatisfy { $0 == nil })

        // Request 720p (index 0) and verify 1080p & 4K remain unallocated
        let blank720 = frames.sample(nil, formatIndex: 0, t)!
        precondition(blank720.presentationTimeStamp == t && blank720.duration == duration)
        let img720 = blank720.imageBuffer!
        verifyBlack(img720, width: 1280, height: 720)
        precondition(frames.blacks[0] != nil && frames.blacks[1] == nil && frames.blacks[2] == nil)

        // Request default (1080p, index 1) and verify 4K remains unallocated
        let blank1080 = frames.sample(nil, t)!
        precondition(blank1080.presentationTimeStamp == t && blank1080.duration == duration)
        let img1080 = blank1080.imageBuffer!
        verifyBlack(img1080, width: 1920, height: 1080)
        precondition(frames.blacks[0] != nil && frames.blacks[1] != nil && frames.blacks[2] == nil)

        // Request 4K (index 2)
        let blank4k = frames.sample(nil, formatIndex: 2, t)!
        precondition(blank4k.presentationTimeStamp == t && blank4k.duration == duration)
        let img4k = blank4k.imageBuffer!
        verifyBlack(img4k, width: 3840, height: 2160)
        precondition(frames.blacks[0] != nil && frames.blacks[1] != nil && frames.blacks[2] != nil)

        // Cached black buffers are reused
        precondition(frames.sample(nil, formatIndex: 0, t)!.imageBuffer === img720)
        precondition(frames.sample(nil, formatIndex: 1, t)!.imageBuffer === img1080)
        precondition(frames.sample(nil, formatIndex: 2, t)!.imageBuffer === img4k)

        // Matching buffers forward directly without copying
        let sensor = Frames()
        let src720 = sensor.blackBuffer(for: 0)
        let src1080 = sensor.blackBuffer(for: 1)
        let src4k = sensor.blackBuffer(for: 2)
        precondition(frames.sample(src720, formatIndex: 0, t)!.imageBuffer === src720)
        precondition(frames.sample(src1080, formatIndex: 1, t)!.imageBuffer === src1080)
        precondition(frames.sample(src4k, formatIndex: 2, t)!.imageBuffer === src4k)

        // Mismatched buffers safely fall back to the target format's black buffer
        precondition(frames.sample(src720, formatIndex: 1, t)!.imageBuffer === img1080)
        precondition(frames.sample(src720, formatIndex: 2, t)!.imageBuffer === img4k)
        precondition(frames.sample(src1080, formatIndex: 0, t)!.imageBuffer === img720)
        precondition(frames.sample(src4k, formatIndex: 1, t)!.imageBuffer === img1080)

        // Out-of-bounds formatIndex in sample returns nil
        precondition(frames.sample(nil, formatIndex: -1, t) == nil)
        precondition(frames.sample(nil, formatIndex: 3, t) == nil)

        // Camera & Port format switching, bounds checks, and custom device properties
        let camera = Camera()
        precondition(camera.activeFormatIndex == 1 && camera.sinkFormatIndex == 1)
        let source = Port(camera, output: true)
        let sink = Port(camera, output: false)
        precondition(source.formats.count == 3 && sink.formats.count == 3)
        for port in [source, sink] {
            for i in [0, 1] {
                precondition(port.formats[i].validFrameDurations == [duration, fastDuration])
                precondition(port.formats[i].minFrameDuration == fastDuration)
            }
            precondition(port.formats[2].minFrameDuration == duration)
        }
        precondition(camera.interval == duration)
        camera.setInterval(fastDuration)
        let fast = frames.sample(src1080, t, interval: camera.interval)!
        precondition(fast.duration == fastDuration && fast.imageBuffer === src1080)
        let rates = try camera.deviceProperties(forProperties: [frameRateProp])
        precondition(rates.propertiesDictionary[frameRateProp]?.value as? String == "60")
        camera.resetInput()
        precondition(camera.interval == duration)
        camera.setInterval(fastDuration)

        let props = CMIOExtensionStreamProperties(dictionary: [:])
        props.activeFormatIndex = 2
        try source.setStreamProperties(props)
        precondition(camera.activeFormatIndex == 2)
        precondition(camera.interval == duration)
        camera.setInterval(fastDuration)
        precondition(camera.interval == duration)
        let sourceProps = try source.streamProperties(forProperties: [.streamActiveFormatIndex])
        precondition(sourceProps.activeFormatIndex == 2)

        props.activeFormatIndex = 0
        try sink.setStreamProperties(props)
        precondition(camera.sinkFormatIndex == 0)
        let sinkProps = try sink.streamProperties(forProperties: [.streamActiveFormatIndex])
        precondition(sinkProps.activeFormatIndex == 0)

        for invalid in [-1, 3, 99] {
            props.activeFormatIndex = invalid
            var threw = false
            do {
                try source.setStreamProperties(props)
            } catch let error as NSError {
                threw = error.domain == NSOSStatusErrorDomain && error.code == Int(kCMIOHardwareIllegalOperationError)
            }
            precondition(threw)
        }

        let devProps = try camera.deviceProperties(forProperties: [demand, activeFormatProp, readerCountProp])
        precondition(devProps.propertiesDictionary[demand]?.value as? String == "0")
        precondition(devProps.propertiesDictionary[activeFormatProp]?.value as? String == "2")
        precondition(devProps.propertiesDictionary[readerCountProp]?.value as? String == "0")

        print("Camera multi-resolution (720p/1080p/4K), lazy black buffers, forwarding, fallback and bounds checks passed")
    }
}
