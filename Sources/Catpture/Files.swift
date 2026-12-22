import AppKit
import CaptureKit
import UniformTypeIdentifiers

enum Files {
    static func name(_ ext: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss.SSS"
        return "Catpture \(formatter.string(from: Date())).\(ext)"
    }

    static func temporaryMovie() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Catpture-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        return dir.appendingPathComponent("source.mp4")
    }

    static func removeTemporaryMovie(_ source: URL) {
        let folder = source.deletingLastPathComponent()
        guard folder.lastPathComponent.hasPrefix("Catpture-"),
              folder.deletingLastPathComponent().standardizedFileURL.path ==
                FileManager.default.temporaryDirectory.standardizedFileURL.path else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    @MainActor static func choose(folder: URL, type: UTType) -> URL? {
        let picker = NSSavePanel()
        picker.allowedContentTypes = [type]
        picker.canCreateDirectories = true
        picker.nameFieldStringValue = name(type.preferredFilenameExtension ?? "png")
        if (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil {
            picker.directoryURL = folder
        }
        NSApp.activate(ignoringOtherApps: true)
        return picker.runModal() == .OK ? picker.url : nil
    }

    static func quickSave(_ data: Data, folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(name("png")), options: .withoutOverwriting)
    }

    static func copyFile(_ source: URL, as target: URL) throws {
        let manager = FileManager.default
        let temporary = target.deletingLastPathComponent().appendingPathComponent(".catpture-" + UUID().uuidString)
        defer { try? manager.removeItem(at: temporary) }
        try manager.copyItem(at: source, to: temporary)
        if manager.fileExists(atPath: target.path) {
            _ = try manager.replaceItemAt(target, withItemAt: temporary)
        } else {
            try manager.moveItem(at: temporary, to: target)
        }
    }
}
