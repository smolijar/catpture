#if CATPTURE_UPDATES
import AppKit
import Sparkle

/// Only distribution builds link Sparkle. Development builds never contact the feed.
@MainActor final class AppUpdates: NSObject, SPUUpdaterDelegate, @preconcurrency SPUStandardUserDriverDelegate, NSMenuItemValidation {
    private var ready: () -> Bool = { false }
    private var changed: () -> Void = {}
    private var available: String? { didSet { changed() } }
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: self, userDriverDelegate: self
    )

    func start(ready: @escaping () -> Bool, changed: @escaping () -> Void) {
        self.ready = ready
        self.changed = changed
        _ = controller
    }

    func addItems(to menu: NSMenu) {
        let title = available.map { "Update to " + $0 + "…" } ?? "Check for Updates…"
        let check = menu.addItem(withTitle: title, action: #selector(checkNow), keyEquivalent: "")
        check.target = self
        check.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
        let automatic = menu.addItem(withTitle: "Automatically Check for Updates", action: #selector(toggle), keyEquivalent: "")
        automatic.target = self
        automatic.state = controller.updater.automaticallyChecksForUpdates ? .on : .off
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action != #selector(checkNow) || (ready() && controller.updater.canCheckForUpdates)
    }

    @objc private func checkNow() {
        guard ready() else { return }
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    @objc private func toggle() {
        controller.updater.automaticallyChecksForUpdates.toggle()
        changed()
    }

    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool { ready() }

    // Keep scheduled update alerts out of screenshots and recordings. The menu
    // surfaces the pending update and checkForUpdates brings it to the front.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool { false }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        if !handleShowingUpdate { available = update.displayVersionString }
    }

    func standardUserDriverWillFinishUpdateSession() { available = nil }
}
#endif
