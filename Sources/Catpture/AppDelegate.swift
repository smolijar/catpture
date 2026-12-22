import AppKit
import CaptureCore
import CaptureKit
import SwiftUI
import ScreenCaptureKit
import UniformTypeIdentifiers

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let preferences = Preferences()
    private let feedback = Feedback()
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var settings: NSWindow?
    private var historyWindow: NSWindow?
    private let mediaClipboard = MediaClipboard()
    private var overlay: Overlay?
    private var captureTask: Task<Void, Never>?
    private var recorder: ScreenRecorder?
    private var review: Review?
    private var reviewWindow: NSWindow?
    private var busy = false
    private var pendingCopies = 0
    private var startingRecording = false
    private var stopWhenReady = false
    private let displayCapture = DisplayCapture()
    #if CATPTURE_UPDATES
    private let updates = AppUpdates()
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        item.button?.image = Brand.logo(size: 19, style: .menuBar)
        item.button?.toolTip = "Catpture"
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(systemWillSleep(_:)),
                                                          name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(systemDidWake(_:)),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
        preferences.history.refresh()
        mediaClipboard.cleanUp()
        preferences.onShortcut = { [weak self] in self?.trigger() }
        preferences.onChange = { [weak self] in self?.updateMenu() }
        #if CATPTURE_UPDATES
        updates.start(ready: { [weak self] in
            guard let self else { return false }
            return !busy && overlay == nil && captureTask == nil && review == nil
                && pendingCopies == 0 && preferences.history.pending == 0
        }, changed: { [weak self] in self?.updateMenu() })
        #endif
        updateMenu()
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "welcomed") || !preferences.hasShortcut {
            showSettings()
            defaults.set(true, forKey: "welcomed")
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        mediaClipboard.discardIfReplaced()
        if settings?.isVisible == true {
            preferences.refreshLoginStatus()
            preferences.screenAccess.refresh(preflight: CGPreflightScreenCaptureAccess())
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        mediaClipboard.discardIfReplaced()
    }

    @objc private func systemWillSleep(_ notification: Notification) {
        displayCapture.invalidate()
        if overlay != nil { closeOverlay() }
        stopRecording()
    }

    @objc private func systemDidWake(_ notification: Notification) {
        mediaClipboard.discardIfReplaced()
        preferences.history.refresh()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        displayCapture.invalidate()
        if overlay != nil { closeOverlay() }
        if recorder != nil || startingRecording { stopRecording() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag && !busy && captureTask == nil && overlay == nil { showSettings() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if recorder != nil || startingRecording { stopRecording(); return .terminateCancel }
        if busy || pendingCopies > 0 || captureTask != nil || preferences.history.pending > 0 { return .terminateCancel }
        if review != nil {
            let alert = NSAlert()
            alert.messageText = "Discard the unsaved recording and quit?"
            alert.addButton(withTitle: "Keep reviewing")
            alert.addButton(withTitle: "Discard and quit")
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
            review?.discard()
        }
        return .terminateNow
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === settings { preferences.cancelEdit() }
        if window === historyWindow { historyWindow = nil }
        if window === reviewWindow {
            review?.discard()
            review = nil
            reviewWindow = nil
            updateMenu()
        }
    }

    private func updateMenu() {
        let menu = NSMenu()
        func add(_ name: String, _ symbol: String, _ selector: Selector, key: String = "") {
            let entry = menu.addItem(withTitle: name, action: selector, keyEquivalent: key)
            entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            entry.target = self
        }
        if recorder != nil || startingRecording {
            item.button?.image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: "Recording")
            item.button?.contentTintColor = .systemRed
            add("Stop Recording", "stop.fill", #selector(stopRecording))
        } else {
            item.button?.image = Brand.logo(size: 19, style: .menuBar)
            item.button?.contentTintColor = nil
            if review != nil { add("Review Recording…", "film", #selector(bringReview)) }
            else {
                let hint = preferences.hasShortcut ? "      " + preferences.shortcut.keys.joined() : ""
                add("Capture Area" + hint, "viewfinder", #selector(menuCapture))
            }
        }
        menu.addItem(.separator())
        add("Capture History…", "clock.arrow.circlepath", #selector(showHistory), key: "h")
        add("Open Capture Folder", "folder", #selector(openFolder))
        add("Settings…", "gearshape", #selector(showSettings), key: ",")
        #if CATPTURE_UPDATES
        updates.addItems(to: menu)
        #endif
        menu.addItem(.separator())
        add("Quit Catpture", "power", #selector(quit), key: "q")
        item.menu = menu
    }

    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func showHistory() {
        preferences.history.refresh()
        if historyWindow == nil {
            let view = HistoryView(store: preferences.history, clipboard: mediaClipboard,
                                   settings: { [weak self] in self?.showSettings() },
                                   folder: { [preferences] in preferences.folder })
            historyWindow = darkWindow("Capture history", view: view)
            historyWindow?.delegate = self
        }
        historyWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openFolder() {
        do {
            try FileManager.default.createDirectory(at: preferences.folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(preferences.folder)
        } catch { report(error) }
    }

    @objc private func showSettings() {
        if settings == nil {
            let view = SettingsView(prefs: preferences, capture: { [weak self] in self?.trigger() },
                                    access: { [weak self] in self?.openScreenSettings() },
                                    history: { [weak self] in self?.showHistory() })
            settings = darkWindow("Catpture Settings", view: view)
            settings?.delegate = self
        }
        preferences.refreshLoginStatus()
        preferences.screenAccess.refresh(preflight: CGPreflightScreenCaptureAccess())
        settings?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func openScreenSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private func captureWithPermission(_ displays: [Display], timing: CaptureTiming) async throws -> Snapshot? {
        do {
            return try await preferences.captureDisplays(displays) { displays in
                try await displayCapture.capture(displays) { excludesApp in
                    guard !Task.isCancelled else { return }
                    if excludesApp {
                        if overlay == nil { present(Overlay(desktop: Desktop(displays)), timing: timing) }
                    } else if overlay != nil {
                        // A retry can get a different set of shareable applications.
                        closeOverlay()
                    }
                }
            }
        } catch where ScreenAccess.deniedBySystem(error) {
            guard !Task.isCancelled else { return nil }
            closeOverlay()
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "macOS denied screen access to this copy of Catpture"
            alert.informativeText = "If Catpture is already enabled, remove the old entry in Screen & System Audio Recording, then add this copy and relaunch. You can also choose a display for this capture."
            let canPick: Bool
            if #available(macOS 15.2, *) { canPick = true }
            else { canPick = displays.count == 1 }
            if canPick {
                alert.addButton(withTitle: "Choose Display…")
            } else {
                alert.informativeText = "Remove the old entry in Screen & System Audio Recording, then add this copy and relaunch."
            }
            alert.addButton(withTitle: "Open System Settings…")
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1B}"
            let response = alert.runModal()
            if response == (canPick ? .alertSecondButtonReturn : .alertFirstButtonReturn) {
                openScreenSettings()
                return nil
            }
            guard canPick, response == .alertFirstButtonReturn else { return nil }
            return try await DisplayPicker().capture(displays)
        }
    }

    @objc private func menuCapture() {
        item.menu?.cancelTrackingWithoutAnimation()
        DispatchQueue.main.async { [weak self] in self?.trigger() }
    }

    private func trigger() {
        if recorder != nil || startingRecording { stopRecording(); return }
        if review != nil { bringReview(); return }
        if overlay != nil { captureTask?.cancel(); closeOverlay(); return }
        guard !busy, captureTask == nil else { return }
        let timing = CaptureTiming()
        preferences.cancelEdit()
        feedback.dismiss()
        if settings?.isVisible == true { settings?.orderOut(nil) }
        if historyWindow?.isVisible == true { historyWindow?.close() }
        let displays = Snapshot.connectedDisplays()
        captureTask = Task {
            defer { captureTask = nil }
            do {
                guard let snapshot = try await captureWithPermission(displays, timing: timing) else { return }
                try Task.checkCancellation()
                guard displays == Snapshot.connectedDisplays() else {
                    throw CaptureError("A display changed during capture. Please try again.")
                }
                timing.mark("trigger to pixels")
                if let overlay {
                    overlay.freeze(snapshot)
                } else {
                    present(Overlay(snapshot), timing: timing)
                }
                timing.mark("trigger to frozen layers")
            } catch is CancellationError {
                closeOverlay()
            } catch {
                closeOverlay()
                if !Task.isCancelled { report(error) }
            }
        }
    }

    private func present(_ session: Overlay, timing: CaptureTiming) {
        session.onAction = { [weak self] in self?.finishOverlay($0) }
        overlay = session
        session.show(timing: timing)
        timing.mark("trigger to window shown")
        DispatchQueue.main.async { timing.mark("trigger to next main queue turn") }
    }

    private func closeOverlay() {
        overlay?.close()
        overlay = nil
    }

    private func finishOverlay(_ command: Command) {
        guard let session = overlay else { return }
        if command == .cancel { captureTask?.cancel(); closeOverlay(); return }
        guard let rect = session.editor.selection, !rect.isEmpty else { return }
        guard let snapshot = session.snapshot else { return }
        let timing = CaptureTiming()
        if case .record(let format) = command {
            closeOverlay()
            record(desktop: snapshot.desktop, rect: rect, marks: session.editor.marks,
                   format: format, picked: snapshot.pickedFilter)
            return
        }
        guard let png = session.preparePNG() else { return }
        closeOverlay()
        timing.mark("action to close")
        if command == .copy {
            pendingCopies += 1
            png.copy(to: .general) { [self] result in
                timing.mark("action to clipboard")
                pendingCopies -= 1
                switch result {
                case .success(true):
                    mediaClipboard.discardIfReplaced()
                    if let data = png.completedData { preferences.history.add(.png(data)) }
                    if overlay == nil && captureTask == nil && !busy { feedback.notify("Copied to clipboard") }
                case .success: break
                case .failure(let error): report(error)
                }
            }
            return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                let data = try await png.data()
                let folder = preferences.folder
                if command == .saveAs {
                    guard let url = Files.choose(folder: folder, type: .png) else { return }
                    try data.write(to: url, options: .atomic)
                } else {
                    do {
                        try await Task.detached { try Files.quickSave(data, folder: folder) }.value
                    } catch {
                        guard let url = Files.choose(folder: folder, type: .png) else { return }
                        try data.write(to: url, options: .atomic)
                    }
                }
                preferences.history.add(.png(data))
                feedback.notify("Screenshot saved")
            } catch { report(error) }
        }
    }

    private func record(desktop: Desktop, rect: CGRect, marks: [Mark], format: Format, picked: SCContentFilter?) {
        startingRecording = true
        busy = true
        stopWhenReady = false
        updateMenu()
        // The system picker owns its filter, so we cannot exclude our own floating panel.
        if picked == nil {
            feedback.recording(rect: rect, format: format) { [weak self] in self?.stopRecording() }
        }
        Task {
            var temp: URL?
            do {
                let url = try Files.temporaryMovie()
                temp = url
                let stream = try await ScreenRecorder.prepare(desktop: desktop, rect: rect, marks: marks,
                                                              cursor: preferences.cursor,
                                                              audio: preferences.captureAudio && format == .mp4,
                                                              url: url, picked: picked) { [weak self] result in
                    Task { @MainActor in
                        self?.finishedRecording(result, format: format, temp: url)
                    }
                }
                startingRecording = false
                recorder = stream
                let seconds = RecordingLimit.seconds(preferences.minutes)
                stream.start(limitSeconds: seconds)
                if picked == nil { feedback.startClock(seconds) }
                if stopWhenReady { stopRecording() }
            } catch {
                if let temp { Files.removeTemporaryMovie(temp) }
                startingRecording = false
                busy = false
                feedback.dismiss()
                updateMenu()
                report(error)
            }
        }
    }

    @objc private func stopRecording() {
        if startingRecording { stopWhenReady = true }
        recorder?.stop()
    }

    private func finishedRecording(_ result: Result<URL, Error>, format: Format, temp: URL) {
        recorder = nil
        feedback.dismiss()
        Task {
            defer { busy = false; updateMenu() }
            do {
                let source = try result.get()
                let info = try await MovieInfo.read(source)
                let model = Review(source: source, info: info, format: format)
                model.onSave = { [weak self] in
                    guard let self, let url = Files.choose(folder: self.preferences.folder,
                                                          type: $1 == .gif ? .gif : .mpeg4Movie) else { return }
                    self.finishRecording($0, destination: url)
                }
                model.onCopy = { [weak self] in self?.finishRecording($0, destination: nil) }
                let view = ReviewView(model: model) { [weak self] in self?.reviewWindow?.close() }
                review = model
                reviewWindow = darkWindow("Review recording", view: view)
                reviewWindow?.delegate = self
                bringReview()
            } catch {
                Files.removeTemporaryMovie(temp)
                report(error)
            }
        }
    }

    @objc private func bringReview() {
        reviewWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func finishRecording(_ source: URL, destination: URL?) {
        guard !busy else { return }
        busy = true
        reviewWindow?.standardWindowButton(.closeButton)?.isEnabled = false
        reviewWindow?.ignoresMouseEvents = true
        Task {
            defer {
                busy = false
                reviewWindow?.standardWindowButton(.closeButton)?.isEnabled = true
                reviewWindow?.ignoresMouseEvents = false
            }
            do {
                if let destination {
                    try await Task.detached { try Files.copyFile(source, as: destination) }.value
                } else {
                    try await mediaClipboard.copy(source)
                }
                // Review owns the temporary export. Keep it alive until history has copied it.
                await withCheckedContinuation { continuation in
                    preferences.history.add(.recording(source)) { continuation.resume() }
                }
                reviewWindow?.close()
                feedback.notify(destination == nil ? "Recording copied" : "Recording saved")
            } catch { report(error) }
        }
    }

    private func report(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Catpture couldn’t complete the capture"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}
