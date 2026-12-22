import AVKit
import CaptureCore
import CaptureKit
import SwiftUI
import UniformTypeIdentifiers

extension Int {
    var clockText: String { String(format: "%02d:%02d", self / 60, self % 60) }
    var fileSize: String { ByteCountFormatter.string(fromByteCount: Int64(self), countStyle: .file) }
}

@MainActor final class Review: ObservableObject {
    let source: URL
    let info: MovieInfo
    let player: AVPlayer
    @Published private(set) var format: Format
    @Published private(set) var output: Pixels
    @Published private(set) var quality: Quality?
    @Published private(set) var includeAudio: Bool
    @Published private(set) var prepared: URL?
    @Published private(set) var progress: Double?
    @Published var error: String?
    var onSave: (URL, Format) -> Void = { _, _ in }
    var onCopy: (URL) -> Void = { _ in }
    private var task: Task<Void, Never>?

    init(source: URL, info: MovieInfo, format: Format) {
        self.source = source
        self.info = info
        self.format = format
        output = format == .gif ? info.pixels.fitting(width: 960, height: 960) : info.pixels
        quality = format == .gif ? .balanced : nil
        includeAudio = info.hasAudio
        player = AVPlayer(url: source)
        player.actionAtItemEnd = .pause
        player.isMuted = format == .gif || !includeAudio
    }

    var ready: URL? {
        // A muted preview must never copy the original file with its soundtrack.
        format == .mp4 && quality == nil && includeAudio == info.hasAudio ? source : prepared
    }

    func changeAudio(_ enabled: Bool) {
        guard format == .mp4, info.hasAudio, includeAudio != enabled else { return }
        player.pause()
        reset()
        includeAudio = enabled
        player.isMuted = !enabled
    }

    var sizeLabel: String {
        if let file = ready, let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize {
            return size.fileSize
        }
        if format == .mp4 {
            let videoBytes = quality.map { Int(info.seconds * Double($0.bitrate(for: output)) / 8) }
                ?? max(0, info.bytes - info.audioBytes)
            return "≈ " + (videoBytes + (includeAudio ? info.audioBytes : 0)).fileSize
        }
        return "Prepare for exact size"
    }

    func changeFormat(_ value: Format) {
        guard format != value else { return }
        reset()
        format = value
        player.isMuted = value == .gif || !includeAudio
        quality = value == .gif ? .balanced : nil
        output = value == .gif ? info.pixels.fitting(width: 960, height: 960) : info.pixels
    }

    func resize(_ value: Pixels) {
        guard output != value else { return }
        reset()
        output = value
        if quality == nil { quality = .high }
    }

    func changeQuality(_ value: Quality?) {
        guard value != quality else { return }
        reset()
        if value == nil { output = info.pixels }
        quality = value
    }

    func saveOrPrepare() {
        if let ready {
            player.pause()
            onSave(ready, format)
            return
        }
        guard task == nil else { return }
        error = nil
        progress = 0
        let url = source.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(format.fileExtension)
        task = Task { [weak self, source, format, output, quality, includeAudio] in
            do {
                try await Exporter.encode(source: source, destination: url, format: format,
                                          output: output, quality: quality, includeAudio: includeAudio) { [weak self] value in
                    Task { @MainActor in
                        if self?.progress != nil { self?.progress = value }
                    }
                }
                try Task.checkCancellation()
                self?.prepared = url
                if format == .mp4 {
                    self?.player.replaceCurrentItem(with: AVPlayerItem(url: url))
                }
            } catch {
                try? FileManager.default.removeItem(at: url)
                if Task.isCancelled { return }
                self?.error = error.localizedDescription
            }
            self?.progress = nil
            self?.task = nil
        }
    }

    func copy() {
        guard let ready, progress == nil else { return }
        player.pause()
        onCopy(ready)
    }

    func reset() {
        task?.cancel()
        task = nil
        progress = nil
        error = nil
        if let prepared {
            player.replaceCurrentItem(with: AVPlayerItem(url: source))
            try? FileManager.default.removeItem(at: prepared)
            self.prepared = nil
        }
    }

    func discard() {
        player.pause()
        task?.cancel()
        player.replaceCurrentItem(with: nil)
        Files.removeTemporaryMovie(source)
    }
}

struct AnimatedImage: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.imageScaling = .scaleProportionallyDown
        view.animates = true
        view.image = NSImage(contentsOf: url)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }
    func updateNSView(_ nsView: NSImageView, context: Context) {}
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSImageView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

private struct ClipPlayer: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = false
        return view
    }
    func updateNSView(_ nsView: AVPlayerView, context: Context) {}
}

struct ReviewView: View {
    @ObservedObject var model: Review
    let close: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 10) {
                Image(nsImage: Brand.logo(size: 28))
                Text("Review recording").font(.system(size: 18, weight: .semibold))
                Spacer()
                Text("\(Int(ceil(model.info.seconds)).clockText)   ·   \(model.info.pixels) px   ·   \(model.info.bytes.fileSize)")
                    .foregroundStyle(Brand.muted).monospacedDigit()
            }
            Group {
                if model.format == .gif, let url = model.prepared {
                    AnimatedImage(url: url).id(url).onAppear { model.player.pause() }
                } else {
                    ClipPlayer(player: model.player)
                }
            }.frame(maxWidth: .infinity).frame(height: 256)
                .background(.black).clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.1)))
            Card {
                HStack {
                    Text("Format").fontWeight(.medium)
                    Spacer()
                    if model.ready == nil { Text("Preview shows source video").foregroundStyle(Brand.muted) }
                    Picker("Format", selection: Binding(get: { model.format }, set: { model.changeFormat($0) })) {
                        ForEach(Format.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 146)
                }.frame(height: 46)
                Divider()
                HStack(spacing: 9) {
                    Text("Dimensions").fontWeight(.medium)
                    Spacer()
                    Menu("Scale") {
                        ForEach([100, 75, 50, 25], id: \.self) { percent in
                            Button("\(percent)%") {
                                model.resize(model.info.pixels.fitting(width: model.info.pixels.width * percent / 100))
                            }
                        }
                    }.frame(width: 84)
                    dimension(width: true)
                    Image(systemName: "lock.fill").foregroundStyle(Brand.muted).font(.caption)
                    dimension(width: false)
                    Text("px").foregroundStyle(Brand.muted)
                }.frame(height: 46)
                Divider()
                HStack {
                    Text("Quality").fontWeight(.medium)
                    Spacer()
                    Picker("Quality", selection: Binding(get: { model.quality }, set: { model.changeQuality($0) })) {
                        if model.format == .mp4 { Text("Original").tag(Quality?.none) }
                        ForEach(Quality.allCases, id: \.self) { q in
                            Text(model.format == .gif ? "\(q.rawValue) · \(q.gifFPS) fps" : q.rawValue)
                                .tag(Optional(q))
                        }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 385)
                }.frame(height: 46)
                Divider()
                HStack(spacing: 10) {
                    Text("Include audio").fontWeight(.medium)
                    Spacer()
                    if model.format == .gif {
                        Text("GIFs are silent").foregroundStyle(Brand.muted)
                    } else if !model.info.hasAudio {
                        Text("No audio recorded").foregroundStyle(Brand.muted)
                    }
                    Toggle("Include audio", isOn: Binding(
                        get: { model.format == .mp4 && model.includeAudio }, set: model.changeAudio
                    )).labelsHidden().toggleStyle(.switch).controlSize(.small)
                        .disabled(model.format != .mp4 || !model.info.hasAudio)
                }.frame(height: 42)
            }.disabled(model.progress != nil)
            if let error = model.error { Text(error).font(.caption).foregroundStyle(.orange) }
            HStack(spacing: 15) {
                if let progress = model.progress {
                    ProgressView(value: progress).progressViewStyle(.linear)
                    Text("\(Int(progress * 100))%").monospacedDigit()
                    Button("Cancel") { model.reset() }
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(model.format.rawValue)   ·   \(model.output) px").foregroundStyle(Brand.muted).font(.caption)
                        Text(model.sizeLabel).fontWeight(.semibold)
                    }
                    Spacer()
                    Button("Discard", action: close).buttonStyle(.plain).foregroundStyle(Brand.muted)
                    Button {
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        model.copy()
                    } label: { Label("Copy", systemImage: "doc.on.doc") }
                        .disabled(model.ready == nil)
                        .help(model.ready == nil ? "Prepare the recording to copy it" : "Copy \(model.format.rawValue) to clipboard")
                    Button(model.ready == nil ? "Prepare \(model.format.rawValue)" : "Save \(model.format.rawValue)…") {
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        model.saveOrPrepare()
                    }.buttonStyle(PrimaryAction())
                }
            }.frame(height: 38)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 22).padding(.top, 40).padding(.bottom, 20)
        .frame(width: 632)
        .background(Brand.background.ignoresSafeArea())
        .tint(Brand.accent)
        .onAppear { model.player.play() }
    }

    private func dimension(width: Bool) -> some View {
        let source = model.info.pixels
        let limit = width ? source.width : source.height
        let other = width ? source.height : source.width
        let minimum = min(limit, max(16, Int(ceil(16.0 * Double(limit) / Double(other)))))
        return NumberInput(title: width ? "Width" : "Height",
                           value: width ? model.output.width : model.output.height,
                           range: minimum...limit, step: 2) { value in
            model.resize(width ? source.fitting(width: value) : source.fitting(height: value))
            return width ? model.output.width : model.output.height
        }.frame(width: 70, height: 23)
    }
}
