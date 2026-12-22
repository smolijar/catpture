import AVFoundation
import CaptureCore
import CoreImage
import ScreenCaptureKit

/// Mutable recording state, stream callbacks, stopping and the deadline share one queue.
/// The ordinary single-screen path sends the original IOSurface directly to AVFoundation.
public final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate {
    public typealias Completion = (Result<URL, Error>) -> Void
    public let pixels: Pixels
    private let queue = DispatchQueue(label: "app.catpture.frames", qos: .userInitiated)
    private var streams: [SCStream] = []
    private let slices: [Slice]
    private var latest: [Int: CVPixelBuffer] = [:]
    private let composite: Composite
    private let movie: MovieWriter
    private let completion: Completion
    private var startTime = CMTime.invalid
    private var ended = false
    private var writePending = false
    private var deadline: TimeInterval = 0

    public static func prepare(desktop: Desktop, rect: CGRect, marks: [Mark], cursor: Bool, audio: Bool = false,
                               url: URL, picked: SCContentFilter? = nil,
                               completion: @escaping Completion) async throws -> ScreenRecorder {
        var filters = [UInt32: SCContentFilter]()
        if let picked {
            guard desktop.displays.count == 1, let display = desktop.displays.first else {
                throw CaptureError("Choose one display for this recording.")
            }
            filters[display.id] = picked
        } else {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            for display in content.displays {
                filters[display.displayID] = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
            }
        }
        return try ScreenRecorder(desktop: desktop, rect: rect, marks: marks, cursor: cursor, audio: audio, filters: filters,
                                  url: url, completion: completion)
    }

    private init(desktop: Desktop, rect: CGRect, marks: [Mark], cursor: Bool, audio: Bool, filters: [UInt32: SCContentFilter],
                 url: URL, completion: @escaping Completion) throws {
        let native = Pixels(rect: rect, scale: desktop.scale(in: rect))
        // Stay within a 4K encoder budget, even for panoramic and portrait selections.
        let maxEdge = max(native.width, native.height)
        let budget = min(1, sqrt(8_847_360 / Double(native.width * native.height)))
        let bound = min(4096, Int(Double(maxEdge) * budget))
        pixels = native.fitting(width: bound, height: bound)
        guard min(pixels.width, pixels.height) >= 16 else {
            throw CaptureError("Choose a larger recording area. Each side needs at least 16 pixels.")
        }
        slices = desktop.slices(in: rect, output: pixels.size)
        guard !slices.isEmpty else { throw CaptureError("The selection is outside all connected displays.") }
        composite = try Composite(rect: rect, output: pixels, marks: marks)
        self.completion = completion
        movie = try MovieWriter(url: url, pixels: pixels, bitrate: Quality.high.bitrate(for: pixels),
                                realtime: true, audio: audio)
        super.init()
        for (index, slice) in slices.enumerated() {
            guard let filter = filters[slice.display.id] else {
                movie.writer.cancelWriting()
                throw CaptureError("The selected display disconnected.")
            }
            let config = SCStreamConfiguration()
            config.sourceRect = slice.source
            config.width = max(2, Int(slice.destination.width))
            config.height = max(2, Int(slice.destination.height))
            config.showsCursor = cursor
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.colorSpaceName = CGColorSpace.sRGB
            config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            config.queueDepth = 4
            // System audio is shared across displays. Capture it exactly once.
            if audio && index == 0 {
                config.capturesAudio = true
                config.excludesCurrentProcessAudio = true
                config.sampleRate = 48_000
                config.channelCount = 2
            }
            let stream = SCStream(filter: filter, configuration: config, delegate: self)
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            if config.capturesAudio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
            streams.append(stream)
        }
    }

    public func start(limitSeconds: Int) {
        queue.async { [self] in
            deadline = Double(limitSeconds)
            startTime = CMClockGetTime(CMClockGetHostTimeClock())
            queue.asyncAfter(deadline: .now() + .seconds(limitSeconds)) { [weak self] in self?.end() }
            for stream in streams {
                stream.startCapture { [weak self] error in
                    if let error { self?.stop(error: error) }
                }
            }
        }
    }

    public func stop(error: Error? = nil) {
        queue.async { [self] in end(error) }
    }

    private var elapsed: TimeInterval {
        (CMClockGetTime(CMClockGetHostTimeClock()) - startTime).seconds
    }

    private func end(_ error: Error? = nil) {
        guard !ended else { return }
        ended = true
        let end = CMTime(seconds: min(elapsed, deadline), preferredTimescale: 600)
        for stream in streams {
            try? stream.removeStreamOutput(self, type: .screen)
            if movie.audioInput != nil && stream === streams.first {
                try? stream.removeStreamOutput(self, type: .audio)
            }
            stream.stopCapture { _ in }
        }
        latest.removeAll()
        if let error, !movie.lastTime.isValid || movie.writer.status == .failed {
            if movie.writer.status == .writing { movie.writer.cancelWriting() }
            completion(.failure(error))
        } else {
            movie.finish(at: end, completion: completion)
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        stop(error: error)
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !ended else { return }
        guard elapsed < deadline else { end(); return }
        if type == .audio {
            do { try movie.appendAudio(sample, since: startTime) }
            catch { end(error) }
            return
        }
        guard type == .screen, sample.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                          as? [[SCStreamFrameInfo: Any]])?.first,
              let status = info[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              let buffer = sample.imageBuffer, let index = streams.firstIndex(where: { $0 === stream }) else { return }
        latest[index] = buffer
        guard latest.count == streams.count, !writePending else { return }
        writeLatest()
    }

    private func writeLatest() {
        guard !ended, let buffer = latest[0] else { return }
        guard elapsed < deadline else { end(); return }
        if movie.writer.status == .failed {
            end(movie.writer.error ?? CaptureError("Recording interrupted."))
            return
        }
        // Coalesce updates from multiple displays at 30 fps. A single delayed retry
        // preserves the most recent frame if the encoder was busy as the screen went idle.
        let next = movie.lastTime.isValid ? movie.lastTime.seconds + 1.0 / 30 : 0
        let delay = max(next - elapsed, movie.input.isReadyForMoreMediaData ? 0 : 0.01)
        if delay > 0 {
            writePending = true
            queue.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.writePending = false
                self?.writeLatest()
            }
            return
        }
        let time: CMTime = movie.lastTime.isValid ? CMTime(seconds: elapsed, preferredTimescale: 600) : .zero
        do {
            if streams.count == 1, !composite.hasMarks, slices[0].destination == composite.canvas,
               CVPixelBufferGetWidth(buffer) == pixels.width, CVPixelBufferGetHeight(buffer) == pixels.height {
                try movie.append(buffer, at: time)
            } else {
                let sources = slices.indices.map { (CIImage(cvPixelBuffer: latest[$0]!), slices[$0].destination) }
                try movie.append(composite.render(sources), at: time)
            }
        } catch { end(error) }
    }
}
