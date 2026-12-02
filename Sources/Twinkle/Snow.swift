import AppKit
import QuartzCore

/// What should be falling right now (worked out by the app delegate).
struct EffectsConfig: Equatable {
    var enabled: Bool
    var style: SnowStyle
    var kind: ParticleKind
    /// Light colours, used by the fireworks and coloured snow.
    var colors: [String]
    /// On the desktop only, behind app windows (so nothing settles on them).
    var behindWindows = false
    /// Snow settles along the top of the Dock.
    var onDock = false
}

/// Anything that can fill a screen-sized overlay: snow, leaves, hearts or fireworks.
@MainActor
protocol ParticleScene: AnyObject {
    var layer: CALayer { get }
    var isStopping: Bool { get set }
    func update(style: SnowStyle, colors: [NSColor])
    func setLedges(_ ledges: [WindowLedge])
    /// Returns false once the scene has stopped and everything has finished.
    func step(time: Double, dt: CGFloat, mouse: CGPoint?) -> Bool
}

/// Runs the falling effect on every display, behind the Dock and menu bar.
@MainActor
final class SnowController: NSObject {
    private let settings: AppSettings
    private var overlays: [CGDirectDisplayID: SnowOverlay] = [:]
    private var ledgeTimer: Timer?
    /// Windows are checked 5 times a second while things are changing, and less often once
    /// they've stayed put for a couple of seconds. (Windows with snow on them are followed every
    /// frame anyway, so a drag is never missed.)
    private var ledgeInterval: TimeInterval = 0.2
    private var lastLedges: [CGWindowID: CGRect] = [:]
    private var quietChecks = 0
    private var current: EffectsConfig?
    private var powerSaving = false
    private var hidden = true

    init(settings: AppSettings) {
        self.settings = settings
        super.init()
    }

    func refresh(config: EffectsConfig, powerSaving: Bool, hidden: Bool, suspended: Bool = false, force: Bool = false) {
        let kindChanged = current.map { $0.kind != config.kind || $0.behindWindows != config.behindWindows } ?? false
        current = config
        self.powerSaving = powerSaving
        self.hidden = hidden

        if config.enabled {
            var keep = Set<CGDirectDisplayID>()
            for screen in NSScreen.screens {
                guard let id = screen.displayID else { continue }
                keep.insert(id)
                if let existing = overlays[id], !force, !kindChanged {
                    existing.update(style: config.style, colors: colors(config))
                    existing.resume()
                } else {
                    overlays[id]?.close()
                    let overlay = SnowOverlay(screen: screen, config: config, colors: colors(config))
                    overlay.onFinished = { [weak self, weak overlay] in
                        guard let self, let overlay else { return }
                        overlay.close()
                        if self.overlays[id] === overlay { self.overlays[id] = nil }
                        if self.overlays.isEmpty { self.stopLedgeTracking() }
                    }
                    overlays[id] = overlay
                }
            }
            for (id, overlay) in overlays where !keep.contains(id) {
                overlay.close()
                overlays[id] = nil
            }
            startLedgeTracking()
        } else {
            // Let what's already falling finish its journey, and the drifts melt.
            overlays.values.forEach { $0.letItStop() }
        }
        for overlay in overlays.values {
            overlay.setPowerSaving(powerSaving)
            overlay.hideFromCapture(hidden)
            overlay.setSuspended(suspended)
        }
    }

    private func colors(_ config: EffectsConfig) -> [NSColor] {
        let c = config.colors.compactMap { NSColor(hex: $0) }
        return c.isEmpty ? [.white] : c
    }

    // MARK: Window tracking

    private func startLedgeTracking() {
        // (Also tracks the Dock, when snow settles on it.)
        if ledgeTimer == nil { scheduleLedgeChecks(every: 0.2) }
        updateLedges()
    }

    private func scheduleLedgeChecks(every interval: TimeInterval) {
        ledgeTimer?.invalidate()
        ledgeInterval = interval
        ledgeTimer = Timer.scheduledTimer(timeInterval: interval, target: self, selector: #selector(updateLedges),
                                          userInfo: nil, repeats: true)
        ledgeTimer?.tolerance = interval / 4
    }

    private func stopLedgeTracking() {
        ledgeTimer?.invalidate()
        ledgeTimer = nil
    }

    @objc private func updateLedges() {
        guard !overlays.isEmpty, let config = current else { stopLedgeTracking(); return }
        let wanted = config.kind == .snow && config.style.settlesOnWindows && !config.behindWindows
        var ledges = wanted ? WindowLedges.current(maxDepth: CGFloat(config.style.drift) + 4) : []
        if config.kind == .snow, config.onDock, !config.behindWindows, let dock = DockShape.current() {
            let inset = WindowLedges.inset
            ledges.append(WindowLedge(id: WindowLedges.dockID, frame: dock,
                                      visible: [(dock.minX + inset)...(dock.maxX - inset)]))
        }
        overlays.values.forEach { $0.setLedges(ledges) }

        var frames: [CGWindowID: CGRect] = [:]
        for l in ledges { frames[l.id] = l.frame }
        if frames == lastLedges {
            quietChecks += 1
            if quietChecks >= 10, ledgeInterval < 0.6 { scheduleLedgeChecks(every: 0.6) }
        } else {
            quietChecks = 0
            lastLedges = frames
            if ledgeInterval > 0.2 { scheduleLedgeChecks(every: 0.2) }
        }
    }
}

@MainActor
final class SnowOverlay {
    var onFinished: (() -> Void)?
    private let window: OverlayWindow
    private let view: AnimationView
    private let scene: any ParticleScene
    private let start = CACurrentMediaTime()
    private var finished = false

    init(screen: NSScreen, config: EffectsConfig, colors: [NSColor]) {
        // Below the Dock's window level, so effects fall over apps but behind the Dock,
        // or on the desktop only, behind every window.
        let level = config.behindWindows
            ? NSWindow.Level.behindWindows
            : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 2)
        window = OverlayWindow(level: level)
        window.setFrame(screen.frame, display: false)
        view = AnimationView(fps: 60)
        window.contentView = view
        let size = screen.frame.size
        let scale = screen.backingScaleFactor
        if config.kind == .fireworks {
            scene = FireworksField(size: size, style: config.style, colors: colors, scale: scale)
        } else {
            scene = SnowField(size: size, origin: screen.frame.origin, style: config.style,
                              kind: config.kind, scale: scale, colors: colors)
        }
        scene.layer.frame = CGRect(origin: .zero, size: size)
        view.layer?.addSublayer(scene.layer)
        view.onFrame = { [weak self] link in self?.tick(link) }
        window.orderFrontRegardless()
    }

    func update(style: SnowStyle, colors: [NSColor]) { scene.update(style: style, colors: colors) }
    func resume() { scene.isStopping = false }
    func letItStop() { scene.isStopping = true }
    func setLedges(_ ledges: [WindowLedge]) { scene.setLedges(ledges) }
    func setPowerSaving(_ saving: Bool) { view.setFPS(saving ? 30 : 60) }
    func hideFromCapture(_ hidden: Bool) { window.hideFromCapture(hidden) }

    /// Steps aside while an app is full screen, keeping the snow where it lies.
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

    private func tick(_ link: CADisplayLink) {
        guard !finished else { return }
        let m = NSEvent.mouseLocation
        let local = CGPoint(x: m.x - window.frame.minX, y: m.y - window.frame.minY)
        let alive = scene.step(time: CACurrentMediaTime() - start, dt: link.clampedDelta, mouse: local)
        if !alive {
            finished = true
            onFinished?()
        }
    }

    func close() {
        view.stop()
        view.onFrame = nil
        window.orderOut(nil)
        window.close()
    }
}

@MainActor
final class SnowField: ParticleScene {
    let layer = CALayer()
    var isStopping = false

    private struct Flake {
        let layer: CALayer
        var x: CGFloat
        var y: CGFloat
        var push: CGVector = .zero
        var rotation: CGFloat
        var active = true
        /// For snow knocked off a window: that window, so it can't land straight back on it.
        var source: CGWindowID?
        /// A heavy lump of fallen snow: it accelerates with gravity instead of floating down,
        /// and bursts into powder when it lands.
        var clump = false
        var vy: CGFloat = 0
        let seedSize: CGFloat     // 0...1, bigger = nearer
        let seedSpeed: CGFloat
        let swayFreq: CGFloat
        let swayPhase: CGFloat
        let swayAmp: CGFloat
        let spin: CGFloat
        let crystal: Bool
    }

    /// Snow lying on one window's top edge, stored as a height per 2pt column.
    private final class Drift {
        static let column: CGFloat = 2

        let id: CGWindowID
        let isGround: Bool
        var x0: CGFloat
        var y0: CGFloat
        var width: CGFloat
        var heights: [CGFloat]
        /// Visible stretches of the edge, relative to x0 (so they travel with the window).
        var visibleRel: [ClosedRange<CGFloat>] = []
        /// The drawn drift: a soft shadow, holding a white-to-blue gradient cut to the snow's outline.
        let shape = CALayer()
        private let body = CAGradientLayer()
        private let outline = CAShapeLayer()
        var dirty = true
        /// Last time snow landed or was disturbed; the drift keeps compacting for a while after.
        var lastActivity: CFTimeInterval = 0
        /// While the window is moving (and a moment after), the drift pours off.
        var shedUntil: CFTimeInterval = 0
        var velocity: CGVector = .zero
        /// Snow that has slid past each end of the window, waiting to trickle off.
        var spillLeft: CGFloat = 0
        var spillRight: CGFloat = 0
        private let phase1 = Double.random(in: 0...(2 * .pi))
        private let phase2 = Double.random(in: 0...(2 * .pi))
        private let phase3 = Double.random(in: 0...(2 * .pi))

        init(id: CGWindowID, x0: CGFloat, y0: CGFloat, width: CGFloat, scale: CGFloat, isGround: Bool = false) {
            self.id = id
            self.isGround = isGround
            self.x0 = x0
            self.y0 = y0
            self.width = width
            self.heights = Array(repeating: 0, count: Int(width / Drift.column) + 1)
            // Bright on top, shading to a cool blue-grey underneath, so it reads as a soft mound of snow.
            let deep: CGFloat = isGround ? 0.78 : 0.84
            body.colors = [
                NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.98).cgColor,
                NSColor(srgbRed: 0.95, green: 0.97, blue: 1, alpha: 0.97).cgColor,
                NSColor(srgbRed: deep, green: deep + 0.05, blue: 0.96, alpha: 0.97).cgColor,
            ]
            body.locations = [0, 0.5, 1]
            body.startPoint = CGPoint(x: 0.5, y: 1)   // top
            body.endPoint = CGPoint(x: 0.5, y: 0)     // bottom
            body.contentsScale = scale
            outline.fillColor = NSColor.white.cgColor
            outline.contentsScale = scale
            body.mask = outline
            shape.addSublayer(body)
            shape.shadowColor = NSColor(srgbRed: 0.2, green: 0.3, blue: 0.5, alpha: 1).cgColor
            shape.shadowOpacity = 0.22
            shape.shadowRadius = 1.5
            shape.shadowOffset = .zero
        }

        /// Shows `path` (in field coordinates).
        func draw(_ path: CGPath) {
            let box = path.boundingBoxOfPath
            guard !box.isNull, box.width > 0, box.height > 0 else {
                outline.path = nil
                shape.shadowPath = nil
                body.isHidden = true
                return
            }
            body.isHidden = false
            let frame = box.insetBy(dx: -2, dy: -2)
            body.frame = frame
            outline.frame = CGRect(origin: .zero, size: frame.size)
            var shift = CGAffineTransform(translationX: -frame.minX, y: -frame.minY)
            outline.path = path.copy(using: &shift)
            shape.shadowPath = path
        }

        /// A little permanent unevenness in the surface, so the top isn't perfectly smooth.
        func lump(_ k: Int) -> CGFloat {
            let x = Double(k)
            return CGFloat(0.45 * sin(x * 0.23 + phase3) * sin(x * 0.11 + phase1) + 0.25 * sin(x * 0.41 + phase2))
        }

        /// Full drifts rise and fall along their length instead of forming a flat slab.
        func capFactor(_ k: Int) -> CGFloat {
            let x = Double(k)
            let wave = 0.6 * sin(x * 0.09 + phase1) * cos(x * 0.031 + phase2) + 0.4 * sin(x * 0.047 + phase3)
            return CGFloat(0.55 + 0.45 * (0.5 + 0.5 * wave))
        }

        /// Moves the drift with its window. Returns true if it actually moved.
        @discardableResult
        func move(x0 nx: CGFloat, y0 ny: CGFloat, width nw: CGFloat) -> Bool {
            let moved = abs(nx - x0) > 0.5 || abs(ny - y0) > 0.5 || abs(nw - width) > 0.5
            guard moved else { return false }
            if abs(nw - width) > 0.5 {
                // Stretch the existing snow to the new width.
                let old = heights
                let count = Int(nw / Drift.column) + 1
                var fresh = [CGFloat](repeating: 0, count: count)
                if old.count > 1 && count > 1 {
                    for k in 0..<count {
                        let p = CGFloat(k) * CGFloat(old.count - 1) / CGFloat(count - 1)
                        let i = min(old.count - 2, Int(p))
                        let f = p - CGFloat(i)
                        fresh[k] = old[i] * (1 - f) + old[i + 1] * f
                    }
                }
                heights = fresh
                width = nw
            }
            x0 = nx
            y0 = ny
            dirty = true
            return true
        }

        func column(at x: CGFloat) -> Int { Int(((x - x0) / Drift.column).rounded()) }

        func height(at x: CGFloat) -> CGFloat {
            let i = column(at: x)
            return heights.indices.contains(i) ? heights[i] : 0
        }

        func isVisible(_ x: CGFloat) -> Bool {
            let r = x - x0
            return visibleRel.contains { $0.contains(r) }
        }

        var volume: CGFloat { heights.reduce(0, +) * Drift.column }
    }

    private enum Fate { case falling, landed, gone }

    private var flakes: [Flake] = []
    private var debris: [Flake] = []          // snow knocked off a window; never respawns
    private var drifts: [CGWindowID: Drift] = [:]
    private var driftList: [Drift] = []
    private let driftGroup = CALayer()
    private var style: SnowStyle
    /// The lights' colours, for coloured snow.
    private var colours: [NSColor]
    private let kind: ParticleKind
    private let size: CGSize
    private let origin: CGPoint
    private let scale: CGFloat
    private var now: CFTimeInterval = CACurrentMediaTime()
    private var renderClock: CGFloat = 0
    private static let groundID = CGWindowID.max

    // Shake-the-pointer gusts
    private var lastMouse: CGPoint?
    private var lastDirection: CGFloat = 0
    private var reversals: [CFTimeInterval] = []
    private var gustCooldown: CFTimeInterval = 0
    private var gust: CGVector = .zero

    // The pointer's own movement, so flakes can be dragged along in its wake
    private var lastPointer: CGPoint?
    private var pointerVelocity = CGVector.zero

    // Visitors
    private var robin: RobinVisitor?
    private var snowman: SnowmanBuilder?

    /// Angle of repose: no slope steeper than about 31°.
    private let maxStep = Drift.column * 0.6

    init(size: CGSize, origin: CGPoint, style: SnowStyle, kind: ParticleKind, scale: CGFloat, colors: [NSColor] = []) {
        self.size = size
        self.origin = origin
        self.style = style
        self.colours = colors
        self.kind = kind
        self.scale = scale
        layer.masksToBounds = true
        layer.addSublayer(driftGroup)
        syncFlakeCount(initial: true)
        syncGround()
        if kind == .snow {
            let man = SnowmanBuilder(size: size, scale: scale)
            layer.addSublayer(man.layer)
            snowman = man
            let bird = RobinVisitor(size: size, scale: scale)
            layer.addSublayer(bird.layer)
            robin = bird
            bird.provider = self
        }
    }

    func update(style: SnowStyle, colors: [NSColor]) {
        // A new flake style or colour means drawing every flake afresh.
        let newLook = style.flakeShape != self.style.flakeShape || style.colourful != self.style.colourful
            || (style.colourful && colors.map(\.hexString) != colours.map(\.hexString))
        guard style != self.style || newLook else { return }
        self.style = style
        colours = colors
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if newLook {
            for f in flakes { f.layer.removeFromSuperlayer() }
            flakes.removeAll()
            syncFlakeCount(initial: true)
        }
        syncFlakeCount(initial: false)
        for f in flakes { applyLook(f) }
        syncGround()
        for d in driftList {
            let cap = self.cap(for: d)
            for k in d.heights.indices where d.heights[k] > cap * d.capFactor(k) {
                d.heights[k] = cap * d.capFactor(k)
            }
            render(d)
        }
        CATransaction.commit()
    }

    private var settles: Bool { kind == .snow }

    private func cap(for d: Drift) -> CGFloat {
        CGFloat(d.isGround ? style.groundDepth : style.drift)
    }

    /// Snow along the bottom of the screen, behind the Dock.
    private func syncGround() {
        let wanted = settles && style.groundSnow
        if wanted, drifts[Self.groundID] == nil {
            let g = Drift(id: Self.groundID, x0: 0, y0: 0, width: size.width, scale: scale, isGround: true)
            g.visibleRel = [0...size.width]
            driftGroup.addSublayer(g.shape)
            drifts[Self.groundID] = g
            driftList = Array(drifts.values)
        } else if !wanted, let g = drifts[Self.groundID] {
            g.shape.removeFromSuperlayer()
            drifts[Self.groundID] = nil
            driftList = Array(drifts.values)
        }
    }

    // MARK: Flakes

    private var targetCount: Int {
        let area = Double(size.width * size.height)
        return min(900, max(0, Int(style.amount * area * 0.00022)))
    }

    private func syncFlakeCount(initial: Bool) {
        let target = targetCount
        while flakes.count > target {
            flakes.removeLast().layer.removeFromSuperlayer()
        }
        while flakes.count < target {
            let f = makeFlake(crystal: kind != .snow || Double.random(in: 0...1) < style.flakeShape.shapedShare,
                              initial: initial)
            layer.addSublayer(f.layer)
            applyLook(f)
            flakes.append(f)
        }
    }

    private func makeFlake(crystal: Bool, initial: Bool) -> Flake {
        let l = CALayer()
        switch kind {
        case .leaves: l.contents = SnowArt.shared.leaves.randomElement()
        case .hearts: l.contents = SnowArt.shared.hearts.randomElement()
        case .snow, .fireworks:
            var image = crystal ? SnowArt.shared.image(for: style.flakeShape) : SnowArt.shared.dot
            if kind == .snow, style.colourful, let tint = colours.randomElement() {
                image = SnowArt.shared.tinted(image, tint)
            }
            l.contents = image
        }
        l.contentsScale = scale
        let startY = initial
            ? size.height + CGFloat.random(in: 0...(size.height * 0.9))
            : size.height + CGFloat.random(in: 0...40)
        return Flake(
            layer: l,
            x: CGFloat.random(in: 0...size.width),
            y: startY,
            rotation: CGFloat.random(in: 0...(.pi * 2)),
            seedSize: CGFloat.random(in: 0...1),
            seedSpeed: CGFloat.random(in: 0.8...1.2),
            swayFreq: CGFloat.random(in: 0.4...1.3),
            swayPhase: CGFloat.random(in: 0...(.pi * 2)),
            swayAmp: CGFloat.random(in: 8...26) * (kind == .leaves ? 2.4 : 1),
            spin: CGFloat.random(in: -0.8...0.8) * (kind == .leaves ? 3 : kind == .hearts ? 0.5 : 1),
            crystal: crystal
        )
    }

    private func diameter(_ f: Flake) -> CGFloat {
        let base: CGFloat
        switch kind {
        case .leaves: base = 11 + f.seedSize * 11
        case .hearts: base = 7 + f.seedSize * 9
        case .snow, .fireworks: base = f.crystal ? 9 + f.seedSize * 9 : 2.4 + f.seedSize * 6.2
        }
        return base * CGFloat(style.flakeSize)
    }

    private func fallSpeed(_ f: Flake) -> CGFloat {
        let base: CGFloat
        switch kind {
        case .leaves: base = 14 + f.seedSize * 22
        case .hearts: base = 16 + f.seedSize * 20
        case .snow, .fireworks: base = 22 + f.seedSize * 48
        }
        return base * f.seedSpeed * CGFloat(style.speed)
    }

    private func applyLook(_ f: Flake) {
        let d = diameter(f)
        f.layer.bounds = CGRect(x: 0, y: 0, width: d, height: d)
        let base: CGFloat = kind == .snow ? 0.45 + 0.5 * f.seedSize : 0.75 + 0.25 * f.seedSize
        f.layer.opacity = Float(base)
    }

    private func respawn(_ f: inout Flake) {
        f.active = true
        f.layer.isHidden = false
        f.y = size.height + CGFloat.random(in: 0...40)
        f.x = CGFloat.random(in: 0...size.width)
        f.push = .zero
    }

    private func place(_ f: Flake) {
        f.layer.position = CGPoint(x: f.x, y: f.y)
        if f.crystal { f.layer.setAffineTransform(CGAffineTransform(rotationAngle: f.rotation)) }
    }

    // MARK: Frame

    /// Advances the snow. Returns false once it has stopped, every flake has landed and the drifts have melted.
    func step(time: Double, dt: CGFloat, mouse: CGPoint?) -> Bool {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        now = CACurrentMediaTime()
        let t = CGFloat(time)
        let pointer = style.interactsWithPointer ? mouse : nil
        let decay = pow(0.02, dt)
        var anyActive = false

        followWindows(dt: dt)
        detectShake(mouse: mouse, dt: dt)
        gust = gust * pow(0.3, dt)
        if let m = pointer, let last = lastPointer, dt > 0 {
            let v = CGVector(dx: (m.x - last.x) / dt, dy: (m.y - last.y) / dt)
            pointerVelocity = pointerVelocity * 0.6 + v * 0.4
        } else {
            pointerVelocity = .zero
        }
        lastPointer = pointer

        for i in flakes.indices {
            var f = flakes[i]
            if !f.active {
                if isStopping { continue }
                respawn(&f)   // snow was turned back on
            }
            anyActive = true
            if advance(&f, t: t, dt: dt, pointer: pointer, decay: decay) != .falling {
                if isStopping {
                    f.active = false
                    f.layer.isHidden = true
                } else {
                    respawn(&f)
                }
            }
            place(f)
            flakes[i] = f
        }

        var i = 0
        while i < debris.count {
            var f = debris[i]
            if advance(&f, t: t, dt: dt, pointer: pointer, decay: decay) == .falling {
                place(f)
                debris[i] = f
                i += 1
            } else {
                f.layer.removeFromSuperlayer()
                debris.remove(at: i)
            }
        }

        if let m = pointer {
            for d in driftList { brush(d, pointer: m, dt: dt) }
        }
        if isStopping { melt(by: 5 * dt) }
        stepVisitors(dt: dt, mouse: mouse)

        // Drifts settle and redraw ~30 times a second; a drift pouring off a moving window every frame.
        renderClock += dt
        let tickNow = renderClock >= 1.0 / 30
        if tickNow { renderClock = 0 }
        for d in driftList {
            if now < d.shedUntil {
                shed(d, dt: dt)
                render(d)
            } else if tickNow {
                if now - d.lastActivity < 2.5 { compact(d) }
                trickle(d)
                if d.dirty { render(d) }
            }
        }

        let driftsLeft = driftList.contains { $0.volume > 0.5 }
        return !isStopping || anyActive || !debris.isEmpty || driftsLeft
    }

    private func advance(_ f: inout Flake, t: CGFloat, dt: CGFloat, pointer: CGPoint?, decay: CGFloat) -> Fate {
        // Light flakes are carried by the air more than big, heavy ones.
        let carry = f.clump ? 0.25 : 1.3 - 0.6 * f.seedSize
        let air = windField(x: f.x, y: f.y, t: t)
        var vx = air * carry + gust.dx * carry
        var vy: CGFloat

        if f.clump {
            // Lumps of snow drop like stones: gravity, with drag capping the speed.
            f.vy = min(f.vy + 900 * dt, 430)
            vy = -f.vy
        } else {
            vy = -fallSpeed(f) + liftField(x: f.x, t: t) * carry
            // A slow sideways sway, plus a quick flutter that small flakes feel most.
            vx += sin(t * f.swayFreq + f.swayPhase) * f.swayAmp * 0.6
            vx += 30 * sin(t * (3 + f.swayFreq * 3) + f.swayPhase * 2.7) * (1 - f.seedSize * 0.5)
        }
        vy += gust.dy * 0.5 * carry

        if let m = pointer {
            let dx = f.x - m.x
            let dy = f.y - m.y
            let d2 = dx * dx + dy * dy
            let radius: CGFloat = 90
            if d2 < radius * radius {
                let d = max(d2.squareRoot(), 1)
                let falloff = 1 - d / radius
                let weight: CGFloat = f.clump ? 0.3 : 1
                // A gentle push away from the pointer…
                let k = falloff * 700 * dt / d * weight
                f.push.dx += dx * k
                f.push.dy += dy * k
                // …and, when it's moving, the air it drags along carries the flakes with it.
                let speed = pointerVelocity.length
                if speed > 30 {
                    let pull = min(1, 6 * dt) * falloff * falloff * weight
                    f.push.dx += (pointerVelocity.dx * 0.6 - f.push.dx) * pull
                    f.push.dy += (pointerVelocity.dy * 0.6 - f.push.dy) * pull
                }
            }
        }
        f.push = f.push * (f.clump ? pow(0.25, dt) : decay)

        let previousY = f.y
        f.x += (vx + f.push.dx) * dt
        f.y += (vy + f.push.dy) * dt
        // Crystals spin, wobbling as they go.
        f.rotation += (f.spin + 1.4 * sin(t * 2.1 + f.swayPhase)) * dt

        let w = size.width
        if f.x < -20 { f.x += w + 40 } else if f.x > w + 20 { f.x -= w + 40 }

        if settles, let target = landingDrift(x: f.x, from: previousY, to: f.y, source: f.source) {
            let d = diameter(f)
            // The ground fills slowly, over the course of a snowy afternoon.
            let density: CGFloat = f.clump ? 0.45 : (f.crystal ? 0.15 : 0.3)
            let volume = density * d * d * (target.isGround ? 0.35 : 1)
            deposit(on: target, at: f.x, volume: volume, radius: max(6, d * 2.2))
            if f.clump { puff(at: CGPoint(x: f.x, y: target.y0 + target.height(at: f.x))) }
            return .landed
        }
        return f.y < -20 ? .gone : .falling
    }

    /// Sideways air movement: the wind setting, a breeze that comes and goes,
    /// and slow eddies drifting across the screen so nearby flakes move together.
    private func windField(x: CGFloat, y: CGFloat, t: CGFloat) -> CGFloat {
        let wind = CGFloat(style.wind)
        let breeze = 1 + 0.45 * sin(t * 0.13) * sin(t * 0.047 + 1.3)
        let eddies = 16 * sin(x * 0.004 + t * 0.35) * cos(y * 0.006 - t * 0.21)
            + 8 * sin((x + y) * 0.011 + t * 0.9)
        return wind * 70 * breeze + eddies * (0.6 + 0.6 * abs(wind))
    }

    /// Up- and down-draughts: now and then flakes hang in the air for a moment.
    private func liftField(x: CGFloat, t: CGFloat) -> CGFloat {
        7 * sin(x * 0.008 + t * 0.5) * sin(t * 0.23 + x * 0.002)
    }

    /// A lump of snow hitting something bursts into a little powder.
    private func puff(at p: CGPoint) {
        for _ in 0..<Int.random(in: 3...5) {
            addDebris(x: p.x + CGFloat.random(in: -4...4), y: p.y + 2, source: nil,
                      kick: CGVector(dx: CGFloat.random(in: -70...70), dy: CGFloat.random(in: 30...110)))
        }
    }

    // MARK: Windows

    private func geometry(for frame: CGRect) -> (x0: CGFloat, y0: CGFloat, width: CGFloat) {
        (frame.minX + WindowLedges.inset - origin.x, frame.maxY - origin.y, frame.width - 2 * WindowLedges.inset)
    }

    /// Called a few times a second with every window, to add/remove drifts and update what's hidden.
    func setLedges(_ ledges: [WindowLedge]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        var seen = Set<CGWindowID>()
        for l in ledges {
            let g = geometry(for: l.frame)
            guard g.width > 20, g.y0 > 0, g.y0 < size.height + 60, g.x0 < size.width, g.x0 + g.width > 0 else { continue }
            seen.insert(l.id)

            let d: Drift
            if let existing = drifts[l.id] {
                d = existing
                if d.move(x0: g.x0, y0: g.y0, width: g.width), d.volume > 0.5 {
                    // Caught a move the per-frame tracking missed.
                    d.velocity = .zero
                    d.shedUntil = now + 0.3
                }
            } else {
                d = Drift(id: l.id, x0: g.x0, y0: g.y0, width: g.width, scale: scale)
                driftGroup.addSublayer(d.shape)
                drifts[l.id] = d
            }
            let rel = l.visible.map { ($0.lowerBound - origin.x - d.x0)...($0.upperBound - origin.x - d.x0) }
            if rel != d.visibleRel {
                d.visibleRel = rel
                d.dirty = true
            }
        }
        // Closed, minimised or on another Space: its snow goes with it.
        for (id, d) in drifts where !seen.contains(id) && !d.isGround {
            d.shape.removeFromSuperlayer()
            drifts[id] = nil
        }
        driftList = Array(drifts.values)
        for d in driftList where d.dirty { render(d) }
    }

    /// Every frame, re-reads the position of each window that has snow on it, so its drift
    /// moves with the window and starts pouring off the instant the window is dragged.
    private func followWindows(dt: CGFloat) {
        let snowy = driftList.filter { !$0.isGround && $0.volume > 0.5 }
        guard !snowy.isEmpty else { return }
        let frames = WindowLedges.frames(for: snowy.map(\.id))
        for d in snowy {
            guard let frame = frames[d.id] else { continue }
            let g = geometry(for: frame)
            let oldX = d.x0
            let oldY = d.y0
            if d.move(x0: g.x0, y0: g.y0, width: g.width) {
                let v = CGVector(dx: (g.x0 - oldX) / dt, dy: (g.y0 - oldY) / dt)
                // Smooth the velocity a little; window-server positions arrive in uneven steps.
                d.velocity = d.velocity * 0.5 + v * 0.5
                d.shedUntil = now + 0.3
            }
        }
    }

    // MARK: Visitors

    private func stepVisitors(dt: CGFloat, mouse: CGPoint?) {
        robin?.step(dt: dt, mouse: mouse, enabled: style.robin && !isStopping)

        guard let snowman else { return }
        var fullness: CGFloat = 0
        var groundY: CGFloat = 0
        if let ground = drifts[Self.groundID] {
            let c = ground.column(at: snowman.standX)
            let lo = max(0, c - 20)
            let hi = min(ground.heights.count - 1, c + 20)
            if lo <= hi {
                var sum: CGFloat = 0
                for k in lo...hi { sum += ground.heights[k] }
                fullness = sum / CGFloat(hi - lo + 1) / max(1, cap(for: ground))
            }
            groundY = ground.y0 + ground.height(at: snowman.standX)
        }
        let event = snowman.step(dt: dt, fullness: fullness, groundY: groundY,
                                 enabled: style.snowman && style.groundSnow, mouse: mouse)
        if case let .knockedDown(point, away)? = event {
            // A puff of snow flies off; it lands again as a little heap.
            for _ in 0..<70 {
                let x = snowman.standX + CGFloat.random(in: -30...30)
                let y = groundY + CGFloat.random(in: 10...110)
                addDebris(x: x, y: y, source: nil,
                          kick: CGVector(dx: away.dx * CGFloat.random(in: 80...260) + CGFloat.random(in: -40...40),
                                         dy: CGFloat.random(in: 40...200)))
            }
            _ = point
        }
    }

    // MARK: Gusts

    /// Shake the pointer quickly from side to side for a gust of wind.
    private func detectShake(mouse: CGPoint?, dt: CGFloat) {
        guard style.gusts, let m = mouse else {
            lastMouse = mouse
            return
        }
        defer { lastMouse = m }
        guard let p = lastMouse, dt > 0 else { return }
        let vx = (m.x - p.x) / dt
        if abs(vx) > 900 {
            let direction: CGFloat = vx > 0 ? 1 : -1
            if lastDirection != 0 && direction != lastDirection { reversals.append(now) }
            lastDirection = direction
        }
        reversals.removeAll { now - $0 > 0.9 }
        if reversals.count >= 3 && now > gustCooldown {
            reversals.removeAll()
            gustCooldown = now + 1.5
            startGust(direction: lastDirection)
        }
    }

    private func startGust(direction: CGFloat) {
        gust = CGVector(dx: direction * 650, dy: 70)
        guard settles else { return }
        for d in driftList where d.volume > 0.5 {
            if d.isGround {
                blow(d, fraction: 0.35, direction: direction)
            } else {
                d.velocity = CGVector(dx: direction * 500, dy: 120)
                d.shedUntil = now + 0.45
            }
        }
    }

    /// A gust lifts the top layer off the ground snow.
    private func blow(_ d: Drift, fraction: CGFloat, direction: CGFloat) {
        let before = d.volume
        for k in d.heights.indices { d.heights[k] *= (1 - fraction) }
        d.lastActivity = now
        d.dirty = true
        let count = min(160, Int((before - d.volume) / 6))
        for _ in 0..<count {
            let k = Int.random(in: d.heights.indices)
            let x = d.x0 + CGFloat(k) * Drift.column
            addDebris(x: x, y: d.y0 + CGFloat.random(in: 0...max(1, d.heights[k])), source: d.id,
                      kick: CGVector(dx: direction * CGFloat.random(in: 250...500), dy: CGFloat.random(in: 60...180)))
        }
    }

    // MARK: Drifts

    private func landingDrift(x: CGFloat, from y0: CGFloat, to y1: CGFloat, source: CGWindowID?) -> Drift? {
        guard y1 < y0 else { return nil }
        for d in driftList {
            guard x >= d.x0, x <= d.x0 + d.width,
                  y1 < d.y0 + cap(for: d) + 2, y0 >= d.y0,
                  d.id != source, now >= d.shedUntil
            else { continue }
            let surface = d.y0 + d.height(at: x)
            if y0 >= surface && y1 < surface && d.isVisible(x) { return d }
        }
        return nil
    }

    private func deposit(on d: Drift, at x: CGFloat, volume: CGFloat, radius: CGFloat) {
        let cw = Drift.column
        // Wind skims fresh snow along the surface, building deeper drifts downwind.
        let skim = CGFloat(style.wind) * 70 * 0.12 * CGFloat.random(in: 0...1)
        let c = d.column(at: x + skim)
        let rc = max(2, Int(radius / cw))
        // A soft, wide bell rather than a spike.
        var weights = [CGFloat](repeating: 0, count: 2 * rc + 1)
        var total: CGFloat = 0
        for j in -rc...rc {
            let w = 0.5 + 0.5 * cos(CGFloat.pi * CGFloat(j) / CGFloat(rc + 1))
            weights[j + rc] = w
            total += w
        }
        for j in -rc...rc {
            let k = c + j
            guard d.heights.indices.contains(k) else { continue }
            d.heights[k] += volume * weights[j + rc] / (total * cw)
        }
        settle(d, around: c, span: rc + 12)
        d.lastActivity = now
        d.dirty = true
    }

    /// Lets snow slide downhill until no slope is steeper than the angle of repose, and caps the depth.
    /// Snow that slides past either end of the window falls away.
    private func settle(_ d: Drift, around c: Int, span: Int) {
        let n = d.heights.count
        guard n > 0 else { return }
        let cap = self.cap(for: d)
        let lo = max(0, c - span)
        let hi = min(n - 1, c + span)
        guard lo <= hi else { return }

        for _ in 0..<4 {
            if !d.isGround {
                if lo == 0, d.heights[0] > maxStep {
                    d.spillLeft += (d.heights[0] - maxStep) * Drift.column
                    d.heights[0] = maxStep
                }
                if hi == n - 1, d.heights[n - 1] > maxStep {
                    d.spillRight += (d.heights[n - 1] - maxStep) * Drift.column
                    d.heights[n - 1] = maxStep
                }
            }
            for k in lo..<hi {
                let diff = d.heights[k] - d.heights[k + 1]
                if diff > maxStep {
                    let m = (diff - maxStep) / 2
                    d.heights[k] -= m
                    d.heights[k + 1] += m
                } else if -diff > maxStep {
                    let m = (-diff - maxStep) / 2
                    d.heights[k + 1] -= m
                    d.heights[k] += m
                }
            }
            for k in lo...hi where d.heights[k] > cap * d.capFactor(k) {
                d.heights[k] = cap * d.capFactor(k)
            }
        }
    }

    /// Fresh snow slowly evens out, like it does when it compacts. Keeps the ends tapered.
    private func compact(_ d: Drift) {
        let h = d.heights
        let n = h.count
        guard n > 2 else { return }
        var out = h
        let a: CGFloat = 0.12
        for k in 0..<n {
            let left = k > 0 ? h[k - 1] : h[k]
            let right = k < n - 1 ? h[k + 1] : h[k]
            out[k] = h[k] + a * (left + right - 2 * h[k])
        }
        for k in 0..<(d.isGround ? 0 : min(n / 2, 30)) {
            let limit = CGFloat(k + 1) * maxStep
            if out[k] > limit {
                d.spillLeft += (out[k] - limit) * Drift.column
                out[k] = limit
            }
            if out[n - 1 - k] > limit {
                d.spillRight += (out[n - 1 - k] - limit) * Drift.column
                out[n - 1 - k] = limit
            }
        }
        d.heights = out
        d.dirty = true
    }

    /// Snow that has slid past the end of a window drops off it in little lumps.
    private func trickle(_ d: Drift) {
        guard !d.isGround else { return }
        let lump: CGFloat = 14
        for left in [true, false] {
            let spill = left ? d.spillLeft : d.spillRight
            guard spill >= lump else { continue }
            let x = left ? d.x0 - 1 : d.x0 + d.width + 1
            let edge = left ? d.x0 + 2 : d.x0 + d.width - 2
            if d.isVisible(edge) {
                let kick = CGVector(dx: (left ? -1 : 1) * CGFloat.random(in: 8...30), dy: CGFloat.random(in: 0...12))
                addDebris(x: x, y: d.y0 + d.height(at: edge), source: d.id, kick: kick, clump: true)
            }
            if left { d.spillLeft -= lump } else { d.spillRight -= lump }
        }
        // Don't let a backlog build up while an end is hidden.
        d.spillLeft = min(d.spillLeft, 60)
        d.spillRight = min(d.spillRight, 60)
    }

    /// While its window moves, a drift pours off as falling snow over about a third of a second.
    private func shed(_ d: Drift, dt: CGFloat) {
        let before = d.volume
        guard before > 0.5 else {
            if before > 0 { for k in d.heights.indices { d.heights[k] = 0 } }
            d.dirty = true
            return
        }
        let original = d.heights
        let keep = pow(0.04, dt / 0.35)
        for k in d.heights.indices { d.heights[k] *= keep }
        if d.volume < 0.5 { for k in d.heights.indices { d.heights[k] = 0 } }
        d.dirty = true

        // Release the lost snow as flakes, from where the snow actually was.
        let released = before - d.volume
        let count = min(32, max(1, Int(released / 9)))
        var cumulative = [CGFloat](repeating: 0, count: original.count)
        var running: CGFloat = 0
        for k in original.indices {
            running += original[k]
            cumulative[k] = running
        }
        guard running > 0 else { return }
        let fling = CGVector(dx: max(-300, min(300, d.velocity.dx * 0.35)),
                             dy: max(-300, min(300, d.velocity.dy * 0.35)))
        for _ in 0..<count {
            let r = CGFloat.random(in: 0..<running)
            var lo = 0
            var hi = cumulative.count - 1
            while lo < hi {
                let mid = (lo + hi) / 2
                if cumulative[mid] < r { lo = mid + 1 } else { hi = mid }
            }
            let x = d.x0 + CGFloat(lo) * Drift.column + CGFloat.random(in: -1...1)
            guard d.isVisible(x) else { continue }
            let y = d.y0 + CGFloat.random(in: 0...max(1, original[lo]))
            addDebris(x: x, y: y, source: d.id,
                      kick: fling + CGVector(dx: CGFloat.random(in: -20...20), dy: CGFloat.random(in: -5...25)),
                      clump: Double.random(in: 0...1) < 0.7)
        }
    }

    /// The pointer brushes snow off where it passes over a drift.
    private func brush(_ d: Drift, pointer m: CGPoint, dt: CGFloat) {
        guard m.x >= d.x0 - 10, m.x <= d.x0 + d.width + 10, d.isVisible(m.x) else { return }
        let h = d.height(at: m.x)
        guard h > 0.6, m.y >= d.y0 - 3, m.y <= d.y0 + h + 8 else { return }

        let c = d.column(at: m.x)
        let rc = 8
        var removed: CGFloat = 0
        let strength = min(1, 14 * dt)   // clears most of the snow under the pointer in ~0.1s
        for j in -rc...rc {
            let k = c + j
            guard d.heights.indices.contains(k) else { continue }
            let w = (0.5 + 0.5 * cos(CGFloat.pi * CGFloat(j) / CGFloat(rc + 1))) * strength
            let take = d.heights[k] * w
            d.heights[k] -= take
            removed += take * Drift.column
        }
        d.lastActivity = now
        d.dirty = true

        let count = min(8, Int(removed / 4))
        for _ in 0..<count {
            addDebris(x: m.x + CGFloat.random(in: -14...14), y: d.y0 + CGFloat.random(in: 0...h), source: d.id,
                      kick: CGVector(dx: CGFloat.random(in: -60...60), dy: CGFloat.random(in: 10...70)),
                      clump: Bool.random())
        }
    }

    private func addDebris(x: CGFloat, y: CGFloat, source: CGWindowID?, kick: CGVector, clump: Bool = false) {
        guard debris.count < 700 else { return }
        var f = makeFlake(crystal: false, initial: false)
        f.x = x
        f.y = y
        f.push = kick
        f.source = source
        f.clump = clump
        if clump { f.vy = max(0, -kick.dy) }
        layer.addSublayer(f.layer)
        applyLook(f)
        if clump {
            let d = diameter(f) * 1.35
            f.layer.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            f.layer.opacity = 0.95
        }
        place(f)
        debris.append(f)
    }

    private func melt(by amount: CGFloat) {
        for d in driftList {
            var changed = false
            for k in d.heights.indices where d.heights[k] > 0 {
                d.heights[k] = max(0, d.heights[k] - amount)
                changed = true
            }
            if changed { d.dirty = true }
        }
    }

    private func render(_ d: Drift) {
        d.dirty = false
        let cw = Drift.column
        let n = d.heights.count
        let path = CGMutablePath()
        guard n > 1 else {
            d.draw(path)
            return
        }

        // Soften the outline (two 5-column box blurs ≈ a gentle bell) so it reads as powder, not spikes.
        var smooth = d.heights
        for _ in 0..<2 {
            let src = smooth
            for k in 0..<n {
                let lo = max(0, k - 2)
                let hi = min(n - 1, k + 2)
                var sum: CGFloat = 0
                for j in lo...hi { sum += src[j] }
                smooth[k] = sum / CGFloat(hi - lo + 1)
            }
        }
        // Then a little texture where the snow is deep enough to show it.
        for k in 0..<n where smooth[k] > 1 {
            smooth[k] = max(0, smooth[k] + d.lump(k) * min(1, smooth[k] / 4))
        }

        for r in d.visibleRel {
            let a = max(r.lowerBound, 0)
            let b = min(r.upperBound, d.width)
            guard b - a > 1 else { continue }
            let ia = Int((a / cw).rounded(.up))
            let ib = min(n - 1, Int((b / cw).rounded(.down)))
            guard ia >= 0, ia < ib else { continue }
            var peak: CGFloat = 0
            for k in ia...ib { peak = max(peak, smooth[k]) }
            guard peak > 0.3 else { continue }

            func point(_ k: Int) -> CGPoint { CGPoint(x: d.x0 + CGFloat(k) * cw, y: d.y0 + smooth[k]) }
            path.move(to: CGPoint(x: d.x0 + a, y: d.y0 - 0.5))
            path.addLine(to: CGPoint(x: d.x0 + a, y: d.y0 + smooth[ia]))
            path.addLine(to: point(ia))
            // Curve through the midpoints for a smooth top.
            for k in ia..<ib {
                let p = point(k)
                let q = point(k + 1)
                path.addQuadCurve(to: CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2), control: p)
            }
            path.addLine(to: point(ib))
            path.addLine(to: CGPoint(x: d.x0 + b, y: d.y0 + smooth[ib]))
            path.addLine(to: CGPoint(x: d.x0 + b, y: d.y0 - 0.5))
            path.closeSubpath()
        }
        d.draw(path)
    }
}

/// Snowflake artwork, drawn in code.
@MainActor
final class SnowArt {
    static let shared = SnowArt()

    let dot: CGImage
    let crystal: CGImage
    let star: CGImage
    let plate: CGImage
    let leaves: [CGImage]
    let hearts: [CGImage]
    private var tints: [String: CGImage] = [:]

    /// A shaped flake in the chosen style. "Soft" snow uses the crystal for its few shaped flakes.
    func image(for shape: FlakeShape) -> CGImage {
        switch shape {
        case .soft, .crystal: return crystal
        case .star: return star
        case .plate: return plate
        case .mixed: return [crystal, star, plate].randomElement()!
        }
    }

    /// A flake in a pale version of one of the lights' colours, so it still reads as snow.
    func tinted(_ image: CGImage, _ colour: NSColor) -> CGImage {
        let key = "\(ObjectIdentifier(image).hashValue)-\(colour.hexString)"
        if let hit = tints[key] { return hit }
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.draw(image, in: rect)
        ctx.setBlendMode(.sourceIn)
        ctx.setFillColor(colour.mixed(with: .white, 0.3).cgColor)
        ctx.fill(rect)
        let result = ctx.makeImage() ?? image
        tints[key] = result
        return result
    }

    private init() {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        func canvas(_ px: Int) -> CGContext {
            CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        }

        // Soft round flake.
        let a = canvas(64)
        let colors = [
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.85),
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0),
        ] as CFArray
        let g = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.45, 1])!
        a.drawRadialGradient(g, startCenter: CGPoint(x: 32, y: 32), startRadius: 0,
                             endCenter: CGPoint(x: 32, y: 32), endRadius: 32, options: [])
        dot = a.makeImage()!

        // Six-armed crystal.
        let c = canvas(96)
        c.translateBy(x: 48, y: 48)
        c.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.95))
        c.setLineCap(.round)
        c.setLineWidth(5)
        for arm in 0..<6 {
            c.saveGState()
            c.rotate(by: CGFloat(arm) * .pi / 3)
            c.move(to: .zero)
            c.addLine(to: CGPoint(x: 0, y: 42))
            for (y, len) in [(18.0, 11.0), (30.0, 8.0)] as [(CGFloat, CGFloat)] {
                c.move(to: CGPoint(x: 0, y: y))
                c.addLine(to: CGPoint(x: -len, y: y + len))
                c.move(to: CGPoint(x: 0, y: y))
                c.addLine(to: CGPoint(x: len, y: y + len))
            }
            c.strokePath()
            c.restoreGState()
        }
        crystal = c.makeImage()!

        // Stellar plate: a six-pointed star with a paler hexagon in the middle.
        let s = canvas(96)
        s.translateBy(x: 48, y: 48)
        let starPath = CGMutablePath()
        for i in 0..<12 {
            let r: CGFloat = i.isMultiple(of: 2) ? 44 : 19
            let a = CGFloat(i) * .pi / 6 + .pi / 2
            let pt = CGPoint(x: cos(a) * r, y: sin(a) * r)
            if i == 0 { starPath.move(to: pt) } else { starPath.addLine(to: pt) }
        }
        starPath.closeSubpath()
        s.addPath(starPath)
        s.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.92))
        s.fillPath()
        s.setStrokeColor(CGColor(srgbRed: 0.86, green: 0.92, blue: 1, alpha: 0.9))
        s.setLineWidth(2)
        for i in 0..<6 {
            let a = CGFloat(i) * .pi / 3 + .pi / 2
            s.move(to: .zero)
            s.addLine(to: CGPoint(x: cos(a) * 36, y: sin(a) * 36))
        }
        s.strokePath()
        star = s.makeImage()!

        // Hexagonal plate with an inner ring and spokes.
        let p = canvas(96)
        p.translateBy(x: 48, y: 48)
        func hexagon(_ r: CGFloat) -> CGPath {
            let h = CGMutablePath()
            for i in 0..<6 {
                let a = CGFloat(i) * .pi / 3 + .pi / 6
                let pt = CGPoint(x: cos(a) * r, y: sin(a) * r)
                if i == 0 { h.move(to: pt) } else { h.addLine(to: pt) }
            }
            h.closeSubpath()
            return h
        }
        p.addPath(hexagon(40))
        p.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.85))
        p.fillPath()
        p.setStrokeColor(CGColor(srgbRed: 0.84, green: 0.9, blue: 1, alpha: 0.95))
        p.setLineWidth(2.5)
        p.addPath(hexagon(25))
        p.strokePath()
        p.setLineWidth(2)
        for i in 0..<6 {
            let a = CGFloat(i) * .pi / 3 + .pi / 6
            p.move(to: .zero)
            p.addLine(to: CGPoint(x: cos(a) * 34, y: sin(a) * 34))
        }
        p.strokePath()
        plate = p.makeImage()!

        // Autumn leaves: a pointed oval with a stem and a paler middle vein.
        leaves = ["#E8742A", "#C8401E", "#E8B23A", "#9A5B2A"].compactMap { hex in
            guard let colour = NSColor(hex: hex) else { return nil }
            let l = canvas(64)
            let leaf = CGMutablePath()
            leaf.move(to: CGPoint(x: 32, y: 4))
            leaf.addCurve(to: CGPoint(x: 32, y: 56), control1: CGPoint(x: 60, y: 20), control2: CGPoint(x: 52, y: 48))
            leaf.addCurve(to: CGPoint(x: 32, y: 4), control1: CGPoint(x: 12, y: 48), control2: CGPoint(x: 4, y: 20))
            l.addPath(leaf)
            l.setFillColor(colour.cgColor)
            l.fillPath()
            l.setStrokeColor(colour.mixed(with: .white, 0.35).cgColor)
            l.setLineWidth(2.5)
            l.setLineCap(.round)
            l.move(to: CGPoint(x: 32, y: 62))
            l.addLine(to: CGPoint(x: 32, y: 10))
            for (y, dx) in [(40.0, 12.0), (28.0, 10.0)] as [(CGFloat, CGFloat)] {
                l.move(to: CGPoint(x: 32, y: y))
                l.addLine(to: CGPoint(x: 32 - dx, y: y - dx * 0.8))
                l.move(to: CGPoint(x: 32, y: y))
                l.addLine(to: CGPoint(x: 32 + dx, y: y - dx * 0.8))
            }
            l.strokePath()
            return l.makeImage()
        }

        // Hearts: two circles and a point.
        hearts = ["#FF3B6B", "#FF8FB0", "#E0115F"].compactMap { hex in
            guard let colour = NSColor(hex: hex) else { return nil }
            let h = canvas(64)
            h.setFillColor(colour.cgColor)
            h.fillEllipse(in: CGRect(x: 8, y: 26, width: 28, height: 28))
            h.fillEllipse(in: CGRect(x: 28, y: 26, width: 28, height: 28))
            h.move(to: CGPoint(x: 9.2, y: 34))
            h.addLine(to: CGPoint(x: 54.8, y: 34))
            h.addLine(to: CGPoint(x: 32, y: 6))
            h.closePath()
            h.fillPath()
            h.setFillColor(NSColor.white.withAlphaComponent(0.45).cgColor)
            h.fillEllipse(in: CGRect(x: 15, y: 38, width: 9, height: 7))
            return h.makeImage()
        }
    }
}

// MARK: - Where the robin can land

extension SnowField: PerchProvider {
    func perches() -> [Perch] {
        var result: [Perch] = []
        for d in driftList {
            var ranges: [ClosedRange<CGFloat>] = []
            var runStart: CGFloat?
            for k in d.heights.indices {
                let x = d.x0 + CGFloat(k) * Drift.column
                let ok = d.heights[k] >= 3 && d.isVisible(x) && x > 0 && x < size.width
                if ok, runStart == nil { runStart = x }
                if !ok, let start = runStart {
                    ranges.append(start...x)
                    runStart = nil
                }
            }
            if let start = runStart { ranges.append(start...(d.x0 + d.width)) }
            if !ranges.isEmpty { result.append(Perch(id: d.id, ranges: ranges)) }
        }
        return result
    }

    func surface(of id: CGWindowID, at x: CGFloat) -> CGFloat? {
        guard let d = drifts[id], x >= d.x0, x <= d.x0 + d.width, d.isVisible(x) else { return nil }
        let h = d.height(at: x)
        return h >= 1 ? d.y0 + h : nil
    }

    func isDisturbed(_ id: CGWindowID) -> Bool {
        guard let d = drifts[id] else { return true }
        return now < d.shedUntil
    }
}
