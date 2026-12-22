import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public enum Tool: Int, CaseIterable, Sendable {
    case select, pixelate, arrow, box, text

    public var name: String {
        switch self {
        case .select: return "Select"
        case .pixelate: return "Pixelate"
        case .arrow: return "Arrow"
        case .box: return "Box"
        case .text: return "Text"
        }
    }
}

public enum Marker: CaseIterable, Sendable {
    case original, red, orange, yellow, green, cyan, blue, purple, magenta, pink, white, black

    public var rgb: UInt32 {
        switch self {
        case .original: return 0x90929A
        case .red: return 0xFF3B45
        case .orange: return 0xFF901F
        case .yellow: return 0xFFE540
        case .green: return 0x57FF69
        case .cyan: return 0x24EBFF
        case .blue: return 0x3466FF
        case .purple: return 0xA97AFF
        case .magenta: return 0xFF21DF
        case .pink: return 0xFF43AD
        case .white: return 0xFFFFFF
        case .black: return 0x080910
        }
    }

    public static func palette(for tool: Tool) -> [Marker] {
        tool == .pixelate ? allCases : Array(allCases.dropFirst())
    }
}

public struct Brush: Equatable, Sendable {
    public var size: Int
    public var marker: Marker

    public init(size: Int, marker: Marker) {
        self.size = size
        self.marker = marker
    }
}

public struct Mark: Equatable, Sendable {
    public let tool: Tool
    public let start: CGPoint
    public var end: CGPoint
    public var brush: Brush
    public var text: String
    public var bounds: CGRect { CGRect(between: start, and: end) }

    public init(tool: Tool, start: CGPoint, end: CGPoint, brush: Brush, text: String = "") {
        self.tool = tool
        self.start = start
        self.end = end
        self.brush = brush
        self.text = text
    }

    func hit(_ p: CGPoint) -> Bool {
        let tolerance = max(6, CGFloat(brush.size) / 2 + 3)
        switch tool {
        case .text, .pixelate: return bounds.insetBy(dx: -3, dy: -3).contains(p)
        case .box:
            return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
                && !bounds.insetBy(dx: tolerance, dy: tolerance).contains(p)
        case .arrow:
            let dx = end.x - start.x, dy = end.y - start.y
            let length = max(1, hypot(dx, dy))
            let along = ((p.x - start.x) * dx + (p.y - start.y) * dy) / length
            let across = abs((p.x - start.x) * dy - (p.y - start.y) * dx) / length
            let head = min(length * 0.66, max(10, CGFloat(brush.size) * 4.5))
            let limit = along > length - head ? max(tolerance, (length - along) * 0.5 + 3) : tolerance
            return along >= -tolerance && along <= length + tolerance && across <= limit
        case .select: return false
        }
    }

    func moved(from anchor: CGPoint, to p: CGPoint, within rect: CGRect) -> Mark {
        let box = bounds.offsetBy(dx: p.x - anchor.x, dy: p.y - anchor.y).keepingInside(rect)
        let dx = box.minX - bounds.minX, dy = box.minY - bounds.minY
        return Mark(tool: tool, start: CGPoint(x: start.x + dx, y: start.y + dy),
                    end: CGPoint(x: end.x + dx, y: end.y + dy), brush: brush, text: text)
    }
}

public struct Editor {
    private enum Drag {
        case selecting(CGPoint)
        case moving(CGRect, CGPoint)
        case resizing(CGRect, Handle)
        case drawing(Mark)
        case object(Int, Mark, CGPoint)
    }

    public let desktop: Desktop
    public private(set) var selection: CGRect?
    public private(set) var tool: Tool = .select
    public private(set) var marks: [Mark] = []
    public private(set) var selectedIndex: Int?
    public var selected: Mark? { selectedIndex.map { marks[$0] } }
    private struct Change {
        let index: Int
        let before: Mark?
        let after: Mark?
    }
    private var history = [Change]()
    private var undone = [Change]()
    private var brushes: [Tool: Brush] = [.pixelate: .init(size: 14, marker: .original),
                                         .arrow: .init(size: 4, marker: .magenta),
                                         .box: .init(size: 3, marker: .yellow),
                                         .text: .init(size: 24, marker: .white)]
    private var drag: Drag?
    public var brush: Brush { selected?.brush ?? brushes[tool] ?? brushes[.arrow]! }
    public var activeTool: Tool { selected?.tool ?? tool }
    public var canUndo: Bool { !history.isEmpty }
    public var isDragging: Bool { drag != nil }
    public var isDrawing: Bool { if case .drawing = drag { return true }; return false }
    public var canRedo: Bool { !undone.isEmpty }
    public var visibleMarks: [Mark] {
        if case .drawing(let draft) = drag { return marks + [draft] }
        return marks
    }

    public init(desktop: Desktop) { self.desktop = desktop }

    public mutating func choose(_ next: Tool) {
        guard drag == nil else { return }
        selectedIndex = nil
        tool = next
    }

    public mutating func setRegion(_ rect: CGRect) {
        let area = rect.intersection(desktop.bounds)
        guard !isDragging, !area.isEmpty else { return }
        selection = area
        choose(.select)
    }

    public func object(at point: CGPoint) -> Int? {
        guard selection?.contains(point) == true else { return nil }
        // Pixel masks are drawn behind the vectors regardless of creation order.
        return marks.indices.reversed().first { marks[$0].tool != .pixelate && marks[$0].hit(point) }
            ?? marks.indices.reversed().first { (marks[$0].tool == .pixelate || marks[$0].tool == .box)
                && marks[$0].bounds.contains(point) }
    }

    public mutating func setText(_ text: String, at origin: CGPoint, size: CGSize,
                                 brush: Brush, replacing index: Int? = nil) {
        guard !isDragging, selection != nil, !text.isEmpty,
              index.map({ marks.indices.contains($0) && marks[$0].tool == .text }) ?? true else { return }
        let rect = CGRect(x: origin.x, y: origin.y - size.height, width: size.width, height: size.height)
            .keepingInside(desktop.bounds)
        let mark = Mark(tool: .text, start: CGPoint(x: rect.minX, y: rect.maxY),
                        end: CGPoint(x: rect.maxX, y: rect.minY), brush: brush, text: text)
        let i = index ?? marks.count
        change(at: i, to: mark)
        choose(.select)
        selectedIndex = i
    }

    public mutating func deleteSelected() {
        guard !isDragging, let i = selectedIndex else { return }
        selectedIndex = nil
        change(at: i, to: nil)
    }

    private mutating func change(at index: Int, to mark: Mark?) {
        let before = index < marks.count ? marks[index] : nil
        guard before != mark else { return }
        let edit = Change(index: index, before: before, after: mark)
        apply(edit, forward: true)
        history.append(edit)
        undone.removeAll()
    }

    private mutating func apply(_ edit: Change, forward: Bool) {
        let previous = forward ? edit.before : edit.after
        let value = forward ? edit.after : edit.before
        if previous == nil, let value { marks.insert(value, at: edit.index) }
        else if let value { marks[edit.index] = value }
        else { marks.remove(at: edit.index) }
    }

    public mutating func adjust(by steps: Int) {
        guard tool != .select else { return }
        let range = tool == .text ? 8...144 : tool == .pixelate ? 4...96 : 1...32
        let size = brush.size + steps * (tool == .pixelate ? 2 : 1)
        brushes[tool]?.size = max(range.lowerBound, min(range.upperBound, size))
        updateDraft()
    }

    public mutating func color(_ marker: Marker? = nil) {
        guard activeTool != .select else { return }
        let options = Marker.palette(for: activeTool)
        let index = options.firstIndex(of: brush.marker) ?? 0
        let next = marker ?? options[(index + 1) % options.count]
        if let i = selectedIndex, var mark = selected {
            guard !isDragging else { return }
            mark.brush.marker = next
            change(at: i, to: mark)
            return
        }
        brushes[tool]?.marker = next
        updateDraft()
    }

    private mutating func updateDraft() {
        guard case .drawing(var mark) = drag else { return }
        mark.brush = brush
        drag = .drawing(mark)
    }

    public func handle(at p: CGPoint) -> Handle? {
        guard let rect = selection else { return nil }
        return Handle.allCases.compactMap { handle -> (Handle, CGFloat)? in
            let q = handle.point(on: rect)
            let distance = hypot(q.x - p.x, q.y - p.y)
            return distance <= 7 ? (handle, distance) : nil
        }.min { $0.1 < $1.1 }?.0
    }

    public mutating func begin(at p: CGPoint, move: Bool = false) {
        guard drag == nil else { return }
        selectedIndex = nil
        let p = snapped(p)
        if let rect = selection, let handle = handle(at: p) {
            drag = .resizing(rect, handle)
        } else if selection != nil, !move, tool != .select {
            // Annotations live on the frozen desktop. Only rendering clips them to the crop.
            guard tool != .text else { return }
            drag = .drawing(Mark(tool: tool, start: p, end: p, brush: brush))
        } else if let rect = selection, move || rect.contains(p) {
            if !move, let i = object(at: p) {
                selectedIndex = i
                drag = .object(i, marks[i], p)
            } else { drag = .moving(rect, p) }
        } else {
            // A stray click outside should not throw away previous work.
            drag = .selecting(p)
        }
    }

    public mutating func update(to point: CGPoint, constrain: Bool = false) {
        let p = snapped(point)
        switch drag {
        case let .selecting(anchor):
            let candidate = CGRect(between: anchor, and: p)
            guard candidate.width >= 2, candidate.height >= 2 else { return }
            selection = candidate
            marks.removeAll()
            history.removeAll()
            undone.removeAll()
            tool = .select
        case let .moving(original, anchor):
            let next = original.offsetBy(dx: p.x - anchor.x, dy: p.y - anchor.y).keepingInside(desktop.bounds)
            // Redactions stay pinned to the content when the crop changes.
            if desktop.displays.contains(where: { !$0.frame.intersection(next).isEmpty }) { selection = next }
        case let .resizing(original, handle):
            let next = handle.dragging(original, to: p)
            if desktop.displays.contains(where: { !$0.frame.intersection(next).isEmpty }) { selection = next }
        case let .object(i, original, anchor):
            marks[i] = p == anchor ? original : original.moved(from: anchor, to: p, within: desktop.bounds)
        case .drawing(var mark):
            var end = p
            if constrain && tool == .arrow {
                let dx = p.x - mark.start.x, dy = p.y - mark.start.y
                let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
                end = CGPoint(x: mark.start.x + cos(angle) * hypot(dx, dy),
                              y: mark.start.y + sin(angle) * hypot(dx, dy))
            }
            mark.end = snapped(end)
            drag = .drawing(mark)
        case nil: break
        }
    }

    public mutating func finish() {
        if case .drawing(let mark) = drag {
            let b = mark.bounds
            if mark.tool == .arrow ? hypot(b.width, b.height) >= 3 : (b.width >= 2 && b.height >= 2) {
                change(at: marks.count, to: mark)
            }
        } else if case let .object(i, original, _) = drag, marks[i] != original {
            history.append(Change(index: i, before: original, after: marks[i]))
            undone.removeAll()
        }
        drag = nil
    }

    public mutating func undo() {
        guard drag == nil, let edit = history.popLast() else { return }
        selectedIndex = nil
        apply(edit, forward: false)
        undone.append(edit)
    }

    public mutating func redo() {
        guard drag == nil, let edit = undone.popLast() else { return }
        selectedIndex = nil
        apply(edit, forward: true)
        history.append(edit)
    }

    private func snapped(_ point: CGPoint) -> CGPoint {
        let rect = desktop.bounds
        return CGPoint(x: min(rect.maxX, max(point.x.rounded(), rect.minX)),
                       y: min(rect.maxY, max(point.y.rounded(), rect.minY)))
    }
}
