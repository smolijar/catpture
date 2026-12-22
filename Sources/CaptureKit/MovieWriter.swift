import AVFoundation
import CaptureCore
import CoreImage

/// A serial producer can append unmodified screen buffers directly. Composite frames
/// and resized exports use a pool owned by the encoder.
final class MovieWriter {
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
    let audioInput: AVAssetWriterInput?
    let adaptor: AVAssetWriterInputPixelBufferAdaptor
    let pixels: Pixels
    lazy var context = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: NSNull()])
    private var lastFrame: CVPixelBuffer?
    private(set) var lastTime: CMTime = .invalid

    init(url: URL, pixels: Pixels, bitrate: Int, realtime: Bool, audio: Bool = false) throws {
        self.pixels = pixels
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let compression: [String: Any] = [
            AVVideoAverageBitRateKey: bitrate, AVVideoMaxKeyFrameIntervalKey: 60,
            AVVideoAllowFrameReorderingKey: false
        ]
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: pixels.width,
            AVVideoHeightKey: pixels.height, AVVideoCompressionPropertiesKey: compression
        ]
        input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = realtime
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: pixels.width, kCVPixelBufferHeightKey as String: pixels.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ])
        guard writer.canAdd(input) else { throw CaptureError("These recording dimensions are unsupported.") }
        writer.add(input)
        if audio {
            let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000
            ])
            sound.expectsMediaDataInRealTime = realtime
            guard writer.canAdd(sound) else { throw CaptureError("Cannot add system audio to the MP4.") }
            writer.add(sound)
            audioInput = sound
        } else {
            audioInput = nil
        }
        guard writer.startWriting() else { throw writer.error ?? CaptureError("Could not start the video encoder.") }
        writer.startSession(atSourceTime: .zero)
    }

    func append(_ buffer: CVPixelBuffer, at time: CMTime) throws {
        guard input.isReadyForMoreMediaData, adaptor.append(buffer, withPresentationTime: time) else {
            throw writer.error ?? CaptureError("The video encoder stopped accepting frames.")
        }
        lastTime = time
        if audioInput != nil { lastFrame = buffer }
    }

    func append(_ image: CIImage, at time: CMTime) throws {
        var buffer: CVPixelBuffer?
        guard let pool = adaptor.pixelBufferPool,
              CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer
        else { throw CaptureError("Could not allocate a video frame.") }
        context.render(image, to: buffer)
        try append(buffer, at: time)
    }

    // ScreenCaptureKit delivers PCM in host time. The video timeline starts at zero.
    func appendAudio(_ sample: CMSampleBuffer, since start: CMTime) throws {
        guard let audioInput, sample.isValid, sample.dataReadiness == .ready, sample.numSamples > 0 else { return }
        guard writer.status == .writing else { throw writer.error ?? CaptureError("Audio recording stopped.") }
        guard audioInput.isReadyForMoreMediaData else { return }
        var timing = try sample.sampleTimingInfo(at: 0)
        timing.presentationTimeStamp = sample.presentationTimeStamp - start
        guard timing.presentationTimeStamp.isNumeric, timing.presentationTimeStamp >= .zero else { return }
        timing.decodeTimeStamp = .invalid
        let adjusted = try CMSampleBuffer(copying: sample, withNewTiming: [timing])
        guard audioInput.append(adjusted) else {
            throw writer.error ?? CaptureError("Could not write system audio.")
        }
    }

    func finish(at end: CMTime, completion: @escaping (Result<URL, Error>) -> Void) {
        guard lastTime.isValid else {
            writer.cancelWriting()
            completion(.failure(CaptureError("No video frames arrived. Try recording a little longer.")))
            return
        }
        let tick = CMTime(value: 1, timescale: 600)
        let stop = max(end, lastTime + tick)
        audioInput?.markAsFinished()
        // With two inputs the MP4 writer can end a static video at its last
        // change. Reuse that frame once to cover the time through Stop.
        if let lastFrame, stop - tick > lastTime, input.isReadyForMoreMediaData,
           !adaptor.append(lastFrame, withPresentationTime: stop - tick) {
            let error = writer.error ?? CaptureError("Could not write the final frame.")
            if writer.status == .writing { writer.cancelWriting() }
            completion(.failure(error))
            return
        }
        lastFrame = nil
        writer.endSession(atSourceTime: stop)
        input.markAsFinished()
        writer.finishWriting { [writer] in
            if writer.status == .completed { completion(.success(writer.outputURL)) }
            else { completion(.failure(writer.error ?? CaptureError("Could not finish the video."))) }
        }
    }
}

struct Composite {
    let canvas: CGRect
    private let masks: [(rect: CGRect, scale: CGFloat, tint: CIColor?)]
    private let vectors: CIImage?

    init(rect: CGRect, output: Pixels, marks: [Mark]) throws {
        let sx = output.size.width / rect.width, sy = output.size.height / rect.height
        canvas = CGRect(origin: .zero, size: output.size)
        let transform = CGAffineTransform(scaleX: sx, y: sy).translatedBy(x: -rect.minX, y: -rect.minY)
        masks = marks.filter { $0.tool == .pixelate }.compactMap { mark in
            let part = mark.bounds.intersection(rect)
            guard !part.isEmpty else { return nil }
            let tint = mark.brush.marker == .original ? nil :
                CIColor(cgColor: mark.brush.marker.cgColor.copy(alpha: 0.42)!)
            return (part.applying(transform).integral, max(2, CGFloat(mark.brush.size) * sx), tint)
        }
        if marks.contains(where: { $0.tool == .arrow || $0.tool == .box || $0.tool == .text }) {
            let context = try Drawing.bitmap(output)
            context.concatenate(transform)
            Drawing.vectors(marks, in: context)
            guard let image = context.makeImage() else { throw CaptureError("Could not prepare annotations.") }
            vectors = CIImage(cgImage: image)
        } else {
            vectors = nil
        }
    }

    var hasMarks: Bool { !masks.isEmpty || vectors != nil }

    func render(_ images: [(CIImage, CGRect)]) -> CIImage {
        var result = CIImage(color: .black).cropped(to: canvas)
        for (frame, destination) in images {
            let transform = CGAffineTransform(translationX: destination.minX, y: destination.minY)
                .scaledBy(x: destination.width / frame.extent.width, y: destination.height / frame.extent.height)
            result = frame.transformed(by: transform).cropped(to: destination).composited(over: result)
        }
        for mask in masks {
            var mosaic = result.cropped(to: mask.rect).clampedToExtent()
                .applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: mask.scale])
                .cropped(to: mask.rect)
            if let tint = mask.tint {
                mosaic = CIImage(color: tint).cropped(to: mask.rect).composited(over: mosaic)
            }
            result = mosaic.composited(over: result)
        }
        return vectors?.composited(over: result) ?? result
    }
}
