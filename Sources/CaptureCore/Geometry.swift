import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// All editing uses global points, with the origin at the lower left of the primary display.
public struct Display: Equatable, Sendable {
    public let id: UInt32
    public let frame: CGRect
    public let scale: CGFloat

    public init(id: UInt32, frame: CGRect, scale: CGFloat) {
        self.id = id
        self.frame = frame
        self.scale = scale
    }
}

public struct Slice: Equatable, Sendable {
    public let display: Display
    /// ScreenCaptureKit uses points relative to the upper left of each display.
    public let source: CGRect
    /// Compositing uses pixels relative to the lower left of the output.
    public let destination: CGRect
}

public struct Desktop: Sendable {
    public let displays: [Display]
    public let bounds: CGRect

    public init(_ displays: [Display]) {
        self.displays = displays
        bounds = displays.reduce(.null) { $0.union($1.frame) }
    }

    public func scale(in rect: CGRect) -> CGFloat {
        displays.filter { !$0.frame.intersection(rect).isEmpty }.map(\.scale).max() ?? 1
    }

    public func slices(in rect: CGRect, output: CGSize) -> [Slice] {
        let sx = output.width / rect.width, sy = output.height / rect.height
        return displays.compactMap { display in
            let part = display.frame.intersection(rect)
            guard !part.isEmpty else { return nil }
            let source = CGRect(x: part.minX - display.frame.minX, y: display.frame.maxY - part.maxY,
                                width: part.width, height: part.height)
            // Round shared edges, not widths. Adjacent displays must meet even after downscaling.
            let left = ((part.minX - rect.minX) * sx).rounded()
            let bottom = ((part.minY - rect.minY) * sy).rounded()
            let right = ((part.maxX - rect.minX) * sx).rounded()
            let top = ((part.maxY - rect.minY) * sy).rounded()
            guard right > left, top > bottom else { return nil }
            return Slice(display: display, source: source,
                         destination: CGRect(x: left, y: bottom, width: right - left, height: top - bottom))
        }
    }

    public func host(for selection: CGRect) -> Display? {
        displays.max { $0.frame.intersection(selection).area < $1.frame.intersection(selection).area }
    }
}

public extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }

    init(between start: CGPoint, and end: CGPoint) {
        self.init(x: min(start.x, end.x), y: min(start.y, end.y),
                  width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    func keepingInside(_ outer: CGRect) -> CGRect {
        CGRect(x: max(outer.minX, min(minX, outer.maxX - width)),
               y: max(outer.minY, min(minY, outer.maxY - height)), width: width, height: height)
    }

    /// Keep controls on a single screen, even for a selection spanning a display seam.
    func floatingBar(size: CGSize, in screen: CGRect, gap: CGFloat = 12) -> CGRect {
        let safe = screen.insetBy(dx: 8, dy: 8)
        let part = intersection(screen)
        let x = part.midX - size.width / 2
        let below = part.minY - gap - size.height
        let above = part.maxY + gap
        let y = below >= safe.minY ? below :
            (above + size.height <= safe.maxY ? above : part.minY + gap)
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
            .keepingInside(safe)
    }
}

public enum Handle: CaseIterable, Sendable {
    case bottomLeft, bottom, bottomRight, right, topRight, top, topLeft, left

    private var west: Bool { self == .left || self == .topLeft || self == .bottomLeft }
    private var east: Bool { self == .right || self == .topRight || self == .bottomRight }
    private var north: Bool { self == .top || self == .topLeft || self == .topRight }
    private var south: Bool { self == .bottom || self == .bottomLeft || self == .bottomRight }

    public func point(on rect: CGRect) -> CGPoint {
        CGPoint(x: west ? rect.minX : east ? rect.maxX : rect.midX,
                y: north ? rect.maxY : south ? rect.minY : rect.midY)
    }

    public func dragging(_ rect: CGRect, to p: CGPoint) -> CGRect {
        let left = west ? min(rect.maxX - 2, p.x) : rect.minX
        let right = east ? max(rect.minX + 2, p.x) : rect.maxX
        let bottom = south ? min(rect.maxY - 2, p.y) : rect.minY
        let top = north ? max(rect.minY + 2, p.y) : rect.maxY
        return CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
    }
}
