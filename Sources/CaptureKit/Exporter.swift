import AVFoundation
import CaptureCore
import CoreImage
import ImageIO
import UniformTypeIdentifiers

public struct MovieInfo {
    public let pixels: Pixels
    public let seconds: Double
    public let bytes: Int

    public static func read(_ url: URL) async throws -> MovieInfo {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError("The recording has no video track.")
        }
        let size = try await track.load(.naturalSize)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw CaptureError("The recording is empty.") }
        return try MovieInfo(pixels: Pixels(Int(size.width), Int(size.height)), seconds: duration,
                             bytes: url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
    }
}

public enum Exporter {
    public static func encode(source: URL, destination: URL, format: Format, output: Pixels, quality: Quality,
                              progress: @escaping (Double) -> Void) async throws {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError("The recording has no video track.")
        }
        let duration = try await asset.load(.duration)
        let reader = try AVAssetReader(asset: asset)
        let frames = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        frames.alwaysCopiesSampleData = false
        reader.add(frames)
        guard reader.startReading() else { throw reader.error ?? CaptureError("Cannot open the recording.") }
        defer { reader.cancelReading() }

        let movie = format == .mp4 ? try MovieWriter(url: destination, pixels: output,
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
                    progress(Double(percent) / 100)
                }
            }
            if reader.status == .failed { throw reader.error ?? CaptureError("Could not decode the recording.") }
            try Task.checkCancellation()
            if let movie {
                let _: URL = try await withCheckedThrowingContinuation { continuation in
                    movie.finish(at: duration) { continuation.resume(with: $0) }
                }
            }
            try gif?.finish(duration: duration.seconds)
            progress(1)
        } catch {
            if let movie, movie.writer.status == .writing { movie.writer.cancelWriting() }
            throw error
        }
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
