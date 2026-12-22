import AppKit
import CaptureCore
import CaptureKit
import ScreenCaptureKit

/// Preflight is only a hint for the settings window. The user's capture command
/// always goes through ScreenCaptureKit, which enforces the actual permission.
enum ScreenAccess: Equatable {
    case unverified, enabled, denied

    static func deniedBySystem(_ error: Error) -> Bool {
        let ns = error as NSError
        return ns.domain == SCStreamErrorDomain && ns.code == SCStreamError.Code.userDeclined.rawValue
    }

    mutating func refresh(preflight: Bool) {
        if preflight { self = .enabled }
    }
}

extension Preferences {
    func captureDisplays(_ displays: [Display],
                         using capture: ([Display]) async throws -> Snapshot) async throws -> Snapshot {
        do {
            let result = try await capture(displays)
            if screenAccess != .enabled { screenAccess = .enabled }
            return result
        } catch {
            if ScreenAccess.deniedBySystem(error) { screenAccess = .denied }
            throw error
        }
    }
}

/// A system-authorized, single-display capture when persistent access is unavailable.
/// Only use the filter returned by macOS, never enumerate other displays through it.
@MainActor final class DisplayPicker: NSObject, SCContentSharingPickerObserver {
    private let picker = SCContentSharingPicker.shared
    private var pending: CheckedContinuation<SCContentFilter?, Error>?

    func capture(_ displays: [Display]) async throws -> Snapshot? {
        guard pending == nil else { return nil }
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = [.singleDisplay]
        config.allowsChangingSelectedContent = false
        picker.defaultConfiguration = config
        picker.add(self)
        picker.isActive = true
        defer {
            picker.remove(self)
            picker.isActive = false
        }
        let filter: SCContentFilter? = try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            picker.present(using: .display)
        }
        guard let filter else { return nil }
        return try await Snapshot.capturePickedDisplay(filter, displays: displays)
    }

    private func finish(_ result: Result<SCContentFilter?, Error>) {
        let continuation = pending
        pending = nil
        continuation?.resume(with: result)
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in finish(.success(nil)) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker,
                                          didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in finish(.success(filter)) }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in finish(.failure(error)) }
    }
}
