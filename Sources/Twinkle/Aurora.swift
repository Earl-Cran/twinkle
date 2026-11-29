import AppKit
import QuartzCore

/// Soft northern lights along the top of each screen after dark. They sit behind the
/// lights, the snow and the menu bar (which they glow through), over everything else.
@MainActor
final class Aurora {
    private var overlays: [CGDirectDisplayID: AuroraOverlay] = [:]
    private var on = false

    func refresh(enabled: Bool, powerSaving: Bool, hidden: Bool) {
        if enabled {
            var keep = Set<CGDirectDisplayID>()
            for screen in NSScreen.screens {
                guard let id = screen.displayID else { continue }
                keep.insert(id)
                let overlay = overlays[id] ?? AuroraOverlay(screen: screen)
                overlays[id] = overlay
                overlay.fade(in: true)
            }
            for (id, overlay) in overlays where !keep.contains(id) {
                overlay.close()
                overlays[id] = nil
            }
        } else if on {
            overlays.values.forEach { $0.fade(in: false) }
        }
        on = enabled
        for overlay in overlays.values {
            overlay.setPowerSaving(powerSaving)
            overlay.hideFromCapture(hidden)
        }
    }

    /// Displays changed: start again.
    func reset() {
        overlays.values.forEach { $0.close() }
        overlays.removeAll()
        on = false
    }
}

@MainActor
final class AuroraOverlay {
    private struct Ray {
        let layer: CALayer
        let index: Int
    }

    private let window: OverlayWindow
    private let view: AnimationView
    private let root = CALayer()
    private var rays: [Ray] = []
    private let size: CGSize
    private let top: CGFloat
    private let start = CACurrentMediaTime()
    private var brightness: CGFloat = 0
    private var target: CGFloat = 1

    init(screen: NSScreen) {
        let height: CGFloat = 240
        size = CGSize(width: screen.frame.width, height: height)
        top = height   // the band starts at the very top, behind the menu bar
        // Below the snow (Dock level − 1), so flakes fall in front of the sky.
        window = OverlayWindow(level: NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 3))
        window.setFrame(CGRect(x: screen.frame.minX, y: screen.frame.maxY - height,
                               width: screen.frame.width, height: height), display: false)
        view = AnimationView(fps: 20)
        window.contentView = view
        root.frame = CGRect(origin: .zero, size: size)
        root.opacity = 0
        view.layer?.addSublayer(root)

        let spacing: CGFloat = 22
        let count = Int(size.width / spacing) + 3
        let images = AuroraArt.shared.rays
        for i in 0..<count {
            let l = CALayer()
            // Mostly green, with teal and violet curtains drifting through.
            let pick = hash01(i, 41)
            l.contents = images[pick < 0.6 ? 0 : (pick < 0.85 ? 1 : 2)]
            l.contentsScale = screen.backingScaleFactor
            l.anchorPoint = CGPoint(x: 0.5, y: 1)   // hang from the top
            l.bounds = CGRect(x: 0, y: 0, width: spacing * 2.6, height: 120)
            l.position = CGPoint(x: CGFloat(i) * spacing - spacing, y: top)
            root.addSublayer(l)
            rays.append(Ray(layer: l, index: i))
        }

        view.onFrame = { [weak self] link in self?.tick(link) }
        window.orderFrontRegardless()
    }

    func fade(in on: Bool) {
        target = on ? 1 : 0
        if on { window.orderFrontRegardless() }
    }

    func setPowerSaving(_ saving: Bool) { view.setFPS(saving ? 10 : 20) }
    func hideFromCapture(_ hidden: Bool) { window.hideFromCapture(hidden) }

    private func tick(_ link: CADisplayLink) {
        let dt = link.clampedDelta
        // Fade in or out over a few seconds.
        if brightness != target {
            let step = dt / 4
            brightness = target > brightness ? min(target, brightness + step) : max(target, brightness - step)
            if brightness == 0 && target == 0 {
                window.orderOut(nil)
                return
            }
        }
        guard brightness > 0 else { return }

        let t = CGFloat(CACurrentMediaTime() - start)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.opacity = Float(brightness * (0.85 + 0.15 * sin(t * 0.2)))
        for ray in rays {
            let i = CGFloat(ray.index)
            // Slow, overlapping waves give the drifting curtain look.
            let band = 0.5 + 0.5 * sin(i * 0.09 + t * 0.11) * sin(i * 0.031 - t * 0.07)
            let shimmer = 0.5 + 0.5 * sin(i * 0.7 + t * 1.3)
            let height = 70 + 110 * band + 12 * shimmer
            let sway = 7 * sin(i * 0.21 + t * 0.5)
            ray.layer.bounds.size.height = height
            ray.layer.position.y = top + sway * 0.4
            ray.layer.opacity = Float(max(0, band * band) * (0.55 + 0.45 * shimmer) * 0.75)
        }
        CATransaction.commit()
    }

    func close() {
        view.stop()
        view.onFrame = nil
        window.orderOut(nil)
        window.close()
    }
}

/// Soft vertical streaks: transparent at the edges, glowing green at the bottom, tinted towards the top.
@MainActor
final class AuroraArt {
    static let shared = AuroraArt()

    let rays: [CGImage]

    private init() {
        let tints: [(String, String)] = [("#3DFF9A", "#2FD9C8"), ("#30E6C0", "#4AA8FF"), ("#62F2A2", "#B07CFF")]
        rays = tints.compactMap { Self.ray(bottom: $0.0, top: $0.1) }
    }

    private static func ray(bottom: String, top: String) -> CGImage? {
        let w = 48, h = 160
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let maskCtx = CGContext(data: nil, width: w, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let b = NSColor(hex: bottom), let t = NSColor(hex: top)
        else { return nil }

        // Horizontal soft edges (a gentle bell curve) used as a mask.
        if let pixels = maskCtx.data?.assumingMemoryBound(to: UInt8.self) {
            for x in 0..<w {
                let u = (Double(x) + 0.5) / Double(w) * 2 - 1
                pixels[x] = UInt8(max(0, min(255, exp(-u * u * 3.2) * 255)))
            }
        }
        guard let mask = maskCtx.makeImage() else { return nil }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.clip(to: rect, mask: mask)

        // Vertical colour: bright at the bottom of the curtain, fading out towards the top.
        let colours = [
            b.withAlphaComponent(0.0).cgColor,
            b.withAlphaComponent(0.9).cgColor,
            b.mixed(with: t, 0.5).withAlphaComponent(0.55).cgColor,
            t.withAlphaComponent(0.22).cgColor,   // a faint glow right up behind the menu bar
        ] as CFArray
        if let g = CGGradient(colorsSpace: space, colors: colours, locations: [0, 0.12, 0.5, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: h), options: [])
        }
        return ctx.makeImage()
    }
}
