import AppKit

@main
enum Icon {
    @MainActor static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        for length in [16, 32, 128, 256, 512] {
            for factor in [1, 2] {
                let pixels = length * factor
                let side = CGFloat(pixels)
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                let icon = Brand.logo(size: side * 0.82, style: .appIcon)
                let bounds = CGRect(x: side * 0.09, y: side * 0.09, width: side * 0.82, height: side * 0.82)
                let shadow = NSShadow()
                shadow.shadowBlurRadius = side * 0.025
                shadow.shadowOffset = CGSize(width: 0, height: -side * 0.018)
                shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
                shadow.set()
                icon.draw(in: bounds)
                NSGraphicsContext.restoreGraphicsState()
                let suffix = factor == 1 ? "" : "@2x"
                let name = "icon_\(length)x\(length)\(suffix).png"
                try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name))
            }
        }
    }
}
