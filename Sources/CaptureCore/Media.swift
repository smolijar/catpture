import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public enum Format: String, CaseIterable, Sendable {
    case mp4 = "MP4"
    case gif = "GIF"
    public var fileExtension: String { rawValue.lowercased() }
}

public enum Quality: String, CaseIterable, Sendable {
    case high = "High", balanced = "Balanced", small = "Small"
    public var gifFPS: Int {
        switch self {
        case .high: return 15
        case .balanced: return 10
        case .small: return 5
        }
    }

    public func bitrate(for pixels: Pixels) -> Int {
        let ratio = self == .high ? 5.0 : self == .balanced ? 2.4 : 1.0
        return max(120_000, Int(Double(pixels.width * pixels.height) * ratio))
    }
}

public struct Pixels: Equatable, Hashable, Sendable, CustomStringConvertible {
    public let width: Int
    public let height: Int
    public var size: CGSize { CGSize(width: width, height: height) }
    public var description: String { "\(width) × \(height)" }

    public init(_ width: Int, _ height: Int) {
        self.width = max(1, width)
        self.height = max(1, height)
    }

    public init(rect: CGRect, scale: CGFloat) {
        self.init(Int((rect.width * scale).rounded()), Int((rect.height * scale).rounded()))
    }

    /// Keep a common scale, round to even H.264 dimensions, never upscale.
    public func fitting(width maxW: Int = 4096, height maxH: Int = 4096) -> Pixels {
        let factor = min(1, Double(maxW) / Double(width), Double(maxH) / Double(height))
        func even(_ value: Int) -> Int { max(2, Int((Double(value) * factor / 2).rounded(.down)) * 2) }
        return Pixels(even(width), even(height))
    }
}

public enum RecordingLimit {
    public static let defaultMinutes = 5
    public static let minutes = 1...120

    public static func seconds(_ value: Int) -> Int {
        min(minutes.upperBound, max(minutes.lowerBound, value)) * 60
    }
}
