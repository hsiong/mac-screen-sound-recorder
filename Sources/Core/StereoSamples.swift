import AVFoundation

/// Every source is converted to this rate before mixing.
public let mixSampleRate: Double = 48_000

public struct StereoSamples {
    public var left: [Float]
    public var right: [Float]

    public init(left: [Float] = [], right: [Float] = []) {
        self.left = left
        self.right = right
    }

    public static func silence(_ count: Int) -> StereoSamples {
        StereoSamples(left: [Float](repeating: 0, count: count), right: [Float](repeating: 0, count: count))
    }

    public var count: Int { left.count }

    public mutating func append(_ other: StereoSamples) {
        left.append(contentsOf: other.left)
        right.append(contentsOf: other.right)
    }

    public mutating func removeFirst(_ count: Int) {
        left.removeFirst(count)
        right.removeFirst(count)
    }

    /// Fades the first samples in, so that joining two pieces does not click.
    public mutating func fadeIn(_ length: Int = 240) {
        let n = min(length, count)
        for i in 0..<n {
            let gain = Float(i) / Float(n)
            left[i] *= gain
            right[i] *= gain
        }
    }

    public mutating func fadeOutEnd(_ length: Int = 240) {
        let n = min(length, count)
        for i in 0..<n {
            let gain = Float(i) / Float(n)
            left[count - 1 - i] *= gain
            right[count - 1 - i] *= gain
        }
    }

    /// Stretches or shrinks by a sample or so; far too little to hear.
    public func resized(to newCount: Int) -> StereoSamples {
        guard count > 1, newCount > 1, newCount != count else { return self }
        let step = Double(count - 1) / Double(newCount - 1)
        func scale(_ input: [Float]) -> [Float] {
            (0..<newCount).map { i in
                let position = Double(i) * step
                let index = min(Int(position), input.count - 2)
                let fraction = Float(position - Double(index))
                return input[index] * (1 - fraction) + input[index + 1] * fraction
            }
        }
        return StereoSamples(left: scale(left), right: scale(right))
    }

    /// One broken value would otherwise spread through the whole encoder.
    mutating func removeInvalidValues() {
        for i in 0..<count {
            if !left[i].isFinite { left[i] = 0 }
            if !right[i].isFinite { right[i] = 0 }
        }
    }

    public var rms: Float {
        guard count > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<count { sum += left[i] * left[i] + right[i] * right[i] }
        return (sum / Float(2 * count)).squareRoot()
    }
}
