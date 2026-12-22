import CaptureCore
import CoreGraphics
import CoreText
import Foundation

public extension Marker {
    var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

public enum Drawing {
    static func bitmap(_ pixels: Pixels) throws -> CGContext {
        guard pixels.width * pixels.height <= 120_000_000,
              let context = CGContext(data: nil, width: pixels.width, height: pixels.height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw CaptureError("That region is too large to render. Select a smaller area.") }
        return context
    }

    public static func pixelate(_ marks: [Mark], on frame: Frame, crop: CGRect, in context: CGContext) {
        // A mask can extend beyond the crop. Never mix off-crop pixels into an edge tile.
        let visible = frame.display.frame.intersection(crop)
        for mark in marks where mark.tool == .pixelate {
            let part = mark.bounds.intersection(visible)
            guard !part.isEmpty, context.boundingBoxOfClipPath.intersects(part) else { continue }
            let block = CGFloat(mark.brush.size)
            let tiles = Pixels(Int((part.width / block).rounded()), Int((part.height / block).rounded()))
            guard let original = frame.cropped(to: part), let small = try? bitmap(tiles) else {
                // Never fall back to unmodified content when drawing a mask fails.
                context.setFillColor(CGColor(gray: 0, alpha: 1))
                context.fill(part)
                continue
            }
            small.interpolationQuality = .high
            small.draw(original, in: CGRect(origin: .zero, size: tiles.size))
            context.saveGState()
            context.interpolationQuality = .none
            if let mosaic = small.makeImage() {
                context.draw(mosaic, in: part)
            } else {
                context.setFillColor(CGColor(gray: 0, alpha: 1))
                context.fill(part)
            }
            if mark.brush.marker != .original {
                context.setAlpha(0.42)
                context.setFillColor(mark.brush.marker.cgColor)
                context.fill(part)
            }
            context.restoreGState()
        }
    }

    private static func line(_ value: String, brush: Brush) -> CTLine {
        let size = CGFloat(brush.size)
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): font,
            .init(kCTForegroundColorAttributeName as String): brush.marker.cgColor
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: attributes))
    }

    public static func textSize(_ text: String, brush: Brush) -> CGSize {
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line(text, brush: brush), &ascent, &descent, nil)
        return CGSize(width: ceil(width) + 4, height: ceil(ascent + descent) + 4)
    }

    public static func vectors(_ marks: [Mark], in context: CGContext) {
        context.saveGState()
        context.setLineJoin(.round)
        for mark in marks where mark.tool == .box || mark.tool == .arrow || mark.tool == .text {
            let ink = mark.brush.marker.cgColor
            let edge = CGColor(gray: mark.brush.marker == .black ? 1 : 0, alpha: 0.45)
            let width = CGFloat(mark.brush.size)
            if mark.tool == .text {
                let text = line(mark.text, brush: mark.brush)
                var ascent: CGFloat = 0
                _ = CTLineGetTypographicBounds(text, &ascent, nil, nil)
                context.saveGState()
                context.textMatrix = .identity
                context.textPosition = CGPoint(x: mark.start.x + 2, y: mark.start.y - ascent - 2)
                context.setShadow(offset: .zero, blur: 3, color: edge)
                CTLineDraw(text, context)
                context.restoreGState()
            } else if mark.tool == .box {
                context.setStrokeColor(edge)
                context.stroke(mark.bounds, width: width + 1.5)
                context.setStrokeColor(ink)
                context.stroke(mark.bounds, width: width)
            } else {
                let dx = mark.end.x - mark.start.x, dy = mark.end.y - mark.start.y
                let length = hypot(dx, dy)
                guard length >= 2 else { continue }
                let head = min(length * 0.66, max(10, width * 4.5))
                let half = min(length * 0.22, width / 2)
                let flare = max(half * 1.65, head * 0.49)
                context.saveGState()
                context.translateBy(x: mark.start.x, y: mark.start.y)
                context.rotate(by: atan2(dy, dx))
                context.move(to: CGPoint(x: 0, y: -half))
                for (x, y) in [(length - head, -half), (length - head, -flare), (length, 0),
                               (length - head, flare), (length - head, half), (0, half)] {
                    context.addLine(to: CGPoint(x: x, y: y))
                }
                context.closePath()
                context.setLineWidth(1)
                context.setFillColor(ink)
                context.setStrokeColor(edge)
                context.drawPath(using: .fillStroke)
                context.restoreGState()
            }
        }
        context.restoreGState()
    }
}
