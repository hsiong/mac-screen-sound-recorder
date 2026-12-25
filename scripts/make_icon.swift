import AppKit

// Draws the app icon: a selection frame with a record dot.
let output = CommandLine.arguments[1]
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let side = CGFloat(size * scale)
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(side), pixelsHigh: Int(side), bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let plate = CGRect(x: side * 0.1, y: side * 0.1, width: side * 0.8, height: side * 0.8)
        NSColor(red: 0.13, green: 0.13, blue: 0.14, alpha: 1).setFill()
        NSBezierPath(roundedRect: plate, xRadius: side * 0.18, yRadius: side * 0.18).fill()
        let frame = plate.insetBy(dx: side * 0.17, dy: side * 0.17), arm = side * 0.13
        let corners = NSBezierPath()
        corners.lineWidth = side * 0.045
        corners.lineCapStyle = .round
        corners.lineJoinStyle = .round
        for (x, y, dx, dy) in [(frame.minX, frame.minY, arm, arm), (frame.maxX, frame.minY, -arm, arm),
                               (frame.minX, frame.maxY, arm, -arm), (frame.maxX, frame.maxY, -arm, -arm)] {
            corners.move(to: CGPoint(x: x + dx, y: y))
            corners.line(to: CGPoint(x: x, y: y))
            corners.line(to: CGPoint(x: x, y: y + dy))
        }
        NSColor.white.setStroke()
        corners.stroke()
        NSColor(red: 0.86, green: 0.18, blue: 0.16, alpha: 1).setFill()
        NSBezierPath(ovalIn: CGRect(x: side * 0.39, y: side * 0.39, width: side * 0.22, height: side * 0.22)).fill()
        NSGraphicsContext.current = nil
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output).appendingPathComponent(name))
    }
}
