import AVFoundation

public enum MicrophoneChoice: Equatable {
    case off
    case systemDefault
    case device(id: String)
}

public struct MicrophoneDevice: Identifiable, Equatable {
    public let id: String
    public let name: String

    public static func all() -> [MicrophoneDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInMicrophone, .externalUnknown], mediaType: .audio, position: .unspecified)
            .devices.map { MicrophoneDevice(id: $0.uniqueID, name: $0.localizedName) }
    }
}

/// Reads the microphone and reconnects when a device disappears or goes quiet.
final class MicrophoneCapture: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let choice: MicrophoneChoice
    private let outputQueue: DispatchQueue
    private let handler: (CMSampleBuffer, CMTime) -> Void
    // Starting a Bluetooth microphone can block for more than a second.
    private let controlQueue = DispatchQueue(label: "recorder.microphone")
    private var session: AVCaptureSession?
    private var observers: [NSObjectProtocol] = []
    private var stopped = false

    init(choice: MicrophoneChoice, outputQueue: DispatchQueue, handler: @escaping (CMSampleBuffer, CMTime) -> Void) {
        self.choice = choice
        self.outputQueue = outputQueue
        self.handler = handler
        super.init()
    }

    func start() throws {
        try controlQueue.sync { try open() }
        let center = NotificationCenter.default
        for name in [Notification.Name.AVCaptureDeviceWasDisconnected, .AVCaptureSessionRuntimeError] {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                self?.handleInterruption(note)
            })
        }
    }

    func restart() {
        controlQueue.async { [weak self] in
            guard let self = self, !self.stopped else { return }
            self.close()
            try? self.open()
        }
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        controlQueue.async {
            self.stopped = true
            self.close()
        }
    }

    private func handleInterruption(_ note: Notification) {
        controlQueue.async { [weak self] in
            guard let self = self, let session = self.session else { return }
            let current = (session.inputs.first as? AVCaptureDeviceInput)?.device
            let isOurs = (note.object as? AVCaptureSession) === session || (note.object as? AVCaptureDevice) == current
            guard isOurs else { return }
            // Give macOS a moment to pick the next default device.
            self.controlQueue.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.restart() }
        }
    }

    private func open() throws {
        var device: AVCaptureDevice?
        if case .device(let id) = choice { device = AVCaptureDevice(uniqueID: id) }
        guard let selected = device ?? AVCaptureDevice.default(for: .audio) else { throw RecorderError.microphoneMissing }
        let session = AVCaptureSession()
        let input = try AVCaptureDeviceInput(device: selected)
        let output = AVCaptureAudioDataOutput()
        output.setSampleBufferDelegate(self, queue: outputQueue)
        guard session.canAddInput(input), session.canAddOutput(output) else { throw RecorderError.microphoneMissing }
        session.addInput(input)
        session.addOutput(output)
        session.startRunning()
        self.session = session
    }

    private func close() {
        (session?.outputs.first as? AVCaptureAudioDataOutput)?.setSampleBufferDelegate(nil, queue: nil)
        session?.stopRunning()
        session = nil
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        var time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if let clock = connection.inputPorts.first?.clock {
            time = CMSyncConvertTime(time, from: clock, to: CMClockGetHostTimeClock())
        }
        handler(sampleBuffer, time)
    }
}
