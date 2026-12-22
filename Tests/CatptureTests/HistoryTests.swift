import AppKit
import CaptureKit
import Testing
@testable import Catpture

@Test func historyExpiresOnlyManagedCopies() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let disk = HistoryDisk(root: root)
    defer { try? FileManager.default.removeItem(at: root) }
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let old = try disk.store(.png(Data([1])), at: now.addingTimeInterval(-HistoryDisk.day))
    let newest = try disk.store(.png(Data([2])), at: now.addingTimeInterval(-HistoryDisk.day + 1))
    let userFile = root.appendingPathComponent("My own file.mp4")
    try Data([3]).write(to: userFile)
    let recording = try disk.store(.recording(userFile), at: now)
    #expect(try disk.scan(.forever, now: now) == [recording, newest, old])
    #expect(try disk.scan(.day, now: now) == [recording, newest])
    #expect(!FileManager.default.fileExists(atPath: old.url.path))
    #expect(try disk.scan(.off, now: now).isEmpty)
    #expect(try Data(contentsOf: userFile) == Data([3]))
}

@MainActor @Test func historyPersistsAndHonorsOff() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let store = HistoryStore(root: root, defaults: defaults)
    #expect(store.retention == .day)
    store.setRetention(.forever)
    await withCheckedContinuation { continuation in
        store.add(.png(Data([42]))) { continuation.resume() }
    }
    let item = try #require(store.entries.first)
    #expect(try Data(contentsOf: item.url) == Data([42]))
    let restored = HistoryStore(root: root, defaults: defaults)
    #expect(restored.retention == .forever)
    restored.refresh()
    while restored.pending > 0 { try await Task.sleep(nanoseconds: 2_000_000) }
    #expect(restored.entries == [item])
    restored.setRetention(.off)
    restored.add(.png(Data([41])))
    while restored.pending > 0 { try await Task.sleep(nanoseconds: 2_000_000) }
    #expect(restored.error == nil && restored.entries.isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    #expect(HistoryStore(root: root, defaults: defaults).retention == .off)
}

@MainActor @Test func historyWindowUsesLocalPreviews() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    let board = NSPasteboard.withUniqueName()
    defer {
        board.releaseGlobally()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let store = HistoryStore(root: root, defaults: defaults)
    let context = try #require(CGContext(data: nil, width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    for shade in [Brand.ink, Brand.mint] {
        context.setFillColor(shade.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 640, height: 360))
        context.setFillColor(NSColor.systemIndigo.cgColor)
        context.fillEllipse(in: CGRect(x: 100, y: -70, width: 440, height: 440))
        let png = try Snapshot.png(#require(context.makeImage()))
        await withCheckedContinuation { continuation in
            store.add(.png(png)) { continuation.resume() }
        }
    }
    let view = HistoryView(store: store, clipboard: MediaClipboard(board: board), settings: {}, folder: { root })
    let window = darkWindow("Capture history", view: view)
    defer { window.close() }
    try snapshot(window, "history")
    store.remove(try #require(store.entries.first))
    while store.pending > 0 { try await Task.sleep(nanoseconds: 2_000_000) }
    #expect(store.entries.count == 1)
    store.clear()
    while store.pending > 0 { try await Task.sleep(nanoseconds: 2_000_000) }
    #expect(store.entries.isEmpty)
}
