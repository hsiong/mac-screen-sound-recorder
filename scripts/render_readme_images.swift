import AppKit
import SwiftUI

// Renders the app's real views, with made-up content behind them, for the README.
// Usage: sh scripts/render_readme_images.sh

/// Stands in for whatever the user is recording.
struct DemoPage: View {
    private let bars: [CGFloat] = (0..<64).map { 14 + 74 * abs(sin(Double($0) * 0.42) * cos(Double($0) * 0.13)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            Text("Product walkthrough").font(.system(size: 34, weight: .semibold)).foregroundColor(Color(white: 0.12))
            Text("Everything on this page, including the sound it plays, ends up in the video.")
                .font(.system(size: 17)).foregroundColor(Color(white: 0.35))
            HStack(alignment: .center, spacing: 5) {
                ForEach(bars.indices, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(index < 26 ? Color(red: 0.05, green: 0.42, blue: 0.4) : Color(white: 0.8))
                        .frame(width: 6, height: bars[index])
                }
            }
            .frame(height: 96)
            HStack(spacing: 18) {
                ForEach(0..<3) { _ in RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.9)).frame(height: 92) }
            }
        }
        .padding(44)
        .frame(width: 820, height: 440)
        .background(Color.white)
    }
}

let application = NSApplication.shared
application.setActivationPolicy(.prohibited)
let output = CommandLine.arguments[1]

func save(_ view: NSView, _ name: String) {
    let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = view
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: bitmap)
    try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output).appendingPathComponent(name))
}

final class Canvas: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.82, alpha: 1).setFill()
        bounds.fill()
    }
}

func canvas(_ size: CGSize) -> NSView {
    Canvas(frame: CGRect(origin: .zero, size: size))
}

func add<Content: View>(_ content: Content, to parent: NSView, origin: (CGSize) -> CGPoint) {
    let host = NSHostingView(rootView: content)
    host.frame.size = host.fittingSize
    host.frame.origin = origin(host.frame.size)
    parent.addSubview(host)
}

let screen = CGSize(width: 1_120, height: 640)
let region = CGRect(x: 150, y: 128, width: 820, height: 440)

let selection = SelectionModel()
selection.refresh(devices: [], defaultName: "AirPods Pro", allowed: true)
let selecting = canvas(screen)
add(DemoPage(), to: selecting) { _ in region.origin }
selecting.addSubview(SelectionView(frame: CGRect(origin: .zero, size: screen), model: selection, region: region))
save(selecting, "select-area.png")

let recording = RecordingModel()
recording.status = LiveStatus(elapsed: 42, systemLevel: 0.09, microphoneLevel: 0.05, microphoneStalled: false)
let source = SourceReport(enabled: true, heard: true)
let summary = RecordingSummary(url: URL(fileURLWithPath: "/"), duration: 42, system: source, microphone: source)
let states = canvas(CGSize(width: 900, height: 270))
add(RecordingBar(model: recording), to: states) { CGPoint(x: 40, y: 135 - $0.height / 2) }
add(ResultCard(summary: summary), to: states) { CGPoint(x: 540, y: 135 - $0.height / 2) }
save(states, "recording-and-result.png")
