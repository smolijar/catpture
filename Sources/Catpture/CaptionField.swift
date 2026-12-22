import AppKit
import CaptureCore
import CaptureKit

/// Native field editing handles input methods, selection, and the insertion point.
@MainActor final class CaptionField: NSTextField {
    let index: Int?
    let anchor: CGPoint
    private(set) var brush: Brush
    private let area: CGRect
    private let display: CGRect

    init(index: Int?, anchor: CGPoint, value: String, brush: Brush, area: CGRect, display: CGRect) {
        self.index = index
        self.anchor = anchor
        self.brush = brush
        self.area = area
        self.display = display
        super.init(frame: .zero)
        isBordered = false
        isBezeled = false
        focusRingType = .none
        usesSingleLineMode = true
        cell?.isScrollable = true
        isEditable = true
        isSelectable = true
        drawsBackground = true
        textColor = NSColor(cgColor: brush.marker.cgColor)
        backgroundColor = brush.marker == .black ? .white : Brand.ink
        placeholderString = "Type here"
        setAccessibilityLabel("Annotation text")
        stringValue = value
        wantsLayer = true
        layer?.borderColor = Brand.mint.cgColor
        layer?.borderWidth = 1.5
        layer?.cornerRadius = 4
        layoutField()
    }

    required init?(coder: NSCoder) { fatalError() }

    func adjust(by steps: Int) {
        brush.size = min(144, max(8, brush.size + steps))
        layoutField()
        currentEditor()?.font = font
    }

    private func layoutField() {
        font = .boldSystemFont(ofSize: CGFloat(brush.size))
        let available = area.intersection(display)
        let bounds = available.width >= 120 && available.height >= 44 ? available : display
        let height = min(bounds.height, ceil(font!.boundingRectForFont.height) + 10)
        let box = CGRect(x: anchor.x, y: anchor.y - height,
                         width: min(bounds.width, max(220, min(440, bounds.maxX - anchor.x))), height: height)
            .keepingInside(bounds)
        frame = box.offsetBy(dx: -display.minX, dy: -display.minY)
    }

    func handleShortcut(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command), let view = currentEditor() as? NSTextView else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "a": view.selectAll(nil)
        case "c": view.copy(nil)
        case "x": view.cut(nil)
        case "v": view.pasteAsPlainText(nil)
        case "z":
            if event.modifierFlags.contains(.shift) { view.undoManager?.redo() }
            else { view.undoManager?.undo() }
        default: return false
        }
        return true
    }
}
