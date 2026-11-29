import AppKit
import QuartzCore

/// A transparent, click-through window that floats on every Space.
final class OverlayWindow: NSWindow {
    init(level: NSWindow.Level) {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10),
                   styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        self.level = level
        // Not .fullScreenAuxiliary: lights stay out of full-screen apps, where there's no menu bar or Dock.
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Keeps the overlay out of screenshots, recordings and screen sharing.
    func hideFromCapture(_ hidden: Bool) {
        sharingType = hidden ? .none : .readOnly
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // Allow the window to sit over the menu bar and run off the screen edge.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Layer-hosting view that calls back on every display refresh.
final class AnimationView: NSView {
    var onFrame: ((CADisplayLink) -> Void)?
    private var link: CADisplayLink?
    private var fps: Float

    init(fps: Float) {
        self.fps = fps
        super.init(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let root = CALayer()
        root.masksToBounds = false
        layer = root          // set before wantsLayer → layer-hosting view
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.frame = bounds
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard window != nil else { return }
        let l = displayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: min(15, fps), maximum: fps, preferred: fps)
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick(_ link: CADisplayLink) {
        onFrame?(link)
    }

    /// Lower frame rates save energy on battery.
    func setFPS(_ newFPS: Float) {
        guard newFPS != fps else { return }
        fps = newFPS
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: min(15, fps), maximum: fps, preferred: fps)
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    /// Stops calling back without forgetting anything, to save energy while hidden.
    func setPaused(_ paused: Bool) { link?.isPaused = paused }
}

extension CADisplayLink {
    /// Frame duration, clamped to something sane for the physics.
    var clampedDelta: CGFloat {
        CGFloat(min(max(targetTimestamp - timestamp, 1.0 / 120), 1.0 / 20))
    }
}

/// One overlay window showing one string of lights.
@MainActor
final class LightsOverlay {
    let window: OverlayWindow
    private let view: AnimationView
    private var strand: Strand?
    private let start = CACurrentMediaTime()
    /// Runs every frame before the lights animate (used to follow a moving window).
    var beforeStep: (() -> Void)?

    init(level: NSWindow.Level) {
        window = OverlayWindow(level: level)
        view = AnimationView(fps: 30)
        window.contentView = view
        view.onFrame = { [weak self] link in self?.tick(link) }
    }

    /// Moves the window and rebuilds its lights. `make` receives the view size.
    func configure(frame: CGRect, scale: CGFloat, make: (CGSize) -> Strand?) {
        window.setFrame(frame, display: false)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strand?.layer.removeFromSuperlayer()
        let s = make(frame.size)
        if let s {
            s.layer.frame = CGRect(origin: .zero, size: frame.size)
            view.layer?.addSublayer(s.layer)
        }
        strand = s
        CATransaction.commit()
        window.orderFrontRegardless()
    }

    func hide() { window.orderOut(nil) }

    /// Steps aside while an app is full screen, keeping its place.
    func setSuspended(_ suspended: Bool) {
        if suspended != isSuspended {
            isSuspended = suspended
            view.setPaused(suspended)
            if !suspended { window.orderFrontRegardless() }
        }
        // Rebuilding the lights brings the window back, so check every time.
        if suspended, window.isVisible { window.orderOut(nil) }
    }
    private var isSuspended = false

    func setPowerSaving(_ saving: Bool) { view.setFPS(saving ? 15 : 30) }
    func hideFromCapture(_ hidden: Bool) { window.hideFromCapture(hidden) }
    func sparkle() { strand?.sparkle() }
    func heartbeat() { strand?.heartbeat() }

    private func tick(_ link: CADisplayLink) {
        beforeStep?()
        guard let strand, window.isVisible else { return }
        let m = NSEvent.mouseLocation
        let local = CGPoint(x: m.x - window.frame.minX, y: m.y - window.frame.minY)
        strand.step(time: CACurrentMediaTime() - start, dt: link.clampedDelta, mouse: local)
    }

    func close() {
        view.stop()
        view.onFrame = nil
        beforeStep = nil
        window.orderOut(nil)
        window.close()
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// Height of this screen's menu bar (taller on Macs with a notch).
    var menuBarHeight: CGFloat {
        let h = frame.maxY - visibleFrame.maxY
        if h > 0 { return h }
        return max(safeAreaInsets.top, NSStatusBar.system.thickness)
    }
}
