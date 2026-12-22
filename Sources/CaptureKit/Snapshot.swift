import AppKit
import CaptureCore
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers
import VideoToolbox

public struct Frame {
    public let display: Display
    public let image: CGImage
    private let buffer: CVPixelBuffer?

    /// Keep the pixel buffer alive while Core Animation presents its surface.
    public var surface: IOSurfaceRef? {
        guard let buffer else { return nil }
        return CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue()
    }

    public init(display: Display, image: CGImage) {
        self.display = display
        self.image = image
        buffer = nil
    }

    init(display: Display, buffer: CVPixelBuffer) throws {
        var image: CGImage?
        guard VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image) == noErr, let image
        else { throw CaptureError("Could not read the captured display.") }
        self.display = display
        self.image = image
        self.buffer = buffer
    }

    /// Convert a global, upright region into CGImage's top-left pixel coordinates.
    func cropped(to rect: CGRect) -> CGImage? {
        let bounds = display.frame
        let sx = CGFloat(image.width) / bounds.width, sy = CGFloat(image.height) / bounds.height
        return image.cropping(to: CGRect(x: (rect.minX - bounds.minX) * sx, y: (bounds.maxY - rect.maxY) * sy,
                                         width: rect.width * sx, height: rect.height * sy))
    }
}

public struct Snapshot {
    public let frames: [Frame]
    public let desktop: Desktop
    public let pickedFilter: SCContentFilter?

    public init(_ frames: [Frame], pickedFilter: SCContentFilter? = nil) {
        self.frames = frames
        self.pickedFilter = pickedFilter
        desktop = Desktop(frames.map(\.display))
    }

    @MainActor public static func connectedDisplays() -> [Display] {
        NSScreen.screens.compactMap { screen in
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            else { return nil }
            return Display(id: id, frame: screen.frame, scale: screen.backingScaleFactor)
        }
    }

    fileprivate static func frame(_ screen: Display, filter: SCContentFilter) async throws -> Frame {
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.width = Int(screen.frame.width * screen.scale)
        config.height = Int(screen.frame.height * screen.scale)
        config.captureResolution = .best
        config.colorSpaceName = CGColorSpace.sRGB
        config.pixelFormat = kCVPixelFormatType_32BGRA
        let timing = CaptureTiming()
        let sample = try await SCScreenshotManager.captureSampleBuffer(contentFilter: filter, configuration: config)
        timing.mark("display sample")
        guard let buffer = sample.imageBuffer else { throw CaptureError("The display returned an empty frame.") }
        let frame = try Frame(display: screen, buffer: buffer)
        timing.mark(frame.surface == nil ? "display image" : "display surface")
        return frame
    }

    public static func capturePickedDisplay(_ filter: SCContentFilter, displays: [Display]) async throws -> Snapshot {
        let screen: Display?
        if #available(macOS 15.2, *) {
            screen = displays.first { $0.id == filter.includedDisplays.first?.displayID }
        } else {
            screen = displays.count == 1 ? displays.first : nil
        }
        guard let screen else { throw CaptureError("The chosen display could not be matched. Try again.") }
        let image = try await frame(screen, filter: filter)
        return Snapshot([image], pickedFilter: filter)
    }

    public func render(_ rect: CGRect, marks: [Mark]) throws -> CGImage {
        if marks.isEmpty, let frame = frames.first(where: { $0.display.frame.contains(rect) }),
           let crop = frame.cropped(to: rect) { return crop }

        let scale = desktop.scale(in: rect)
        let pixels = Pixels(rect: rect, scale: scale)
        let context = try Drawing.bitmap(pixels)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        for frame in frames {
            let part = rect.intersection(frame.display.frame)
            guard !part.isEmpty, let crop = frame.cropped(to: part) else { continue }
            context.draw(crop, in: part)
            Drawing.pixelate(marks, on: frame, crop: rect, in: context)
        }
        Drawing.vectors(marks, in: context)
        guard let output = context.makeImage() else { throw CaptureError("Could not render the selection.") }
        return output
    }

    public static func png(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw CaptureError("Could not create a PNG file.") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CaptureError("Could not encode the screenshot.") }
        return data as Data
    }
}

/// Reuse only the display filters. Each request still asks macOS for fresh pixels.
/// A one-shot sharing picker grant never enters this cache.
@MainActor public final class DisplayCapture {
    private typealias Source = (display: Display, filter: SCContentFilter)
    private var sources = [Source]()
    private var excludesCatpture = false
    private var generation = 0

    public init() {}

    public func invalidate() {
        sources.removeAll()
        generation += 1
    }

    public func capture(_ displays: [Display], whenReady: (Bool) -> Void) async throws -> Snapshot {
        guard !displays.isEmpty else { throw CaptureError("No displays are available.") }
        let timing = CaptureTiming()
        let request = generation
        let cached = sources.map(\.display) == displays
        if !cached {
            let fresh = try await Self.makeSources(displays)
            guard generation == request else { throw CancellationError() }
            (sources, excludesCatpture) = fresh
            timing.mark("enumerate")
        }
        do {
            // Start the snapshot before building the UI. It is safe to show a
            // live selection panel only if every filter excludes this process.
            if !excludesCatpture { whenReady(false) }
            // Read the main-actor property here. Reading it in the async-let
            // expression would queue the child behind window presentation.
            let inputs = sources
            async let capture = Self.freeze(inputs)
            if excludesCatpture { whenReady(true) }
            let snapshot = try await capture
            guard generation == request else { throw CancellationError() }
            timing.mark(cached ? "all captures (cached filters)" : "all captures")
            return snapshot
        } catch {
            guard generation == request else { throw CancellationError() }
            invalidate()
            // A reconnected display can have the same ID. Retry stale sources
            // once, but never retry authorization failures or a user stop.
            let ns = error as NSError
            let stale: [SCStreamError.Code] = [.noDisplayList, .noCaptureSource, .failedToStart, .invalidParameter]
            guard cached, ns.domain == SCStreamErrorDomain, stale.contains(where: { $0.rawValue == ns.code })
            else { throw error }
            return try await capture(displays, whenReady: whenReady)
        }
    }

    nonisolated private static func makeSources(_ displays: [Display]) async throws -> ([Source], Bool) {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let sources = try displays.map { screen in
            guard let display = content.displays.first(where: { $0.displayID == screen.id }) else {
                throw CaptureError("A display changed during capture. Please try again.")
            }
            return (screen, SCContentFilter(display: display, excludingApplications: own, exceptingWindows: []))
        }
        return (sources, !own.isEmpty)
    }

    nonisolated private static func freeze(_ sources: [Source]) async throws -> Snapshot {
        try await withThrowingTaskGroup(of: Frame.self) { group in
            for source in sources {
                group.addTask { try await Snapshot.frame(source.display, filter: source.filter) }
            }
            var frames = [Frame]()
            for try await frame in group { frames.append(frame) }
            return Snapshot(frames)
        }
    }
}
