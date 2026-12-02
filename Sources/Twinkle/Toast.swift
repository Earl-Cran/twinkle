import AppKit
import QuartzCore

/// A short message that pops up for a few seconds near the top of the screen you're using,
/// just under the lights. Used when a focus timer ends and before meetings.
@MainActor
enum Toast {
    private static var window: OverlayWindow?
    private static var closeTimer: Timer?

    static let focusColours = ["#3DBE6E", "#1E8A4A"]
    static let focusShadow = NSColor(calibratedRed: 0, green: 0.2, blue: 0.08, alpha: 1)
    static let meetingColours = ["#5A9BEA", "#2A5DB8"]
    static let meetingShadow = NSColor(calibratedRed: 0, green: 0.08, blue: 0.3, alpha: 1)

    static func show(_ message: String, detail: String?, colours: [String], shadow: NSColor,
                     hidden: Bool, seconds: Double = 8) {
        close()
        let screen = NSScreen.active
        let scale = screen.backingScaleFactor
        let pill = MessagePill.make(message: message, detail: detail, maxWidth: min(screen.frame.width - 60, 620),
                                    scale: scale, colours: colours, shadowTint: shadow)
        let margin: CGFloat = 30
        let size = CGSize(width: pill.bounds.width + margin * 2, height: pill.bounds.height + margin * 2)
        let top = screen.frame.maxY - screen.menuBarHeight - 70
        let frame = CGRect(x: screen.frame.midX - size.width / 2, y: top - size.height,
                           width: size.width, height: size.height)

        let w = OverlayWindow(level: NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1))
        w.setFrame(frame, display: false)
        w.hideFromCapture(hidden)
        let view = NSView(frame: CGRect(origin: .zero, size: size))
        let root = CALayer()
        view.layer = root
        view.wantsLayer = true
        w.contentView = view

        pill.position = CGPoint(x: size.width / 2, y: size.height / 2)
        pill.opacity = 0
        root.addSublayer(pill)
        MessagePill.animate(pill, showFor: seconds)
        w.orderFrontRegardless()
        window = w

        closeTimer = Timer.scheduledTimer(withTimeInterval: seconds + 0.3, repeats: false) { _ in
            MainActor.assumeIsolated { close() }
        }
    }

    static func close() {
        closeTimer?.invalidate()
        closeTimer = nil
        window?.orderOut(nil)
        window?.close()
        window = nil
    }
}
