import AVFoundation
import CaptureCore
import CoreImage
import ImageIO
import UniformTypeIdentifiers

public struct MovieInfo {
    public let pixels: Pixels
    public let seconds: Double
    public let bytes: Int
    public let audioBytes: Int
    public var hasAudio: Bool { audioBytes > 0 }

    public static func read(_ url: URL) async throws -> MovieInfo {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError("The recording has no video track.")
        }
        let size = try await track.load(.naturalSize)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw CaptureError("The recording is empty.") }
        var audioBytes = 0
        if let sound = try await asset.loadTracks(withMediaType: .audio).first {
            let range = try await sound.load(.timeRange)
            let rate = try await sound.load(.estimatedDataRate)
            if range.duration.isNumeric, range.duration > .zero {
                audioBytes = max(1, Int(range.duration.seconds * Double(rate.isFinite ? rate : 0) / 8))
            }
        }
        return try MovieInfo(pixels: Pixels(Int(size.width), Int(size.height)), seconds: duration,
                             bytes: url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0, audioBytes: audioBytes)
    }
}

public enum Exporter {
    public static func encode(source: URL, destination: URL, format: Format, output: Pixels, quality: Quality?,
                              includeAudio: Bool = true,
                              progress: @escaping (Double) -> Void) async throws {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError("The recording has no video track.")
        }
        let duration = try await asset.load(.duration)
        let sound = format == .mp4 && includeAudio ? try await asset.loadTracks(withMediaType: .audio).first : nil
        guard let quality else {
            guard format == .mp4 else { throw CaptureError("Choose a GIF quality.") }
            // Removing the original soundtrack doesn't require another video encode.
            try await writeTracks(video: track, audio: sound, duration: duration, to: destination)
            progress(1)
            return
        }
        let videoURL = sound == nil ? destination : destination.deletingLastPathComponent()
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        defer { if videoURL != destination { try? FileManager.default.removeItem(at: videoURL) } }
        let reader = try AVAssetReader(asset: asset)
        let frames = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        frames.alwaysCopiesSampleData = false
        reader.add(frames)
        guard reader.startReading() else { throw reader.error ?? CaptureError("Cannot open the recording.") }
        defer { reader.cancelReading() }

        let movie = format == .mp4 ? try MovieWriter(url: videoURL, pixels: output,
                                                      bitrate: quality.bitrate(for: output), realtime: false) : nil
        let gif = format == .gif ? try GIFSink(url: destination, fps: quality.gifFPS) : nil
        var lastProgress = -1
        do {
            while let sample = frames.copyNextSampleBuffer() {
                try Task.checkCancellation()
                let time = sample.presentationTimeStamp
                if let movie {
                    // Yield to the decoder and UI when the encoder applies backpressure.
                    while !movie.input.isReadyForMoreMediaData {
                        guard movie.writer.status == .writing else {
                            throw movie.writer.error ?? CaptureError("The encoder stopped.")
                        }
                        try await Task.sleep(nanoseconds: 2_000_000)
                    }
                }
                try autoreleasepool {
                    guard let buffer = sample.imageBuffer else { return }
                    let image = CIImage(cvPixelBuffer: buffer)
                    let scaled = image.transformed(by: CGAffineTransform(scaleX: output.size.width / image.extent.width,
                                                                         y: output.size.height / image.extent.height))
                    if let movie { try movie.append(scaled, at: time) }
                    if let gif { try gif.add(scaled, at: time.seconds) }
                }
                let percent = Int(time.seconds * 100 / duration.seconds)
                if percent > lastProgress {
                    lastProgress = percent
                    progress(Double(percent) / 100 * (sound == nil ? 1 : 0.95))
                }
            }
            if reader.status == .failed { throw reader.error ?? CaptureError("Could not decode the recording.") }
            try Task.checkCancellation()
            if let movie {
                let _: URL = try await withCheckedThrowingContinuation { continuation in
                    movie.finish(at: duration) { continuation.resume(with: $0) }
                }
                if let sound {
                    try Task.checkCancellation()
                    let resized = AVURLAsset(url: videoURL)
                    guard let video = try await resized.loadTracks(withMediaType: .video).first else {
                        throw CaptureError("Could not read the compressed video.")
                    }
                    try await writeTracks(video: video, audio: sound, duration: duration, to: destination)
                }
            }
            try gif?.finish(duration: duration.seconds)
            progress(1)
        } catch {
            if let movie, movie.writer.status == .writing { movie.writer.cancelWriting() }
            throw error
        }
    }

    /// Preserve the source AAC packets and their offset from the first video frame.
    private static func writeTracks(video: AVAssetTrack, audio: AVAssetTrack?, duration: CMTime, to url: URL) async throws {
        let composition = AVMutableComposition()
        let timeline = CMTimeRange(start: .zero, duration: duration)
        for track in [video, audio].compactMap({ $0 }) {
            guard let output = composition.addMutableTrack(withMediaType: track.mediaType,
                                                           preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw CaptureError("Could not assemble the MP4 tracks.")
            }
            let range = try await track.load(.timeRange).intersection(timeline)
            try output.insertTimeRange(range, of: track, at: range.start)
        }
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)
        else { throw CaptureError("Could not prepare the MP4.") }
        try await session.export(to: url, as: .mp4)
    }
}

/// Keep only one encoded frame pending. ImageIO performs palette generation and LZW
/// compression. Local color tables let us append frames and assign their real delays
/// as screen changes arrive, including very long stretches of still content.
private final class GIFSink {
    private let file: FileHandle
    private let interval: Double
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var since = 0.0
    private var pending = Data()

    init(url: URL, fps: Int) throws {
        try Data().write(to: url, options: .withoutOverwriting)
        file = try FileHandle(forWritingTo: url)
        interval = 1.0 / Double(fps)
    }

    private func writeFrame(until time: Double) throws {
        var ticks = max(2, Int((time * 100).rounded() - (since * 100).rounded()))
        while ticks > 0 {
            let delay = min(65535, ticks)
            try file.write(contentsOf: Data([0x21, 0xF9, 4, 4, UInt8(delay & 255), UInt8(delay >> 8), 0, 0]))
            try file.write(contentsOf: pending)
            ticks -= delay
        }
    }

    func add(_ image: CIImage, at time: Double) throws {
        guard pending.isEmpty || time - since >= interval - 0.001 else { return }
        let data = NSMutableData()
        let failure = CaptureError("Could not encode a GIF frame.")
        guard let cg = context.createCGImage(image, from: image.extent),
              let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 1, nil)
        else { throw failure }
        CGImageDestinationAddImage(destination, cg, nil)
        guard CGImageDestinationFinalize(destination) else { throw failure }
        let bytes = data as Data
        guard bytes.count >= 24, bytes.last == 0x3B else { throw failure }
        if pending.isEmpty {
            var header = Data("GIF89a".utf8)
            header.append(bytes[6..<10])
            header.append(contentsOf: [0x70, 0, 0, 0x21, 0xFF, 11])
            header.append(Data("NETSCAPE2.0".utf8))
            header.append(contentsOf: [3, 1, 0, 0, 0])
            try file.write(contentsOf: header)
        } else {
            try writeFrame(until: time)
        }
        since = time

        // Skip global table and any extension blocks in ImageIO's single-image GIF.
        let packed = bytes[10]
        let tableSize = (packed & 0x80) == 0 ? 0 : 6 << Int(packed & 7)
        var i = 13 + tableSize
        while i < bytes.count && bytes[i] == 0x21 {
            i += 2
            while i < bytes.count && bytes[i] != 0 { i += Int(bytes[i]) + 1 }
            i += 1
        }
        guard i + 10 < bytes.count, bytes[i] == 0x2C else { throw failure }
        pending = Data(bytes[i..<(i + 9)])
        if bytes[i + 9] & 0x80 == 0 {
            guard tableSize > 0 else { throw failure }
            pending.append(bytes[i + 9] | 0x80 | (packed & 7))
            pending.append(bytes[13..<(13 + tableSize)])
        } else {
            pending.append(bytes[i + 9])
        }
        pending.append(bytes[(i + 10)..<(bytes.count - 1)])
    }

    func finish(duration: Double) throws {
        guard !pending.isEmpty else { throw CaptureError("The recording has no frames.") }
        try writeFrame(until: duration)
        try file.write(contentsOf: Data([0x3B]))
        try file.close()
    }
}
