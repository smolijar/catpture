import AppKit
import CaptureCore
import CaptureKit

enum Command: Hashable {
    case tool(Tool), swatch, color(Marker), undo, redo, copy, save, saveAs, record(Format), cancel
    case target(CaptureTarget)
}

@MainActor final class ShelfButton: NSButton {
    var activate: () -> Void = {}
    var secondary: () -> Void = {}
    var doubleClickOpensColors = false
    var isColorPicker = false
    var selected = false { didSet { paint() } }
    var primary = false { didSet { paint() } }
    private var hovered = false
    private var tracking: NSTrackingArea?
    var marker: Marker? { didSet { needsDisplay = true } }

    init(_ title: String, symbol: String?, hint: String, width: CGFloat = 34) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 34))
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        focusRingType = .none
        self.title = title
        self.font = .systemFont(ofSize: 12, weight: .bold)
        if let symbol {
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: hint)?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold))
            imagePosition = title.isEmpty ? .imageOnly : .imageLeading
            imageHugsTitle = !title.isEmpty
        }
        toolTip = hint
        setAccessibilityLabel(hint)
        target = self
        action = #selector(click)
        setButtonType(.momentaryChange)
        paint()
    }

    required init?(coder: NSCoder) { fatalError() }
    @objc private func click() { activate() }
    override func rightMouseDown(with event: NSEvent) { secondary() }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) || (doubleClickOpensColors && event.clickCount == 2) { secondary() }
        else { super.mouseDown(with: event) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; paint() }
    override func mouseExited(with event: NSEvent) { hovered = false; paint() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    private func paint() {
        let bg: NSColor = primary ? Brand.mint.withAlphaComponent(hovered ? 0.83 : 1) :
            selected ? Brand.mint.withAlphaComponent(0.17) : NSColor.white.withAlphaComponent(hovered ? 0.11 : 0)
        layer?.backgroundColor = bg.cgColor
        contentTintColor = primary ? Brand.ink : selected ? Brand.mint : NSColor.white.withAlphaComponent(0.92)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let marker else { return }
        let x = isColorPicker ? bounds.midX - 4 : bounds.midX
        let y = bounds.midY
        let swatch = CGRect(x: x - 8, y: y - 8, width: 16, height: 16)
        let shape = isColorPicker ? NSBezierPath(roundedRect: swatch, xRadius: 4, yRadius: 4)
                                  : NSBezierPath(ovalIn: swatch)
        (NSColor(cgColor: marker.cgColor) ?? .white).setFill()
        shape.fill()
        NSColor.white.withAlphaComponent(0.55).setStroke()
        shape.stroke()
        if isColorPicker {
            let chevron = NSBezierPath()
            chevron.move(to: CGPoint(x: x + 12, y: y + 1))
            chevron.line(to: CGPoint(x: x + 15, y: y - 2))
            chevron.line(to: CGPoint(x: x + 18, y: y + 1))
            chevron.lineWidth = 1.6
            chevron.lineJoinStyle = .round
            chevron.lineCapStyle = .round
            NSColor.white.withAlphaComponent(0.82).setStroke()
            chevron.stroke()
        }
        if marker == .original {
            let path = NSBezierPath()
            path.move(to: CGPoint(x: x - 5, y: y + 5))
            path.line(to: CGPoint(x: x + 5, y: y - 5))
            path.lineWidth = 2
            NSColor.white.setStroke()
            path.stroke()
        }
    }
}

@MainActor final class ToolShelf: NSView {
    // Break a solid block into progressively smaller pixels toward the upper right.
    private static let pixelateIcon: NSImage = {
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            func tile(_ x: CGFloat, _ y: CGFloat, _ side: CGFloat, _ opacity: CGFloat = 1) {
                NSColor.black.withAlphaComponent(opacity).setFill()
                let rect = CGRect(x: x, y: y, width: side, height: side)
                NSBezierPath(roundedRect: rect, xRadius: 0.6, yRadius: 0.6).fill()
            }
            tile(0, 0, 8)
            tile(9, 0, 5)
            tile(15, 0, 3, 0.75)
            tile(0, 9, 5)
            tile(0, 15, 3, 0.75)
            tile(6, 10, 4, 0.75)
            tile(10, 6, 4)
            tile(15, 10, 3, 0.6)
            tile(10, 15, 3)
            tile(16, 16, 2, 0.8)
            return true
        }
        icon.isTemplate = true
        return icon
    }()

    private var buttons = [Command: ShelfButton]()
    private var x: CGFloat = 7
    var action: (Command) -> Void = { _ in }
    var showColors: (Tool?) -> Void = { _ in }

    init(palette: Tool? = nil) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Brand.panel.cgColor
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        layer?.borderWidth = 1
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.36
        layer?.shadowRadius = 12
        layer?.shadowOffset = CGSize(width: 0, height: -4)
        appearance = NSAppearance(named: .darkAqua)
        if let palette {
            let colors = Marker.palette(for: palette)
            frame.size = CGSize(width: 174, height: 174)
            layer?.cornerCurve = .circular
            layer?.cornerRadius = 87
            for (index, color) in colors.enumerated() {
                let angle = CGFloat.pi * 2 * CGFloat(index) / CGFloat(colors.count)
                add(.color(color), nil, color == .original ? "Natural colors" : String(describing: color).capitalized)
                let button = buttons[.color(color)]
                button?.frame.origin = CGPoint(x: (70 + sin(angle) * 62).rounded(), y: (70 + cos(angle) * 62).rounded())
                button?.layer?.cornerRadius = 17
                button?.marker = color
            }
            add(.swatch, "xmark", "Close colors")
            buttons[.swatch]?.frame.origin = CGPoint(x: 70, y: 70)
            return
        } else {
            add(.target(.screen), "display", "Choose a full screen  D")
            add(.target(.window), "macwindow", "Choose a window  W")
            divider()
            add(.tool(.select), "cursorarrow", "Select and move objects  1  •  Double-click text to edit")
            add(.tool(.pixelate), nil, "Pixelate  2")
            buttons[.tool(.pixelate)]?.image = Self.pixelateIcon
            buttons[.tool(.pixelate)]?.imagePosition = .imageOnly
            add(.tool(.arrow), "arrow.up.right", "Arrow  3")
            add(.tool(.box), "rectangle", "Box  4")
            add(.tool(.text), "textformat", "Text  T")
            add(.swatch, nil, "Marker colors  •  Right-click to choose", width: 40)
            buttons[.swatch]?.isColorPicker = true
            divider()
            add(.undo, "arrow.uturn.backward", "Undo  ⌘Z")
            add(.redo, "arrow.uturn.forward", "Redo  ⇧⌘Z")
            divider()
            add(.record(.mp4), "video", "Record video  V  •  Choose MP4 or GIF in Review")
            divider()
            add(.save, "square.and.arrow.down", "Save PNG  ⌘S  •  Save As  ⇧⌘S")
            add(.copy, "doc.on.doc", "Copy  ⌘C or Return", title: "Copy", width: 80)
            buttons[.copy]?.primary = true
            add(.cancel, "xmark", "Cancel  Esc")
        }
        frame.size = CGSize(width: x + 5, height: 48)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func add(_ command: Command, _ icon: String?, _ hint: String, title: String = "", width: CGFloat = 34) {
        let button = ShelfButton(title, symbol: icon, hint: hint, width: width)
        button.frame.origin = CGPoint(x: x, y: 7)
        button.activate = { [weak self] in self?.action(command) }
        if case .tool = command { button.doubleClickOpensColors = true }
        if command == .swatch { button.doubleClickOpensColors = true }
        button.secondary = { [weak self] in
            if case .tool(let tool) = command { self?.showColors(tool) }
            else { self?.showColors(nil) }
        }
        x += width + 2
        addSubview(button)
        buttons[command] = button
    }

    private func divider() {
        let line = NSView(frame: NSRect(x: x + 5, y: 13, width: 1, height: 22))
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
        addSubview(line)
        x += 13
    }

    func reflect(_ editor: Editor) {
        for tool in Tool.allCases { buttons[.tool(tool)]?.selected = editor.tool == tool }
        if buttons[.tool(.select)] != nil { buttons[.swatch]?.marker = editor.brush.marker }
        buttons[.undo]?.isEnabled = editor.canUndo
        buttons[.redo]?.isEnabled = editor.canRedo
        buttons[.undo]?.alphaValue = editor.canUndo ? 1 : 0.36
        buttons[.redo]?.alphaValue = editor.canRedo ? 1 : 0.36
        buttons[.color(editor.brush.marker)]?.selected = true
    }
}
