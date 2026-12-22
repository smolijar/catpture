import SwiftUI

struct NumberInput: NSViewRepresentable {
    let title: String
    let value: Int
    let range: ClosedRange<Int>
    var step: Int = 1
    let changed: (Int) -> Int

    func makeNSView(context: Context) -> ScrubField {
        let field = ScrubField()
        field.setAccessibilityLabel(title)
        field.toolTip = "Click to type, scroll or drag vertically. Hold Shift for larger steps."
        field.alignment = .center
        field.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        field.bezelStyle = .roundedBezel
        field.delegate = field
        field.usesSingleLineMode = true
        return field
    }

    func updateNSView(_ field: ScrubField, context: Context) {
        field.isEnabled = context.environment.isEnabled
        field.input = self
        if field.currentEditor() == nil { field.integerValue = value }
    }
}

@MainActor final class ScrubField: NSTextField, NSTextFieldDelegate {
    var input: NumberInput!
    private var remainder: CGFloat = 0

    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeUpDown) }

    // The field editor normally receives drags over the selected digits.
    // Route the whole control through the same click-versus-drag decision.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), let view = currentEditor() as? NSTextView {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "a": view.selectAll(nil)
            case "c": view.copy(nil)
            case "v": view.pasteAsPlainText(nil)
            case "x": view.cut(nil)
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let window else { return }
        let start = event.locationInWindow.y
        let initial = input.value
        var dragging = false
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp {
                if !dragging { window.makeFirstResponder(self); selectText(nil) }
                return
            }
            let delta = next.locationInWindow.y - start
            guard dragging || abs(delta) >= 3 else { continue }
            dragging = true
            let factor = next.modifierFlags.contains(.shift) ? 10 : 1
            set(initial + Int(delta / 3) * input.step * factor)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard isEnabled, event.momentumPhase.isEmpty else { return }
        if event.phase == .began { remainder = 0 }
        let steps: Int
        if event.hasPreciseScrollingDeltas {
            remainder += event.scrollingDeltaY
            steps = min(3, max(-3, Int(remainder / 14)))
            remainder.formTruncatingRemainder(dividingBy: 14)
        } else {
            steps = event.scrollingDeltaY > 0 ? 1 : (event.scrollingDeltaY < 0 ? -1 : 0)
        }
        guard steps != 0 else { return }
        let factor = event.modifierFlags.contains(.shift) ? 10 : 1
        let current = min(input.range.upperBound, max(input.range.lowerBound, integerValue))
        set(current + steps * input.step * factor)
    }

    private func set(_ proposed: Int) {
        let value = input.changed(min(input.range.upperBound, max(input.range.lowerBound, proposed)))
        integerValue = value
        currentEditor()?.string = String(value)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        set(Int(stringValue) ?? input.value)
    }
}
