import AppKit

/// A short string of lights along the top of the window you're using, following it around.
@MainActor
final class WindowLights: NSObject {
    private var overlay: LightsOverlay?
    private var config: LightsConfig?
    private var enabled = false
    private var windowID: CGWindowID?
    private var windowFrame: CGRect = .zero
    private var builtWidth: CGFloat = 0
    private var pickTimer: Timer?

    override init() {
        super.init()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(pickWindow),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    func refresh(enabled: Bool, config: LightsConfig, powerSaving: Bool, hidden: Bool, force: Bool) {
        let wasEnabled = self.enabled
        self.enabled = enabled && config.enabled
        let styleChanged = config != self.config
        self.config = config

        guard self.enabled else {
            pickTimer?.invalidate()
            pickTimer = nil
            overlay?.close()
            overlay = nil
            windowID = nil
            return
        }
        if pickTimer == nil {
            // The front window can change without the app changing (e.g. a new tab window).
            pickTimer = Timer.scheduledTimer(timeInterval: 0.5, target: self, selector: #selector(pickWindow),
                                             userInfo: nil, repeats: true)
            pickTimer?.tolerance = 0.1
        }
        if overlay == nil {
            let o = LightsOverlay(level: NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1))
            o.beforeStep = { [weak self] in self?.follow() }
            overlay = o
        }
        overlay?.setPowerSaving(powerSaving)
        overlay?.hideFromCapture(hidden)
        if force || styleChanged || !wasEnabled { builtWidth = 0 }
        pickWindow()
    }

    // MARK: Finding and following the window

    @objc private func pickWindow() {
        guard enabled else { return }
        guard let found = Self.frontWindow() else {
            windowID = nil
            overlay?.hide()
            return
        }
        windowID = found.0
        place(found.1)
    }

    /// Every frame: if the window has moved, move the lights with it.
    private func follow() {
        guard let id = windowID, let frame = WindowLedges.frames(for: [id])[id] else { return }
        if frame != windowFrame { place(frame) }
    }

    private func place(_ frame: CGRect) {
        guard let overlay, let config else { return }
        windowFrame = frame
        var style = config.style
        style.bulbSize *= 0.8
        style.spacing *= 0.85
        if style.bulbStyle == .icicle { style.bulbStyle = .fairy }   // icicles can't hang upwards
        let geo = BulbGeometry(length: CGFloat(style.bulbSize), style: style.bulbStyle)
        let margin = (geo.reach + 8).rounded(.up)
        let overlayFrame = CGRect(x: frame.minX - margin, y: frame.maxY - margin,
                                  width: frame.width + 2 * margin, height: 2 * margin)

        if abs(frame.width - builtWidth) < 0.5 {
            // Same size: just move the existing lights.
            overlay.window.setFrame(overlayFrame, display: false)
            overlay.window.orderFrontRegardless()
            return
        }
        builtWidth = frame.width
        let colours = config.colors.compactMap { NSColor(hex: $0) }
        let scale = NSScreen.screens.first { $0.frame.intersects(frame) }?.backingScaleFactor ?? 2

        overlay.configure(frame: overlayFrame, scale: scale) { _ in
            let corner: CGFloat = 18
            let start = CGPoint(x: margin + corner, y: margin)
            let end = CGPoint(x: margin + frame.width - corner, y: margin)
            let run = end - start
            guard run.length > 40 else { return nil }
            let spans = max(1, Int((run.length / 90).rounded()))
            let anchors = (0...spans).map { start + run * (CGFloat($0) / CGFloat(spans)) }
            let plan = StrandPlan(
                anchors: anchors,
                sagDirection: CGVector(dx: 0, dy: -1),
                sag: 2.5,
                bulbDirection: CGVector(dx: 0, dy: 1),   // bulbs point up, out of the way of tabs
                followCurve: 0.25,
                tilt: 0.38,
                interactive: false,
                maxPush: 0
            )
            return Strand(plan: plan, style: style, colors: colours.isEmpty ? [.systemRed] : colours,
                          scale: scale, dim: CGFloat(config.dim))
        }
    }

    /// The front window of the active app (ordinary windows only).
    private static func frontWindow() -> (CGWindowID, CGRect)? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        for w in info {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowOwnerPID as String] as? Int) == Int(pid),
                  let number = w[kCGWindowNumber as String] as? Int,
                  let boundsDict = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  r.width >= 160, r.height >= 80
            else { continue }
            if let alpha = w[kCGWindowAlpha as String] as? Double, alpha < 0.1 { continue }
            return (CGWindowID(number), CGRect(x: r.minX, y: mainHeight - r.maxY, width: r.width, height: r.height))
        }
        return nil
    }
}
