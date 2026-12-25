import CoreGraphics

/// Pure calculations for the selected region. Rects use one screen's own coordinates.
public enum RegionGeometry {
    public static let minimumSide: CGFloat = 80
    /// Largest side that every H.264 player and the hardware encoder accept.
    static let maximumPixels: CGFloat = 4_096

    public enum Handle: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

        var movesLeft: Bool { self == .topLeft || self == .left || self == .bottomLeft }
        var movesRight: Bool { self == .topRight || self == .right || self == .bottomRight }
        var movesTop: Bool { self == .topLeft || self == .top || self == .topRight }
        var movesBottom: Bool { self == .bottomLeft || self == .bottom || self == .bottomRight }

        /// Position in a rect whose origin is at the bottom left.
        public func point(in rect: CGRect) -> CGPoint {
            CGPoint(x: movesLeft ? rect.minX : movesRight ? rect.maxX : rect.midX,
                    y: movesBottom ? rect.minY : movesTop ? rect.maxY : rect.midY)
        }
    }

    public static func rect(from start: CGPoint, to end: CGPoint, in bounds: CGRect) -> CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
            .intersection(bounds)
    }

    public static func moved(_ rect: CGRect, by delta: CGSize, in bounds: CGRect) -> CGRect {
        var result = rect
        result.origin.x = min(max(rect.minX + delta.width, bounds.minX), bounds.maxX - rect.width)
        result.origin.y = min(max(rect.minY + delta.height, bounds.minY), bounds.maxY - rect.height)
        return result
    }

    public static func resized(_ rect: CGRect, handle: Handle, to point: CGPoint, in bounds: CGRect) -> CGRect {
        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        if handle.movesLeft { minX = min(max(point.x, bounds.minX), maxX - minimumSide) }
        if handle.movesRight { maxX = max(min(point.x, bounds.maxX), minX + minimumSide) }
        if handle.movesBottom { minY = min(max(point.y, bounds.minY), maxY - minimumSide) }
        if handle.movesTop { maxY = max(min(point.y, bounds.maxY), minY + minimumSide) }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Places a bar below the region, else above it, else inside at the bottom.
    public static func barOrigin(size: CGSize, region: CGRect, bounds: CGRect, gap: CGFloat = 14) -> CGPoint {
        let x = min(max(region.midX - size.width / 2, bounds.minX + 8), max(bounds.minX + 8, bounds.maxX - size.width - 8))
        if region.minY - gap - size.height >= bounds.minY + 8 { return CGPoint(x: x, y: region.minY - gap - size.height) }
        if region.maxY + gap + size.height <= bounds.maxY - 8 { return CGPoint(x: x, y: region.maxY + gap) }
        return CGPoint(x: x, y: max(region.minY, bounds.minY) + gap)
    }

    /// AppKit measures from the bottom of the screen, ScreenCaptureKit from the top.
    public static func captureRect(_ rect: CGRect, screenHeight: CGFloat) -> CGRect {
        // Rounding the edges, not the size, keeps a region at the border inside the screen.
        let left = rect.minX.rounded(), right = rect.maxX.rounded()
        let top = (screenHeight - rect.maxY).rounded(), bottom = (screenHeight - rect.minY).rounded()
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// Video sizes must be even.
    public static func pixelSize(of rect: CGRect, scale: CGFloat) -> (width: Int, height: Int) {
        let fit = min(1, maximumPixels / max(rect.width * scale, rect.height * scale))
        func even(_ value: CGFloat) -> Int { max(2, Int((value * scale * fit / 2).rounded()) * 2) }
        return (even(rect.width), even(rect.height))
    }
}
