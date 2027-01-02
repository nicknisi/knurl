import CoreMediaIO
import CoreVideo
import Foundation
import Security

// These IDs belong to the virtual camera, never to the current USB connection.
let deviceID = UUID(uuidString: "E537B72D-8598-4CE1-B75F-413E825DE0D1")!
let sourceID = UUID(uuidString: "734C20BA-6FDC-49E2-9D89-62C8315BE107")!
let sinkID = UUID(uuidString: "05970D96-F466-4E49-8025-AEDF0F8118E9")!
let demand = CMIOExtensionProperty(rawValue: "4cc_knrq_glob_0000")
let activeFormatProp = CMIOExtensionProperty(rawValue: "4cc_knrf_glob_0000")
let frameRateProp = CMIOExtensionProperty(rawValue: "4cc_knfp_glob_0000")
let readerCountProp = CMIOExtensionProperty(rawValue: "4cc_knrc_glob_0000")
let duration = CMTime(value: 1, timescale: 30)
let fastDuration = CMTime(value: 1, timescale: 60)

// CMIO can omit signingID even for the signed host. Verify the running
// producer against the extension's own team and the host identifier instead.
func isKnurlWriter(_ pid: pid_t) -> Bool {
    guard pid > 0, let task = SecTaskCreateFromSelf(nil),
          let team = SecTaskCopyValueForEntitlement(task, "com.apple.developer.team-identifier" as CFString, nil) as? String,
          !team.isEmpty else { return false }
    let rule = #"anchor apple generic and identifier "com.github.nicknisi.knurl.camera" and certificate leaf[subject.OU] = "\#(team)""#
    var requirement: SecRequirement?
    guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
          let requirement else { return false }
    let attributes = [kSecGuestAttributePid as String: pid, kSecGuestAttributeDynamicCode as String: true] as [String: Any]
    var guest: SecCode?
    let lookup = SecCodeCopyGuestWithAttributes(nil, attributes as CFDictionary, [], &guest)
    guard lookup == errSecSuccess, let guest else {
        NSLog("Knurl Camera: cannot identify writer %d (%d)", pid, lookup)
        return false
    }
    let status = SecCodeCheckValidity(guest, [], requirement)
    if status != errSecSuccess { NSLog("Knurl Camera: rejected writer %d (%d)", pid, status) }
    return status == errSecSuccess
}

final class Frames {
    static let resolutions: [(width: Int, height: Int)] = [
        (1280, 720),
        (1920, 1080),
        (3840, 2160),
    ]

    let formats: [CMVideoFormatDescription]
    private(set) var blacks: [CVPixelBuffer?]

    init() {
        formats = Self.resolutions.map { width, height in
            var description: CMVideoFormatDescription?
            precondition(CMVideoFormatDescriptionCreate(
                allocator: nil,
                codecType: kCVPixelFormatType_32BGRA,
                width: Int32(width),
                height: Int32(height),
                extensions: nil,
                formatDescriptionOut: &description
            ) == 0)
            return description!
        }
        blacks = Array(repeating: nil, count: Self.resolutions.count)
    }

    func blackBuffer(for index: Int) -> CVPixelBuffer {
        if let existing = blacks[index] { return existing }
        let (width, height) = Self.resolutions[index]
        var image: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        precondition(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes, &image) == 0)
        let buffer = image!
        CVPixelBufferLockBaseAddress(buffer, [])
        let bytes = CVPixelBufferGetBytesPerRow(buffer) * height
        CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt32.self)
            .initialize(repeating: 0xff000000, count: bytes / 4)
        CVPixelBufferUnlockBaseAddress(buffer, [])
        blacks[index] = buffer
        return buffer
    }

    func sample(_ image: CVPixelBuffer?, formatIndex: Int = 1, _ time: CMTime, interval: CMTime = duration) -> CMSampleBuffer? {
        guard formats.indices.contains(formatIndex) else { return nil }
        let format = formats[formatIndex]
        var timing = CMSampleTimingInfo(duration: interval, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var result: CMSampleBuffer?
        let valid = image.map { CMVideoFormatDescriptionMatchesImageBuffer(format, imageBuffer: $0) } ?? false
        let buffer = valid ? image! : blackBuffer(for: formatIndex)
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer,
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
        camera.frames.formats.map { format in
            let fast = format.dimensions.width <= 1920
            return CMIOExtensionStreamFormat(formatDescription: format, maxFrameDuration: duration,
                                             minFrameDuration: fast ? fastDuration : duration,
                                             validFrameDurations: fast ? [duration, fastDuration] : nil)
        }
    }
    var availableProperties: Set<CMIOExtensionProperty> {
        output ? [.streamActiveFormatIndex, .streamFrameDuration] :
            [.streamActiveFormatIndex, .streamFrameDuration, .streamSinkBufferQueueSize, .streamSinkBuffersRequiredForStartup]
    }
    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let result = CMIOExtensionStreamProperties(dictionary: [:])
        result.activeFormatIndex = output ? camera.activeFormatIndex : camera.sinkFormatIndex
        result.frameDuration = camera.interval
        if !output {
            result.sinkBufferQueueSize = 3
            result.sinkBuffersRequiredForStartup = 1
        }
        return result
    }
    func setStreamProperties(_ properties: CMIOExtensionStreamProperties) throws {
        if let index = properties.activeFormatIndex {
            guard Frames.resolutions.indices.contains(index) else {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(kCMIOHardwareIllegalOperationError))
            }
            if output {
                camera.setActiveFormat(index)
            } else {
                camera.sinkFormatIndex = index
            }
        }
    }
    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool {
        output || isKnurlWriter(client.pid)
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
    var activeFormatIndex = 1
    var sinkFormatIndex = 1
    private(set) var interval = duration
    private var device: CMIOExtensionDevice?
    private lazy var source = Port(self, output: true)
    private lazy var sink = Port(self, output: false)
    private var timer: DispatchSourceTimer?
    private var readers = 0
    private var lastPublishedReaders = 0
    private var receiving = false
    private var generation = 0
    private var latest: CVPixelBuffer?
    private var lastFrame: UInt64 = 0

    func publish() throws -> CMIOExtensionDevice {
        let published = CMIOExtensionDevice(localizedName: "Knurl Camera", deviceID: deviceID,
                                            legacyDeviceID: deviceID.uuidString, source: self)
        device = published
        try published.addStream(source.stream)
        try published.addStream(sink.stream)
        return published
    }

    var availableProperties: Set<CMIOExtensionProperty> {
        [.deviceModel, .deviceTransportType, demand, activeFormatProp, frameRateProp, readerCountProp]
    }
    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionDeviceProperties {
        let result = CMIOExtensionDeviceProperties(dictionary: [:])
        result.model = "Knurl Camera"
        result.transportType = 0x76697274 // 'virt'
        if properties.contains(demand) { result.setPropertyState(demandState, forProperty: demand) }
        if properties.contains(activeFormatProp) { result.setPropertyState(formatState, forProperty: activeFormatProp) }
        if properties.contains(frameRateProp) { result.setPropertyState(rateState, forProperty: frameRateProp) }
        if properties.contains(readerCountProp) { result.setPropertyState(readerCountState, forProperty: readerCountProp) }
        return result
    }
    func setDeviceProperties(_ properties: CMIOExtensionDeviceProperties) throws {}
    private var demandState: CMIOExtensionPropertyState<AnyObject> {
        CMIOExtensionPropertyState(value: (readers > 0 ? "1" : "0") as NSString)
    }
    private var formatState: CMIOExtensionPropertyState<AnyObject> {
        CMIOExtensionPropertyState(value: String(activeFormatIndex) as NSString)
    }
    private var rateState: CMIOExtensionPropertyState<AnyObject> {
        CMIOExtensionPropertyState(value: String(interval.timescale) as NSString)
    }
    private var activeReaderCount: Int {
        max(readers, source.stream.streamingClients.count)
    }
    private var readerCountState: CMIOExtensionPropertyState<AnyObject> {
        CMIOExtensionPropertyState(value: String(activeReaderCount) as NSString)
    }

    func setActiveFormat(_ index: Int) {
        guard Frames.resolutions.indices.contains(index) else { return }
        activeFormatIndex = index
        sinkFormatIndex = index
        if frames.formats[index].dimensions.width > 1920 { setInterval(duration) }
        if let image = latest, !CMVideoFormatDescriptionMatchesImageBuffer(frames.formats[index], imageBuffer: image) {
            latest = nil
        }
        device?.notifyPropertiesChanged([activeFormatProp: formatState])
    }

    // Follow the signed producer's negotiated cadence, not the user's preference
    // alone. A fallback camera may only be delivering 30 frames per second.
    func setInterval(_ requested: CMTime) {
        let next = requested == fastDuration && frames.formats[activeFormatIndex].dimensions.width <= 1920
            ? fastDuration : duration
        guard next != interval else { return }
        interval = next
        scheduleFrames()
        guard let device else { return }
        device.notifyPropertiesChanged([frameRateProp: rateState])
        let state = CMIOExtensionPropertyState<AnyObject>(value: CMTimeCopyAsDictionary(next, allocator: nil))
        source.stream.notifyPropertiesChanged([.streamFrameDuration: state])
        sink.stream.notifyPropertiesChanged([.streamFrameDuration: state])
    }
    private func scheduleFrames() {
        timer?.schedule(deadline: .now(), repeating: .nanoseconds(1_000_000_000 / Int(interval.timescale)))
    }
    func start() {
        readers += 1
        lastPublishedReaders = activeReaderCount
        device?.notifyPropertiesChanged([demand: demandState, readerCountProp: readerCountState])
        guard readers == 1 else { return }
        let clock = DispatchSource.makeTimerSource(queue: .main)
        clock.setEventHandler { [weak self] in self?.send() }
        timer = clock
        scheduleFrames()
        clock.resume()
    }
    func stop() {
        readers = max(0, readers - 1)
        if readers == 0 {
            timer?.cancel()
            timer = nil
            resetInput()
        }
        lastPublishedReaders = activeReaderCount
        device?.notifyPropertiesChanged([demand: demandState, readerCountProp: readerCountState])
    }
    func resetInput() {
        generation += 1
        latest = nil
        receiving = false
        setInterval(duration)
    }
    private func send() {
        guard readers > 0 else { return }
        let currentReaders = activeReaderCount
        if currentReaders != lastPublishedReaders {
            lastPublishedReaders = currentReaders
            device?.notifyPropertiesChanged([readerCountProp: readerCountState])
        }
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
                        self.setInterval(sample.duration)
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
        if let sample = frames.sample(latest, formatIndex: activeFormatIndex, time, interval: interval) {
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
