import AVFoundation
import ScreenCaptureKit

public struct RecordingOptions {
    public var displayID: CGDirectDisplayID
    /// Points from the top left corner of the display.
    public var region: CGRect
    public var scale: CGFloat
    public var systemAudio: Bool
    public var microphone: MicrophoneChoice
    public var raiseQuietVoice: Bool
    public var url: URL

    public init(displayID: CGDirectDisplayID, region: CGRect, scale: CGFloat, systemAudio: Bool,
                microphone: MicrophoneChoice, raiseQuietVoice: Bool, url: URL) {
        self.displayID = displayID
        self.region = region
        self.scale = scale
        self.systemAudio = systemAudio
        self.microphone = microphone
        self.raiseQuietVoice = raiseQuietVoice
        self.url = url
    }
}

public enum EarlyStop {
    case diskAlmostFull
    case captureEnded
}

public enum DiskSpace {
    static let reserve: Int64 = 300_000_000
    static let neededToStart: Int64 = 1_000_000_000

    /// Nil when macOS cannot tell, which must not block a recording.
    static func free(at url: URL) -> Int64? {
        let values = try? url.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage.flatMap { $0 > 0 ? $0 : nil }
    }

    public static func check(for url: URL) throws {
        if let free = free(at: url), free < neededToStart { throw RecorderError.diskFull }
    }
}

/// Records one region. Create a new instance for every recording.
public final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate {
    /// Both are called on the main queue.
    public var onStatus: ((LiveStatus) -> Void)?
    public var onFinish: ((Result<RecordingSummary, Error>, EarlyStop?) -> Void)?

    private let options: RecordingOptions
    private let queue = DispatchQueue(label: "recorder.pipeline", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let pipeline: RecordingPipeline
    private let pixelSize: (width: Int, height: Int)
    private var stream: SCStream?
    private var microphone: MicrophoneCapture?
    private var timer: DispatchSourceTimer?
    private var activity: NSObjectProtocol?
    private var lastRestart = Date.distantPast
    private var stopping = false
    private var earlyStop: EarlyStop?
    private var tickCount = 0

    public init(options: RecordingOptions) {
        self.options = options
        pixelSize = RegionGeometry.pixelSize(of: options.region, scale: options.scale)
        pipeline = RecordingPipeline(
            url: options.url, width: pixelSize.width, height: pixelSize.height,
            systemAudio: options.systemAudio, microphone: options.microphone != .off,
            raiseQuietVoice: options.raiseQuietVoice)
    }

    public func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first(where: { $0.displayID == options.displayID }) else {
            throw RecorderError.displayMissing
        }
        // The recorder's own frame and buttons must not show up in the video.
        let ownApp = content.applications.filter { $0.processID == getpid() }
        let filter = SCContentFilter(display: display, excludingApplications: ownApp, exceptingWindows: [])
        let stream = SCStream(filter: filter, configuration: makeConfiguration(), delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if options.systemAudio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }

        if options.microphone != .off {
            let capture = MicrophoneCapture(choice: options.microphone, outputQueue: queue) { [weak self] buffer, time in
                self?.pipeline.addMicrophone(buffer, at: time)
            }
            try capture.start()
            microphone = capture
        }
        do {
            try await stream.startCapture()
        } catch {
            microphone?.stop()
            throw error
        }
        queue.sync {
            self.stream = stream
            // Writing may already have failed on the very first picture.
            if stopping {
                releaseDevices()
                return
            }
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Recording the screen")
            startTimer()
        }
    }

    private func makeConfiguration() -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = options.region
        configuration.width = pixelSize.width
        configuration.height = pixelSize.height
        configuration.scalesToFit = true
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.queueDepth = 8
        configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        configuration.showsCursor = true
        configuration.capturesAudio = options.systemAudio
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = Int(mixSampleRate)
        configuration.channelCount = 2
        return configuration
    }

    private func startTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    private func tick() {
        guard let status = pipeline.tick(now: Self.now()) else { return }
        if let failure = pipeline.failure, !stopping {
            finish(with: failure)
            return
        }
        tickCount += 1
        // A full disk would break the file, so stop while there is still room to finish it.
        if tickCount % 30 == 0, !stopping, let free = DiskSpace.free(at: options.url), free < DiskSpace.reserve {
            earlyStop = .diskAlmostFull
            beginStop()
        }
        if status.microphoneStalled, !stopping, Date().timeIntervalSince(lastRestart) > 3 {
            lastRestart = Date()
            microphone?.restart()
        }
        DispatchQueue.main.async { [weak self] in self?.onStatus?(status) }
    }

    public func stop() {
        queue.async { self.beginStop() }
    }

    private func beginStop() {
        guard !stopping else { return }
        stopping = true
        pipeline.markEnd(at: Self.now())
        // Bluetooth sound arrives late; wait for the last word before closing the file.
        queue.asyncAfter(deadline: .now() + 0.4) { self.closeAndSave() }
    }

    private func closeAndSave() {
        releaseDevices()
        pipeline.finish { result in
            DispatchQueue.main.async { self.onFinish?(result, self.earlyStop) }
        }
    }

    private func finish(with error: Error) {
        stopping = true
        releaseDevices()
        DispatchQueue.main.async { self.onFinish?(.failure(error), nil) }
    }

    private func releaseDevices() {
        timer?.cancel()
        timer = nil
        microphone?.stop()
        stream?.stopCapture { _ in }
        stream = nil
        if let activity = activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    private static func now() -> CMTime {
        CMClockGetTime(CMClockGetHostTimeClock())
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid else { return }
        switch type {
        case .screen:
            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let rawStatus = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: rawStatus) == .complete,
                  let picture = sampleBuffer.imageBuffer else { return }
            do {
                try pipeline.addPicture(picture, at: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
            } catch {
                if !stopping { finish(with: error) }
            }
        case .audio:
            pipeline.addSystemAudio(sampleBuffer)
        default:
            break
        }
    }

    /// The display was unplugged, or the user stopped sharing from the menu bar. Keep what exists.
    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        let byUser = (error as NSError).domain == SCStreamErrorDomain && (error as NSError).code == SCStreamError.userStopped.rawValue
        queue.async {
            if !self.stopping, !byUser { self.earlyStop = .captureEnded }
            self.beginStop()
        }
    }
}
