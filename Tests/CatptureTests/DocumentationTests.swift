import AVKit
import CaptureCore
@testable import CaptureKit
import CoreImage
import Testing
@testable import Catpture

// An original test scene keeps the README previews independent of the user's desktop.
private func landscape(night: Bool) throws -> CGImage {
    let c = try Drawing.bitmap(Pixels(960, 420))
    func color(_ rgb: Int) -> CGColor {
        CGColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
    let sky = night ? [0x68E6CF, 0x4263BE, 0x131845] : [0xFFCE8D, 0xFF808D, 0x67409C]
    let gradient = try #require(CGGradient(colorsSpace: nil, colors: sky.map(color) as CFArray, locations: nil))
    c.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 120), end: CGPoint(x: 0, y: 420),
                         options: [.drawsBeforeStartLocation])
    c.setFillColor(color(night ? 0xBEFFF3 : 0xFFF2C3))
    c.fillEllipse(in: CGRect(x: night ? 240 : 570, y: 175, width: 134, height: 134))
    for i in 1...88 {
        let d = 1 + (i % 3)
        c.fillEllipse(in: CGRect(x: i * 271 % 960, y: 214 + (i * i * 17 % 202), width: d, height: d))
    }
    let mountains = night ? [0x4182A9, 0x294787, 0x172459, 0x0B1335] : [0xCC6282, 0x913F73, 0x512C61, 0x211C43]
    for (layer, shade) in mountains.enumerated() {
        c.move(to: .zero)
        for x in stride(from: 0, through: 960, by: 4) {
            let t = Double(x) / 85 + Double(layer * 3)
            let h = 183 - Double(layer * 44) + 60 * cos(t * 0.62) + 20 * sin(t * 1.7)
            let ridge = 8 * sin(5 * t) + 3 * sin(20 * t) + 2 * cos(61 * t)
            c.addLine(to: CGPoint(x: Double(x), y: max(14, h + ridge)))
        }
        c.addLine(to: CGPoint(x: 960, y: 0))
        c.setFillColor(color(shade))
        c.fillPath()
    }
    return try #require(c.makeImage())
}

@MainActor private func playerView(in view: NSView) -> AVPlayerView? {
    if let player = view as? AVPlayerView { return player }
    for child in view.subviews {
        if let match = playerView(in: child) { return match }
    }
    return nil
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["CATPTURE_PREVIEWS"] != nil))
func documentationWindows() async throws {
    _ = NSApplication.shared
    let url = try Files.temporaryMovie()
    defer { Files.removeTemporaryMovie(url) }
    let sunset = try landscape(night: false)
    let info = try await testRecording(at: url, image: CIImage(cgImage: sunset))
    let review = Review(source: url, info: info, format: .mp4)
    review.player.volume = 0
    review.changeQuality(.balanced)
    review.resize(info.pixels.fitting(width: 720))
    let window = darkWindow("Review recording", view: ReviewView(model: review, close: {}))
    defer { window.close(); review.discard() }
    let content = try #require(window.contentView)
    content.layoutSubtreeIfNeeded()
    window.display()
    // AVPlayerLayer doesn't render into offscreen bitmaps. Draw the decoded frame
    // through the player's content view for the offscreen test only.
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    let decoded = try await generator.image(at: .zero).image
    let player = try #require(playerView(in: content))
    let still = NSImageView(frame: player.bounds)
    still.imageScaling = .scaleProportionallyUpOrDown
    still.image = NSImage(cgImage: decoded, size: .zero)
    player.addSubview(still)
    try snapshot(window, "mp4-review")
    still.removeFromSuperview()
    review.changeFormat(.gif)
    review.resize(info.pixels.fitting(width: 640))
    review.saveOrPrepare()
    while review.progress != nil { try await Task.sleep(nanoseconds: 5_000_000) }
    let gif = try #require(review.ready)
    try await Task.sleep(nanoseconds: 100_000_000)
    try snapshot(window, "gif-review")

    let root = url.deletingLastPathComponent().appendingPathComponent("Examples")
    let disk = HistoryDisk(root: root)
    let now = Date()
    let contentItems: [HistoryContent] = [
        .png(try Snapshot.png(landscape(night: true))), .recording(gif),
        .recording(url), .png(try Snapshot.png(sunset))
    ]
    for (index, item) in contentItems.enumerated() {
        _ = try disk.store(item, at: now.addingTimeInterval(-Double(index * 450)))
    }
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = HistoryStore(root: root, defaults: defaults)
    store.refresh()
    while store.pending > 0 { try await Task.sleep(nanoseconds: 5_000_000) }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let history = HistoryView(store: store, clipboard: MediaClipboard(board: board), settings: {}, folder: { root })
    let gallery = darkWindow("Capture history", view: history)
    defer { gallery.close() }
    gallery.display()
    try await Task.sleep(nanoseconds: 300_000_000)
    try snapshot(gallery, "capture-history")
}
