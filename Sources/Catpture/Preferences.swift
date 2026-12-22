import AppKit
import Carbon.HIToolbox
import CaptureCore
import ServiceManagement
import SwiftUI

struct Shortcut: Codable, Equatable {
    let code: UInt32
    let modifiers: UInt32
    let key: String

    static let standard = Shortcut(code: UInt32(kVK_ANSI_A), modifiers: UInt32(cmdKey | shiftKey), key: "A")

    var keys: [String] {
        let options = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        return options.compactMap { modifiers & UInt32($0.0) != 0 ? $0.1 : nil } + [key]
    }

    static func read(_ event: NSEvent) -> Shortcut? {
        let flags = event.modifierFlags
        let chars = event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
        guard flags.contains(.command) || flags.contains(.control) || flags.contains(.option),
              chars.count == 1, chars.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        var modifiers = 0
        if flags.contains(.command) { modifiers |= cmdKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.control) { modifiers |= controlKey }
        return Shortcut(code: UInt32(event.keyCode), modifiers: UInt32(modifiers), key: chars)
    }
}

/// A registered hot key requires neither an event tap nor a background input monitor.
private final class GlobalShortcut {
    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var pressed: () -> Void = {}

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, opaque in
            guard let opaque else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<GlobalShortcut>.fromOpaque(opaque).takeUnretainedValue()
            owner.pressed()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func register(_ shortcut: Shortcut) -> Bool {
        guard handler != nil else { return false }
        let id = EventHotKeyID(signature: 0x43415450, id: 1)
        let result = RegisterEventHotKey(shortcut.code, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &reference)
        return result == noErr
    }

    func unregister() {
        if let reference { UnregisterEventHotKey(reference) }
        reference = nil
    }

    deinit {
        unregister()
        if let handler { RemoveEventHandler(handler) }
    }
}

protocol LoginService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginService {}

@MainActor final class Preferences: ObservableObject {
    private let defaults: UserDefaults
    private let loginService: LoginService
    let history: HistoryStore
    @Published private(set) var loginStatus: SMAppService.Status = .notRegistered
    @Published private(set) var loginError: String?
    @Published private(set) var shortcut: Shortcut
    @Published private(set) var hasShortcut = false
    @Published private(set) var listening = false
    @Published private(set) var warning: String?
    @Published var minutes: Int {
        didSet { defaults.set(minutes, forKey: "minutes") }
    }
    @Published var cursor: Bool {
        didSet { defaults.set(cursor, forKey: "cursor") }
    }
    @Published var captureAudio: Bool {
        didSet { defaults.set(captureAudio, forKey: "captureAudio") }
    }
    @Published var folder: URL {
        didSet { defaults.set(folder.path, forKey: "folder") }
    }
    @Published var screenAccess: ScreenAccess = .unverified
    var onShortcut: () -> Void = {}
    var onChange: () -> Void = {}
    private let hotkey = GlobalShortcut()
    private var monitor: Any?
    private var localShortcut: Any?
    private var lastPress = -Double.infinity

    init(registerShortcut: Bool = true, defaults: UserDefaults = .standard, loginService: LoginService = SMAppService.mainApp) {
        self.defaults = defaults
        self.loginService = loginService
        history = HistoryStore(defaults: defaults)
        defaults.register(defaults: ["minutes": RecordingLimit.defaultMinutes, "cursor": true])
        minutes = RecordingLimit.seconds(defaults.integer(forKey: "minutes")) / 60
        cursor = defaults.bool(forKey: "cursor")
        captureAudio = defaults.bool(forKey: "captureAudio")
        if let path = defaults.string(forKey: "folder") {
            folder = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            folder = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Catpture", isDirectory: true)
        }
        let stored = defaults.data(forKey: "shortcut")
        shortcut = stored.flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) } ?? .standard
        hotkey.pressed = { [weak self] in self?.fire() }
        if registerShortcut {
            screenAccess.refresh(preflight: CGPreflightScreenCaptureAccess())
            register(shortcut)
            // App-targeted key events (including accessibility input) can bypass
            // the global Carbon hotkey. Handle them in our own windows too.
            localShortcut = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.hasShortcut, !self.listening,
                      UInt32(event.keyCode) == self.shortcut.code,
                      Shortcut.read(event)?.modifiers == self.shortcut.modifiers else { return event }
                if !event.isARepeat { self.fire() }
                return nil
            }
        }
    }

    func refreshLoginStatus() {
        loginStatus = loginService.status
    }

    func setLaunchOnStartup(_ enabled: Bool) {
        loginError = nil
        defer { refreshLoginStatus() }
        let current = loginService.status
        if enabled && current == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
            return
        }
        do {
            if enabled && current != .enabled { try loginService.register() }
            if !enabled && current == .enabled { try loginService.unregister() }
        } catch {
            loginError = error.localizedDescription
        }
    }

    private func fire() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastPress > 0.18 else { return }
        lastPress = now
        onShortcut()
    }

    private func register(_ next: Shortcut) {
        hotkey.unregister()
        warning = nil
        if hotkey.register(next) {
            hasShortcut = true
            shortcut = next
            defaults.set(try? JSONEncoder().encode(next), forKey: "shortcut")
        } else {
            hasShortcut = next != shortcut && hotkey.register(shortcut)
            warning = "Shortcut unavailable. Choose a different combination."
        }
        onChange()
    }

    func editShortcut() {
        if listening { cancelEdit(); return }
        warning = nil
        listening = true
        hotkey.unregister()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == kVK_Escape { self.cancelEdit() }
            else if let new = Shortcut.read(event) { self.finishEdit(new) }
            else { self.warning = "Use ⌘, ⌥ or ⌃ with a letter or number." }
            return nil
        }
    }

    func cancelEdit() {
        if listening { finishEdit(shortcut) }
    }

    func reset() { finishEdit(.standard) }

    private func finishEdit(_ new: Shortcut) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        listening = false
        register(new)
    }

    func chooseFolder() {
        cancelEdit()
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.canCreateDirectories = true
        picker.allowsMultipleSelection = false
        picker.prompt = "Choose"
        picker.directoryURL = folder
        if picker.runModal() == .OK, let url = picker.url { folder = url }
    }
}

struct SettingsView: View {
    @ObservedObject var prefs: Preferences
    let capture: () -> Void
    let access: () -> Void
    var history: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 13) {
                Image(nsImage: Brand.logo(size: 48))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Catpture").font(.system(size: 24, weight: .bold, design: .rounded))
                    Text("Screenshots & recordings").font(.system(size: 13)).foregroundStyle(Brand.muted)
                }
                Spacer()
                Button(action: history) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 16, weight: .medium))
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain).help("Capture history").accessibilityLabel("Capture history")
                Button(action: capture) { Label("Capture", systemImage: "viewfinder") }
                    .buttonStyle(PrimaryAction())
                    .disabled(prefs.listening)
            }
            section("General") {
                row("power", "Launch on startup") {
                    if prefs.loginStatus == .requiresApproval {
                        Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                    Toggle("Launch on startup", isOn: Binding(
                        get: { prefs.loginStatus == .enabled }, set: prefs.setLaunchOnStartup
                    )).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                if let error = prefs.loginError {
                    Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 10)
                }
                Divider()
                row("keyboard", "Global shortcut") {
                    HStack(spacing: 8) {
                        if prefs.shortcut != .standard && !prefs.listening {
                            Button("Reset") { prefs.reset() }.buttonStyle(.link)
                        }
                        Button { prefs.editShortcut() } label: {
                            if prefs.listening {
                                Text("Press shortcut…").foregroundStyle(Brand.accent)
                            } else {
                                HStack(spacing: 4) {
                                    ForEach(prefs.shortcut.keys, id: \.self) { key in
                                        Text(key).font(.system(size: 14, weight: .medium))
                                            .frame(width: 26, height: 25)
                                            .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
                                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.14)))
                                    }
                                }
                            }
                        }.buttonStyle(.plain).help("Click to change the shortcut")
                    }
                }
                if let warning = prefs.warning {
                    Text(warning).font(.caption).foregroundStyle(.orange).padding(.bottom, 10)
                }
                Divider()
                row("folder", "Save to") {
                    Button(action: prefs.chooseFolder) {
                        HStack(spacing: 7) {
                            Text((prefs.folder.path as NSString).abbreviatingWithTildeInPath)
                                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 236, alignment: .trailing)
                            Image(systemName: "chevron.up.chevron.down").font(.caption.bold())
                        }.foregroundStyle(Brand.muted)
                    }.buttonStyle(.plain).help(prefs.folder.path)
                }
                Divider()
                row("clock.arrow.circlepath", "Keep history") {
                    HistorySettings(store: prefs.history)
                }
            }
            section("Recording") {
                row("timer", "Stop automatically") {
                    HStack(spacing: 8) {
                        NumberInput(title: "Minutes", value: prefs.minutes, range: RecordingLimit.minutes) {
                            if prefs.minutes != $0 { prefs.minutes = $0 }
                            return prefs.minutes
                        }.frame(width: 58, height: 23)
                        Text(prefs.minutes == 1 ? "minute" : "minutes").foregroundStyle(Brand.muted)
                    }
                }
                Divider()
                row("cursorarrow", "Show pointer in recordings") {
                    Toggle("Show pointer", isOn: $prefs.cursor).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                Divider()
                row("speaker.wave.2", "Capture audio") {
                    Text("System sound · MP4").foregroundStyle(Brand.muted).font(.caption)
                    Toggle("Capture audio", isOn: $prefs.captureAudio).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }.help("Record system sound from other apps, even outside the selected area. The microphone stays off.")
            }
            if prefs.screenAccess == .enabled {
                HStack(spacing: 7) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Brand.accent)
                    Text("Screen access enabled").foregroundStyle(Brand.muted)
                    Spacer()
                    Text("Use the shortcut again to stop recording.").foregroundStyle(Brand.muted)
                }.font(.system(size: 11))
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "display").foregroundStyle(Brand.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(prefs.screenAccess == .denied ? "Screen access denied" : "Screen access")
                            .fontWeight(.medium)
                        Text(prefs.screenAccess == .denied ? "Re-add Catpture if it’s already enabled."
                             : "Press Capture to check access.")
                            .font(.caption).foregroundStyle(Brand.muted)
                    }
                    Spacer()
                    Button("Open System Settings…", action: access)
                }
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 26).padding(.top, 44).padding(.bottom, 24)
        .frame(width: 500)
        .background(Brand.background.ignoresSafeArea())
        .tint(Brand.accent)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            prefs.cancelEdit()
        }
        .onDisappear { prefs.cancelEdit() }
    }

    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.muted).padding(.leading, 3)
            Card(content: content)
        }
    }

    private func row<C: View>(_ icon: String, _ text: String, @ViewBuilder control: () -> C) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(Brand.muted).frame(width: 19)
            Text(text).fontWeight(.medium)
            Spacer()
            control()
        }.frame(minHeight: 46)
    }
}
