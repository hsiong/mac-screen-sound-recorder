import AppKit
import AVFoundation
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum State { case idle, selecting, starting, recording, saving }

    private var state = State.idle { didSet { updateStatusItem() } }
    private var statusItem: NSStatusItem!
    private let statusMenu = NSMenu()
    private var hotKey: HotKey?
    private let selection = SelectionModel()
    private var overlays: [(screen: NSScreen, view: SelectionView, panel: OverlayPanel)] = []
    private var recordingModel = RecordingModel()
    private var recordingPanels: [OverlayPanel] = []
    private var resultPanel: OverlayPanel?
    private var recorder: ScreenRecorder?
    private var quitAfterSaving = false
    private var stopAfterStart = false
    private enum FolderAccess { case unknown, checking, allowed }
    private var folderAccess = FolderAccess.unknown

    private static var folder: URL {
        FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }

    /// Above the Dock and the menu bar, but below pop-up menus such as the microphone list.
    private static let overlayLevel = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)

    // MARK: Life cycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemClicked)
        statusItem.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        statusMenu.delegate = self
        updateStatusItem()
        hotKey = HotKey(keyCode: kVK_ANSI_5, modifiers: controlKey | shiftKey) { [weak self] in self?.toggle() }
        selection.onStart = { [weak self] in self?.startRecording() }
        selection.onCancel = { [weak self] in self?.closeSelection() }
        selection.onAllowMicrophone = { [weak self] in
            self?.closeSelection()
            Self.openPrivacySettings("Privacy_Microphone")
        }
        // Unplugging a screen while selecting would leave a dark overlay behind.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            if self?.state == .selecting { self?.closeSelection() }
        }
        let event = NSAppleEventManager.shared().currentAppleEvent
        let startedAtLogin = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !startedAtLogin { beginSelection() }
    }

    /// Opening the app again works like the shortcut.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if state == .idle { beginSelection() }
        return false
    }

    /// Quitting while recording must not lose the video.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard state == .starting || state == .recording || state == .saving else { return .terminateNow }
        quitAfterSaving = true
        stopRecording()
        return .terminateLater
    }

    private func toggle() {
        switch state {
        case .idle: beginSelection()
        case .selecting: closeSelection()
        case .starting, .recording: stopRecording()
        case .saving: break
        }
    }

    // MARK: Menu bar

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        let recording = state == .recording || state == .saving
        button.image = NSImage(systemSymbolName: recording ? "stop.circle.fill" : "rectangle.dashed.badge.record", accessibilityDescription: recording ? text("Stop recording", "停止录制") : "Screen Sound Recorder")
        button.contentTintColor = recording ? .systemRed : nil
        button.imagePosition = .imageLeading
        if !recording { button.title = "" }
        // With a menu attached macOS opens it; without one a click runs the action and stops the recording.
        statusItem.menu = state == .idle ? statusMenu : nil
    }

    @objc private func statusItemClicked() {
        if state != .idle { toggle() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusMenu else { return }
        menu.removeAllItems()
        let start = menu.addItem(withTitle: text("Record an area", "开始框选录屏"), action: #selector(menuStart), keyEquivalent: "5")
        start.keyEquivalentModifierMask = [.control, .shift]
        menu.addItem(withTitle: text("Open recordings folder", "打开录像文件夹"), action: #selector(menuOpenFolder), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: text("Boost a quiet voice", "说话太轻时自动调大"), action: #selector(menuToggleVoice), keyEquivalent: "").state = Settings.raiseQuietVoice ? .on : .off
        menu.addItem(withTitle: text("Open at login", "登录时自动打开"), action: #selector(menuToggleLogin), keyEquivalent: "").state = SMAppService.mainApp.status == .enabled ? .on : .off
        let languages = NSMenu()
        for language in Language.allCases {
            let item = languages.addItem(withTitle: language.name, action: #selector(menuSetLanguage), keyEquivalent: "")
            item.representedObject = language.rawValue
            item.state = language == Language.current ? .on : .off
            item.target = self
        }
        menu.addItem(withTitle: text("Language", "语言"), action: nil, keyEquivalent: "").submenu = languages
        menu.addItem(.separator())
        menu.addItem(withTitle: text("Quit", "退出"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        for item in menu.items where item.action != #selector(NSApplication.terminate(_:)) { item.target = self }
        if hotKey == nil {
            menu.insertItem(withTitle: text("Ctrl+Shift+5 is used by another app. Start here instead.", "Ctrl+Shift+5 被别的软件占用了，请从这里开始"), action: nil, keyEquivalent: "", at: 0)
        }
    }

    @objc private func menuStart() { beginSelection() }

    @objc private func menuOpenFolder() {
        NSWorkspace.shared.open(Self.folder)
    }

    @objc private func menuSetLanguage(_ item: NSMenuItem) {
        if let language = (item.representedObject as? String).flatMap(Language.init) { Language.current = language }
    }

    @objc private func menuToggleVoice() { Settings.raiseQuietVoice.toggle() }

    @objc private func menuToggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            show(text("The setting was not changed", "没有改成功"), error.localizedDescription)
        }
    }

    // MARK: Permissions

    private static func openPrivacySettings(_ page: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)") { NSWorkspace.shared.open(url) }
    }

    /// macOS shows its own prompt only once per build. After that it stays silent,
    /// so the settings page is opened directly instead of doing nothing.
    private func requestScreenPermission() {
        let build = Bundle.main.executableURL.flatMap {
            try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970
        } ?? 0
        if Settings.screenAccessAskedBuild != build {
            Settings.screenAccessAskedBuild = build
            CGRequestScreenCaptureAccess()
        } else {
            Self.openPrivacySettings("Privacy_ScreenCapture")
        }
    }

    /// The first look at the Desktop makes macOS ask for access and waits for the answer.
    /// It happens before selecting, so the question cannot appear during a recording.
    private func requestFolderAccess() {
        guard folderAccess == .unknown else { return }
        folderAccess = .checking
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.global(qos: .userInitiated).async {
            let allowed = (try? FileManager.default.contentsOfDirectory(atPath: Self.folder.path)) != nil
            DispatchQueue.main.async {
                self.folderAccess = allowed ? .allowed : .unknown
                if allowed { self.beginSelection() } else { Self.openPrivacySettings("Privacy_FilesAndFolders") }
            }
        }
    }

    // MARK: Selection

    private func beginSelection() {
        guard state == .idle else { return }
        guard CGPreflightScreenCaptureAccess() else {
            requestScreenPermission()
            return
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) != .notDetermined else {
            NSApp.activate(ignoringOtherApps: true)
            AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { self.beginSelection() } }
            return
        }
        guard folderAccess == .allowed else {
            requestFolderAccess()
            return
        }
        resultPanel?.close()
        resultPanel = nil
        selection.refresh(
            devices: MicrophoneDevice.all(), defaultName: AVCaptureDevice.default(for: .audio)?.localizedName ?? "",
            allowed: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
        state = .selecting
        // Only one screen starts with a region, normally the one with the pointer.
        let screens = NSScreen.screens
        let current = screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? screens.first
        for screen in screens {
            let saved = screen == current ? Settings.region(for: screen.displayID) : nil
            let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size), model: selection, region: saved)
            view.onRegionStarted = { [weak self, weak view] in
                self?.overlays.filter { $0.view !== view }.forEach { $0.view.clear() }
            }
            let panel = OverlayPanel(frame: screen.frame, level: Self.overlayLevel, takesKeys: true, content: view)
            panel.orderFrontRegardless()
            if screen == current {
                panel.makeKey()
                panel.makeFirstResponder(view)
            }
            overlays.append((screen, view, panel))
        }
    }

    private func closeSelection() {
        overlays.forEach { $0.panel.close() }
        overlays = []
        if state == .selecting { state = .idle }
    }

    // MARK: Recording

    private func startRecording() {
        guard state == .selecting, let chosen = overlays.first(where: { $0.view.region != nil }), let region = chosen.view.region else { return }
        let screen = chosen.screen
        Settings.setRegion(region, for: screen.displayID)
        state = .starting
        closeSelection()

        let url: URL
        do {
            url = Self.newFile()
            try DiskSpace.check(for: url)
        } catch {
            state = .idle
            show(text("Recording did not start", "没有开始录制"), error.localizedDescription)
            return
        }
        let options = RecordingOptions(
            displayID: screen.displayID, region: RegionGeometry.captureRect(region, screenHeight: screen.frame.height),
            scale: screen.backingScaleFactor, systemAudio: selection.systemAudio, microphone: selection.choice,
            raiseQuietVoice: Settings.raiseQuietVoice, url: url)
        showRecordingPanels(region: region, screen: screen, options: options)

        let recorder = ScreenRecorder(options: options)
        recorder.onStatus = { [weak self] status in
            self?.recordingModel.status = status
            self?.statusItem.button?.title = " " + clockText(status.elapsed)
        }
        recorder.onFinish = { [weak self] result, earlyStop in self?.finished(result, earlyStop: earlyStop, url: url) }
        self.recorder = recorder
        stopAfterStart = false
        Task { @MainActor in
            do {
                try await recorder.start()
                // It may have failed and been cleaned up while starting.
                guard self.recorder === recorder else { return }
                self.state = .recording
                if self.stopAfterStart { self.stopRecording() }
            } catch {
                guard self.recorder === recorder else { return }
                self.closeRecording()
                if self.quitAfterSaving {
                    NSApp.reply(toApplicationShouldTerminate: true)
                    return
                }
                self.show(text("Recording did not start", "没有开始录制"), error.localizedDescription)
            }
        }
    }

    private static func newFile() -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return folder.appendingPathComponent("Recording \(formatter.string(from: Date())).mp4")
    }

    private func showRecordingPanels(region: CGRect, screen: NSScreen, options: RecordingOptions) {
        let global = region.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
        let margin = RegionFrameView.margin
        let frame = OverlayPanel(frame: global.insetBy(dx: -margin, dy: -margin), level: .statusBar, takesKeys: false, content: RegionFrameView())
        frame.ignoresMouseEvents = true

        let model = RecordingModel()
        model.systemEnabled = options.systemAudio
        model.microphoneEnabled = options.microphone != .off
        model.onStop = { [weak self] in self?.stopRecording() }
        recordingModel = model
        let bar = OverlayPanel.floating(RecordingBar(model: model)) {
            RegionGeometry.barOrigin(size: $0, region: global, bounds: screen.visibleFrame)
        }
        recordingPanels = [frame, bar]
        recordingPanels.forEach { $0.orderFrontRegardless() }
    }

    private func stopRecording() {
        // A Bluetooth microphone can take a second to start; remember the wish to stop.
        if state == .starting {
            stopAfterStart = true
            recordingModel.saving = true
            return
        }
        guard state == .recording else { return }
        state = .saving
        recordingModel.saving = true
        recorder?.stop()
    }

    private func closeRecording() {
        recordingPanels.forEach { $0.close() }
        recordingPanels = []
        recorder = nil
        state = .idle
    }

    private func finished(_ result: Result<RecordingSummary, Error>, earlyStop: EarlyStop?, url: URL) {
        closeRecording()
        if quitAfterSaving {
            NSApp.reply(toApplicationShouldTerminate: true)
            return
        }
        switch result {
        case .success(let summary): showResult(summary, earlyStop: earlyStop)
        case .failure(let error): show(text("Recording was interrupted", "录制中断了"), Self.describe(error, savedPart: url))
        }
    }

    /// Names the error code, which is what a bug report needs, and says what was saved.
    private static func describe(_ error: Error, savedPart url: URL) -> String {
        var lines = [error.localizedDescription]
        if !(error is RecorderError) {
            let cause = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError ?? error as NSError
            lines.append(text("Error code: \(cause.code)", "错误码：\(cause.code)"))
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        if size > 100_000 {
            lines.append(text("The part before the interruption is saved on the Desktop.", "中断前的部分已存到桌面。"))
        } else {
            // Nothing playable was written.
            try? FileManager.default.removeItem(at: url)
        }
        return lines.joined(separator: "\n")
    }

    private func showResult(_ summary: RecordingSummary, earlyStop: EarlyStop?) {
        let note: String?
        switch earlyStop {
        case .diskAlmostFull: note = text("Stopped early because the disk is almost full.", "磁盘快满了，已提前停止并保存。")
        case .captureEnded: note = text("Stopped early because macOS ended the screen capture.", "系统中断了录屏，已保存到中断为止。")
        case nil: note = nil
        }
        let card = ResultCard(
            summary: summary,
            note: note,
            onPlay: { NSWorkspace.shared.open(summary.url) },
            onReveal: { NSWorkspace.shared.activateFileViewerSelecting([summary.url]) },
            onClose: { [weak self] in self?.resultPanel?.close() })
        let area = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let panel = OverlayPanel.floating(card) { CGPoint(x: area.maxX - $0.width - 20, y: area.maxY - $0.height - 20) }
        panel.orderFrontRegardless()
        resultPanel = panel
    }

    private func show(_ title: String, _ detail: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }
}
