import Foundation

/// Raises a quiet microphone to a comfortable speaking level.
///
/// The gain only follows speech. It is also capped by the background noise, so pauses stay quiet
/// enough instead of filling up with amplified hiss.
public final class VoiceLeveler {
    private let targetLevel: Float = 0.09
    private let maxGain: Float = 14
    private let maxNoiseLevel: Float = 0.004
    private let blockSize = 480

    private var noiseFloor: Float = 0.002
    private var speechLevel: Float = 0
    public private(set) var gain: Float = 1

    public init() {}

    public func process(_ samples: inout StereoSamples) {
        var start = 0
        while start < samples.count {
            let end = min(start + blockSize, samples.count)
            var sum: Float = 0
            for i in start..<end { sum += samples.left[i] * samples.left[i] }
            guard sum.isFinite else {
                start = end
                continue
            }
            let level = (sum / Float(end - start)).squareRoot()
            let next = nextGain(for: level)
            let step = (next - gain) / Float(end - start)
            for i in start..<end {
                gain += step
                samples.left[i] *= gain
                samples.right[i] *= gain
            }
            gain = next
            start = end
        }
    }

    private func nextGain(for level: Float) -> Float {
        // Digital silence says nothing about the room.
        guard level > 0.00001 else { return gain }
        noiseFloor = level < noiseFloor ? noiseFloor + (level - noiseFloor) * 0.2 : min(noiseFloor * 1.0007, 0.02)
        let noiseCap = max(1, maxNoiseLevel / max(noiseFloor, 0.00001))
        guard level > max(noiseFloor * 3.5, 0.0008) else { return min(gain, noiseCap) }
        speechLevel = speechLevel == 0 ? level : speechLevel + (level - speechLevel) * (level > speechLevel ? 0.1 : 0.01)
        let desired = min(max(targetLevel / speechLevel, 1), min(maxGain, noiseCap))
        return gain + (desired - gain) * (desired < gain ? 0.2 : 0.03)
    }
}
