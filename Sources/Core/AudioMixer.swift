import Foundation

/// One source placed on the shared timeline. Positions are 48 kHz frames since the first picture.
struct SourceTimeline {
    /// Larger jumps are real gaps, such as a device that was reconnected.
    static let gapFrames: Int64 = 2_880
    /// Smaller, lasting offsets come from device clocks and are corrected one sample at a time.
    static let driftFrames: Double = 480

    private(set) var samples = StereoSamples()
    private(set) var start: Int64 = 0
    private var drift: Double = 0

    var end: Int64 { start + Int64(samples.count) }

    mutating func append(_ incoming: StereoSamples, at frame: Int64) {
        guard incoming.count > 0 else { return }
        var incoming = incoming
        let offset = frame - end
        if offset > Self.gapFrames {
            samples.fadeOutEnd()
            samples.append(.silence(Int(offset)))
            incoming.fadeIn()
            drift = 0
        } else if offset < -Self.gapFrames {
            let overlap = Int(min(-offset, Int64(incoming.count)))
            incoming.removeFirst(overlap)
            guard incoming.count > 0 else { return }
            incoming.fadeIn()
            drift = 0
        } else {
            // Timestamps jitter, so buffers are joined seamlessly and only the average offset counts.
            drift += (Double(offset) - drift) * 0.05
            if abs(drift) > Self.driftFrames {
                incoming = incoming.resized(to: incoming.count + (drift > 0 ? 1 : -1))
            }
        }
        samples.append(incoming)
    }

    /// Returns exactly the requested range and fills what never arrived with silence.
    mutating func take(upTo frame: Int64) -> StereoSamples {
        let wanted = Int(frame - start)
        guard wanted > 0 else { return StereoSamples() }
        let available = min(wanted, samples.count)
        var result = StereoSamples(left: Array(samples.left.prefix(available)), right: Array(samples.right.prefix(available)))
        samples.removeFirst(available)
        if available < wanted {
            result.fadeOutEnd()
            result.append(.silence(wanted - available))
        }
        start = frame
        return result
    }
}

public enum AudioSource: Int, CaseIterable {
    case system
    case microphone
}

/// Adds the computer's sound and the microphone into one track.
public final class AudioMixer {
    /// How long a late source is waited for; Bluetooth microphones deliver with a delay.
    static let maxWaitFrames: Int64 = 48_000

    private var timelines: [AudioSource: SourceTimeline] = [:]
    public private(set) var position: Int64 = 0

    public init(sources: [AudioSource]) {
        for source in sources { timelines[source] = SourceTimeline() }
    }

    public func push(_ samples: StereoSamples, from source: AudioSource, at frame: Int64) {
        timelines[source]?.append(samples, at: frame)
    }

    /// Mixes everything that is complete, or that has been waited for long enough.
    public func drain(now: Int64) -> StereoSamples? {
        let complete = timelines.values.map(\.end).min() ?? 0
        return mix(upTo: max(complete, now - Self.maxWaitFrames))
    }

    public func finish(at frame: Int64) -> StereoSamples? {
        mix(upTo: frame)
    }

    private func mix(upTo frame: Int64) -> StereoSamples? {
        guard frame > position else { return nil }
        var result = StereoSamples.silence(Int(frame - position))
        for source in Array(timelines.keys) {
            guard let part = timelines[source]?.take(upTo: frame) else { continue }
            for i in 0..<result.count {
                result.left[i] += part.left[i]
                result.right[i] += part.right[i]
            }
        }
        for i in 0..<result.count {
            result.left[i] = Self.limit(result.left[i])
            result.right[i] = Self.limit(result.right[i])
        }
        position = frame
        return result
    }

    /// Rounds off peaks instead of clipping them when both sources are loud.
    static func limit(_ value: Float) -> Float {
        let magnitude = abs(value)
        guard magnitude > 0.8 else { return value }
        let limited = 0.8 + 0.19 * tanh((magnitude - 0.8) / 0.19)
        return value < 0 ? -limited : limited
    }
}
