import AVFoundation
import Foundation

// Feeds made-up pictures and sounds through the real pipeline, then reads the finished MP4 back.
// Needs no permission and never touches the real screen or microphone.

var failures = 0

func check(_ name: String, _ passed: Bool, _ detail: String = "") {
    print("\(passed ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  [\(detail)]")")
    if !passed { failures += 1 }
}

func pcmBuffer(rate: Double, channels: UInt32, frames: Int, int16: Bool = false, sample: (Int) -> Float) -> CMSampleBuffer {
    let bytes = int16 ? 2 : 4
    var asbd = AudioStreamBasicDescription(
        mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: (int16 ? kAudioFormatFlagIsSignedInteger : kAudioFormatFlagIsFloat) | kAudioFormatFlagIsPacked,
        mBytesPerPacket: UInt32(bytes) * channels, mFramesPerPacket: 1, mBytesPerFrame: UInt32(bytes) * channels,
        mChannelsPerFrame: channels, mBitsPerChannel: UInt32(bytes * 8), mReserved: 0)
    var format: CMAudioFormatDescription?
    CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                   magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
    var data = Data()
    for i in 0..<frames {
        for _ in 0..<channels {
            if int16 {
                withUnsafeBytes(of: Int16(max(-1, min(1, sample(i))) * 32_767)) { data.append(contentsOf: $0) }
            } else {
                withUnsafeBytes(of: sample(i)) { data.append(contentsOf: $0) }
            }
        }
    }
    var block: CMBlockBuffer?
    CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: data.count, blockAllocator: nil,
                                       customBlockSource: nil, offsetToData: 0, dataLength: data.count,
                                       flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
    data.withUnsafeBytes {
        _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: data.count)
    }
    var result: CMSampleBuffer?
    CMAudioSampleBufferCreateReadyWithPacketDescriptions(
        allocator: nil, dataBuffer: block!, formatDescription: format!, sampleCount: frames,
        presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &result)
    return result!
}

func retimed(_ buffer: CMSampleBuffer, to seconds: Double) -> CMSampleBuffer {
    var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time(seconds), decodeTimeStamp: .invalid)
    timing.duration = CMTime(value: 1, timescale: 48_000)
    var result: CMSampleBuffer?
    CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: buffer, sampleTimingEntryCount: 1,
                                          sampleTimingArray: &timing, sampleBufferOut: &result)
    return result!
}

func time(_ seconds: Double) -> CMTime { CMTime(seconds: 1_000 + seconds, preferredTimescale: 1_000_000_000) }

func picture(width: Int, height: Int, shade: UInt8) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attributes, &buffer)
    CVPixelBufferLockBaseAddress(buffer!, [])
    memset(CVPixelBufferGetBaseAddressOfPlane(buffer!, 0)!, Int32(shade), CVPixelBufferGetBytesPerRowOfPlane(buffer!, 0) * height)
    memset(CVPixelBufferGetBaseAddressOfPlane(buffer!, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(buffer!, 1) * height / 2)
    CVPixelBufferUnlockBaseAddress(buffer!, [])
    return buffer!
}

func readSound(_ url: URL) -> [Float] {
    guard let file = try? AVAudioFile(forReading: url),
          let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
          (try? file.read(into: buffer)) != nil else { return [] }
    return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
}

/// Strength of one pure tone, so pitch errors show up as a missing tone.
func tone(_ frequency: Double, in samples: ArraySlice<Float>) -> Double {
    var real = 0.0, imaginary = 0.0
    for (i, value) in samples.enumerated() {
        let angle = 2 * Double.pi * frequency * Double(i) / mixSampleRate
        real += Double(value) * cos(angle)
        imaginary += Double(value) * sin(angle)
    }
    return 2 * (real * real + imaginary * imaginary).squareRoot() / Double(max(samples.count, 1))
}

func level(_ samples: ArraySlice<Float>) -> Double {
    (samples.reduce(0.0) { $0 + Double($1 * $1) } / Double(max(samples.count, 1))).squareRoot()
}

func seconds(_ samples: [Float], _ from: Double, _ to: Double) -> ArraySlice<Float> {
    let start = min(Int(from * mixSampleRate), samples.count), end = min(Int(to * mixSampleRate), samples.count)
    return samples[start..<max(start, end)]
}

let folder = FileManager.default.temporaryDirectory.appendingPathComponent("screen-sound-recorder-checks-\(getpid())")
try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

struct Scenario {
    var length = 6.0
    /// Rate and channel count of the microphone at a given moment; nil means it delivers nothing.
    var microphone: (Double) -> (rate: Double, channels: UInt32)? = { _ in (24_000, 1) }
    var microphoneDelay = 0.0
    var microphoneClock = 1.0
    var systemRunning: (Double) -> Bool = { _ in true }
    var int16 = false
}

/// Computer sound is a 1000 Hz tone, the voice is a 440 Hz tone. Both must come out at that pitch.
func record(_ name: String, _ scenario: Scenario) -> (sound: [Float], summary: RecordingSummary?, url: URL, stalled: Bool) {
    let url = folder.appendingPathComponent("\(name).mp4")
    let pipeline = RecordingPipeline(url: url, width: 640, height: 360, systemAudio: true, microphone: true, raiseQuietVoice: false)
    var events: [(at: Double, run: () -> Void)] = []
    var stalled = false
    var t = 0.0
    while t < scenario.length {
        let moment = t
        // The picture only changes during the first second, like a page nobody touches.
        if moment < 1 { events.append((moment, { try! pipeline.addPicture(picture(width: 640, height: 360, shade: UInt8(60 + moment * 100)), at: time(moment)); usleep(3_000) })) }
        t += 1.0 / 30
    }
    var systemFrame = 0
    while Double(systemFrame) / 48_000 < scenario.length {
        let start = systemFrame, moment = Double(start) / 48_000
        let toneStep: Double = 2 * Double.pi * 1_000 / 48_000
        if scenario.systemRunning(moment) {
            let buffer = pcmBuffer(rate: 48_000, channels: 2, frames: 960) { Float(0.2 * sin(toneStep * Double(start + $0))) }
            events.append((moment + 0.02, { pipeline.addSystemAudio(retimed(buffer, to: moment)) }))
        }
        systemFrame += 960
    }
    var generator = SystemRandomNumberGenerator()
    var moment = 0.0, phase = 0.0
    while moment < scenario.length {
        guard let format = scenario.microphone(moment) else { moment += 0.01; continue }
        let frames = Int(format.rate / 100)
        let startPhase = phase
        let step: Double = 2 * Double.pi * 440 / format.rate
        let buffer = pcmBuffer(rate: format.rate, channels: format.channels, frames: frames, int16: scenario.int16) {
            Float(0.2 * sin(startPhase + step * Double($0)))
        }
        phase += step * Double(frames)
        // Real timestamps jitter by a few milliseconds.
        let jitter = Double.random(in: -0.003...0.003, using: &generator)
        let stamp = max(0, moment * scenario.microphoneClock + jitter)
        events.append((moment + 0.02 + scenario.microphoneDelay, { pipeline.addMicrophone(buffer, at: time(stamp)) }))
        moment += 0.01
    }
    t = 0.05
    while t < scenario.length {
        let moment = t
        events.append((moment, { if pipeline.tick(now: time(moment))?.microphoneStalled == true { stalled = true } }))
        t += 0.1
    }
    for event in events.sorted(by: { $0.at < $1.at }) { event.run() }
    pipeline.markEnd(at: time(scenario.length))
    var summary: RecordingSummary?
    let done = DispatchSemaphore(value: 0)
    pipeline.finish { result in
        switch result {
        case .success(let value): summary = value
        case .failure(let error): print("      finish failed: \(error)")
        }
        done.signal()
    }
    done.wait()
    return (readSound(url), summary, url, stalled)
}

/// Everything that is neither tone: noise, clicks and gaps all end up here.
func residue(_ sound: ArraySlice<Float>) -> Double {
    let parts = tone(1_000, in: sound), voice = tone(440, in: sound)
    return max(0, pow(level(sound), 2) - parts * parts / 2 - voice * voice / 2).squareRoot()
}

func expectClean(_ name: String, _ sound: [Float], from: Double, to: Double, limit: Double = 0.012) {
    // Half-second windows keep the check insensitive to slow phase drift.
    var worstVoice = 1.0, worstSystem = 1.0, worstResidue = 0.0
    var start = from
    while start + 0.5 <= to {
        let part = seconds(sound, start, start + 0.5)
        worstVoice = min(worstVoice, tone(440, in: part)); worstSystem = min(worstSystem, tone(1_000, in: part))
        worstResidue = max(worstResidue, residue(part))
        start += 0.5
    }
    check(name, worstVoice > 0.18 && worstSystem > 0.18 && worstResidue < limit,
          String(format: "voice %.3f, computer %.3f, noise %.4f", worstVoice, worstSystem, worstResidue))
}

// MARK: Sound

let plain = record("airpods-24k", Scenario())
expectClean("AirPods microphone (24 kHz) and computer sound are both clean", plain.sound, from: 0.5, to: 5.5)
check("the summary reports both sounds", plain.summary?.system.heard == true && plain.summary?.microphone.heard == true)

let asset = AVURLAsset(url: plain.url)
let videoTrack = asset.tracks(withMediaType: .video).first
check("one video and one sound track, full length although the page stood still",
      asset.tracks(withMediaType: .audio).count == 1 && abs(asset.duration.seconds - 6) < 0.1
          && abs((videoTrack?.timeRange.duration.seconds ?? 0) - 6) < 0.1,
      String(format: "%.2f s, picture %.2f s", asset.duration.seconds, videoTrack?.timeRange.duration.seconds ?? 0))

expectClean("16-bit headset at 16 kHz", record("headset-16k", Scenario(microphone: { _ in (16_000, 1) }, int16: true)).sound, from: 0.5, to: 5.5)
expectClean("44.1 kHz stereo microphone", record("usb-44k", Scenario(microphone: { _ in (44_100, 2) })).sound, from: 0.5, to: 5.5)

let switching = record("switch", Scenario(microphone: { $0 < 3 ? (48_000, 1) : (24_000, 1) }))
expectClean("another program changes the microphone's format: before", switching.sound, from: 0.5, to: 2.5)
expectClean("another program changes the microphone's format: after", switching.sound, from: 3.5, to: 5.5)

expectClean("Bluetooth delay of 0.4 s loses nothing", record("late", Scenario(microphoneDelay: 0.4)).sound, from: 0.5, to: 5)

let lost = record("lost", Scenario(length: 9, microphone: { $0 > 3 && $0 < 6 ? nil : (24_000, 1) }))
let gap = seconds(lost.sound, 3.5, 5.5)
check("microphone drops out: computer sound continues, silence instead of noise",
      tone(1_000, in: gap) > 0.18 && residue(gap) < 0.01 && lost.stalled)
expectClean("microphone drops out: the voice returns in the right place", lost.sound, from: 6.5, to: 8.5)

let quietPage = record("system-gap", Scenario(systemRunning: { $0 < 2 || $0 > 4 }))
let voiceOnly = seconds(quietPage.sound, 2.5, 3.5)
check("computer sound pauses: the voice stays clean", tone(440, in: voiceOnly) > 0.18 && residue(voiceOnly) < 0.01)

// Correcting the clock bends the pitch by 0.2 %, so clicks are looked for directly:
// a click is a sudden kink, which a smooth tone never has.
func sharpestKink(_ sound: ArraySlice<Float>) -> Float {
    let s = Array(sound)
    var sharpest: Float = 0
    for i in 3..<s.count {
        let outer: Float = s[i] - s[i - 3]
        let inner: Float = 3 * (s[i - 2] - s[i - 1])
        sharpest = max(sharpest, abs(outer + inner))
    }
    return sharpest
}
let drifting = record("drift", Scenario(length: 14, microphoneClock: 1.0015)).sound
let driftedVoice = stride(from: 1.0, to: 13, by: 0.1).map { tone(440, in: seconds(drifting, $0, $0 + 0.1)) }.min() ?? 0
let kink = sharpestKink(seconds(drifting, 1, 13)), normalKink = sharpestKink(seconds(plain.sound, 1, 5))
check("the microphone's clock runs differently: corrected without clicks", driftedVoice > 0.18 && kink < normalKink * 1.5,
      String(format: "voice %.3f, kink %.5f, normal %.5f", driftedVoice, kink, normalKink))
var broken = plain.sound
broken.removeSubrange(100_000..<100_020)
check("the click detector does find a click", sharpestKink(seconds(broken, 1, 5)) > normalKink * 1.5)

let silentMic = record("muted", Scenario(microphone: { _ in nil }))
check("a microphone that delivers nothing is reported", silentMic.summary?.microphone.heard == false && silentMic.stalled)

// MARK: Broken devices

func recordWithBadSound(_ name: String, _ stamp: CMTime, value: Float = 0.1) -> [Float] {
    let url = folder.appendingPathComponent("\(name).mp4")
    let pipeline = RecordingPipeline(url: url, width: 640, height: 360, systemAudio: false, microphone: true, raiseQuietVoice: true)
    try! pipeline.addPicture(picture(width: 640, height: 360, shade: 100), at: time(0))
    for step in 0..<600 {
        let moment = Double(step) / 100
        if step == 300 { pipeline.addMicrophone(pcmBuffer(rate: 24_000, channels: 1, frames: 240) { _ in value }, at: stamp) }
        let buffer = pcmBuffer(rate: 24_000, channels: 1, frames: 240) { index -> Float in
            let t = moment + Double(index) / 24_000
            return Float(0.2 * sin(2 * Double.pi * 440 * t))
        }
        pipeline.addMicrophone(buffer, at: time(moment))
        if step % 10 == 0 { pipeline.tick(now: time(moment)) }
    }
    pipeline.markEnd(at: time(6))
    let done = DispatchSemaphore(value: 0)
    pipeline.finish { _ in done.signal() }
    done.wait()
    return readSound(url)
}
let nonsense: [(String, CMTime, Float)] = [("invalid", .invalid, 0.1), ("far-future", time(100_000), 0.1), ("not-a-number", time(3), .nan)]
for (name, stamp, value) in nonsense {
    let sound = recordWithBadSound(name, stamp, value: value)
    let length = Double(sound.count) / mixSampleRate, voice = tone(440, in: seconds(sound, 4, 5))
    check("a device reports nonsense (\(name)): the voice goes on", abs(length - 6) < 0.1 && voice > 0.18, String(format: "%.2f s, voice %.3f", length, voice))
}

// MARK: Picture

/// Plain pictures are too easy for the encoder and hide its problems, so these have some detail.
func detailedPicture(width: Int, height: Int, step: Int) -> CVPixelBuffer {
    let buffer = picture(width: width, height: height, shade: 0)
    CVPixelBufferLockBaseAddress(buffer, [])
    let row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
    let pixels = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt8.self)
    for y in 0..<height {
        for x in 0..<width {
            let tile: Int = (x / 40 + y / 40 + step * 3) % 8
            pixels[y * row + x] = UInt8(40 + tile * 20)
        }
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    return buffer
}

/// The same "random" numbers every time, so a failure can be repeated.
struct FixedRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 29)
    }
}

/// A real page moves, stands still and moves again, which once made the file writer give up.
func recordUnevenPicture(length: Double, seed: UInt64) -> (error: Error?, duration: Double) {
    let url = folder.appendingPathComponent("uneven-\(seed).mp4")
    let pipeline = RecordingPipeline(url: url, width: 1280, height: 720, systemAudio: false, microphone: false, raiseQuietVoice: false)
    let pictures = (0..<4).map { detailedPicture(width: 1280, height: 720, step: $0) }
    var random = FixedRandom(state: seed)
    var frame = 0
    while Double(frame) / 60 < length, pipeline.failure == nil {
        let moment = Double(frame) / 60
        let moving = moment.truncatingRemainder(dividingBy: 5) < 2 || Int.random(in: 0..<40, using: &random) == 0
        if moving { try? pipeline.addPicture(pictures[frame % 4], at: time(moment - Double.random(in: 0.002...0.014, using: &random))) }
        if frame % 6 == 0 { pipeline.tick(now: time(moment)) }
        usleep(2_500)
        frame += 1
    }
    if let failure = pipeline.failure { return (failure, 0) }
    pipeline.markEnd(at: time(length))
    var failure: Error?
    let done = DispatchSemaphore(value: 0)
    pipeline.finish { result in
        if case .failure(let error) = result { failure = error }
        done.signal()
    }
    done.wait()
    return (failure, AVURLAsset(url: url).duration.seconds)
}
var unevenResults = [(error: Error?, duration: Double)](repeating: (nil, 0), count: 4)
let lock = NSLock()
DispatchQueue.concurrentPerform(iterations: unevenResults.count) { index in
    let result = recordUnevenPicture(length: 40, seed: UInt64(index + 1))
    lock.lock()
    unevenResults[index] = result
    lock.unlock()
}
check("a page that moves and stops is recorded to the end", unevenResults.allSatisfy { $0.error == nil && abs($0.duration - 40) < 0.1 },
      unevenResults.map { $0.error == nil ? String(format: "%.1f s", $0.duration) : "stopped early" }.joined(separator: ", "))

// MARK: Quiet voices

func speechLike(_ loudness: Float, noise: Float, seconds: Double) -> StereoSamples {
    var generator = SystemRandomNumberGenerator()
    let count = Int(seconds * mixSampleRate)
    let samples = (0..<count).map { i -> Float in
        let t = Double(i) / mixSampleRate
        let talking = t.truncatingRemainder(dividingBy: 2) < 1.4
        let syllable = Float(max(0, sin(2 * .pi * 4 * t)))
        let voice = talking ? loudness * 1.414 * syllable * Float(sin(2 * .pi * 180 * t)) : 0
        return voice + Float.random(in: -noise...noise, using: &generator)
    }
    return StereoSamples(left: samples, right: samples)
}
var quiet = speechLike(0.008, noise: 0.0003, seconds: 12)
VoiceLeveler().process(&quiet)
let talking = level(seconds(quiet.left, 10, 11.3)), pause = level(seconds(quiet.left, 11.5, 11.95))
check("a quiet voice is raised, pauses stay quiet", talking > 0.03 && pause < 0.006, String(format: "voice %.3f, pause %.4f", talking, pause))
var loud = speechLike(0.2, noise: 0.0003, seconds: 6)
let before = level(loud.left[...])
VoiceLeveler().process(&loud)
check("a loud voice is left alone", abs(level(loud.left[...]) / before - 1) < 0.05)
check("loud passages are rounded off, not clipped", AudioMixer.limit(2) < 1 && AudioMixer.limit(0.5) == 0.5 && AudioMixer.limit(-2) > -1)

// MARK: Region

let screen = CGRect(x: 0, y: 0, width: 1_728, height: 1_117)
let region = CGRect(x: 100, y: 200, width: 801, height: 451)
check("the region is measured from the top for the capture", RegionGeometry.captureRect(region, screenHeight: 1_117) == CGRect(x: 100, y: 466, width: 801, height: 451))
let edge = RegionGeometry.captureRect(CGRect(x: 100.5, y: 0, width: 1_627.5, height: 700.5), screenHeight: 1_117)
check("a region at the border stays inside the screen", edge.maxX <= 1_728 && edge.maxY <= 1_117 && edge.minY >= 0)
let size = RegionGeometry.pixelSize(of: region, scale: 2)
check("video size is sharp and even", size == (1_602, 902))
let huge = RegionGeometry.pixelSize(of: CGRect(x: 0, y: 0, width: 3_008, height: 1_692), scale: 2)
check("very large screens are fitted to the encoder", huge.width == 4_096 && huge.height % 2 == 0)
check("dragging cannot leave the screen", RegionGeometry.moved(region, by: CGSize(width: 5_000, height: -5_000), in: screen).origin == CGPoint(x: 927, y: 0))
let small = RegionGeometry.resized(region, handle: .topLeft, to: CGPoint(x: 5_000, y: -50), in: screen)
check("resizing keeps a usable size", small.width == 80 && small.height == 80 && small.maxX == region.maxX && small.minY == region.minY)

let bar = CGSize(width: 560, height: 56)
check("the bar stays on screen below, above and inside the region",
      RegionGeometry.barOrigin(size: bar, region: region, bounds: screen).y == 130
          && RegionGeometry.barOrigin(size: bar, region: CGRect(x: 0, y: 20, width: 300, height: 400), bounds: screen) == CGPoint(x: 8, y: 434)
          && RegionGeometry.barOrigin(size: bar, region: screen, bounds: screen).y == 14)

try? FileManager.default.removeItem(at: folder)
print(failures == 0 ? "all checks passed" : "\(failures) checks FAILED")
exit(failures == 0 ? 0 : 1)
