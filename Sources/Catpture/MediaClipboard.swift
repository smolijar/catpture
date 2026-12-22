import AppKit
import CaptureKit
import UniformTypeIdentifiers

/// A paste destination can request the encoded media or paste it as a file.
/// The clipboard file has a lifetime independent of both Review and History.
@MainActor final class MediaClipboard {
    private let board: NSPasteboard
    private let folder: URL
    private var current: Owner?
    private var generation: Int?

    init(board: NSPasteboard = .general, folder: URL? = nil) {
        self.board = board
        self.folder = folder ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("Catpture-Clipboard", isDirectory: true)
    }

    /// The pasteboard retains its file URL across app restarts. Keep that file
    /// until the clipboard changes, without reading other apps' clipboard data.
    func cleanUp(defaults: UserDefaults = .standard) {
        let count = board.changeCount
        let live = defaults.integer(forKey: "mediaClipboardGeneration") == count
            ? defaults.string(forKey: "mediaClipboardFile") : nil
        let manager = FileManager.default
        let files = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
        for file in files where file.lastPathComponent.hasPrefix("Catpture ") {
            guard ["mp4", "gif"].contains(file.pathExtension),
                  (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            if file.lastPathComponent == live {
                current = Owner(url: file, type: Self.type(for: file.pathExtension))
                generation = count
            } else {
                try? manager.removeItem(at: file)
            }
        }
    }

    // AppKit can stop sending owner callbacks once every type has been read.
    // Check on app activity as well, without polling or reading the clipboard.
    func discardIfReplaced() {
        guard let generation, board.changeCount != generation else { return }
        if let current { try? FileManager.default.removeItem(at: current.url) }
        self.generation = nil
        current = nil
    }

    private static func type(for ext: String) -> NSPasteboard.PasteboardType {
        NSPasteboard.PasteboardType((ext == "gif" ? UTType.gif : UTType.mpeg4Movie).identifier)
    }

    func copy(_ source: URL, defaults: UserDefaults = .standard) async throws {
        let count = board.changeCount
        let ext = source.pathExtension.lowercased()
        guard ["gif", "mp4"].contains(ext) else { throw CaptureError("Unsupported recording format.") }
        let type = Self.type(for: ext)
        let file = folder.appendingPathComponent(Files.name(ext))
        try await Task.detached(priority: .userInitiated) { [folder] in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try FileManager.default.copyItem(at: source, to: file)
        }.value
        guard board.changeCount == count, !Task.isCancelled else {
            try? FileManager.default.removeItem(at: file)
            throw CaptureError("Clipboard changed. Try copying again.")
        }
        let owner = Owner(url: file, type: type)
        let generation = board.declareTypes([.fileURL, type], owner: owner)
        guard board.setString(file.absoluteString, forType: .fileURL) else {
            try? FileManager.default.removeItem(at: file)
            throw CaptureError("Clipboard unavailable.")
        }
        discardIfReplaced()
        current = owner
        self.generation = generation
        defaults.set(generation, forKey: "mediaClipboardGeneration")
        defaults.set(file.lastPathComponent, forKey: "mediaClipboardFile")
    }

    private final class Owner: NSObject, NSPasteboardTypeOwner {
        let url: URL
        let type: NSPasteboard.PasteboardType
        init(url: URL, type: NSPasteboard.PasteboardType) {
            self.url = url
            self.type = type
        }

        func pasteboard(_ sender: NSPasteboard, provideDataForType requested: NSPasteboard.PasteboardType) {
            guard requested == type, let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) else { return }
            sender.setData(bytes, forType: type)
        }

        func pasteboardChangedOwner(_ sender: NSPasteboard) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
