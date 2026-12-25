import CoreGraphics
import Foundation

/// Choices that are remembered between recordings.
enum Settings {
    private static let defaults = UserDefaults.standard

    static var systemAudio: Bool {
        get { defaults.object(forKey: "systemAudio") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "systemAudio") }
    }

    static var raiseQuietVoice: Bool {
        get { defaults.object(forKey: "raiseQuietVoice") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "raiseQuietVoice") }
    }

    /// "off", "default" or a device identifier.
    static var microphone: String {
        get { defaults.string(forKey: "microphone") ?? "default" }
        set { defaults.set(newValue, forKey: "microphone") }
    }

    /// Identifies the build that already triggered the system's screen recording prompt.
    static var screenAccessAskedBuild: Double {
        get { defaults.double(forKey: "screenAccessAskedBuild") }
        set { defaults.set(newValue, forKey: "screenAccessAskedBuild") }
    }

    static func region(for display: CGDirectDisplayID) -> CGRect? {
        guard let values = defaults.array(forKey: "region-\(display)") as? [Double], values.count == 4 else { return nil }
        return CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
    }

    static func setRegion(_ rect: CGRect, for display: CGDirectDisplayID) {
        defaults.set([rect.minX, rect.minY, rect.width, rect.height].map(Double.init), forKey: "region-\(display)")
    }
}
