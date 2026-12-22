import AppKit
import CaptureCore
import CaptureKit

// Take keyboard events for the edit without switching the user's active application.
private final class CaptureWindow: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor final class Overlay {
    private(set) var snapshot: Snapshot?
    private(set) var editor: Editor
    private var windows = [NSWindow]()
    private var canvases = [CanvasView]()
    private var shelf: ToolShelf?
    private var palette: ToolShelf?
    private(set) var caption: CaptionField?
    private(set) var target: CaptureTarget = .area
    private(set) var hover: WindowTarget?
    private var candidates: [WindowTarget]?
    var windowList: () -> [WindowTarget] = {
        WindowTarget.visible(primaryTop: NSScreen.screens.first?.frame.maxY ?? 0)
    }
    private var keyboard: Any?
    private var wheel = CGFloat.zero
    private var moving = false
    private var previousArea: CGRect?
    private var previousDraft: CGRect?
    private var pendingAction: Command?
    private var prepared: (rect: CGRect, marks: [Mark], png: PreparedPNG)?
    var onAction: (Command) -> Void = { _ in }
    var highlighted: CGRect? { target == .area ? editor.selection : hover?.frame }

    init(desktop: Desktop) {
        editor = Editor(desktop: desktop)
    }

    convenience init(_ snapshot: Snapshot) {
        self.init(desktop: snapshot.desktop)
        self.snapshot = snapshot
    }

    func freeze(_ snapshot: Snapshot) {
        self.snapshot = snapshot
        for canvas in canvases {
            if let frame = snapshot.frames.first(where: { $0.display.id == canvas.display.id }) {
                canvas.freeze(frame)
            }
            canvas.showTargets(target, visible: editor.selection == nil || target != .area)
        }
        if let action = pendingAction {
            pendingAction = nil
            onAction(action)
        } else if editor.selection != nil {
            preparePNG()
            refresh()
        }
    }

    @discardableResult func prepareWindows() -> [NSWindow] {
        for display in editor.desktop.displays {
            let window = CaptureWindow(contentRect: display.frame, styleMask: [.borderless, .nonactivatingPanel],
                                       backing: .buffered, defer: false)
            window.setFrame(display.frame, display: false)
            window.animationBehavior = .none
            window.hidesOnDeactivate = false
            window.becomesKeyOnlyIfNeeded = false
            window.level = .screenSaver
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.acceptsMouseMovedEvents = true
            // The frozen image stays in one layer. Only the transparent editor above it repaints.
            let background = NSView(frame: CGRect(origin: .zero, size: display.frame.size))
            background.wantsLayer = true
            let canvas = CanvasView(display: display, owner: self)
            background.addSubview(canvas.frozen)
            background.addSubview(canvas)
            window.contentView = background
            windows.append(window)
            canvases.append(canvas)
        }
        if let snapshot { freeze(snapshot) }
        return windows
    }

    func show(timing: CaptureTiming) {
        prepareWindows()
        timing.mark("trigger to windows prepared")
        keyboard = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            self?.key(event) == true ? nil : event
        }
        let current = windows.first { $0.frame.contains(NSEvent.mouseLocation) } ?? windows.first
        for window in windows where window !== current { window.orderFrontRegardless() }
        current?.makeKeyAndOrderFront(nil)
        NSCursor.crosshair.set()
    }

    func close() {
        endCaption(commit: false)
        // Hide the key panel last so AppKit doesn't give focus to a second
        // screen just as we dismiss it. Finish tearing down after the event.
        let key = windows.first(where: \.isKeyWindow)
        for window in windows where window !== key { window.orderOut(nil) }
        key?.orderOut(nil)
        prepared = nil
        pendingAction = nil
        if let keyboard {
            NSEvent.removeMonitor(keyboard)
            self.keyboard = nil
            DispatchQueue.main.async { [windows] in
                for window in windows { window.close() }
            }
        } else {
            for window in windows { window.close() }
        }
        windows.removeAll()
        canvases.removeAll()
        NSCursor.arrow.set()
    }

    func begin(_ p: CGPoint, clicks: Int = 1) {
        if palette != nil { dismissPalette(); return }
        if target != .area { point(at: p); confirmTarget(); return }
        if caption != nil { endCaption(commit: true); return }
        if !moving, editor.selection != nil, editor.handle(at: p) == nil {
            if clicks >= 2, let i = editor.object(at: p), editor.marks[i].tool == .text {
                editCaption(at: p, index: i)
                return
            }
            if editor.tool == .text {
                editCaption(at: p)
                return
            }
            if clicks >= 2, editor.selection?.contains(p) == true { showColors(at: p); return }
        }
        pendingAction = nil
        prepared = nil
        editor.begin(at: p, move: moving)
        refresh()
    }

    func drag(_ p: CGPoint, shift: Bool, finished: Bool = false) {
        guard editor.isDragging else { return }
        editor.update(to: p, constrain: shift)
        if finished {
            editor.finish()
            preparePNG()
        }
        refresh()
    }

    // Prepare only committed edits. A moved crop or even one changed mask must
    // never publish the pixels from an earlier version of this selection.
    @discardableResult func preparePNG() -> PreparedPNG? {
        guard let snapshot, !editor.isDragging, let rect = editor.selection, !rect.isEmpty else { return nil }
        let marks = editor.marks
        if let prepared, prepared.rect == rect, prepared.marks == marks { return prepared.png }
        let png = PreparedPNG { [snapshot] in
            try Snapshot.png(snapshot.render(rect, marks: marks))
        }
        prepared = (rect, marks, png)
        return png
    }

    func scroll(_ event: NSEvent) {
        guard (editor.tool != .select || caption != nil), event.momentumPhase.isEmpty else { return }
        let delta = event.scrollingDeltaY
        let steps: Int
        if event.hasPreciseScrollingDeltas {
            wheel += delta
            guard abs(wheel) >= 8 else { return }
            steps = Int(wheel / 8)
            wheel.formTruncatingRemainder(dividingBy: 8)
        } else { steps = delta > 0 ? 1 : delta < 0 ? -1 : 0 }
        if let caption { caption.adjust(by: steps); return }
        editor.adjust(by: steps)
        refresh()
    }

    func showColors(at point: CGPoint, tool: Tool? = nil) {
        guard editor.selection != nil, target == .area, !editor.isDragging else { return }
        endCaption(commit: true)
        dismissPalette()
        if let tool, tool != .select { editor.choose(tool) }
        if editor.activeTool == .select { editor.choose(.arrow) }
        guard let host = canvases.first(where: { $0.display.frame.contains(point) }) else { return }
        let colors = ToolShelf(palette: editor.activeTool)
        colors.action = { [weak self] in self?.perform($0) }
        colors.reflect(editor)
        palette = colors
        refresh()
        let center = host.convertFromScreen(point)
        let size = colors.frame.size
        colors.frame = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                              width: size.width, height: size.height).keepingInside(host.bounds.insetBy(dx: 6, dy: 6))
        host.addSubview(colors)
    }

    func point(at point: CGPoint) {
        guard target != .area else { return }
        let next: WindowTarget?
        if target == .screen {
            next = editor.desktop.displays.first(where: { $0.frame.contains(point) })
                .map { WindowTarget(frame: $0.frame, app: "Full screen") }
        } else if let window = candidates?.first(where: { $0.frame.contains(point) }) {
            next = WindowTarget(frame: window.frame.intersection(editor.desktop.bounds), app: window.app)
        } else { next = nil }
        guard next != hover else { return }
        hover = next
        invalidateEditor()
    }

    private func chooseTarget(_ mode: CaptureTarget) {
        guard !editor.isDragging else { return }
        target = mode
        if mode == .window, candidates == nil { candidates = windowList() }
        hover = nil
        point(at: NSEvent.mouseLocation)
        if mode == .area { editor.choose(.select) }
        refresh()
    }

    func confirmTarget() {
        guard let hover else { return }
        editor.setRegion(hover.frame)
        chooseTarget(.area)
        preparePNG()
    }

    private func editCaption(at p: CGPoint, index: Int? = nil) {
        guard let host = canvases.first(where: { $0.display.frame.contains(p) }) else { return }
        let mark = index.map { editor.marks[$0] }
        let field = CaptionField(index: index, anchor: mark?.start ?? p, value: mark?.text ?? "",
                                 brush: mark?.brush ?? editor.brush, display: host.display.frame)
        caption = field
        refresh()
        host.addSubview(field)
        host.window?.makeKey()
        host.window?.makeFirstResponder(field)
        field.selectText(nil)
    }

    func endCaption(commit: Bool) {
        guard let field = caption else { return }
        let value = (field.currentEditor()?.string ?? field.stringValue)
            .components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        caption = nil
        field.window?.makeFirstResponder(field.superview)
        field.removeFromSuperview()
        if commit, !value.isEmpty {
            editor.setText(value, at: field.anchor, size: Drawing.textSize(value, brush: field.brush),
                           brush: field.brush, replacing: field.index)
            preparePNG()
        }
        refresh()
    }

    private func key(_ event: NSEvent) -> Bool {
        if let caption {
            guard event.type == .keyDown else { return false }
            if event.keyCode == 53 { endCaption(commit: false); return true }
            if [36, 76, 48].contains(event.keyCode) { endCaption(commit: true); return true }
            return caption.handleShortcut(event)
        }
        if event.keyCode == 49 { moving = event.type == .keyDown; return true }
        guard event.type == .keyDown, !event.isARepeat else { return false }
        if event.keyCode == 53 {
            if palette != nil { dismissPalette() }
            else if target != .area { chooseTarget(.area) }
            else { perform(.cancel) }
            return true
        }
        if !editor.isDragging && !event.modifierFlags.contains(.command) {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "d": perform(.target(.screen)); return true
            case "w": perform(.target(.window)); return true
            default: break
            }
        }
        if target != .area {
            if [36, 76].contains(event.keyCode) { confirmTarget() }
            return true
        }
        guard editor.selection != nil, !editor.isDragging else { return false }
        if [51, 117].contains(event.keyCode), editor.selected != nil {
            editor.deleteSelected()
            preparePNG()
            refresh()
            return true
        }
        let shift = event.modifierFlags.contains(.shift)
        let command = event.modifierFlags.contains(.command)
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "1": perform(.tool(.select))
        case "2": perform(.tool(.pixelate))
        case "3": perform(.tool(.arrow))
        case "4": perform(.tool(.box))
        case "5" where !command, "t" where !command: perform(.tool(.text))
        case "v" where !command: perform(.record(.mp4))
        case "g" where !command: perform(.record(.gif))
        case "c" where command: perform(.copy)
        case "s" where command: perform(shift ? .saveAs : .save)
        case "z" where command: perform(shift ? .redo : .undo)
        case "\r", "\u{3}": perform(.copy)
        default: return false
        }
        return true
    }

    func perform(_ action: Command) {
        endCaption(commit: action != .cancel)
        pendingAction = nil
        let hadPalette = palette != nil
        dismissPalette()
        switch action {
        case .target(let mode): chooseTarget(mode); return
        case .tool(let tool):
            editor.choose(tool)
            wheel = 0
        case .swatch:
            guard !hadPalette, let shelf, let host = shelf.superview as? CanvasView else { return }
            let y = shelf.frame.minY >= 190 ? shelf.frame.minY - 94 : shelf.frame.maxY + 94
            showColors(at: CGPoint(x: host.display.frame.minX + shelf.frame.midX,
                                   y: host.display.frame.minY + y))
            return
        case .color(let marker): editor.color(marker); preparePNG()
        case .undo: editor.undo(); preparePNG()
        case .redo: editor.redo(); preparePNG()
        default:
            if snapshot == nil, action != .cancel {
                // Return can beat ScreenCaptureKit on the first cold capture.
                pendingAction = action
            } else {
                onAction(action)
            }
            return
        }
        refresh()
    }

    private func dismissPalette() {
        palette?.removeFromSuperview()
        palette = nil
    }

    private func invalidateEditor() {
        // While drawing, update only the old and new ink plus the size badge.
        // Leave unrelated monitors and their frozen backing layers untouched.
        let area = highlighted
        var dirty = CGRect.null
        if let rect = area, let previousArea {
            if editor.isDrawing, let draft = editor.visibleMarks.last {
                let box = draft.bounds.insetBy(dx: -80, dy: -80).intersection(rect)
                dirty = box.union(previousDraft ?? rect.insetBy(dx: -280, dy: -170))
                previousDraft = box
                if let host = editor.desktop.host(for: rect) {
                    let part = host.frame.intersection(rect)
                    dirty = dirty.union(CGRect(x: part.midX - 280, y: part.maxY - 55, width: 560, height: 110))
                }
            } else {
                dirty = rect.union(previousArea).insetBy(dx: -280, dy: -175)
                previousDraft = nil
            }
        }
        previousArea = area
        for canvas in canvases {
            if dirty.isNull { canvas.invalidate(); continue }
            let frame = canvas.display.frame
            let part = dirty.intersection(frame)
            if !part.isEmpty { canvas.invalidate(part.offsetBy(dx: -frame.minX, dy: -frame.minY)) }
        }
    }

    private func refresh() {
        invalidateEditor()
        if snapshot != nil {
            for canvas in canvases { canvas.showTargets(target, visible: editor.selection == nil || target != .area) }
        }
        guard let rect = editor.selection, !editor.isDragging, snapshot != nil, target == .area,
              let display = editor.desktop.host(for: rect),
              let host = canvases.first(where: { $0.display.id == display.id }) else {
            shelf?.isHidden = true
            return
        }
        let shelf = self.shelf ?? ToolShelf()
        if self.shelf == nil {
            shelf.action = { [weak self] in self?.perform($0) }
            shelf.showColors = { [weak self] in self?.showColors(at: NSEvent.mouseLocation, tool: $0) }
            self.shelf = shelf
        }
        shelf.isHidden = false
        if shelf.superview !== host { shelf.removeFromSuperview(); host.addSubview(shelf) }
        let position = rect.floatingBar(size: shelf.frame.size, in: display.frame)
        shelf.setFrameOrigin(CGPoint(x: position.minX - display.frame.minX, y: position.minY - display.frame.minY))
        shelf.reflect(editor)
    }

    func cursor(at p: CGPoint) -> NSCursor {
        if target != .area { return .crosshair }
        if let handle = editor.handle(at: p) {
            switch handle {
            case .left, .right: return .resizeLeftRight
            case .top, .bottom: return .resizeUpDown
            default: return .crosshair
            }
        }
        guard let selection = editor.selection else { return .crosshair }
        if moving || (editor.tool == .select && selection.contains(p)) {
            return editor.isDragging ? .closedHand : .openHand
        }
        if editor.tool == .text { return .iBeam }
        return .crosshair
    }
}

/// A layer-hosting leaf. The editor is a sibling, so AppKit never has to redraw
/// the frozen screen into a second full-resolution backing store.
@MainActor private final class FrozenView: NSView {
    private var pixels: CGImage?

    init(_ display: Display) {
        super.init(frame: NSRect(origin: .zero, size: display.frame.size))
        let frozen = CALayer()
        frozen.contentsGravity = .resize
        frozen.contentsScale = display.scale
        frozen.actions = ["contents": NSNull()]
        layer = frozen
        wantsLayer = true
    }

    func freeze(_ frame: Frame) {
        pixels = frame.image
        if let surface = frame.surface { layer?.contents = surface }
        else { layer?.contents = frame.image }
    }

    required init?(coder: NSCoder) { fatalError() }

    // Offscreen bitmap rendering does not use Core Animation.
    override func draw(_ dirtyRect: NSRect) {
        if let pixels { NSGraphicsContext.current?.cgContext.draw(pixels, in: bounds) }
    }
}

/// Keep the initial hint small. Allocate the full-size annotation layer on the
/// first drag, leaving the rest of the screen dimmed by a solid layer color.
@MainActor private final class DrawingView: NSView {
    var paint: () -> Void = {}
    override func draw(_ dirtyRect: NSRect) { paint() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor private final class CanvasView: NSView {
    let display: Display
    let frozen: FrozenView
    private var screen: Frame?
    private let drawing = DrawingView()
    private var targetBar: TargetBar?
    private var hasSelection = false
    weak var owner: Overlay?
    private var tracking: NSTrackingArea?

    init(display: Display, owner: Overlay) {
        self.display = display
        frozen = FrozenView(display)
        self.owner = owner
        super.init(frame: NSRect(origin: .zero, size: display.frame.size))
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.44).cgColor
        appearance = NSAppearance(named: .darkAqua)
        drawing.wantsLayer = true
        showHint()
        addSubview(drawing)
    }

    func convertFromScreen(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - display.frame.minX, y: point.y - display.frame.minY)
    }

    func showTargets(_ target: CaptureTarget, visible: Bool) {
        guard visible else { targetBar?.isHidden = true; return }
        if targetBar == nil {
            let bar = TargetBar()
            bar.frame.origin = CGPoint(x: bounds.midX - bar.frame.width / 2, y: 58)
            bar.choose = { [weak owner] in owner?.perform(.target($0)) }
            addSubview(bar)
            targetBar = bar
        }
        targetBar?.isHidden = false
        targetBar?.reflect(target)
    }

    private func showHint() {
        hasSelection = false
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.44).cgColor
        drawing.isHidden = false
        drawing.frame = CGRect(x: bounds.midX - 190, y: 103, width: 380, height: 50)
        drawing.paint = { [weak self] in
            let hint = self?.owner?.target == .window ? "Point at a window     ·     Esc to go back" :
                "Drag to capture     ·     Esc to cancel"
            self?.badge(hint, center: 190, bottom: 10, in: CGRect(x: 0, y: 0, width: 380, height: 50))
        }
        drawing.needsDisplay = true
    }

    func freeze(_ frame: Frame) {
        screen = frame
        frozen.freeze(frame)
    }

    func invalidate(_ dirty: CGRect? = nil) {
        guard let selection = owner?.highlighted else { showHint(); return }
        if !hasSelection {
            drawing.isHidden = !display.frame.intersects(selection.insetBy(dx: -10, dy: -10))
            guard !drawing.isHidden else { return }
            hasSelection = true
            layer?.backgroundColor = nil
            drawing.frame = bounds
            drawing.paint = { [weak self] in self?.drawSelection() }
        }
        drawing.setNeedsDisplay(dirty ?? bounds)
    }

    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.activeAlways, .inVisibleRect, .mouseMoved],
                                  owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }

    private func point(_ event: NSEvent) -> CGPoint {
        event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
    }
    override func mouseMoved(with event: NSEvent) {
        if hitTest(event.locationInWindow) === self {
            owner?.point(at: point(event))
            owner?.cursor(at: point(event)).set()
        }
        else { NSCursor.pointingHand.set() }
    }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { owner?.showColors(at: point(event)) }
        else { owner?.begin(point(event), clicks: event.clickCount) }
    }
    override func mouseDragged(with event: NSEvent) {
        owner?.drag(point(event), shift: event.modifierFlags.contains(.shift))
    }
    override func mouseUp(with event: NSEvent) {
        owner?.drag(point(event), shift: event.modifierFlags.contains(.shift), finished: true)
    }
    override func rightMouseDown(with event: NSEvent) { owner?.showColors(at: point(event)) }
    override func smartMagnify(with event: NSEvent) { owner?.showColors(at: point(event)) }
    override func scrollWheel(with event: NSEvent) { owner?.scroll(event) }

    private func drawSelection() {
        guard let owner, let rect = owner.highlighted,
              let c = NSGraphicsContext.current?.cgContext else { return }
        let editor = owner.editor
        let full = display.frame
        c.translateBy(x: -full.minX, y: -full.minY)
        c.setFillColor(NSColor.black.withAlphaComponent(0.44).cgColor)
        c.addRect(full)
        c.addRect(rect)
        c.fillPath(using: .evenOdd)
        guard rect.insetBy(dx: -10, dy: -10).intersects(full) else { return }
        if owner.target != .area {
            c.setStrokeColor(Brand.mint.cgColor)
            c.stroke(rect.insetBy(dx: 2, dy: 2), width: 4)
            let part = rect.intersection(full)
            if editor.desktop.host(for: rect)?.id == display.id {
                badge((owner.hover?.app ?? "") + "    ·    Click or Return to select",
                      center: part.midX, bottom: part.maxY - 55, in: full)
            }
            return
        }
        var marks = editor.visibleMarks
        if let index = owner.caption?.index, marks.indices.contains(index) { marks.remove(at: index) }
        if !marks.isEmpty, let screen {
            c.saveGState()
            c.clip(to: rect)
            Drawing.pixelate(marks, on: screen, crop: rect, in: c)
            Drawing.vectors(marks, in: c)
            if let selected = editor.selected, owner.caption == nil {
                c.setStrokeColor(Brand.mint.cgColor)
                c.setLineDash(phase: 0, lengths: [5, 3])
                c.stroke(selected.bounds.insetBy(dx: -5, dy: -5), width: 1.5)
            }
            c.restoreGState()
        }
        c.setStrokeColor(NSColor.black.withAlphaComponent(0.38).cgColor)
        c.stroke(rect.insetBy(dx: -1, dy: -1), width: 3)
        c.setStrokeColor(Brand.mint.cgColor)
        c.stroke(rect.insetBy(dx: -0.75, dy: -0.75), width: 1.5)
        for handle in Handle.allCases {
            let p = handle.point(on: rect)
            let grip = CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)
            c.setFillColor(NSColor.white.cgColor)
            c.fillEllipse(in: grip)
            c.setStrokeColor(Brand.ink.withAlphaComponent(0.72).cgColor)
            c.setLineWidth(1)
            c.strokeEllipse(in: grip)
        }
        guard editor.desktop.host(for: rect)?.id == display.id else { return }
        let pixels = Pixels(rect: rect, scale: editor.desktop.scale(in: rect))
        var text = "\(pixels) px"
        if owner.caption != nil {
            text = "Return to apply     ·     Esc to cancel"
        } else if let selected = editor.selected {
            text = selected.tool == .text ? "Double-click to edit     ·     Delete to remove" : "Drag to move     ·     Delete to remove"
        } else if editor.tool != .select {
            text += "     ·     \(editor.tool.name)  \(editor.brush.size) pt"
            if !editor.isDragging { text += "     ·     Scroll for size, right-click for color" }
        }
        let part = rect.intersection(full)
        let above = part.maxY + 11
        var bottom = above + 38 <= full.maxY ? above : part.maxY - 42
        let tools = subviews.compactMap { $0 as? ToolShelf }.filter { !$0.isHidden && $0.frame.height < 60 }
        let toolTop = tools.map { $0.frame.maxY + full.minY }.max() ?? full.minY
        if toolTop > part.maxY && !editor.isDragging {
            bottom = toolTop + 40 < full.maxY ? toolTop + 8 : part.maxY - 42
        }
        badge(text, center: part.midX, bottom: bottom, in: full)
    }

    private func badge(_ text: String, center: CGFloat, bottom: CGFloat, in screen: CGRect) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let box = CGRect(x: (center - size.width / 2).rounded() - 13, y: bottom.rounded(),
                         width: ceil(size.width) + 26, height: 29).keepingInside(screen.insetBy(dx: 10, dy: 10))
        Brand.panel.setFill()
        let shape = NSBezierPath(roundedRect: box, xRadius: 9, yRadius: 9)
        shape.fill()
        NSColor.white.withAlphaComponent(0.2).setStroke()
        shape.stroke()
        (text as NSString).draw(at: CGPoint(x: box.minX + 13, y: box.midY - size.height / 2), withAttributes: attrs)
    }
}
