import CoreMediaIO
import CoreVideo
import Foundation

// These IDs belong to the virtual camera, never to the current USB connection.
let deviceID = UUID(uuidString: "E537B72D-8598-4CE1-B75F-413E825DE0D1")!
let sourceID = UUID(uuidString: "734C20BA-6FDC-49E2-9D89-62C8315BE107")!
let sinkID = UUID(uuidString: "05970D96-F466-4E49-8025-AEDF0F8118E9")!
let demand = CMIOExtensionProperty(rawValue: "4cc_knrq_glob_0000")
let duration = CMTime(value: 1, timescale: 30)

final class Frames {
    let black: CVPixelBuffer
    let format: CMVideoFormatDescription

    init() {
        var image: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        precondition(CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_32BGRA, attributes, &image) == 0)
        black = image!
        CVPixelBufferLockBaseAddress(black, [])
        let bytes = CVPixelBufferGetBytesPerRow(black) * 720
        CVPixelBufferGetBaseAddress(black)!.assumingMemoryBound(to: UInt32.self)
            .initialize(repeating: 0xff000000, count: bytes / 4)
        CVPixelBufferUnlockBaseAddress(black, [])
        var description: CMVideoFormatDescription?
        precondition(CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: black,
                                                                 formatDescriptionOut: &description) == 0)
        format = description!
    }

    func sample(_ image: CVPixelBuffer?, _ time: CMTime) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var result: CMSampleBuffer?
        let valid = image.map { CMVideoFormatDescriptionMatchesImageBuffer(format, imageBuffer: $0) } ?? false
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: valid ? image! : black,
              formatDescription: format, sampleTiming: &timing, sampleBufferOut: &result) == 0 else { return nil }
        return result
    }
}

final class Port: NSObject, CMIOExtensionStreamSource {
    unowned let camera: Camera
    let output: Bool
    var stream: CMIOExtensionStream!

    init(_ camera: Camera, output: Bool) {
        self.camera = camera
        self.output = output
        super.init()
        stream = CMIOExtensionStream(localizedName: output ? "Knurl Camera" : "Knurl Input",
            streamID: output ? sourceID : sinkID, direction: output ? .source : .sink,
            clockType: .hostTime, source: self)
    }

    var formats: [CMIOExtensionStreamFormat] {
        [CMIOExtensionStreamFormat(formatDescription: camera.frames.format, maxFrameDuration: duration,
                                  minFrameDuration: duration, validFrameDurations: nil)]
    }
    var availableProperties: Set<CMIOExtensionProperty> {
        output ? [.streamActiveFormatIndex, .streamFrameDuration] :
            [.streamActiveFormatIndex, .streamFrameDuration, .streamSinkBufferQueueSize, .streamSinkBuffersRequiredForStartup]
    }
    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let result = CMIOExtensionStreamProperties(dictionary: [:])
        result.activeFormatIndex = 0
        result.frameDuration = duration
        if !output {
            result.sinkBufferQueueSize = 3
            result.sinkBuffersRequiredForStartup = 1
        }
        return result
    }
    func setStreamProperties(_ properties: CMIOExtensionStreamProperties) throws {}
    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool {
        output || client.signingID == "com.github.nicknisi.knurl.camera"
    }
    func startStream() throws {
        if output { camera.start() }
    }
    func stopStream() throws {
        if output { camera.stop() } else { camera.resetInput() }
    }
}

final class Provider: NSObject, CMIOExtensionProviderSource {
    let camera = Camera()
    private lazy var provider = CMIOExtensionProvider(source: self, clientQueue: .main)
    func publish() throws {
        try provider.addDevice(camera.publish())
        CMIOExtensionProvider.startService(provider: provider)
    }
    func connect(to client: CMIOExtensionClient) throws {}
    func disconnect(from client: CMIOExtensionClient) {}
    var availableProperties: Set<CMIOExtensionProperty> { [.providerManufacturer] }
    func providerProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionProviderProperties {
        let result = CMIOExtensionProviderProperties(dictionary: [:])
        result.manufacturer = "Knurl"
        return result
    }
    func setProviderProperties(_ properties: CMIOExtensionProviderProperties) throws {}
}

final class Camera: NSObject, CMIOExtensionDeviceSource {
    let frames = Frames()
    private var device: CMIOExtensionDevice!
    private lazy var source = Port(self, output: true)
    private lazy var sink = Port(self, output: false)
    private var timer: DispatchSourceTimer?
    private var readers = 0
    private var receiving = false
    private var generation = 0
    private var latest: CVPixelBuffer?
    private var lastFrame: UInt64 = 0

    func publish() throws -> CMIOExtensionDevice {
        device = CMIOExtensionDevice(localizedName: "Knurl Camera", deviceID: deviceID,
                                     legacyDeviceID: deviceID.uuidString, source: self)
        try device.addStream(source.stream)
        try device.addStream(sink.stream)
        return device
    }

    var availableProperties: Set<CMIOExtensionProperty> {
        [.deviceModel, .deviceTransportType, demand]
    }
    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionDeviceProperties {
        let result = CMIOExtensionDeviceProperties(dictionary: [:])
        result.model = "Knurl Camera"
        result.transportType = 0x76697274 // 'virt'
        if properties.contains(demand) { result.setPropertyState(demandState, forProperty: demand) }
        return result
    }
    func setDeviceProperties(_ properties: CMIOExtensionDeviceProperties) throws {}
    private var demandState: CMIOExtensionPropertyState<AnyObject> {
        CMIOExtensionPropertyState(value: (readers > 0 ? "1" : "0") as NSString)
    }

    func start() {
        readers += 1
        guard readers == 1 else { return }
        device.notifyPropertiesChanged([demand: demandState])
        let clock = DispatchSource.makeTimerSource(queue: .main)
        clock.schedule(deadline: .now(), repeating: .nanoseconds(1_000_000_000 / 30))
        clock.setEventHandler { [weak self] in self?.send() }
        timer = clock
        clock.resume()
    }
    func stop() {
        readers = max(0, readers - 1)
        guard readers == 0 else { return }
        timer?.cancel()
        timer = nil
        resetInput()
        device.notifyPropertiesChanged([demand: demandState])
    }
    func resetInput() {
        generation += 1
        latest = nil
        receiving = false
    }
    private func send() {
        guard readers > 0 else { return }
        let now = DispatchTime.now().uptimeNanoseconds
        if let writer = sink.stream.streamingClients.first {
            if !receiving {
                receiving = true
                let expected = generation
                sink.stream.consumeSampleBuffer(from: writer) { [weak self] sample, seq, _, _, _ in
                    DispatchQueue.main.async {
                        guard let self, expected == self.generation else { return }
                        self.receiving = false
                        guard let sample else { return }
                        self.latest = sample.imageBuffer
                        self.lastFrame = DispatchTime.now().uptimeNanoseconds
                        self.sink.stream.notifyScheduledOutputChanged(
                            CMIOExtensionScheduledOutput(sequenceNumber: seq, hostTimeInNanoseconds: self.lastFrame))
                    }
                }
            }
        } else if receiving || latest != nil { resetInput() }
        if now &- lastFrame > 200_000_000 { latest = nil }
        let time = CMTime(value: Int64(now), timescale: 1_000_000_000)
        if let sample = frames.sample(latest, time) {
            source.stream.send(sample, discontinuity: [], hostTimeInNanoseconds: now)
        }
    }
}

#if !KNURL_TEST
@main struct Service {
    static func main() throws {
        let provider = Provider()
        try provider.publish()
        withExtendedLifetime(provider) { dispatchMain() }
    }
}
#endif
