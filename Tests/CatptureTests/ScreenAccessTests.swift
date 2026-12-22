import AppKit
import CaptureCore
import CaptureKit
import ScreenCaptureKit
import Testing
@testable import Catpture

@MainActor @Test func unsuccessfulPreflightStillAttemptsCapture() async throws {
    let prefs = Preferences(registerShortcut: false)
    prefs.screenAccess.refresh(preflight: false)
    #expect(prefs.screenAccess == .unverified)
    let display = Display(id: 12, frame: CGRect(x: 0, y: 0, width: 2, height: 2), scale: 1)
    let context = try #require(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let image = try #require(context.makeImage())
    let result = try await prefs.captureDisplays([display]) { displays in
        Snapshot(displays.map { Frame(display: $0, image: image) })
    }
    #expect(result.desktop.displays == [display])
    #expect(prefs.screenAccess == .enabled)
    prefs.screenAccess.refresh(preflight: false)
    #expect(prefs.screenAccess == .enabled)
}

@MainActor @Test func realDenialCanBeRetried() async throws {
    let prefs = Preferences(registerShortcut: false)
    prefs.screenAccess.refresh(preflight: true)
    do {
        _ = try await prefs.captureDisplays([]) { _ in
            throw NSError(domain: SCStreamErrorDomain, code: SCStreamError.Code.userDeclined.rawValue)
        }
        Issue.record("Expected an authorization failure")
    } catch {
        #expect(ScreenAccess.deniedBySystem(error))
        #expect(prefs.screenAccess == .denied)
    }
    _ = try await prefs.captureDisplays([]) { _ in Snapshot([]) }
    #expect(prefs.screenAccess == .enabled)
}

@MainActor @Test func unrelatedFailureDoesNotSendUserToPermissions() async {
    let prefs = Preferences(registerShortcut: false)
    for error in [NSError(domain: SCStreamErrorDomain, code: SCStreamError.Code.failedToStart.rawValue),
                  NSError(domain: "Test", code: SCStreamError.Code.userDeclined.rawValue)] {
        do {
            _ = try await prefs.captureDisplays([]) { _ in throw error }
            Issue.record("Expected the capture error to propagate")
        } catch {
            #expect(!ScreenAccess.deniedBySystem(error))
            #expect(prefs.screenAccess == .unverified)
        }
    }
}
