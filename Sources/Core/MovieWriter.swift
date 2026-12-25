import AVFoundation

/// Writes the picture and the mixed sound to an MP4 file. Use from one queue only.
final class MovieWriter {
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let audioInput: AVAssetWriterInput?
    private let audioFormat: CMAudioFormatDescription?
    private let startTime: CMTime
    private var pendingAudio: [CMSampleBuffer] = []
    private var writtenAudioFrames: Int64 = 0
    private var lastVideoTime = CMTime.invalid

    init(url: URL, width: Int, height: Int, hasAudio: Bool, startTime: CMTime) throws {
        self.startTime = startTime
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        // Keeps the file readable even if the Mac crashes while recording.
        writer.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)
        let bitRate = min(max(width * height * 5, 4_000_000), 24_000_000)
        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitRate,
                // Reordered frames, uneven frame times and fragments together make AVAssetWriter fail (-16341).
                AVVideoAllowFrameReorderingKey: false,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: 60,
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
            ] as [String: Any],
        ])
        videoInput.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: nil)
        writer.add(videoInput)

        if hasAudio {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: mixSampleRate,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 192_000,
            ])
            input.expectsMediaDataInRealTime = true
            writer.add(input)
            audioInput = input
            audioFormat = try Self.makeAudioFormat()
        } else {
            audioInput = nil
            audioFormat = nil
        }
        guard writer.startWriting() else { throw writer.error ?? RecorderError.cannotWrite }
        writer.startSession(atSourceTime: startTime)
    }

    var failure: Error? { writer.status == .failed ? (writer.error ?? RecorderError.cannotWrite) : nil }

    /// Skips the picture and returns false while the encoder is busy.
    @discardableResult
    func appendVideo(_ pixelBuffer: CVPixelBuffer, at time: CMTime) -> Bool {
        guard writer.status == .writing, videoInput.isReadyForMoreMediaData,
              !lastVideoTime.isValid || time > lastVideoTime,
              adaptor.append(pixelBuffer, withPresentationTime: time) else { return false }
        lastVideoTime = time
        return true
    }

    /// The last picture decides how long the video is, so it is worth waiting for.
    func appendLastVideo(_ pixelBuffer: CVPixelBuffer, at time: CMTime) {
        let deadline = Date().addingTimeInterval(2)
        while !videoInput.isReadyForMoreMediaData, writer.status == .writing, Date() < deadline { usleep(5_000) }
        appendVideo(pixelBuffer, at: time)
    }

    func appendAudio(_ samples: StereoSamples) {
        guard let format = audioFormat, samples.count > 0 else { return }
        if let buffer = makeSampleBuffer(samples, format: format) { pendingAudio.append(buffer) }
        writtenAudioFrames += Int64(samples.count)
        flushAudio()
    }

    private func flushAudio() {
        guard let input = audioInput else { return }
        while let next = pendingAudio.first, writer.status == .writing, input.isReadyForMoreMediaData {
            input.append(next)
            pendingAudio.removeFirst()
        }
    }

    func finish(at endTime: CMTime, completion: @escaping (Error?) -> Void) {
        let deadline = Date().addingTimeInterval(5)
        while !pendingAudio.isEmpty, writer.status == .writing, Date() < deadline {
            flushAudio()
            if !pendingAudio.isEmpty { usleep(5_000) }
        }
        guard writer.status == .writing else {
            completion(writer.error ?? RecorderError.cannotWrite)
            return
        }
        videoInput.markAsFinished()
        audioInput?.markAsFinished()
        writer.endSession(atSourceTime: endTime)
        writer.finishWriting { [writer] in
            completion(writer.status == .completed ? nil : (writer.error ?? RecorderError.cannotWrite))
        }
    }

    private static func makeAudioFormat() throws -> CMAudioFormatDescription {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: mixSampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8,
            mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        guard let result = format else { throw RecorderError.cannotWrite }
        return result
    }

    private func makeSampleBuffer(_ samples: StereoSamples, format: CMAudioFormatDescription) -> CMSampleBuffer? {
        var interleaved = [Float](repeating: 0, count: samples.count * 2)
        for i in 0..<samples.count {
            interleaved[2 * i] = samples.left[i]
            interleaved[2 * i + 1] = samples.right[i]
        }
        let byteCount = interleaved.count * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: byteCount, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: byteCount,
            flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
            let data = block,
            CMBlockBufferReplaceDataBytes(with: interleaved, blockBuffer: data, offsetIntoDestination: 0, dataLength: byteCount) == noErr
        else { return nil }
        let time = CMTimeAdd(startTime, CMTime(value: writtenAudioFrames, timescale: CMTimeScale(mixSampleRate)))
        var result: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: data, formatDescription: format, sampleCount: samples.count,
            presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &result)
        return result
    }
}
