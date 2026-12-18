import AppKit

/// What the menu bar lights should look like right now (worked out by the app delegate).
struct LightsConfig: Equatable {
    var enabled: Bool
    var allDisplays: Bool
    var style: StrandStyle
    var colors: [String]
    /// 1 = full brightness; lower late at night.
    var dim: Double
    /// On the desktop only, behind app windows.
    var behindWindows = false
    /// A smaller string along the top of the Dock too.
    var dock = false
}

extension NSWindow.Level {
    /// Just above the desktop icons, below every app window.
    static let behindWindows = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
}

/// Hangs a string of lights under the menu bar on each display.
@MainActor
final class MenuBarLights: NSObject {
    private let settings: AppSettings
    private var overlays: [CGDirectDisplayID: LightsOverlay] = [:]
    private var last: LightsConfig?
    private var sparkleTimer: Timer?
    /// The string along the Dock, and where the Dock was when it was hung.
    private var dockOverlay: LightsOverlay?
    private var dockFrame: CGRect?
    private var dockTimer: Timer?
    private var lastPowerSaving = false
    private var lastHidden = true
    private var lastSuspended = false

    /// Every string, the Dock's included.
    private var allOverlays: [LightsOverlay] { Array(overlays.values) + (dockOverlay.map { [$0] } ?? []) }

    init(settings: AppSettings) {
        self.settings = settings
        super.init()
        // The Dock grows or shrinks as apps open and quit: look again straight after.
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(dockMayHaveChanged),
                       name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        ws.addObserver(self, selector: #selector(dockMayHaveChanged),
                       name: NSWorkspace.didTerminateApplicationNotification, object: nil)
    }

    func refresh(config: LightsConfig, powerSaving: Bool, hidden: Bool, sparkleOnHour: Bool,
                 suspended: Bool = false, force: Bool = false) {
        scheduleSparkle(sparkleOnHour && config.enabled)
        lastPowerSaving = powerSaving
        lastHidden = hidden
        lastSuspended = suspended

        if force || config != last {
            last = config
            rebuild(config)
        }
        for overlay in allOverlays {
            overlay.setPowerSaving(powerSaving)
            overlay.hideFromCapture(hidden)
            overlay.setSuspended(suspended)
        }
    }

    private func rebuild(_ config: LightsConfig) {
        rebuildDock(config)
        guard config.enabled else {
            overlays.values.forEach { $0.close() }
            overlays.removeAll()
            return
        }

        // Secondary displays only have their own menu bar when "Displays have separate Spaces" is on.
        var screens = NSScreen.screens
        if !(config.allDisplays && NSScreen.screensHaveSeparateSpaces) {
            screens = Array(screens.prefix(1))
        }

        var keep = Set<CGDirectDisplayID>()
        for screen in screens {
            guard let id = screen.displayID else { continue }
            keep.insert(id)
            let overlay = overlays[id] ?? LightsOverlay(level: .statusBar)
            overlay.window.level = config.behindWindows ? .behindWindows : .statusBar
            overlays[id] = overlay
            configure(overlay, on: screen, config: config)
        }
        for (id, overlay) in overlays where !keep.contains(id) {
            overlay.close()
            overlays[id] = nil
        }
    }

    private func configure(_ overlay: LightsOverlay, on screen: NSScreen, config: LightsConfig) {
        let style = config.style
        let geo = BulbGeometry(length: CGFloat(style.bulbSize), style: style.bulbStyle)
        let menuBar = screen.menuBarHeight
        let push: CGFloat = style.pushWithPointer ? 40 : 0
        let height = menuBar + CGFloat(style.dropHeight) + geo.reach + push + 4
        let frame = CGRect(x: screen.frame.minX, y: screen.frame.maxY - height,
                           width: screen.frame.width, height: height)
        let colors = config.colors.compactMap { NSColor(hex: $0) }
        let scale = screen.backingScaleFactor

        overlay.configure(frame: frame, scale: scale) { size in
            let hookY = size.height - menuBar - CGFloat(style.cableThickness) / 2
            let spans = max(1, Int((size.width / max(40, CGFloat(style.dropWidth))).rounded()))
            let step = size.width / CGFloat(spans)
            let anchors = (0...spans).map { CGPoint(x: CGFloat($0) * step, y: hookY) }
            let plan = StrandPlan(
                anchors: anchors,
                sagDirection: CGVector(dx: 0, dy: -1),
                sag: CGFloat(style.dropHeight),
                bulbDirection: CGVector(dx: 0, dy: -1),
                followCurve: 0.5,
                tilt: 0.1,
                interactive: style.pushWithPointer,
                maxPush: push
            )
            return Strand(plan: plan, style: style, colors: colors.isEmpty ? [.systemRed] : colors,
                          scale: scale, dim: CGFloat(config.dim))
        }
    }

    /// Pulse every string of lights like a heartbeat.
    func heartbeat() {
        allOverlays.forEach { $0.heartbeat() }
    }

    /// Three slow, soft pulses on every string, before a meeting.
    func remind() {
        allOverlays.forEach { $0.remind() }
    }

    /// A burst of random twinkling on every string.
    func sparkle() {
        allOverlays.forEach { $0.sparkle() }
    }

    // MARK: Along the Dock

    /// Hangs (or takes down) the string along the Dock. The Dock's size comes from the same estimate
    /// the snow uses, so no Accessibility permission is needed. Not shown with the Dock on a side,
    /// hiding itself, or with the lights behind windows (the Dock would cover them).
    private func rebuildDock(_ config: LightsConfig, animated: Bool = false) {
        let wanted = config.enabled && config.dock && !config.behindWindows
        // Following the Dock: dip out, move, come back, rather than jump.
        if animated, let existing = dockOverlay {
            let w = existing.window
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.12
                ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                w.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated { [weak self] in
                    self?.rebuildDock(config)
                    guard let now = self?.dockOverlay?.window else { return }
                    now.alphaValue = 0
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.25
                        ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        now.animator().alphaValue = 1
                    }
                }
            })
            return
        }
        guard wanted, let dock = DockShape.current() else {
            dockOverlay?.close()
            dockOverlay = nil
            dockFrame = nil
            if !wanted {
                dockTimer?.invalidate()
                dockTimer = nil
            } else {
                watchDock()   // it may come back, say from the side to the bottom
            }
            return
        }
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(dock) }) else { return }
        dockFrame = dock
        var style = config.style
        style.bulbSize *= 0.72
        style.dropHeight = 6
        style.dropWidth = max(36, style.dropWidth * 0.6)
        let geo = BulbGeometry(length: CGFloat(style.bulbSize), style: style.bulbStyle)
        let above = geo.glowSize / 2
        let height = above + CGFloat(style.dropHeight) + geo.reach + 4
        let frame = CGRect(x: dock.minX - 8, y: dock.maxY + 1 - (height - above),
                           width: dock.width + 16, height: height)
        let overlay = dockOverlay ?? LightsOverlay(level: NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1))
        dockOverlay = overlay
        let colors = config.colors.compactMap { NSColor(hex: $0) }
        let scale = screen.backingScaleFactor
        overlay.configure(frame: frame, scale: scale) { size in
            let hookY = size.height - above
            let inset: CGFloat = 18   // clear of the Dock's rounded corners
            let usable = max(40, size.width - inset * 2)
            let spans = max(1, Int((usable / max(30, CGFloat(style.dropWidth))).rounded()))
            let step = usable / CGFloat(spans)
            let anchors = (0...spans).map { CGPoint(x: inset + CGFloat($0) * step, y: hookY) }
            let plan = StrandPlan(
                anchors: anchors,
                sagDirection: CGVector(dx: 0, dy: -1),
                sag: CGFloat(style.dropHeight),
                bulbDirection: CGVector(dx: 0, dy: -1),
                followCurve: 0.5,
                tilt: 0.1,
                interactive: false,   // the pointer's busy in the Dock; don't jiggle the lights
                maxPush: 0
            )
            return Strand(plan: plan, style: style, colors: colors.isEmpty ? [.systemRed] : colors,
                          scale: scale, dim: CGFloat(config.dim))
        }
        overlay.setPowerSaving(lastPowerSaving)
        overlay.hideFromCapture(lastHidden)
        overlay.setSuspended(lastSuspended)
        watchDock()
    }

    /// The Dock grows and shrinks as apps open and quit; follow it.
    private func watchDock() {
        guard dockTimer == nil else { return }
        dockTimer = Timer.scheduledTimer(timeInterval: 3, target: self, selector: #selector(checkDock),
                                         userInfo: nil, repeats: true)
        dockTimer?.tolerance = 1
    }

    @objc private func checkDock() {
        guard let config = last else { return }
        let now = DockShape.current()
        let moved: Bool
        switch (now, dockFrame) {
        case (nil, nil): moved = false
        case let (a?, b?): moved = abs(a.width - b.width) > 2 || abs(a.minX - b.minX) > 2 || abs(a.maxY - b.maxY) > 2
        default: moved = true
        }
        if moved { rebuildDock(config, animated: true) }
    }

    @objc private func dockMayHaveChanged() {
        guard dockTimer != nil else { return }
        for delay in [0.35, 1.0] {   // the Dock animates for a moment
            Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    DockShape.forget()
                    self?.checkDock()
                }
            }
        }
    }

    // MARK: Sparkle on the hour

    private func scheduleSparkle(_ on: Bool) {
        guard on else {
            sparkleTimer?.invalidate()
            sparkleTimer = nil
            return
        }
        guard sparkleTimer == nil,
              let next = Calendar.current.nextDate(after: Date(), matching: DateComponents(minute: 0, second: 0),
                                                   matchingPolicy: .nextTime)
        else { return }
        let timer = Timer(fireAt: next, interval: 0, target: self, selector: #selector(hourStruck),
                          userInfo: nil, repeats: false)
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        sparkleTimer = timer
    }

    @objc private func hourStruck() {
        sparkleTimer = nil
        allOverlays.forEach { $0.sparkle() }
        scheduleSparkle(true)
    }
}
