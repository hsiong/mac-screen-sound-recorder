import AppKit
import SwiftUI

/// Dims one screen and lets the user drag out, move and resize the region.
final class SelectionView: NSView {
    private enum Drag {
        case create(from: CGPoint)
        case move(last: CGPoint)
        case resize(RegionGeometry.Handle)
    }

    private(set) var region: CGRect?
    var onRegionStarted: () -> Void = {}
    private var drag: Drag?
    private var regionBeforeDrag: CGRect?
    private let bar: NSHostingView<SelectionBar>
    private let model: SelectionModel

    init(frame: CGRect, model: SelectionModel, region: CGRect?) {
        self.model = model
        bar = NSHostingView(rootView: SelectionBar(model: model))
        super.init(frame: frame)
        self.region = region.map { $0.intersection(bounds) }.flatMap(Self.usable)
        addSubview(bar)
        layoutBar()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func clear() {
        region = nil
        refresh()
    }

    private static func usable(_ rect: CGRect) -> CGRect? {
        rect.width >= RegionGeometry.minimumSide && rect.height >= RegionGeometry.minimumSide ? rect : nil
    }

    private func refresh() {
        layoutBar()
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    private func layoutBar() {
        guard let region = region, drag == nil else {
            bar.isHidden = true
            return
        }
        bar.isHidden = false
        bar.frame.size = bar.fittingSize
        bar.frame.origin = RegionGeometry.barOrigin(size: bar.frame.size, region: region, bounds: bounds)
    }

    // MARK: Mouse and keyboard

    private func handle(at point: CGPoint) -> RegionGeometry.Handle? {
        guard let region = region else { return nil }
        return RegionGeometry.Handle.allCases.first {
            let position = $0.point(in: region)
            return abs(position.x - point.x) <= 10 && abs(position.y - point.y) <= 10
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        regionBeforeDrag = region
        if let handle = handle(at: point) {
            drag = .resize(handle)
        } else if region?.contains(point) == true {
            drag = .move(last: point)
        } else {
            drag = .create(from: point)
        }
        refresh()
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch drag {
        case .create(let start):
            onRegionStarted()
            region = RegionGeometry.rect(from: start, to: point, in: bounds)
        case .move(let last):
            region = region.map { RegionGeometry.moved($0, by: CGSize(width: point.x - last.x, height: point.y - last.y), in: bounds) }
            drag = .move(last: point)
        case .resize(let handle):
            region = region.map { RegionGeometry.resized($0, handle: handle, to: point, in: bounds) }
        case nil:
            break
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        drag = nil
        // A stray click or a tiny drag must not throw away the region.
        region = region.flatMap(Self.usable) ?? regionBeforeDrag
        refresh()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: model.onCancel()
        case 36, 76: if region != nil { model.onStart() }
        default: super.keyDown(with: event)
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
        guard let region = region else { return }
        addCursorRect(region, cursor: .openHand)
        for handle in RegionGeometry.Handle.allCases {
            let point = handle.point(in: region)
            let cursor: NSCursor = handle == .left || handle == .right ? .resizeLeftRight
                : handle == .top || handle == .bottom ? .resizeUpDown : .crosshair
            addCursorRect(CGRect(x: point.x - 10, y: point.y - 10, width: 20, height: 20), cursor: cursor)
        }
        if !bar.isHidden { addCursorRect(bar.frame, cursor: .arrow) }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let dim = NSBezierPath(rect: bounds)
        if let region = region { dim.append(NSBezierPath(rect: region)) }
        dim.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.45).setFill()
        dim.fill()
        guard let region = region else {
            drawHint()
            return
        }
        // Nearly invisible, but keeps the inside of the region clickable.
        NSColor.black.withAlphaComponent(0.01).setFill()
        region.fill()
        NSColor.white.setStroke()
        let border = NSBezierPath(rect: region.insetBy(dx: -1, dy: -1))
        border.lineWidth = 2
        border.stroke()
        for handle in RegionGeometry.Handle.allCases {
            let point = handle.point(in: region)
            let dot = NSBezierPath(ovalIn: CGRect(x: point.x - 6, y: point.y - 6, width: 12, height: 12))
            NSColor.white.setFill()
            dot.fill()
            NSColor.black.withAlphaComponent(0.35).setStroke()
            dot.lineWidth = 1
            dot.stroke()
        }
        drawLabel("\(Int(region.width)) × \(Int(region.height))", size: 12,
                  center: CGPoint(x: region.midX, y: min(region.maxY + 20, bounds.maxY - 14)))
    }

    private func drawHint() {
        drawLabel(text("Drag to select the area to record. Press Esc to cancel.", "按住鼠标拖出要录的范围，按 Esc 取消"), size: 20, center: CGPoint(x: bounds.midX, y: bounds.midY))
    }

    private func drawLabel(_ text: String, size: CGFloat, center: CGPoint) {
        let string = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor.white,
        ])
        let textSize = string.size()
        let box = CGRect(x: center.x - textSize.width / 2 - 10, y: center.y - textSize.height / 2 - 5,
                         width: textSize.width + 20, height: textSize.height + 10)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8).fill()
        string.draw(at: CGPoint(x: box.minX + 10, y: box.minY + 5))
    }
}

/// Outlines the region while recording; clicks go through to the page below.
final class RegionFrameView: NSView {
    static let margin: CGFloat = 5

    override func draw(_ dirtyRect: NSRect) {
        NSColor(red: 0.86, green: 0.18, blue: 0.16, alpha: 1).setStroke()
        let path = NSBezierPath(rect: bounds.insetBy(dx: 2, dy: 2))
        path.lineWidth = 3
        path.stroke()
    }
}
