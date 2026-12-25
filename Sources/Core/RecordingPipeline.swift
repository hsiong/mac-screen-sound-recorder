import AVFoundation

public struct SourceReport {
    public let enabled: Bool
    /// Whether anything clearly audible arrived.
    public let heard: Bool
}

public struct RecordingSummary {
    public let url: URL
    public let duration: Double
    public let system: SourceReport
    public let microphone: SourceReport
}

public struct LiveStatus {
    public let elapsed: Double
    public let systemLevel: Float
    public let microphoneLevel: Float
    public let microphoneStalled: Bool
}

/// Puts pictures and both sounds on one timeline. All calls must come from the same queue.
///
/// It knows nothing about screens or devices, so it can be checked without any permission.
public final class RecordingPipeline {
    private let url: URL
    private let width: Int
    private let height: Int
    private let systemEnabled: Bool
    private let microphoneEnabled: Bool
    private let mixer: AudioMixer
    private let systemNormalizer = FormatNormalizer(mode: .stereo)
    private let microphoneNormalizer = FormatNormalizer(mode: .mono)
    private let leveler: VoiceLeveler?

    private var writer: MovieWriter?
    private var startTime = CMTime.invalid
    private var endTime = CMTime.invalid
    private var lastPicture: CVPixelBuffer?
    private var lastPictureTime = CMTime.invalid
    private var lastMicrophoneTime = CMTime.invalid
    private var latestTime = CMTime.invalid
    private var levels: [AudioSource: Float] = [:]
    private var audibleFrames: [AudioSource: Int] = [:]

    public init(url: URL, width: Int, height: Int, systemAudio: Bool, microphone: Bool, raiseQuietVoice: Bool) {
        self.url = url
        self.width = width
        self.height = height
        systemEnabled = systemAudio
        microphoneEnabled = microphone
        leveler = raiseQuietVoice ? VoiceLeveler() : nil
        mixer = AudioMixer(sources: (systemAudio ? [.system] : []) + (microphone ? [.microphone] : []))
    }

    public var failure: Error? { writer?.failure }

    public func addPicture(_ pixelBuffer: CVPixelBuffer, at time: CMTime) throws {
        guard !endTime.isValid, time.isNumeric else { return }
        if writer == nil {
            writer = try MovieWriter(url: url, width: width, height: height, hasAudio: systemEnabled || microphoneEnabled, startTime: time)
            startTime = time
            latestTime = time
        }
        lastPicture = pixelBuffer
        if writer?.appendVideo(pixelBuffer, at: time) == true { lastPictureTime = time }
    }

    public func addSystemAudio(_ sampleBuffer: CMSampleBuffer) {
        guard systemEnabled, writer != nil, let samples = systemNormalizer.convert(sampleBuffer) else { return }
        add(samples, from: .system, at: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
    }

    /// `time` must already be on the host clock; capture devices have clocks of their own.
    public func addMicrophone(_ sampleBuffer: CMSampleBuffer, at time: CMTime) {
        guard isPlausible(time) else { return }
        lastMicrophoneTime = time
        guard microphoneEnabled, writer != nil, var samples = microphoneNormalizer.convert(sampleBuffer) else { return }
        leveler?.process(&samples)
        add(samples, from: .microphone, at: time)
    }

    private func add(_ incoming: StereoSamples, from source: AudioSource, at time: CMTime) {
        guard isPlausible(time) else { return }
        var samples = incoming
        samples.removeInvalidValues()
        let level = samples.rms
        levels[source] = max(level, (levels[source] ?? 0) * 0.8)
        if level > 0.003 { audibleFrames[source, default: 0] += samples.count }
        mixer.push(samples, from: source, at: frame(at: time))
    }

    /// Devices may report nonsense while reconnecting. Sound from the far future would mean hours of silence.
    private func isPlausible(_ time: CMTime) -> Bool {
        time.isNumeric && (!latestTime.isValid || abs(CMTimeSubtract(time, latestTime).seconds) < 30)
    }

    private func frame(at time: CMTime) -> Int64 {
        Int64((CMTimeSubtract(time, startTime).seconds * mixSampleRate).rounded())
    }

    /// Call a few times per second. Keeps the file moving when nothing changes on screen.
    @discardableResult
    public func tick(now: CMTime) -> LiveStatus? {
        guard let writer = writer else { return nil }
        latestTime = now
        if !endTime.isValid, let picture = lastPicture, !lastPictureTime.isValid || CMTimeSubtract(now, lastPictureTime).seconds > 0.5 {
            if writer.appendVideo(picture, at: now) { lastPictureTime = now }
        }
        let limit = endTime.isValid ? min(now, endTime) : now
        if let mixed = mixer.drain(now: frame(at: limit)) { writer.appendAudio(mixed) }
        let lastSound = lastMicrophoneTime.isValid ? max(lastMicrophoneTime, startTime) : startTime
        return LiveStatus(
            elapsed: CMTimeSubtract(limit, startTime).seconds,
            systemLevel: levels[.system] ?? 0,
            microphoneLevel: levels[.microphone] ?? 0,
            microphoneStalled: microphoneEnabled && CMTimeSubtract(now, lastSound).seconds > 2)
    }

    /// Fixes the end. Sound that is still on its way may be added until `finish` is called.
    public func markEnd(at time: CMTime) {
        if !endTime.isValid { endTime = time }
    }

    public func finish(completion: @escaping (Result<RecordingSummary, Error>) -> Void) {
        guard let writer = writer, endTime.isValid, endTime > startTime else {
            completion(.failure(RecorderError.nothingCaptured))
            return
        }
        if let picture = lastPicture { writer.appendLastVideo(picture, at: endTime) }
        if let mixed = mixer.finish(at: frame(at: endTime)) { writer.appendAudio(mixed) }
        let summary = RecordingSummary(
            url: url, duration: CMTimeSubtract(endTime, startTime).seconds,
            system: report(.system, enabled: systemEnabled),
            microphone: report(.microphone, enabled: microphoneEnabled))
        writer.finish(at: endTime) { error in
            completion(error.map { .failure($0) } ?? .success(summary))
        }
    }

    private func report(_ source: AudioSource, enabled: Bool) -> SourceReport {
        // A fifth of a second above the noise is enough to rule out clicks.
        SourceReport(enabled: enabled, heard: (audibleFrames[source] ?? 0) > 9_600)
    }
}
