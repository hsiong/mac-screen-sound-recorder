import AVFoundation

/// Converts whatever a device delivers to 48 kHz stereo.
///
/// Bluetooth headsets switch to 16 or 24 kHz mono as soon as their microphone is used, and may
/// switch while recording. The format is therefore read from every buffer and never assumed.
public final class FormatNormalizer {
    public enum ChannelMode {
        /// Keep the first two channels.
        case stereo
        /// Average all channels, so a one-sided microphone is heard on both sides.
        case mono
    }

    private let mode: ChannelMode
    private var converter: AVAudioConverter?
    private var outputFormat: AVAudioFormat?

    public init(mode: ChannelMode) {
        self.mode = mode
    }

    public func convert(_ sampleBuffer: CMSampleBuffer) -> StereoSamples? {
        guard let buffer = Self.pcmBuffer(from: sampleBuffer) else { return nil }
        return convert(buffer)
    }

    public func convert(_ input: AVAudioPCMBuffer) -> StereoSamples? {
        guard input.frameLength > 0 else { return nil }
        if converter == nil || converter?.inputFormat != input.format {
            guard let output = Self.floatFormat(rate: mixSampleRate, like: input.format),
                  let created = AVAudioConverter(from: input.format, to: output) else { return nil }
            created.sampleRateConverterQuality = AVAudioQuality.high.rawValue
            converter = created
            outputFormat = output
        }
        guard let converter = converter, let outputFormat = outputFormat else { return nil }

        let ratio = mixSampleRate / input.format.sampleRate
        let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return nil }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return input
        }
        guard status != .error, let channels = output.floatChannelData else { return nil }
        return mix(channels, channelCount: Int(outputFormat.channelCount), frames: Int(output.frameLength))
    }

    private func mix(_ channels: UnsafePointer<UnsafeMutablePointer<Float>>, channelCount: Int, frames: Int) -> StereoSamples {
        func copy(_ channel: Int) -> [Float] {
            Array(UnsafeBufferPointer(start: channels[channel], count: frames))
        }
        if channelCount == 1 {
            let mono = copy(0)
            return StereoSamples(left: mono, right: mono)
        }
        if mode == .stereo {
            return StereoSamples(left: copy(0), right: copy(1))
        }
        var mono = [Float](repeating: 0, count: frames)
        for channel in 0..<channelCount {
            for i in 0..<frames { mono[i] += channels[channel][i] }
        }
        let scale = 1 / Float(channelCount)
        for i in 0..<frames { mono[i] *= scale }
        return StereoSamples(left: mono, right: mono)
    }

    private static func floatFormat(rate: Double, like input: AVAudioFormat) -> AVAudioFormat? {
        if input.channelCount <= 2 {
            return AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: input.channelCount, interleaved: false)
        }
        guard let layout = input.channelLayout ?? discreteLayout(input.channelCount) else { return nil }
        return AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, interleaved: false, channelLayout: layout)
    }

    private static func discreteLayout(_ channels: AVAudioChannelCount) -> AVAudioChannelLayout? {
        AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | channels)
    }

    static func pcmBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard CMSampleBufferDataIsReady(sampleBuffer),
              let description = CMSampleBufferGetFormatDescription(sampleBuffer),
              let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description) else { return nil }
        var asbd = basic.pointee
        let format: AVAudioFormat?
        if asbd.mChannelsPerFrame <= 2 {
            format = AVAudioFormat(streamDescription: &asbd)
        } else {
            format = AVAudioFormat(streamDescription: &asbd, channelLayout: discreteLayout(asbd.mChannelsPerFrame))
        }
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard let format = format, frames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
        return status == noErr ? buffer : nil
    }
}
