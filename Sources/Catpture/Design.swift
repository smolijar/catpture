import AppKit
import SwiftUI

enum Brand {
    static let mint = NSColor(srgbRed: 0.39, green: 0.96, blue: 0.79, alpha: 1)
    static let ink = NSColor(srgbRed: 0.055, green: 0.069, blue: 0.092, alpha: 1)
    static let panel = NSColor(srgbRed: 0.102, green: 0.117, blue: 0.15, alpha: 0.985)
    static let accent = Color(nsColor: mint)
    static let muted = Color(white: 0.67)
    static let background = Color(nsColor: ink)

    enum LogoStyle { case mark, menuBar, appIcon }

    static func logo(size: CGFloat, style: LogoStyle = .mark) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.saveGState()
            defer { c.restoreGState() }

            if style == .appIcon {
                let radius = rect.width * 0.23
                c.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
                c.clip()
                let colors = [panel.withAlphaComponent(1).cgColor, ink.cgColor]
                let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          colors: colors as CFArray, locations: nil)!
                c.drawLinearGradient(gradient, start: CGPoint(x: rect.midX, y: rect.maxY),
                                     end: CGPoint(x: rect.midX, y: rect.minY), options: [])
            }

            let height = rect.height * (style == .appIcon ? 0.77 : style == .menuBar ? 0.92 : 1)
            let scale = height / 402
            c.translateBy(x: rect.midX, y: rect.midY - 23.25 * scale)
            c.scaleBy(x: scale, y: scale)
            c.setFillColor(style == .menuBar ? NSColor.black.cgColor : mint.cgColor)
            drawApertureCat(in: c, compact: height < 22)
            return true
        }
        image.isTemplate = style == .menuBar
        return image
    }

    /// The aperture is the origin. Both ears join the outer ring at the same angles.
    private static func drawApertureCat(in c: CGContext, compact: Bool) {
        let radius: CGFloat = 177.5
        let outer = asin(83 / radius)
        let inner = acos(62 / radius)
        c.addArc(center: .zero, radius: radius, startAngle: .pi - outer, endAngle: outer, clockwise: false)
        c.addCurve(to: CGPoint(x: 142, y: 224), control1: CGPoint(x: 166, y: 145),
                   control2: CGPoint(x: 160, y: 195))
        c.addQuadCurve(to: CGPoint(x: 62, y: radius * sin(inner)), control: CGPoint(x: 107, y: 214))
        c.addArc(center: .zero, radius: radius, startAngle: inner, endAngle: .pi - inner, clockwise: false)
        c.addQuadCurve(to: CGPoint(x: -142, y: 224), control: CGPoint(x: -107, y: 214))
        c.addCurve(to: CGPoint(x: -radius * cos(outer), y: 83), control1: CGPoint(x: -160, y: 195),
                   control2: CGPoint(x: -166, y: 145))
        c.closePath()
        c.addEllipse(in: CGRect(x: -142, y: -142, width: 284, height: 284))
        c.fillPath(using: .evenOdd)

        // Keep the six gaps legible at menu-bar sizes. The curved edges share one circle.
        let blade: CGFloat = 112
        let base: CGFloat = compact ? 56 : 53.25
        let start = CGFloat.pi - asin(base / blade)
        let end = CGFloat.pi / 2 + asin((compact ? 27 : 22.5) / blade)
        for _ in 0..<6 {
            c.addArc(center: .zero, radius: blade, startAngle: start, endAngle: end, clockwise: true)
            c.addLine(to: CGPoint(x: compact ? 5 : 10.25, y: base))
            c.closePath()
            c.fillPath()
            c.rotate(by: .pi / 3)
        }
    }
}

struct PrimaryAction: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 15).frame(height: 34)
            .foregroundStyle(Brand.background)
            .background(Brand.accent, in: RoundedRectangle(cornerRadius: 9))
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.38)
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.horizontal, 16)
            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.085)))
    }
}

@MainActor
func darkWindow<Content: View>(_ title: String, view: Content) -> NSWindow {
    let host = NSHostingController(rootView: view.preferredColorScheme(.dark))
    let window = NSWindow(contentViewController: host)
    window.title = title
    window.styleMask = [.titled, .closable, .fullSizeContentView]
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.isMovableByWindowBackground = true
    window.appearance = NSAppearance(named: .darkAqua)
    window.backgroundColor = Brand.ink
    window.isReleasedWhenClosed = false
    // A hosting view containing a scroll view can initially report zero height.
    if host.view.bounds.isEmpty { window.setContentSize(host.view.fittingSize) }
    window.center()
    return window
}
