import AppKit
import CaptureCore

@MainActor final class Feedback {
    private var panel: NSPanel?
    private var timer: Timer?
    private let time = NSTextField(labelWithString: "")
    private var stop: () -> Void = {}

    private func show(size: NSSize, screen: NSScreen, region: CGRect? = nil) -> NSView {
        dismiss()
        let visible = screen.visibleFrame
        let box = region?.floatingBar(size: size, in: visible, gap: 16) ??
            CGRect(x: visible.midX - size.width / 2, y: visible.minY + 45, width: size.width, height: size.height)
        let window = NSPanel(contentRect: box, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.level = .floating
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hidesOnDeactivate = false
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        let view = NSView(frame: NSRect(origin: .zero, size: size))
        view.wantsLayer = true
        view.layer?.backgroundColor = Brand.panel.cgColor
        view.layer?.cornerRadius = 13
        view.layer?.borderWidth = 1
        view.layer?.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor
        window.contentView = view
        window.orderFrontRegardless()
        panel = window
        return view
    }

    func recording(rect: CGRect, format: Format, stop: @escaping () -> Void) {
        guard let screen = NSScreen.screens.max(by: {
            $0.frame.intersection(rect).area < $1.frame.intersection(rect).area
        }) else { return }
        let view = show(size: CGSize(width: 223, height: 44), screen: screen, region: rect)
        self.stop = stop
        let dot = NSView(frame: CGRect(x: 14, y: 17, width: 10, height: 10))
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 5
        dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        view.addSubview(dot)
        let label = NSTextField(labelWithString: format.rawValue)
        label.font = .systemFont(ofSize: 11, weight: .bold)
        label.textColor = .white
        label.frame = CGRect(x: 31, y: 14, width: 33, height: 16)
        view.addSubview(label)
        time.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        time.textColor = .white
        time.stringValue = "Starting…"
        time.frame = CGRect(x: 68, y: 13, width: 107, height: 18)
        view.addSubview(time)
        let button = ShelfButton("", symbol: "stop.fill", hint: "Stop recording")
        button.primary = true
        button.activate = { [weak self] in self?.stop() }
        button.frame.origin = CGPoint(x: 184, y: 5)
        view.addSubview(button)
    }

    func startClock(_ seconds: Int) {
        let start = ProcessInfo.processInfo.systemUptime
        let tick = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                let elapsed = Int(ProcessInfo.processInfo.systemUptime - start)
                self?.time.stringValue = "\(elapsed.clockText) / \(seconds.clockText)"
            }
        }
        timer = tick
        RunLoop.main.add(tick, forMode: .common)
        tick.fire()
    }

    func notify(_ message: String) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        else { return }
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.sizeToFit()
        let view = show(size: CGSize(width: label.frame.width + 58, height: 44), screen: screen)
        panel?.ignoresMouseEvents = true
        let check = NSImageView(image: NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)!)
        check.contentTintColor = Brand.mint
        check.frame = NSRect(x: 14, y: 12, width: 20, height: 20)
        view.addSubview(check)
        label.setFrameOrigin(CGPoint(x: 41, y: (44 - label.frame.height) / 2))
        view.addSubview(label)
        timer = Timer.scheduledTimer(withTimeInterval: 1.65, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
    }

    func dismiss() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
        stop = {}
    }
}
