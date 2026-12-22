import AppKit
import CaptureCore
@testable import CaptureKit
import AVFoundation
import CoreImage
import Testing
@testable import Catpture

/// Offscreen AppKit integration. No capture, hotkey, clipboard or user files are involved.
@MainActor @Test func offscreenEditorAndSettings() throws {
    _ = NSApplication.shared
    let size = CGSize(width: 940, height: 610)
    let rect = CGRect(origin: .zero, size: size)
    let display = Display(id: 1, frame: rect, scale: 1)
    let c = try #require(CGContext(data: nil, width: 940, height: 610, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let colors = [Marker.blue.cgColor, Marker.purple.cgColor, Marker.pink.cgColor]
    let gradient = try #require(CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil))
    c.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 940, y: 610), options: [])
    for x in stride(from: 100, through: 800, by: 60) {
        c.setFillColor(CGColor(gray: 1, alpha: 0.26))
        c.fillEllipse(in: CGRect(x: x, y: 210, width: 180, height: 180))
    }
    let session = Overlay(Snapshot([Frame(display: display, image: c.makeImage()!)]))
    let window = try #require(session.prepareWindows().first)
    defer { session.close() }
    #expect(window.styleMask.contains(.nonactivatingPanel))
    #expect(window.animationBehavior == .none)
    let root = try #require(window.contentView)
    window.display()
    #expect(root.subviews.first?.layer?.contents as AnyObject? === session.snapshot?.frames[0].image)
    #expect(root.subviews.flatMap(\.subviews).compactMap { $0 as? ToolShelf }.isEmpty)
    try snapshot(window, "targets")
    session.begin(CGPoint(x: 100, y: 140))
    session.drag(CGPoint(x: 840, y: 510), shift: false, finished: true)
    session.perform(.tool(.text))
    session.begin(CGPoint(x: 424, y: 430))
    let field = try #require(session.caption)
    field.stringValue = "Capture notes"
    session.endCaption(commit: true)
    #expect(session.editor.selected?.text == "Capture notes")
    session.begin(CGPoint(x: 440, y: 415), clicks: 2)
    let edit = try #require(session.caption)
    edit.stringValue = "Review this area"
    session.endCaption(commit: true)
    #expect(session.editor.marks.first?.text == "Review this area")
    #expect(session.editor.marks.count == 1)
    session.perform(.tool(.pixelate))
    session.begin(CGPoint(x: 420, y: 220))
    session.drag(CGPoint(x: 640, y: 375), shift: false, finished: true)
    session.perform(.tool(.box))
    session.begin(CGPoint(x: 190, y: 260))
    session.drag(CGPoint(x: 320, y: 405), shift: false, finished: true)
    session.perform(.tool(.arrow))
    #expect(session.editor.brush.marker == .magenta)
    session.begin(CGPoint(x: 395, y: 465))
    session.drag(CGPoint(x: 304, y: 371), shift: false, finished: true)
    session.perform(.swatch)
    #expect(session.editor.marks.count == 4)
    let shelves = root.subviews.flatMap(\.subviews).compactMap { $0 as? ToolShelf }
    #expect(shelves.count == 2)
    for shelf in shelves { #expect(rect.contains(shelf.frame)) }
    try snapshot(window, "overlay")
    session.perform(.color(.cyan))
    let crop = session.editor.selection
    session.perform(.tool(.text))
    let outside = CGPoint(x: 62, y: 250)
    #expect(session.cursor(at: outside) == .iBeam)
    session.begin(outside)
    let crossing = try #require(session.caption)
    crossing.stringValue = "Across the edge"
    session.endCaption(commit: true)
    #expect(session.editor.selection == crop)
    #expect(session.editor.selected?.start == outside)
    session.begin(CGPoint(x: 130, y: 236), clicks: 2)
    #expect(session.caption?.anchor == outside)
    session.endCaption(commit: false)
    session.perform(.target(.screen))
    session.point(at: CGPoint(x: 100, y: 50))
    #expect(session.highlighted == display.frame)
    session.confirmTarget()
    #expect(session.editor.selection == display.frame)
    let front = CGRect(x: 50, y: 30, width: 410, height: 390)
    session.windowList = { [WindowTarget(frame: front, app: "Front"), WindowTarget(frame: rect, app: "Back")] }
    session.perform(.target(.window))
    session.point(at: CGPoint(x: 120, y: 100))
    #expect(session.hover?.app == "Front")
    session.point(at: CGPoint(x: 710, y: 300))
    #expect(session.hover?.app == "Back")
    session.begin(CGPoint(x: 120, y: 100))
    #expect(session.editor.selection == front)
    #expect(WindowTarget.appKitRect(CGRect(x: -99, y: -70, width: 50, height: 200), primaryTop: 900)
            == CGRect(x: -99, y: 770, width: 50, height: 200))
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let preferences = Preferences(registerShortcut: false, defaults: defaults)
    let settings = darkWindow("Settings", view: SettingsView(prefs: preferences, capture: {}, access: {}))
    let view = try #require(settings.contentView)
    #expect(view.fittingSize.width >= 500)
    try snapshot(settings, "settings")
}

@MainActor func snapshot(_ window: NSWindow, _ name: String) throws {
    guard let path = ProcessInfo.processInfo.environment["CATPTURE_PREVIEWS"] else { return }
    let dir = URL(fileURLWithPath: path, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let view = try #require(window.contentView)
    view.layoutSubtreeIfNeeded()
    window.display()
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    let data = try #require(rep.representation(using: .png, properties: [:]))
    try data.write(to: dir.appendingPathComponent(name + ".png"))
}

@MainActor @Test func staticMovieAndReview() async throws {
    _ = NSApplication.shared
    let url = try Files.temporaryMovie()
    let pixels = Pixels(640, 360)
    let writer = try MovieWriter(url: url, pixels: pixels, bitrate: 500_000, realtime: true)
    var frame: CVPixelBuffer?
    let pool = try #require(writer.adaptor.pixelBufferPool)
    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &frame)
    let buffer = try #require(frame)
    writer.context.render(CIImage(color: .blue).cropped(to: CGRect(origin: .zero, size: pixels.size)), to: buffer)
    while !writer.input.isReadyForMoreMediaData {
        if let error = writer.writer.error { throw error }
        try await Task.sleep(nanoseconds: 2_000_000)
    }
    try writer.append(buffer, at: .zero)
    let _: URL = try await withCheckedThrowingContinuation { continuation in
        writer.finish(at: CMTime(value: 5, timescale: 1)) { continuation.resume(with: $0) }
    }
    let info = try await MovieInfo.read(url)
    #expect(abs(info.seconds - 5) < 0.02)
    let model = Review(source: url, info: info, format: .gif)
    let review = darkWindow("Review recording", view: ReviewView(model: model, close: {}))
    try snapshot(review, "review")
    let board = NSPasteboard.withUniqueName()
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer {
        board.releaseGlobally()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
    let clipboard = MediaClipboard(board: board, folder: folder)
    var copied: URL?
    model.onCopy = { copied = $0 }
    model.copy()
    #expect(copied == nil)
    model.saveOrPrepare()
    while model.progress != nil { try await Task.sleep(nanoseconds: 2_000_000) }
    #expect(model.error == nil)
    model.copy()
    let gif = try #require(copied)
    let gifBytes = try Data(contentsOf: gif)
    try await clipboard.copy(gif, defaults: defaults)
    try snapshot(review, "gif")
    model.changeFormat(.mp4)
    #expect(!FileManager.default.fileExists(atPath: gif.path))
    #expect(board.data(forType: .init("com.compuserve.gif")) == gifBytes)
    let gifPath = try #require(board.string(forType: .fileURL).flatMap(URL.init(string:)))
    #expect(try Data(contentsOf: gifPath) == gifBytes)
    #expect(model.ready == url)
    model.copy()
    #expect(copied == url)
    let mp4Bytes = try Data(contentsOf: url)
    try await clipboard.copy(url, defaults: defaults)
    #expect(!FileManager.default.fileExists(atPath: gifPath.path))
    model.resize(pixels.fitting(width: 320))
    #expect(model.ready == nil)
    #expect(model.quality == .high)
    model.discard()
    #expect(!FileManager.default.fileExists(atPath: url.path))
    #expect(board.data(forType: .init("public.mpeg-4")) == mp4Bytes)
    let mp4Path = try #require(board.string(forType: .fileURL).flatMap(URL.init(string:)))
    #expect(try Data(contentsOf: mp4Path) == mp4Bytes)
    clipboard.discardIfReplaced()
    #expect(FileManager.default.fileExists(atPath: mp4Path.path))
    board.clearContents()
    clipboard.discardIfReplaced()
    #expect(!FileManager.default.fileExists(atPath: mp4Path.path))
}
