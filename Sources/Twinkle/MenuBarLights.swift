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

    init(settings: AppSettings) {
        self.settings = settings
        super.init()
    }

    func refresh(config: LightsConfig, powerSaving: Bool, hidden: Bool, sparkleOnHour: Bool,
                 suspended: Bool = false, force: Bool = false) {
        scheduleSparkle(sparkleOnHour && config.enabled)

        if force || config != last {
            last = config
            rebuild(config)
        }
        for overlay in overlays.values {
            overlay.setPowerSaving(powerSaving)
            overlay.hideFromCapture(hidden)
            overlay.setSuspended(suspended)
        }
    }

    private func rebuild(_ config: LightsConfig) {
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
        overlays.values.forEach { $0.heartbeat() }
    }

    /// Three slow, soft pulses on every string, before a meeting.
    func remind() {
        overlays.values.forEach { $0.remind() }
    }

    /// A burst of random twinkling on every string.
    func sparkle() {
        overlays.values.forEach { $0.sparkle() }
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
        overlays.values.forEach { $0.sparkle() }
        scheduleSparkle(true)
    }
}
