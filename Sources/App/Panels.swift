import AppKit
import SwiftUI

/// A borderless window that takes keys without pulling focus away from the app being recorded.
final class OverlayPanel: NSPanel {
    private let takesKeys: Bool

    init(frame: CGRect, level: NSWindow.Level, takesKeys: Bool, content: NSView) {
        self.takesKeys = takesKeys
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.level = level
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        sharingType = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = content
        setFrame(frame, display: true)
    }

    override var canBecomeKey: Bool { takesKeys }

    /// AppKit uses up the first click on a window without focus just to focus it, so every button
    /// needed two clicks. Taking focus beforehand lets that click reach the button.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, takesKeys, !isKeyWindow { makeKey() }
        super.sendEvent(event)
    }

    /// Fits the window to a SwiftUI view and lets the user drag it away.
    static func floating<Content: View>(_ view: Content, origin: (CGSize) -> CGPoint) -> OverlayPanel {
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let panel = OverlayPanel(frame: CGRect(origin: origin(size), size: size), level: .statusBar, takesKeys: true, content: host)
        panel.isMovableByWindowBackground = true
        return panel
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }
}
