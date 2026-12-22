import AVKit
import CaptureKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct HistorySettings: View {
    @ObservedObject var store: HistoryStore
    @State private var confirm: Retention?

    var body: some View {
        Picker("Keep captures", selection: Binding(get: { store.retention }, set: { mode in
            if (mode == .off && (!store.entries.isEmpty || store.pending > 0)) ||
                (mode == .day && store.entries.contains { $0.date.timeIntervalSinceNow <= -HistoryDisk.day }) {
                confirm = mode
            } else { store.setRetention(mode) }
        })) {
            ForEach(Retention.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented).labelsHidden().frame(width: 232)
            .alert(confirm == .off ? "Turn off history and clear it?" : "Remove captures older than 24 hours?",
                   isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                   presenting: confirm) { value in
                Button("Cancel", role: .cancel) {}
                Button(value == .off ? "Clear and Turn Off" : "Remove Older Captures", role: .destructive) {
                    store.setRetention(value)
                }
            } message: { _ in Text("Files you saved separately will stay where they are.") }
    }
}

private struct HistoryThumbnail: View {
    let entry: HistoryEntry
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
            if let image { Image(nsImage: image).resizable().scaledToFit() }
            else { Image(systemName: entry.kind == "MP4" ? "video" : "photo").foregroundStyle(Brand.muted) }
        }.frame(width: 64, height: 46).clipShape(RoundedRectangle(cornerRadius: 6))
            .task(id: entry.id) {
                guard let frame = await thumbnail(entry.url), !Task.isCancelled else { return }
                image = NSImage(cgImage: frame, size: .zero)
            }
    }

    nonisolated private func thumbnail(_ url: URL) async -> CGImage? {
        if url.pathExtension == "mp4" {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.maximumSize = CGSize(width: 144, height: 144)
            return try? await generator.image(at: .zero).image
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 144
        ] as CFDictionary)
    }
}

private struct HistoryMovie: View {
    let url: URL
    @State private var player: AVPlayer?
    var body: some View {
        VideoPlayer(player: player)
            .onAppear { player = AVPlayer(url: url) }
            .onDisappear { player?.pause(); player = nil }
    }
}

struct HistoryView: View {
    @ObservedObject var store: HistoryStore
    let clipboard: MediaClipboard
    let settings: () -> Void
    let folder: () -> URL
    @State private var selection: URL?
    @State private var clear = false
    @State private var working = false
    @State private var copied: URL?
    private var selected: HistoryEntry? { store.entries.first { $0.id == selection } ?? store.entries.first }

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 10) {
                Image(nsImage: Brand.logo(size: 28))
                Text("Capture history").font(.system(size: 18, weight: .semibold))
                Spacer()
                Button(action: settings) {
                    Label(store.retention.rawValue, systemImage: "clock")
                }.buttonStyle(.plain).foregroundStyle(Brand.accent).help("Change history settings")
                if !store.entries.isEmpty {
                    Button("Clear All…") { clear = true }.disabled(working)
                }
            }
            if let entry = selected {
                HStack(spacing: 14) {
                    ScrollView {
                        LazyVStack(spacing: 5) {
                            ForEach(store.entries) { item in
                                Button { selection = item.id; copied = nil } label: {
                                    HStack(spacing: 10) {
                                        HistoryThumbnail(entry: item)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(item.kind).fontWeight(.semibold)
                                            Text(item.date.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                                                .font(.caption).foregroundStyle(Brand.muted)
                                        }
                                        Spacer()
                                    }.padding(8)
                                        .background(entry == item ? Brand.accent.opacity(0.14) : Color.white.opacity(0.04),
                                                    in: RoundedRectangle(cornerRadius: 10))
                                }.buttonStyle(.plain)
                            }
                        }
                    }.frame(width: 205)
                    VStack(spacing: 13) {
                        ZStack {
                            Color.black.opacity(0.5)
                            if entry.kind == "MP4" { HistoryMovie(url: entry.url) }
                            else { AnimatedImage(url: entry.url) }
                        }.id(entry.id).clipShape(RoundedRectangle(cornerRadius: 12))
                        HStack(spacing: 12) {
                            Button { store.remove(entry) } label: { Image(systemName: "trash") }
                                .help("Remove from history").buttonStyle(.plain)
                            Spacer()
                            Button("Save As…") { save(entry) }
                            Button(copied == entry.id ? "Copied" : "Copy") { copy(entry) }
                                .buttonStyle(PrimaryAction())
                        }.disabled(working)
                    }
                }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 36)).foregroundStyle(Brand.muted)
                    Text(store.retention == .off ? "History is off" : "No captures yet").font(.headline)
                    if store.retention == .off {
                        Button("Change in Settings", action: settings)
                    } else {
                        Text("Copied and saved captures appear here.").foregroundStyle(Brand.muted)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
            }
            if let error = store.error {
                HStack {
                    Text(error).font(.caption).foregroundStyle(.orange).lineLimit(2)
                    Button("Dismiss") { store.error = nil }
                }
            }
        }
        .font(.system(size: 13)).padding(.horizontal, 22).padding(.top, 40).padding(.bottom, 20)
        .frame(width: 750, height: 466)
        .background(Brand.background.ignoresSafeArea()).tint(Brand.accent)
        .alert("Clear all capture history?", isPresented: $clear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear History", role: .destructive) { store.clear() }
        } message: { Text("Files you saved separately will stay where they are.") }
    }

    private func copy(_ entry: HistoryEntry) {
        working = true
        Task {
            defer { working = false }
            do {
                if entry.kind == "PNG" {
                    let board = NSPasteboard.general
                    let count = board.changeCount
                    let data = try await Task.detached { try Data(contentsOf: entry.url) }.value
                    guard count == board.changeCount else { return }
                    board.clearContents()
                    guard board.setData(data, forType: .png) else { throw CaptureError("Clipboard unavailable.") }
                    clipboard.discardIfReplaced()
                } else { try await clipboard.copy(entry.url) }
                copied = entry.id
            } catch { store.error = error.localizedDescription }
        }
    }

    private func save(_ entry: HistoryEntry) {
        guard let url = Files.choose(folder: folder(), type: UTType(filenameExtension: entry.url.pathExtension) ?? .data)
        else { return }
        working = true
        Task {
            defer { working = false }
            do { try await Task.detached { try Files.copyFile(entry.url, as: url) }.value }
            catch { store.error = error.localizedDescription }
        }
    }
}
