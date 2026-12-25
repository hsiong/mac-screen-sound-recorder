import Foundation

public enum RecorderError: LocalizedError {
    case displayMissing
    case microphoneMissing
    case cannotWrite
    case nothingCaptured
    case diskFull

    public var errorDescription: String? {
        switch self {
        case .displayMissing: return text("The screen to record was not found. Please select the area again.", "找不到要录制的屏幕，请重新框选。")
        case .microphoneMissing: return text("No microphone was found. Choose another one in the recording bar, or choose “Don’t record my voice”.", "找不到麦克风，请在录制条里换一个，或选“不录说话声”。")
        case .cannotWrite: return text("The video could not be saved. Check the free disk space and try again.", "视频写入失败，请检查磁盘空间后重试。")
        case .diskFull: return text("Less than 1 GB is free. Free up some disk space and try again.", "磁盘剩余不到 1 GB，请先清理一些空间再录。")
        case .nothingCaptured: return text("Nothing was recorded. Check that screen recording is allowed and try again.", "没有录到画面，请确认已允许录屏，然后重试。")
        }
    }
}
