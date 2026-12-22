import Foundation

/// Opt-in local diagnostics. Log milliseconds only, never image contents or window titles.
public struct CaptureTiming: Sendable {
    private static let enabled = ProcessInfo.processInfo.arguments.contains("--timings")
    private let start = DispatchTime.now().uptimeNanoseconds
    public init() {}

    public func mark(_ phase: String) {
        guard Self.enabled else { return }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        let line = String(format: "[Catpture] %@ %.2f ms\n", phase, elapsed)
        FileHandle.standardError.write(Data(line.utf8))
    }
}
