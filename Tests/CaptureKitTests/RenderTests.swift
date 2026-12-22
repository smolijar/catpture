import Testing
import CaptureCore
@testable import CaptureKit
import AVFoundation
import CoreImage
import ImageIO

private func rgb(_ image: CGImage, _ x: Int, _ y: Int) throws -> [UInt8] {
    let sample = try Drawing.bitmap(Pixels(1, 1))
    sample.draw(image, in: CGRect(x: -x, y: -y, width: image.width, height: image.height))
    let bytes = sample.data!.assumingMemoryBound(to: UInt8.self)
    return [bytes[0], bytes[1], bytes[2]]
}

@Test func displayBufferPreservesOrientationAndScale() throws {
    let display = Display(id: 1, frame: CGRect(x: -64, y: 30, width: 64, height: 48), scale: 2)
    var buffer: CVPixelBuffer?
    let properties = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
    let status = CVPixelBufferCreate(nil, 128, 96, kCVPixelFormatType_32BGRA, properties, &buffer)
    #expect(status == kCVReturnSuccess)
    let pixels = try #require(buffer)
    CVPixelBufferLockBaseAddress(pixels, [])
    let stride = CVPixelBufferGetBytesPerRow(pixels)
    let base = try #require(CVPixelBufferGetBaseAddress(pixels))
    for row in 0..<96 {
        let line = base.advanced(by: row * stride).assumingMemoryBound(to: UInt32.self)
        line.initialize(repeating: row < 48 ? 0xFFFF0000 : 0xFF0000FF, count: 128)
    }
    CVPixelBufferUnlockBaseAddress(pixels, [])
    let frame = try Frame(display: display, buffer: pixels)
    #expect(frame.surface != nil)
    let snapshot = Snapshot([frame])
    let image = try snapshot.render(CGRect(x: -60, y: 44, width: 25, height: 20), marks: [])
    #expect(image.width == 50 && image.height == 40)
    #expect(try rgb(image, 20, 35) == [255, 0, 0])
    #expect(try rgb(image, 20, 5) == [0, 0, 255])
}

@Test func croppedAndStitched() throws {
    let left = Display(id: 1, frame: CGRect(x: -120, y: 0, width: 120, height: 80), scale: 1)
    let right = Display(id: 2, frame: CGRect(x: 0, y: 0, width: 120, height: 80), scale: 2)
    let a = try Drawing.bitmap(Pixels(120, 80))
    a.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
    a.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
    let b = try Drawing.bitmap(Pixels(240, 160))
    b.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
    b.fill(CGRect(x: 0, y: 0, width: 240, height: 80))
    b.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
    b.fill(CGRect(x: 0, y: 80, width: 240, height: 80))
    let snapshot = Snapshot([Frame(display: left, image: a.makeImage()!), Frame(display: right, image: b.makeImage()!)])
    let rect = CGRect(x: -40, y: 20, width: 80, height: 35)
    let out = try snapshot.render(rect, marks: [])
    #expect(out.width == 160 && out.height == 70)
    #expect(try rgb(out, 20, 30) == [255, 0, 0])
    #expect(try rgb(out, 140, 10) == [0, 255, 0])
    #expect(try rgb(out, 140, 60) == [0, 0, 255])
    let small = try snapshot.render(CGRect(x: 0, y: 10, width: 40, height: 20), marks: [])
    #expect(try rgb(small, 10, 10) == [0, 255, 0])
    let mask = Mark(tool: .pixelate, start: CGPoint(x: 10, y: 25), end: CGPoint(x: 30, y: 50),
                    brush: Brush(size: 50, marker: .red))
    let marked = try snapshot.render(rect, marks: [mask])
    #expect(try rgb(marked, 120, 20)[0] > 80)
    #expect(try rgb(marked, 120, 20) == rgb(marked, 120, 50))
    #expect(try Snapshot.png(marked).prefix(4) == Data([137, 80, 78, 71]))
}

@Test func crossingMarksClipWithoutSamplingOutsidePixels() throws {
    let display = Display(id: 1, frame: CGRect(x: 0, y: 0, width: 160, height: 100), scale: 1)
    let crop = CGRect(x: 60, y: 30, width: 40, height: 40)
    let source = try Drawing.bitmap(Pixels(160, 100))
    source.setFillColor(CGColor(gray: 1, alpha: 1))
    source.fill(display.frame)
    source.setFillColor(CGColor(gray: 0, alpha: 1))
    source.fill(crop)
    let snapshot = Snapshot([Frame(display: display, image: try #require(source.makeImage()))])
    let mask = Mark(tool: .pixelate, start: .zero, end: CGPoint(x: 160, y: 100),
                    brush: Brush(size: 96, marker: .original))
    let arrow = Mark(tool: .arrow, start: CGPoint(x: 20, y: 50), end: CGPoint(x: 140, y: 50),
                     brush: Brush(size: 4, marker: .magenta))
    let clipped = try snapshot.render(crop, marks: [mask, arrow])
    #expect(clipped.width == 40 && clipped.height == 40)
    #expect(try rgb(clipped, 1, 1) == [0, 0, 0])
    #expect(try rgb(clipped, 1, 20) == [255, 33, 223])
    #expect(try rgb(clipped, 38, 20) == [255, 33, 223])
    // The head stays at the original endpoint until the crop reveals it.
    #expect(try rgb(clipped, 27, 24) == [0, 0, 0])
    let full = try snapshot.render(display.frame, marks: [arrow])
    #expect(try rgb(full, 125, 54) == [255, 33, 223])
}

@Test func encodeResizeAndAnimate() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = folder.appendingPathComponent("source.mp4")
    let resized = folder.appendingPathComponent("resized.mp4")
    let gif = folder.appendingPathComponent("output.gif")
    let pixels = Pixels(320, 180)
    let writer = try MovieWriter(url: source, pixels: pixels, bitrate: 400_000, realtime: false)
    let rect = CGRect(origin: .zero, size: pixels.size)
    let composite = try Composite(rect: rect, output: pixels, marks: [
        Mark(tool: .box, start: CGPoint(x: 32, y: 32), end: CGPoint(x: 240, y: 129), brush: Brush(size: 4, marker: .yellow)),
        Mark(tool: .pixelate, start: .zero, end: CGPoint(x: 80, y: 64), brush: Brush(size: 6, marker: .cyan))
    ])
    for index in 0..<6 {
        let color = CIColor(red: index % 2 == 0 ? 1 : 0, green: 0.1, blue: index % 2 == 0 ? 0 : 1)
        let image = CIImage(color: color).cropped(to: rect)
        let half = CGRect(x: 0, y: 0, width: 160, height: 180)
        let frame = composite.render([(image, half), (image, half.offsetBy(dx: 160, dy: 0))])
        while !writer.input.isReadyForMoreMediaData {
            if let error = writer.writer.error { throw error }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        try writer.append(frame, at: CMTime(value: Int64(index), timescale: 5))
    }
    let _: URL = try await withCheckedThrowingContinuation { continuation in
        writer.finish(at: CMTime(value: 2, timescale: 1)) { continuation.resume(with: $0) }
    }
    let info = try await MovieInfo.read(source)
    #expect(info.pixels == pixels)
    #expect(abs(info.seconds - 2) < 0.05)
    let target = pixels.fitting(width: 160)
    try await Exporter.encode(source: source, destination: resized, format: .mp4,
                              output: target, quality: .small) { _ in }
    let result = try await MovieInfo.read(resized)
    #expect(result.pixels == target)
    #expect(abs(result.seconds - 2) < 0.05)
    try await Exporter.encode(source: source, destination: gif, format: .gif,
                              output: target, quality: .balanced) { _ in }
    let images = try #require(CGImageSourceCreateWithURL(gif as CFURL, nil))
    #expect(CGImageSourceGetCount(images) == 6)
    let first = try #require(CGImageSourceCreateImageAtIndex(images, 0, nil))
    let second = try #require(CGImageSourceCreateImageAtIndex(images, 1, nil))
    #expect(first.width == 160 && first.height == 90)
    #expect(try rgb(first, 80, 40)[0] > 190)
    #expect(try rgb(second, 80, 40)[2] > 190)
}
