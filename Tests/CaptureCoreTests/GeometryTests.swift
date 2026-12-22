import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Testing
@testable import CaptureCore

@Test func mixedScaleSeam() {
    let a = Display(id: 1, frame: CGRect(x: -1600, y: 120, width: 1600, height: 900), scale: 1)
    let b = Display(id: 2, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2)
    let desktop = Desktop([a, b])
    let rect = CGRect(x: -101, y: 140, width: 500, height: 240)
    let slices = desktop.slices(in: rect, output: CGSize(width: 746, height: 358))
    #expect(desktop.scale(in: rect) == 2)
    #expect(desktop.host(for: rect) == b)
    #expect(slices[0].source == CGRect(x: 1499, y: 640, width: 101, height: 240))
    #expect(slices[1].source.minY == 520)
    #expect(slices[0].destination.maxX == slices[1].destination.minX)
    #expect(slices[1].destination.maxX == 746)
}

private let screen = Display(id: 5, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2)

@Test func toolbarAvoidsScreenEdges() {
    let size = CGSize(width: 440, height: 52)
    let top = CGRect(x: 0, y: 600, width: 180, height: 290)
    let bottom = CGRect(x: 1200, y: 0, width: 850, height: 210)
    #expect(top.floatingBar(size: size, in: screen.frame).maxY < top.minY)
    let above = bottom.floatingBar(size: size, in: screen.frame)
    #expect(above.minY > bottom.maxY)
    #expect(above.maxX < screen.frame.maxX)
    #expect(screen.frame.contains(screen.frame.floatingBar(size: size, in: screen.frame)))
}

@Test func reverseDragResizeAndMove() {
    var editor = Editor(desktop: Desktop([screen]))
    editor.begin(at: CGPoint(x: 420, y: 500))
    editor.update(to: CGPoint(x: 20, y: 50))
    editor.finish()
    #expect(editor.selection == CGRect(x: 20, y: 50, width: 400, height: 450))
    editor.begin(at: CGPoint(x: 20, y: 50))
    editor.update(to: CGPoint(x: 30, y: 80))
    editor.finish()
    editor.begin(at: CGPoint(x: 100, y: 300))
    editor.update(to: CGPoint(x: 1500, y: 900))
    editor.finish()
    #expect(editor.selection == CGRect(x: 1050, y: 480, width: 390, height: 420))
}

@Test func markerEditsAndHistory() {
    var editor = Editor(desktop: Desktop([screen]))
    editor.begin(at: .zero)
    editor.update(to: CGPoint(x: 500, y: 500))
    editor.finish()
    editor.choose(.pixelate)
    editor.begin(at: CGPoint(x: 32, y: 50))
    editor.adjust(by: 3)
    editor.color()
    editor.update(to: CGPoint(x: 800, y: 540))
    #expect(editor.visibleMarks.first?.brush.size == 20)
    editor.finish()
    #expect(editor.marks.first?.brush.marker == .red)
    #expect(editor.marks.first?.end == CGPoint(x: 800, y: 540))
    editor.undo()
    #expect(editor.marks.isEmpty && editor.canRedo)
    editor.redo()
    #expect(editor.marks.count == 1)
    editor.choose(.arrow)
    editor.adjust(by: -100)
    #expect(editor.brush.size == 1)
    editor.choose(.pixelate)
    #expect(editor.brush.size == 20)
}

@Test func drawingAcrossTheCropPreservesCoordinatesAndUndo() throws {
    let left = Display(id: 7, frame: CGRect(x: -600, y: 0, width: 600, height: 900), scale: 1)
    let area = CGRect(x: 100, y: 100, width: 300, height: 200)
    var editor = Editor(desktop: Desktop([left, screen]))
    editor.setRegion(area)
    #expect(editor.brush.marker == .magenta)
    let start = CGPoint(x: -50, y: 140)
    let end = CGPoint(x: 520, y: 250)
    for tool in [Tool.arrow, .box, .pixelate] {
        let before = editor.marks
        editor.choose(tool)
        editor.begin(at: start)
        editor.update(to: end)
        #expect(editor.isDrawing && editor.visibleMarks.last?.end == end)
        editor.finish()
        #expect(editor.selection == area)
        let mark = try #require(editor.marks.last)
        #expect(mark.start == start && mark.end == end)
        editor.undo()
        #expect(editor.marks == before)
        editor.redo()
        #expect(editor.marks == before + [mark])
    }

    // Grips still resize while a drawing tool is active.
    let marks = editor.marks
    editor.begin(at: CGPoint(x: 400, y: 200))
    editor.update(to: CGPoint(x: 600, y: 200))
    editor.finish()
    #expect(editor.selection?.maxX == 600)
    #expect(editor.marks == marks)
    editor.choose(.select)
    editor.begin(at: CGPoint(x: 760, y: 340))
    editor.update(to: CGPoint(x: 940, y: 430))
    editor.finish()
    #expect(editor.marks.isEmpty && !editor.canUndo)
}

@Test func clippedArrowMovesWithoutJumpingBackInside() throws {
    var editor = Editor(desktop: Desktop([screen]))
    let crop = CGRect(x: 200, y: 120, width: 300, height: 200)
    editor.setRegion(crop)
    editor.choose(.arrow)
    editor.begin(at: CGPoint(x: 120, y: 210))
    editor.update(to: CGPoint(x: 580, y: 212), constrain: true)
    editor.finish()
    let original = try #require(editor.marks.first)
    #expect(original.end == CGPoint(x: 580, y: 210))
    editor.choose(.select)
    #expect(editor.object(at: original.start) == nil)
    editor.begin(at: CGPoint(x: 300, y: 210))
    editor.update(to: CGPoint(x: 310, y: 215))
    editor.finish()
    #expect(editor.selection == crop)
    #expect(editor.selected?.start == CGPoint(x: 130, y: 215))
    #expect(editor.selected?.end == CGPoint(x: 590, y: 215))
    editor.undo()
    #expect(editor.marks == [original])
}

@Test func mediaSizingAndTimeLimit() {
    #expect(RecordingLimit.seconds(RecordingLimit.defaultMinutes) == 300)
    #expect(RecordingLimit.seconds(15) == 900)
    #expect(RecordingLimit.seconds(-1) == 60)
    #expect(Pixels(8000, 4000).fitting() == Pixels(4096, 2048))
    #expect(Pixels(1920, 1080).fitting(width: 720) == Pixels(720, 404))
    #expect(Pixels(301, 55).fitting() == Pixels(300, 54))
}

@Test func verticallyStackedScreensAndGap() {
    let lower = Display(id: 1, frame: CGRect(x: 0, y: -1080, width: 1920, height: 1080), scale: 1)
    let upper = Display(id: 2, frame: CGRect(x: -200, y: 0, width: 1600, height: 900), scale: 2)
    let desktop = Desktop([lower, upper])
    let rect = CGRect(x: -40, y: -90, width: 160, height: 240)
    let parts = desktop.slices(in: rect, output: CGSize(width: 320, height: 480))
    #expect(parts[0].source == CGRect(x: 0, y: 0, width: 120, height: 90))
    #expect(parts[0].destination == CGRect(x: 80, y: 0, width: 240, height: 180))
    #expect(parts[1].source == CGRect(x: 160, y: 750, width: 160, height: 150))
    #expect(parts[1].destination == CGRect(x: 0, y: 180, width: 320, height: 300))
    #expect(desktop.scale(in: lower.frame) == 1)
}

@Test func independentBrushSettingsAndCrop() {
    var editor = Editor(desktop: Desktop([screen]))
    editor.begin(at: CGPoint(x: 50, y: 50))
    editor.update(to: CGPoint(x: 800, y: 700))
    editor.finish()
    editor.choose(.box)
    editor.adjust(by: 3)
    editor.color(.black)
    editor.begin(at: CGPoint(x: 130, y: 210))
    editor.update(to: CGPoint(x: 230, y: 320))
    editor.finish()
    let mark = editor.marks.first
    #expect(mark?.brush == Brush(size: 6, marker: .black))
    editor.color()
    #expect(editor.brush.marker == .red)
    editor.choose(.arrow)
    #expect(editor.brush.size == 4)
    editor.begin(at: CGPoint(x: 260, y: 370), move: true)
    editor.update(to: CGPoint(x: 300, y: 400))
    editor.finish()
    #expect(editor.selection?.origin == CGPoint(x: 90, y: 80))
    #expect(editor.marks.first == mark)
}

@Test func moveObjectsIndependentlyAndUndo() throws {
    let area = CGRect(x: 0, y: 0, width: 600, height: 480)
    for tool in [Tool.arrow, .box, .pixelate] {
        var editor = Editor(desktop: Desktop([screen]))
        editor.setRegion(area)
        editor.choose(tool)
        editor.begin(at: CGPoint(x: 100, y: 100))
        editor.update(to: CGPoint(x: 200, y: 200))
        editor.finish()
        let original = try #require(editor.marks.first)
        editor.choose(.select)
        let anchor = tool == .box ? CGPoint(x: 100, y: 150) : CGPoint(x: 150, y: 150)
        editor.begin(at: anchor)
        editor.update(to: CGPoint(x: anchor.x + 30, y: anchor.y - 20))
        editor.finish()
        #expect(editor.selection == area)
        #expect(editor.selected?.start == CGPoint(x: 130, y: 80))
        #expect(editor.selected?.end == CGPoint(x: 230, y: 180))
        editor.color(.cyan)
        #expect(editor.selected?.brush.marker == .cyan)
        editor.deleteSelected()
        #expect(editor.marks.isEmpty && editor.canUndo)
        editor.undo()
        editor.undo()
        editor.undo()
        #expect(editor.marks == [original])
        editor.redo()
        #expect(editor.marks.first?.start == CGPoint(x: 130, y: 80))
        editor.undo()
        editor.choose(.text)
        editor.setText("Label", at: CGPoint(x: 145, y: 165), size: CGSize(width: 60, height: 30),
                       brush: editor.brush)
        #expect(editor.object(at: CGPoint(x: 150, y: 150)) == 1)
        #expect(!editor.canRedo)
    }
}

@Test func textCanBeMovedAndEdited() throws {
    var editor = Editor(desktop: Desktop([screen]))
    editor.setRegion(screen.frame)
    editor.choose(.text)
    editor.adjust(by: 4)
    editor.setText("One", at: CGPoint(x: 100, y: 220), size: CGSize(width: 80, height: 32), brush: editor.brush)
    #expect(editor.selected?.brush.size == 28)
    editor.begin(at: CGPoint(x: 120, y: 200))
    editor.update(to: CGPoint(x: 150, y: 250))
    editor.finish()
    let moved = try #require(editor.selected)
    editor.setText("Two", at: moved.start, size: moved.bounds.size, brush: moved.brush, replacing: 0)
    #expect(editor.marks.count == 1)
    #expect(editor.marks[0].start == CGPoint(x: 130, y: 270))
    #expect(editor.marks[0].text == "Two")
    editor.undo()
    #expect(editor.marks[0] == moved)
    editor.redo()
    #expect(editor.marks[0].text == "Two")
}
