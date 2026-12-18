import AppKit
import QuartzCore

extension Notification.Name {
    /// Show frost (object "frost") or rain (object "rain") for a few seconds (Settings' Preview buttons).
    static let twinklePreviewGlass = Notification.Name("TwinklePreviewGlass")
}

/// Weather on the glass of the screen, from the real weather in your town: frost creeping in from
/// the corners while it's freezing (the pointer melts it, and it slowly grows back), and raindrops
/// that gather and run down while it's raining. Both are click-through and drawn in code.
@MainActor
final class GlassWeather: NSObject {
    private var frost: FrostPane?
    private var rain: RainPane?
    private var hidden = true
    private var behindWindows = false

    func refresh(frost wantFrost: Bool, rain wantRain: Bool, suspended: Bool, hidden: Bool, behindWindows: Bool) {
        let changedPlace = behindWindows != self.behindWindows
        self.hidden = hidden
        self.behindWindows = behindWindows
        if changedPlace {
            frost?.close(fade: false); frost = nil
            rain?.close(fade: false); rain = nil
        }
        let showFrost = wantFrost && !suspended
        if showFrost, frost == nil {
            frost = FrostPane(level: level, hidden: hidden, growIn: 25)
        } else if !showFrost, let f = frost, !f.isPreview {
            f.close(fade: !suspended)
            frost = nil
        }
        let showRain = wantRain && !suspended
        if showRain, rain == nil {
            rain = RainPane(level: level, hidden: hidden)
        } else if !showRain, let r = rain, !r.isPreview {
            r.close(fade: !suspended)
            rain = nil
        }
        frost?.hideFromCapture(hidden)
        rain?.hideFromCapture(hidden)
    }

    /// A short look at frost or rain, whatever the weather.
    func preview(_ what: String) {
        if what == "rain" {
            guard rain == nil else { return }
            let r = RainPane(level: level, hidden: hidden)
            r.isPreview = true
            rain = r
            Timer.scheduledTimer(withTimeInterval: 14, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let r = self.rain, r.isPreview else { return }
                    r.close(fade: true)
                    self.rain = nil
                }
            }
        } else {
            guard frost == nil else { return }
            let f = FrostPane(level: level, hidden: hidden, growIn: 2.5)
            f.isPreview = true
            frost = f
            Timer.scheduledTimer(withTimeInterval: 14, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let f = self.frost, f.isPreview else { return }
                    f.close(fade: true)
                    self.frost = nil
                }
            }
        }
    }

    private var level: NSWindow.Level {
        behindWindows ? .behindWindows : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 2)
    }
}

// MARK: - Frost

/// Frost in the four corners of the main screen. The pointer melts it; it grows back over a minute.
@MainActor
private final class FrostPane {
    var isPreview = false
    private let window: OverlayWindow
    private var corners: [Corner] = []
    private var timer: Timer?
    /// Runs at screen rate while the pointer is in a corner, so rubbing feels immediate.
    private var rubTimer: Timer?
    private var regrowTicks = 0
    private var lastPointer = CGPoint(x: -1, y: -1)

    private enum Place { case bottomLeft, bottomRight, topLeft, topRight }

    /// One corner: its frost layer, and a small mask the pointer rubs away.
    private final class Corner {
        let place: Place
        let rect: CGRect          // in the window
        let layer: CALayer
        let mask = CALayer()
        let context: CGContext
        var melted = false

        static let maskScale: CGFloat = 0.5

        init(place: Place, rect: CGRect, layer: CALayer) {
            self.place = place
            self.rect = rect
            self.layer = layer
            let w = max(1, Int(rect.width * Self.maskScale)), h = max(1, Int(rect.height * Self.maskScale))
            context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: w, height: h))
            mask.frame = CGRect(origin: .zero, size: rect.size)
            mask.contents = context.makeImage()
            layer.mask = mask
        }

        /// A point in the window, measured from this corner's own edges.
        func local(_ p: CGPoint) -> CGPoint? {
            guard rect.contains(p) else { return nil }
            switch place {
            case .bottomLeft: return CGPoint(x: p.x - rect.minX, y: p.y - rect.minY)
            case .bottomRight: return CGPoint(x: rect.maxX - p.x, y: p.y - rect.minY)
            case .topLeft: return CGPoint(x: p.x - rect.minX, y: rect.maxY - p.y)
            case .topRight: return CGPoint(x: rect.maxX - p.x, y: rect.maxY - p.y)
            }
        }

        /// Rubs a soft hole in the frost. `commit()` shows the result.
        func dab(at p: CGPoint, radius: CGFloat) {
            let s = Self.maskScale
            let c = CGPoint(x: p.x * s, y: p.y * s)
            let colours = [CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.9), CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0)] as CFArray
            guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colours, locations: [0, 1]) else { return }
            context.saveGState()
            context.setBlendMode(.destinationOut)
            context.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: radius * s, options: [])
            context.restoreGState()
            melted = true
        }

        func commit() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            mask.contents = context.makeImage()
            CATransaction.commit()
        }

        func regrow() {
            guard melted else { return }
            context.setBlendMode(.normal)
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.035))
            context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            mask.contents = context.makeImage()
            CATransaction.commit()
        }
    }

    init(level: NSWindow.Level, hidden: Bool, growIn seconds: Double) {
        let screen = NSScreen.screens.first ?? NSScreen.active
        let frame = screen.frame
        window = OverlayWindow(level: level)
        window.setFrame(frame, display: false)
        window.hideFromCapture(hidden)
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        let root = CALayer()
        view.layer = root
        view.wantsLayer = true
        window.contentView = view

        let size = frame.size
        let below = CGSize(width: min(420, size.width * 0.3), height: min(320, size.height * 0.33))
        let above = CGSize(width: min(320, size.width * 0.22), height: min(220, size.height * 0.22))
        let top = size.height - screen.menuBarHeight
        let scale = screen.backingScaleFactor
        let bottomArt = Self.frostArt(size: below, scale: scale)
        let topArt = Self.frostArt(size: above, scale: scale)
        let places: [(Place, CGRect, CGImage?)] = [
            (.bottomLeft, CGRect(x: 0, y: 0, width: below.width, height: below.height), bottomArt),
            (.bottomRight, CGRect(x: size.width - below.width, y: 0, width: below.width, height: below.height), bottomArt),
            (.topLeft, CGRect(x: 0, y: top - above.height, width: above.width, height: above.height), topArt),
            (.topRight, CGRect(x: size.width - above.width, y: top - above.height, width: above.width, height: above.height), topArt),
        ]
        for (place, rect, art) in places {
            let layer = CALayer()
            layer.contents = art
            layer.contentsScale = scale
            layer.bounds = CGRect(origin: .zero, size: rect.size)
            layer.position = CGPoint(x: rect.midX, y: rect.midY)
            switch place {
            case .bottomLeft: break
            case .bottomRight: layer.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
            case .topLeft: layer.setAffineTransform(CGAffineTransform(scaleX: 1, y: -1))
            case .topRight: layer.setAffineTransform(CGAffineTransform(scaleX: -1, y: -1))
            }
            let strength: Float = Motion.clearer ? 0.55 : 0.92
            layer.opacity = strength
            let grow = CABasicAnimation(keyPath: "opacity")
            grow.fromValue = 0
            grow.toValue = strength
            grow.duration = seconds
            grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(grow, forKey: "grow")
            root.addSublayer(layer)
            corners.append(Corner(place: place, rect: rect, layer: layer))
        }
        window.orderFrontRegardless()

        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer?.tolerance = 0.03
    }

    private func pointer() -> CGPoint {
        let m = NSEvent.mouseLocation
        return CGPoint(x: m.x - window.frame.minX, y: m.y - window.frame.minY)
    }

    /// Ten times a second: is the pointer near a corner? If so, rub at screen rate; and let the
    /// frost grow back a little each second.
    private func tick() {
        let p = pointer()
        let near = corners.contains { $0.rect.insetBy(dx: -40, dy: -40).contains(p) }
        if near, rubTimer == nil {
            rubTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.rub() }
            }
            rubTimer?.tolerance = 0.004
        } else if !near {
            rubTimer?.invalidate()
            rubTimer = nil
            lastPointer = p
        }
        regrowTicks += 1
        if regrowTicks >= 10 {
            regrowTicks = 0
            corners.forEach { $0.regrow() }
        }
    }

    /// Melts along the pointer's path since the last frame, not just where it is now.
    private func rub() {
        let p = pointer()
        guard p != lastPointer else { return }
        let from = lastPointer.x < 0 ? p : lastPointer
        lastPointer = p
        let steps = max(1, Int(hypot(p.x - from.x, p.y - from.y) / 8))
        for corner in corners {
            var touched = false
            for k in 1...steps {
                let f = CGFloat(k) / CGFloat(steps)
                let q = CGPoint(x: from.x + (p.x - from.x) * f, y: from.y + (p.y - from.y) * f)
                if let local = corner.local(q) {
                    corner.dab(at: local, radius: 26)
                    touched = true
                }
            }
            if touched { corner.commit() }
        }
    }

    func hideFromCapture(_ hidden: Bool) { window.hideFromCapture(hidden) }

    func close(fade: Bool) {
        timer?.invalidate()
        timer = nil
        rubTimer?.invalidate()
        rubTimer = nil
        let w = window
        guard fade else {
            w.orderOut(nil)
            w.close()
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 2
            w.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                w.orderOut(nil)
                w.close()
            }
        })
    }

    /// Frost growing out from the bottom-left corner of a box this size: a pale haze, a fine grain
    /// of rime along both edges, feathery ferns of ice curling inwards, tiny six-armed crystals and
    /// specks. The other corners are mirror images.
    private static func frostArt(size: CGSize, scale: CGFloat) -> CGImage? {
        let pw = max(1, Int(size.width * scale)), ph = max(1, Int(size.height * scale))
        guard let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let w = size.width, h = size.height
        func rnd(_ a: CGFloat, _ b: CGFloat) -> CGFloat { CGFloat.random(in: a...b) }
        func ice(_ alpha: CGFloat) -> CGColor { CGColor(srgbRed: 0.97, green: 0.99, blue: 1, alpha: alpha) }
        func fade(_ x: CGFloat, _ y: CGFloat) -> CGFloat { max(0, 1 - hypot(x / w, y / h) * 1.05) }

        // The haze, thickest in the corner.
        let haze = [CGColor(srgbRed: 0.93, green: 0.97, blue: 1, alpha: 0.30),
                    CGColor(srgbRed: 0.93, green: 0.97, blue: 1, alpha: 0.10),
                    CGColor(srgbRed: 0.93, green: 0.97, blue: 1, alpha: 0)] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: haze, locations: [0, 0.35, 1]) {
            ctx.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: max(w, h) * 0.8, options: [])
        }

        // A fine grain of rime hugging both edges.
        for _ in 0..<1600 {
            let t = pow(rnd(0, 1), 1.7), d = pow(rnd(0, 1), 2.2) * 34
            let (x, y) = Bool.random() || Double.random(in: 0...1) < 0.1 ? (t * w, d) : (d, t * h)
            let r = rnd(0.8, 3.2)
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: rnd(0.05, 0.12) * fade(x, y) * 1.4))
            ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }

        // Ferns of ice: a gently curving stem with short shoots either side, now and then a smaller fern.
        ctx.setLineCap(.round)
        func fern(_ start: CGPoint, angle: CGFloat, step: CGFloat, depth: Int, width: CGFloat, alpha: CGFloat, sub: Bool) {
            let bend = rnd(-0.09, 0.09)
            var p = start, a = angle, len = step
            for i in 0..<depth {
                let end = CGPoint(x: p.x + cos(a) * len, y: p.y + sin(a) * len)
                let al = alpha * fade(end.x, end.y)
                if al < 0.025 { return }
                let taper = 1 - CGFloat(i) / CGFloat(depth + 2)
                ctx.setStrokeColor(ice(al))
                ctx.setLineWidth(max(0.25, width * taper))
                ctx.move(to: p)
                ctx.addLine(to: end)
                ctx.strokePath()
                for side in [-1.0, 1.0] as [CGFloat] where Double.random(in: 0...1) < 0.85 {
                    let sa = a + side * rnd(42, 62) * .pi / 180
                    let sl = len * rnd(0.28, 0.5)
                    ctx.setStrokeColor(ice(al * 0.75))
                    ctx.setLineWidth(max(0.22, width * 0.55 * taper))
                    ctx.move(to: end)
                    ctx.addLine(to: CGPoint(x: end.x + cos(sa) * sl, y: end.y + sin(sa) * sl))
                    ctx.strokePath()
                    if sub && Double.random(in: 0...1) < 0.18 {
                        fern(end, angle: sa, step: len * 0.5, depth: 3, width: width * 0.6, alpha: alpha * 0.8, sub: false)
                    }
                }
                p = end
                a += bend + rnd(-0.08, 0.08)
                len *= rnd(0.86, 0.97)
            }
        }
        for _ in 0..<60 {
            fern(CGPoint(x: w * pow(rnd(0, 1), 1.5) * 0.85, y: rnd(0, 6)), angle: .pi / 2 + rnd(-1, 1),
                 step: rnd(5, 11), depth: Int.random(in: 5...9), width: 1, alpha: 0.75, sub: true)
        }
        for _ in 0..<45 {
            fern(CGPoint(x: rnd(0, 6), y: h * pow(rnd(0, 1), 1.5) * 0.85), angle: rnd(-1, 1),
                 step: rnd(5, 11), depth: Int.random(in: 5...9), width: 1, alpha: 0.75, sub: true)
        }
        for _ in 0..<14 {
            fern(CGPoint(x: rnd(0, 10), y: rnd(0, 10)), angle: .pi / 4 + rnd(-0.6, 0.6),
                 step: rnd(9, 15), depth: Int.random(in: 7...10), width: 1.2, alpha: 0.8, sub: true)
        }

        // Tiny six-armed crystals.
        ctx.setLineWidth(0.35)
        for _ in 0..<260 {
            let t = pow(rnd(0, 1), 1.6), d = pow(rnd(0, 1), 1.6) * 90
            let (x, y) = Double.random(in: 0...1) < 0.55 ? (t * w, d) : (d, t * h)
            let al = fade(x, y) * rnd(0.3, 0.6)
            guard al >= 0.04 else { continue }
            let r = rnd(1.2, 3.5), turn = rnd(0, .pi)
            ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: al))
            for k in 0..<6 {
                let aa = turn + CGFloat(k) * .pi / 3
                ctx.move(to: CGPoint(x: x, y: y))
                ctx.addLine(to: CGPoint(x: x + cos(aa) * r, y: y + sin(aa) * r))
            }
            ctx.strokePath()
        }

        // Fine specks.
        for _ in 0..<500 {
            let r = pow(rnd(0, 1), 1.8), a = rnd(0, .pi / 2)
            let x = cos(a) * r * w * 0.9, y = sin(a) * r * h * 0.9
            let al = fade(x, y) * rnd(0.3, 0.8)
            guard al > 0.03 else { continue }
            let d = rnd(0.4, 1.3)
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: al))
            ctx.fillEllipse(in: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d))
        }
        return ctx.makeImage()
    }
}

// MARK: - Rain

/// Raindrops gathering on the glass of the main screen; now and then a heavy one runs down,
/// leaving a trail of little beads. Everything moves with Core Animation, so it's light on battery.
@MainActor
private final class RainPane {
    var isPreview = false
    private let window: OverlayWindow
    private let root = CALayer()
    private var drops: [(layer: CALayer, until: CFTimeInterval)] = []
    private var timer: Timer?
    private var nextRunner: CFTimeInterval = 0
    private let size: CGSize
    private static let bead: CGImage? = drawBead()

    init(level: NSWindow.Level, hidden: Bool) {
        let screen = NSScreen.screens.first ?? NSScreen.active
        var frame = screen.frame
        frame.size.height -= screen.menuBarHeight
        size = frame.size
        window = OverlayWindow(level: level)
        window.setFrame(frame, display: false)
        window.hideFromCapture(hidden)
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.layer = root
        view.wantsLayer = true
        window.contentView = view
        window.orderFrontRegardless()

        // A first sprinkling, then a steady trickle.
        for _ in 0..<24 { addBead(at: randomPoint(), diameter: CGFloat.random(in: 2...6), delay: Double.random(in: 0...3)) }
        nextRunner = CACurrentMediaTime() + 2
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer?.tolerance = 0.1
    }

    private func randomPoint() -> CGPoint {
        CGPoint(x: CGFloat.random(in: 0...size.width), y: CGFloat.random(in: 0...size.height))
    }

    private func tick() {
        let now = CACurrentMediaTime()
        // Tidy away drops that have dried.
        drops.removeAll { drop in
            if drop.until < now { drop.layer.removeFromSuperlayer(); return true }
            return false
        }
        let calm = Motion.reduced
        if drops.count < 110 {
            for _ in 0..<Int.random(in: 1...2) {
                addBead(at: randomPoint(), diameter: CGFloat.random(in: 2...6.5), delay: 0)
            }
        }
        if !calm, now >= nextRunner {
            addRunner()
            nextRunner = now + Double.random(in: 1.5...4)
        }
    }

    /// A still bead that fades in, sits a while and dries away.
    private func addBead(at p: CGPoint, diameter d: CGFloat, delay: Double) {
        let layer = CALayer()
        layer.contents = Self.bead
        layer.contentsScale = 2
        layer.bounds = CGRect(x: 0, y: 0, width: d, height: d * CGFloat.random(in: 0.92...1.08))
        layer.position = p
        layer.opacity = 0
        root.addSublayer(layer)
        let life = Double.random(in: 14...34)
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        let strength = Motion.clearer ? 0.55 : 1
        fade.values = [0, strength, strength, 0]
        fade.keyTimes = [0, NSNumber(value: 0.6 / life), NSNumber(value: 1 - 3 / life), 1]
        fade.duration = life
        fade.beginTime = CACurrentMediaTime() + delay
        fade.fillMode = .backwards
        layer.add(fade, forKey: "fade")
        drops.append((layer, CACurrentMediaTime() + delay + life + 0.5))
    }

    /// A heavier drop that gathers speed down the glass, wandering a little, leaving beads behind.
    private func addRunner() {
        let d = CGFloat.random(in: 6...9)
        let start = CGPoint(x: CGFloat.random(in: 20...(size.width - 20)), y: CGFloat.random(in: size.height * 0.45...size.height))
        let fall = start.y + 20
        let path = CGMutablePath()
        path.move(to: start)
        var points: [CGPoint] = [start]
        var p = start
        let segments = max(3, Int(fall / 70))
        for _ in 0..<segments {
            p = CGPoint(x: p.x + CGFloat.random(in: -7...7), y: p.y - fall / CGFloat(segments))
            points.append(p)
            path.addLine(to: p)
        }
        let speed = Double.random(in: 70...150)
        let duration = Double(fall) / speed * 1.6   // it starts slowly, so allow for the build-up
        let now = CACurrentMediaTime()

        let layer = CALayer()
        layer.contents = Self.bead
        layer.contentsScale = 2
        layer.bounds = CGRect(x: 0, y: 0, width: d, height: d * 1.25)
        layer.position = points.last!
        layer.opacity = Motion.clearer ? 0.55 : 1
        root.addSublayer(layer)
        let run = CAKeyframeAnimation(keyPath: "position")
        run.path = path
        run.duration = duration
        run.calculationMode = .paced
        run.timingFunction = CAMediaTimingFunction(name: .easeIn)
        layer.add(run, forKey: "run")
        drops.append((layer, now + duration + 0.2))

        // Little beads left in its wake, appearing as it passes.
        let total = Double(points.count - 1)
        for (i, point) in points.enumerated() where i > 0 && i < points.count - 1 {
            for k in 0..<3 {
                let f = (Double(i - 1) + Double(k) / 3) / total
                let along = CGPoint(x: point.x + CGFloat.random(in: -1.5...1.5), y: point.y + CGFloat(k) * fall / CGFloat(segments) / 3)
                // easeIn covers distance f at about time sqrt(f) of the way through.
                addBead(at: along, diameter: CGFloat.random(in: 1.5...3), delay: duration * f.squareRoot())
            }
        }
    }

    func hideFromCapture(_ hidden: Bool) { window.hideFromCapture(hidden) }

    func close(fade: Bool) {
        timer?.invalidate()
        timer = nil
        let w = window
        guard fade else {
            w.orderOut(nil)
            w.close()
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 2
            w.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                w.orderOut(nil)
                w.close()
            }
        })
    }

    /// A water bead: nearly clear in the middle, a darker rim where it bends the light,
    /// a bright glint at the top left and a soft caustic at the bottom right. 48 pixels square.
    private static func drawBead() -> CGImage? {
        let n = 48
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let c = CGPoint(x: 24, y: 24)
        let body = [CGColor(srgbRed: 0.9, green: 0.95, blue: 1, alpha: 0.10),
                    CGColor(srgbRed: 0.9, green: 0.95, blue: 1, alpha: 0.04),
                    CGColor(srgbRed: 0.05, green: 0.1, blue: 0.18, alpha: 0.34),
                    CGColor(srgbRed: 0.05, green: 0.1, blue: 0.18, alpha: 0)] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: body, locations: [0, 0.55, 0.88, 1]) {
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: 23, y: 25), startRadius: 0, endCenter: c, endRadius: 23, options: [])
        }
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.9))
        ctx.fillEllipse(in: CGRect(x: 13, y: 29, width: 9, height: 7))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.28))
        ctx.fillEllipse(in: CGRect(x: 25, y: 9, width: 12, height: 6))
        return ctx.makeImage()
    }
}
