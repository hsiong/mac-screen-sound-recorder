import SwiftUI

private let barBackground = Color(red: 0.13, green: 0.13, blue: 0.14)
private let recordRed = Color(red: 0.86, green: 0.18, blue: 0.16)

private struct BarSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 16)
            .frame(height: 56)
            .background(barBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.16)))
            .environment(\.colorScheme, .dark)
            .fixedSize()
    }
}

struct FilledButton: ButtonStyle {
    var color: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 16)
            .frame(height: 34)
            .background(color.opacity(configuration.isPressed ? 0.7 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
    }
}

/// System switches turn gray in floating panels, which makes "on" look like "off".
private struct CheckStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5).fill(configuration.isOn ? recordRed : Color.clear)
                    RoundedRectangle(cornerRadius: 5).stroke(Color.white.opacity(configuration.isOn ? 0 : 0.6), lineWidth: 1.5)
                    if configuration.isOn { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundColor(.white) }
                }
                .frame(width: 18, height: 18)
                configuration.label.font(.system(size: 14)).foregroundColor(.white)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? text("On", "开") : text("Off", "关"))
    }
}

final class SelectionModel: ObservableObject {
    @Published var systemAudio = Settings.systemAudio { didSet { Settings.systemAudio = systemAudio } }
    @Published var microphone = Settings.microphone { didSet { Settings.microphone = microphone } }
    @Published var devices: [MicrophoneDevice] = []
    @Published var defaultDeviceName = ""
    @Published var microphoneAllowed = true
    var onStart: () -> Void = {}
    var onCancel: () -> Void = {}
    var onAllowMicrophone: () -> Void = {}

    var choice: MicrophoneChoice {
        guard microphoneAllowed else { return .off }
        switch microphone {
        case "off": return .off
        case "default": return .systemDefault
        default: return devices.contains { $0.id == microphone } ? .device(id: microphone) : .systemDefault
        }
    }

    func refresh(devices: [MicrophoneDevice], defaultName: String, allowed: Bool) {
        self.devices = devices
        defaultDeviceName = defaultName
        microphoneAllowed = allowed
        // A headset that is not connected right now falls back to the system's choice.
        if microphone != "off", microphone != "default", !devices.contains(where: { $0.id == microphone }) {
            microphone = "default"
        }
    }
}

/// Shown next to the selected region before recording.
struct SelectionBar: View {
    @ObservedObject var model: SelectionModel

    var body: some View {
        HStack(spacing: 18) {
            Toggle(text("Record computer sound", "录电脑声音"), isOn: $model.systemAudio).toggleStyle(CheckStyle())
            if model.microphoneAllowed {
                HStack(spacing: 8) {
                    Text(text("Voice", "说话声")).font(.system(size: 14))
                    Picker(text("Voice", "说话声"), selection: $model.microphone) {
                        Text(model.defaultDeviceName.isEmpty ? text("System default", "跟随系统") : text("System default: \(model.defaultDeviceName)", "跟随系统：\(model.defaultDeviceName)")).tag("default")
                        Divider()
                        ForEach(model.devices) { Text($0.name).tag($0.id) }
                        Divider()
                        Text(text("Don’t record my voice", "不录说话声")).tag("off")
                    }
                    .labelsHidden()
                    .frame(width: 210)
                }
            } else {
                Button(text("Allow microphone…", "允许使用麦克风…"), action: model.onAllowMicrophone).font(.system(size: 14))
            }
            HStack(spacing: 8) {
                Button(text("Cancel", "取消"), action: model.onCancel).buttonStyle(FilledButton(color: .white.opacity(0.14)))
                Button(text("Start", "开始录制"), action: model.onStart).buttonStyle(FilledButton(color: recordRed))
            }
        }
        .modifier(BarSurface())
    }
}

final class RecordingModel: ObservableObject {
    @Published var status: LiveStatus?
    @Published var saving = false
    var systemEnabled = true
    var microphoneEnabled = true
    var onStop: () -> Void = {}
}

func clockText(_ seconds: Double) -> String {
    let total = max(0, Int(seconds))
    return total >= 3600
        ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
        : String(format: "%02d:%02d", total / 60, total % 60)
}

private struct LevelMeter: View {
    let title: String
    let level: Float
    var warning: String?

    private var fraction: CGFloat {
        guard level > 0 else { return 0 }
        return CGFloat(min(max((20 * log10(level) + 55) / 50, 0), 1))
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(warning ?? title)
                .font(.system(size: 13))
                .foregroundColor(warning == nil ? .white : .orange)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.16))
                Capsule().fill(Color(red: 0.35, green: 0.8, blue: 0.45)).frame(width: 56 * fraction)
            }
            .frame(width: 56, height: 6)
            .animation(.linear(duration: 0.1), value: fraction)
        }
    }
}

/// Shown while recording. It is never part of the video.
struct RecordingBar: View {
    @ObservedObject var model: RecordingModel

    var body: some View {
        HStack(spacing: 18) {
            HStack(spacing: 8) {
                Circle().fill(recordRed).frame(width: 10, height: 10)
                Text(clockText(model.status?.elapsed ?? 0))
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
            }
            if model.systemEnabled {
                LevelMeter(title: text("Computer", "电脑声音"), level: model.status?.systemLevel ?? 0)
            }
            if model.microphoneEnabled {
                LevelMeter(title: text("Voice", "说话声"), level: model.status?.microphoneLevel ?? 0,
                           warning: model.status?.microphoneStalled == true ? text("No microphone sound, reconnecting", "麦克风没声音，正在重连") : nil)
            }
            Button(model.saving ? text("Saving…", "正在保存…") : text("Stop", "停止录制"), action: model.onStop)
                .buttonStyle(FilledButton(color: recordRed))
                .disabled(model.saving)
        }
        .foregroundColor(.white)
        .modifier(BarSurface())
    }
}

/// Shown after recording and says plainly whether each sound was captured.
struct ResultCard: View {
    let summary: RecordingSummary
    var note: String?
    var onPlay: () -> Void = {}
    var onReveal: () -> Void = {}
    var onClose: () -> Void = {}

    private func line(_ name: String, _ report: SourceReport) -> some View {
        let result = !report.enabled ? text("Not selected", "没有选择录制") : report.heard ? text("Recorded", "已录到") : text("No sound recorded", "没有录到声音")
        let symbol = !report.enabled ? "minus.circle" : report.heard ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
        let color: Color = !report.enabled ? .secondary : report.heard ? .green : .orange
        return HStack(spacing: 8) {
            Image(systemName: symbol).foregroundColor(color).frame(width: 18)
            Text(name)
            Spacer()
            Text(result).foregroundColor(report.enabled && !report.heard ? .orange : .secondary)
        }
        .font(.system(size: 14))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(text("Recording saved, \(clockText(summary.duration))", "录好了，\(clockText(summary.duration))")).font(.system(size: 18, weight: .semibold))
            VStack(spacing: 8) {
                line(text("Computer", "电脑声音"), summary.system)
                line(text("Voice", "说话声"), summary.microphone)
            }
            if let note = note { Text(note).font(.system(size: 13)).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true) }
            Text(text("Saved in Movies › Screen Sound Recorder", "已存到“影片”里的“Screen Sound Recorder”文件夹")).font(.system(size: 12)).foregroundColor(.secondary)
            HStack(spacing: 8) {
                Button(text("Play", "播放"), action: onPlay).buttonStyle(FilledButton(color: recordRed))
                Button(text("Show in Finder", "在访达中显示"), action: onReveal).buttonStyle(FilledButton(color: .white.opacity(0.14)))
                Button(text("Close", "关闭"), action: onClose).buttonStyle(FilledButton(color: .white.opacity(0.14)))
            }
        }
        .foregroundColor(.white)
        .padding(20)
        .frame(width: 320, alignment: .leading)
        .background(barBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.16)))
        .environment(\.colorScheme, .dark)
        .fixedSize()
    }
}
