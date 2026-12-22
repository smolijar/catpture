import AppKit
import CaptureCore

enum CaptureTarget: CaseIterable {
    case area, screen, window

    var title: String {
        switch self {
        case .area: return "Area"
        case .screen: return "Screen"
        case .window: return "Window"
        }
    }

    var symbol: String {
        switch self {
        case .area: return "viewfinder"
        case .screen: return "display"
        case .window: return "macwindow"
        }
    }
}

struct WindowTarget: Equatable {
    let frame: CGRect
    let app: String

    // Quartz returns visible windows in front-to-back order, in points measured
    // from the top left of the primary display. Discard titles and all other metadata.
    static func visible(primaryTop: CGFloat) -> [WindowTarget] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        return windows.compactMap { window in
            guard window[kCGWindowLayer as String] as? Int == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? Int32,
                  pid != ProcessInfo.processInfo.processIdentifier,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds), rect.width >= 2, rect.height >= 2
            else { return nil }
            return WindowTarget(frame: appKitRect(rect, primaryTop: primaryTop),
                                app: window[kCGWindowOwnerName as String] as? String ?? "Window")
        }
    }

    static func appKitRect(_ bounds: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: bounds.minX, y: primaryTop - bounds.maxY, width: bounds.width, height: bounds.height)
    }
}

@MainActor final class TargetBar: NSView {
    private var buttons = [CaptureTarget: ShelfButton]()
    var choose: (CaptureTarget) -> Void = { _ in }

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 312, height: 46))
        wantsLayer = true
        layer?.backgroundColor = Brand.panel.cgColor
        layer?.cornerRadius = 13
        layer?.borderColor = NSColor.white.withAlphaComponent(0.2).cgColor
        layer?.borderWidth = 1
        for (i, target) in CaptureTarget.allCases.enumerated() {
            let hint = ["Drag an area", "Choose a full monitor  D", "Choose an app window  W"][i]
            let button = ShelfButton(target.title, symbol: target.symbol, hint: hint, width: 100)
            button.frame.origin = CGPoint(x: 6 + 100 * i, y: 6)
            button.activate = { [weak self] in self?.choose(target) }
            buttons[target] = button
            addSubview(button)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func reflect(_ target: CaptureTarget) {
        for (mode, button) in buttons { button.selected = mode == target }
    }
}
