import AppKit
import CaptureCore
import CaptureKit
import Testing
@testable import Catpture

@MainActor private func sampleOverlay() throws -> Overlay {
    let bounds = CGRect(x: 0, y: 0, width: 180, height: 140)
    let display = Display(id: 1, frame: bounds, scale: 1)
    let c = try #require(CGContext(data: nil, width: 180, height: 140, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    c.setFillColor(Marker.purple.cgColor)
    c.fill(bounds)
    c.setFillColor(Marker.yellow.cgColor)
    c.fill(CGRect(x: 0, y: 0, width: 73, height: 140))
    let snapshot = Snapshot([Frame(display: display, image: try #require(c.makeImage()))])
    let session = Overlay(snapshot)
    session.begin(CGPoint(x: 10, y: 10))
    session.drag(CGPoint(x: 150, y: 110), shift: false, finished: true)
    return session
}

@MainActor @Test func preparedImageTracksEditsAndCrop() async throws {
    let session = try sampleOverlay()
    let first = try #require(session.preparePNG())
    let original = try await first.data()
    session.perform(.tool(.pixelate))
    #expect(session.preparePNG() === first)
    session.begin(CGPoint(x: 36, y: 35))
    session.drag(CGPoint(x: 127, y: 85), shift: false)
    #expect(session.preparePNG() == nil)
    session.drag(CGPoint(x: 127, y: 85), shift: false, finished: true)
    let masked = try #require(session.preparePNG())
    let redacted = try await masked.data()
    #expect(redacted != original)
    session.perform(.undo)
    let undone = try #require(session.preparePNG())
    #expect(try await undone.data() == original)
    session.perform(.redo)
    let redone = try #require(session.preparePNG())
    #expect(try await redone.data() == redacted)
    session.perform(.tool(.select))
    session.begin(CGPoint(x: 50, y: 50))
    session.drag(CGPoint(x: 63, y: 50), shift: false, finished: true)
    let moved = try #require(session.preparePNG())
    #expect(try await moved.data() != redacted)

    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let expected = try await moved.data()
    session.close()
    var ready = false
    moved.copy(to: board) { ready = (try? $0.get()) == true }
    #expect(ready)
    #expect(board.data(forType: .png) == expected)
}

@MainActor @Test func dragCanStartBeforePixelsArrive() async throws {
    let reference = try sampleOverlay()
    let snapshot = try #require(reference.snapshot)
    let early = Overlay(desktop: snapshot.desktop)
    let window = try #require(early.prepareWindows().first)
    defer { early.close() }
    early.begin(CGPoint(x: 10, y: 10))
    early.drag(CGPoint(x: 150, y: 110), shift: false, finished: true)
    #expect(early.editor.selection == reference.editor.selection)
    #expect(early.preparePNG() == nil)
    var actions = [Command]()
    early.onAction = { actions.append($0) }
    early.perform(.copy)
    #expect(actions.isEmpty)
    early.freeze(snapshot)
    #expect(actions == [.copy])
    #expect(window.contentView?.subviews.first?.layer?.contents as AnyObject? === snapshot.frames[0].image)
    let png = try #require(early.preparePNG())
    let expected = try #require(reference.preparePNG())
    #expect(try await png.data() == expected.data())
}

@MainActor @Test func immediatePasteAndReplacement() async throws {
    let session = try sampleOverlay()
    let image = try #require(session.preparePNG())
    let data = try await image.data()
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    for replace in [false, true] {
        let gate = DispatchSemaphore(value: 0)
        let png = PreparedPNG {
            guard gate.wait(timeout: .now() + 3) == .success else { throw CaptureError("Encoder timed out") }
            return data
        }
        let delivered: Bool = try await withCheckedThrowingContinuation { continuation in
            png.copy(to: board) { continuation.resume(with: $0) }
            #expect(board.types?.contains(.png) == true)
            if replace {
                board.clearContents()
                board.setString("Newer copy", forType: .string)
            }
            gate.signal()
            if !replace { #expect(board.data(forType: .png) == data) }
        }
        #expect(delivered == !replace)
        if replace {
            #expect(board.string(forType: .string) == "Newer copy")
        } else {
            #expect(board.data(forType: .png) == data)
        }
    }
}
