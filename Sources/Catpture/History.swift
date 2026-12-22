import Foundation
import Combine

enum Retention: String, CaseIterable {
    case day = "24 hours", forever = "Forever", off = "Off"
}

struct HistoryEntry: Identifiable, Equatable, Sendable {
    let url: URL
    let date: Date
    var id: URL { url }
    var kind: String { url.pathExtension.uppercased() }

    // Only manage files that Catpture created, even if a user puts other files here.
    init?(_ file: URL) {
        let parts = file.deletingPathExtension().lastPathComponent.split(separator: "_")
        guard ["png", "mp4", "gif"].contains(file.pathExtension), parts.count == 2,
              let millis = Int64(parts[0]), UUID(uuidString: String(parts[1])) != nil else { return nil }
        url = file
        date = Date(timeIntervalSince1970: Double(millis) / 1000)
    }
}

enum HistoryContent: Sendable {
    case png(Data)
    case recording(URL)
}

struct HistoryDisk: Sendable {
    let root: URL
    static let day: TimeInterval = 24 * 60 * 60

    func store(_ content: HistoryContent, at date: Date) throws -> HistoryEntry {
        var folder = root
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        let basename = "\(Int64(date.timeIntervalSince1970 * 1000))_\(UUID().uuidString)"
        let file = folder.appendingPathComponent(basename)
        let target: URL
        switch content {
        case .png(let data):
            target = file.appendingPathExtension("png")
            try data.write(to: target, options: .atomic)
        case .recording(let source):
            guard ["mp4", "gif"].contains(source.pathExtension) else { throw CocoaError(.fileReadUnsupportedScheme) }
            target = file.appendingPathExtension(source.pathExtension)
            try Files.copyFile(source, as: target)
        }
        return HistoryEntry(target)!
    }

    func scan(_ policy: Retention, now: Date = Date()) throws -> [HistoryEntry] {
        let manager = FileManager.default
        guard manager.fileExists(atPath: root.path) else { return [] }
        let urls = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        var result = [HistoryEntry]()
        for url in urls {
            guard let item = HistoryEntry(root.appendingPathComponent(url.lastPathComponent)) else { continue }
            let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard attributes.isRegularFile == true, attributes.isSymbolicLink != true else { continue }
            if policy == .off || (policy == .day && now.timeIntervalSince(item.date) >= Self.day) {
                try manager.removeItem(at: url)
            } else {
                result.append(item)
            }
        }
        return result.sorted { $0.date > $1.date }
    }
}

/// All disk operations run in order, independently of capture and clipboard delivery.
@MainActor final class HistoryStore: ObservableObject {
    @Published private(set) var entries = [HistoryEntry]()
    @Published private(set) var retention: Retention
    @Published var error: String?
    private let defaults: UserDefaults
    private let disk: HistoryDisk
    private let queue = DispatchQueue(label: "app.catpture.history", qos: .utility)
    private var expiry: Timer?
    private(set) var pending = 0

    init(root: URL? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        retention = defaults.string(forKey: "historyRetention").flatMap(Retention.init) ?? .day
        disk = HistoryDisk(root: root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Catpture/History", isDirectory: true))
    }

    func setRetention(_ value: Retention) {
        guard value != retention else { return }
        retention = value
        defaults.set(value.rawValue, forKey: "historyRetention")
        refresh()
    }

    func refresh() {
        let mode = retention
        submit({ try $0.scan(mode) }) { self.entries = $0 }
    }

    func add(_ content: HistoryContent, completion: @escaping () -> Void = {}) {
        guard retention != .off else { completion(); return }
        let date = Date()
        submit({ try $0.store(content, at: date) }, completion: completion) { item in
            if self.retention != .off { self.entries.insert(item, at: 0) }
        }
    }

    func remove(_ entry: HistoryEntry) {
        guard entries.contains(entry) else { return }
        submit({ _ in try FileManager.default.removeItem(at: entry.url) }) {
            self.entries.removeAll { $0 == entry }
        }
    }

    func clear() {
        submit({ try $0.scan(.off) }) { self.entries = $0 }
    }

    private func submit<T>(_ work: @escaping (HistoryDisk) throws -> T, completion: @escaping () -> Void = {},
                           apply: @escaping (T) -> Void) {
        pending += 1
        queue.async { [disk] in
            let result = Result { try work(disk) }
            DispatchQueue.main.async {
                self.pending -= 1
                do {
                    apply(try result.get())
                    self.scheduleExpiry()
                } catch {
                    self.error = error.localizedDescription
                }
                completion()
            }
        }
    }

    private func scheduleExpiry() {
        expiry?.invalidate()
        guard retention == .day, let oldest = entries.last else { return }
        let remaining = oldest.date.addingTimeInterval(HistoryDisk.day).timeIntervalSinceNow
        let timer = Timer(timeInterval: max(0.1, remaining), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        expiry = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
