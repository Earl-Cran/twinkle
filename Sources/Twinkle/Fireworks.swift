import AppKit
import QuartzCore

/// Rockets rise from the bottom of the screen and burst into sparks in the theme's colours.
///
/// `gentle` is the everyday Fireworks effect. `show` is the New Year's Eve display: volleys of rockets
/// with glowing trails, six kinds of burst, a soft flash in the sky, an opening salvo at midnight
/// and a finale that fills the screen.
@MainActor
final class FireworksField: ParticleScene {
    enum Mode { case gentle, show }

    let layer = CALayer()
    var isStopping = false
    /// Show mode: the last stretch, when the launches come thick and fast.
    var finale = false

    private enum Shape: CaseIterable { case peony, chrysanthemum, ring, willow, crossette, glitter }

    private struct Rocket {
        let layer: CALayer
        var p: CGPoint
        var v: CGVector
        let burstY: CGFloat
        let colour: Int
        let shape: Shape
        var wait: CGFloat
        var trailClock: CGFloat = 0
    }

    private struct Spark {
        let layer: CALayer
        let image: CGImage
        let size: CGFloat
        var p: CGPoint
        var v: CGVector
        var life: CGFloat
        let maxLife: CGFloat
        /// Share of its speed a spark keeps each second; the rest is lost to the air.
        var keep: CGFloat = 0.35
        var gravity: CGFloat = 70
        var trails = false
        var trailClock: CGFloat = 0
        var splits = false
        var flicker = false
    }

    private let mode: Mode
    private var rockets: [Rocket] = []
    private var sparks: [Spark] = []
    private var born: [Spark] = []
    private var pool: [CALayer] = []
    private var style: SnowStyle
    private var colours: [NSColor]
    private var images: [CGImage] = []
    private let gold: CGImage
    private let white: CGImage
    private let size: CGSize
    private let scale: CGFloat
    /// Bigger screens get bigger bursts.
    private let reach: CGFloat
    private var nextLaunch: CFTimeInterval = 0

    private let flashLayer = CALayer()
    private var flashLevel: CGFloat = 0
    private var lastFlash: CFTimeInterval = 0
    private let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    private var cap: Int { mode == .show ? 2600 : 900 }

    init(size: CGSize, style: SnowStyle, colors: [NSColor], scale: CGFloat, mode: Mode = .gentle) {
        self.size = size
        self.style = style
        self.mode = mode
        self.colours = colors.isEmpty ? [.white] : colors
        self.scale = scale
        reach = min(1.5, max(0.85, size.height / 1000))
        gold = Self.sparkImage(NSColor(hex: "#FFC35A") ?? .orange)
        white = Self.sparkImage(.white)
        layer.masksToBounds = true
        images = colours.map(Self.sparkImage)

        flashLayer.frame = CGRect(origin: .zero, size: size)
        flashLayer.backgroundColor = NSColor(calibratedRed: 1, green: 0.93, blue: 0.82, alpha: 1).cgColor
        flashLayer.opacity = 0
        layer.addSublayer(flashLayer)
    }

    func update(style: SnowStyle, colors: [NSColor]) {
        self.style = style
        let fresh = colors.isEmpty ? [NSColor.white] : colors
        if fresh.map(\.hexString) != colours.map(\.hexString) {
            colours = fresh
            images = colours.map(Self.sparkImage)
        }
    }

    func setLedges(_ ledges: [WindowLedge]) {}

    // MARK: - The show's big moments

    /// Midnight: a dozen rockets at once, fanning out from the middle of the screen.
    func openingSalvo() {
        let n = 12
        let order: [Shape] = [.peony, .ring, .chrysanthemum]
        for k in 0..<n {
            let x = 0.08 + 0.84 * CGFloat(k) / CGFloat(n - 1)
            let fromMiddle = abs(CGFloat(k) - CGFloat(n - 1) / 2)
            launch(shape: order[k % order.count], x: x, colour: k % max(1, images.count), wait: fromMiddle * 0.07,
                   height: CGFloat.random(in: 0.6...0.74))
        }
    }

    /// The very end: a wall of gold willows and glitter, then the sky clears.
    func grandFinale() {
        for k in 0..<16 {
            let x = 0.06 + 0.88 * CGFloat(k) / 15 + CGFloat.random(in: -0.02...0.02)
            launch(shape: k % 3 == 0 ? .glitter : .willow, x: x, wait: CGFloat.random(in: 0...0.45),
                   height: CGFloat.random(in: 0.55...0.85))
        }
    }

    // MARK: - Animation

    func step(time: Double, dt: CGFloat, mouse: CGPoint?) -> Bool {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let now = CACurrentMediaTime()
        if !isStopping && now >= nextLaunch { scheduleLaunches(now) }

        let wind = CGFloat(style.wind) * 40
        var i = 0
        while i < rockets.count {
            var r = rockets[i]
            if r.wait > 0 {
                r.wait -= dt
                rockets[i] = r
                i += 1
                continue
            }
            r.layer.isHidden = false
            r.v.dy -= 60 * dt
            r.v.dx += wind * dt
            r.p = r.p + r.v * dt
            r.layer.position = r.p
            if mode == .show {
                r.trailClock -= dt
                if r.trailClock <= 0 {
                    r.trailClock = 0.022
                    ember(at: r.p, drift: CGVector(dx: -r.v.dx * 0.1, dy: -r.v.dy * 0.06), life: 0.3...0.5)
                }
            }
            if r.p.y >= r.burstY || r.v.dy <= 40 {
                burst(at: r.p, colour: r.colour, shape: r.shape)
                recycle(r.layer)
                rockets.remove(at: i)
            } else {
                rockets[i] = r
                i += 1
            }
        }

        i = 0
        while i < sparks.count {
            var s = sparks[i]
            s.life -= dt
            if s.splits && s.life < s.maxLife * 0.5 {
                split(s)
                s.life = 0
            }
            if s.life <= 0 {
                recycle(s.layer)
                sparks.swapAt(i, sparks.count - 1)
                sparks.removeLast()
                continue
            }
            s.v = s.v * pow(s.keep, dt)
            s.v.dy -= s.gravity * dt
            s.v.dx += wind * dt
            s.p = s.p + s.v * dt
            s.layer.position = s.p
            if s.trails {
                s.trailClock -= dt
                if s.trailClock <= 0 {
                    s.trailClock = 0.07
                    ember(at: s.p, drift: s.v * 0.12, life: 0.35...0.6)
                }
            }
            let t = s.life / s.maxLife
            var opacity = Float(pow(t, 1.3))
            if s.flicker {
                if Int.random(in: 0..<3) == 0 { opacity *= 0.12 }    // glitter
            } else if t < 0.3 && Bool.random() {
                opacity *= 0.3                                          // crackle as it fades
            }
            s.layer.opacity = opacity
            sparks[i] = s
            i += 1
        }
        if !born.isEmpty {
            sparks += born
            born.removeAll(keepingCapacity: true)
        }

        if flashLevel > 0.002 {
            flashLevel *= pow(0.004, dt)
            flashLayer.opacity = Float(flashLevel)
        } else if flashLayer.opacity != 0 {
            flashLevel = 0
            flashLayer.opacity = 0
        }

        return !isStopping || !rockets.isEmpty || !sparks.isEmpty
    }

    private func scheduleLaunches(_ now: CFTimeInterval) {
        switch mode {
        case .gentle:
            launch(shape: .peony)
            // "Amount" sets how busy the sky is.
            nextLaunch = now + Double.random(in: 0.6...2.4) / max(0.25, style.amount * 2)
        case .show where finale:
            let shapes: [Shape] = [.willow, .willow, .glitter, .peony, .chrysanthemum, .crossette]
            for k in 0..<Int.random(in: 1...3) {
                launch(shape: shapes.randomElement()!, wait: CGFloat(k) * 0.06)
            }
            nextLaunch = now + Double.random(in: 0.08...0.2)
        case .show:
            let shape = Shape.allCases.randomElement()!
            if Int.random(in: 0..<10) < 3 {
                // A matching volley, fanned out side by side.
                let n = Int.random(in: 2...4)
                let x = CGFloat.random(in: 0.2...0.8)
                let colour = Int.random(in: 0..<images.count)
                for k in 0..<n {
                    let offset = (CGFloat(k) - CGFloat(n - 1) / 2) * 0.09
                    launch(shape: shape, x: min(0.95, max(0.05, x + offset)), colour: colour, wait: CGFloat(k) * 0.12)
                }
            } else {
                launch(shape: shape)
            }
            nextLaunch = now + Double.random(in: 0.25...0.7)
        }
    }

    private func launch(shape: Shape, x: CGFloat? = nil, colour: Int? = nil, wait: CGFloat = 0, height: CGFloat? = nil) {
        let colour = colour ?? Int.random(in: 0..<images.count)
        let show = mode == .show
        let flake = CGFloat(style.flakeSize)
        let start = CGPoint(x: size.width * (x ?? CGFloat.random(in: 0.1...0.9)), y: -10)
        let l = makeLayer(show ? gold : images[colour], size: (show ? 4.5 : 5) * flake, at: start)
        l.isHidden = wait > 0
        let speed = CGFloat(style.speed)
        let rise = show ? CGFloat.random(in: 480...620) : CGFloat.random(in: 430...560)
        rockets.append(Rocket(
            layer: l,
            p: start,
            v: CGVector(dx: CGFloat.random(in: -30...30), dy: rise * (0.6 + 0.4 * speed)),
            burstY: size.height * (height ?? (show ? CGFloat.random(in: 0.42...0.88) : CGFloat.random(in: 0.45...0.8))),
            colour: colour,
            shape: shape,
            wait: wait
        ))
    }

    // MARK: - Bursts

    private func burst(at p: CGPoint, colour: Int, shape: Shape) {
        if mode == .show {
            Sounds.play(shape == .glitter || shape == .crossette ? .crackle : .pop)
        }
        let flake = CGFloat(style.flakeSize)
        let main = images[colour]
        let second = images.count > 1 ? images[(colour + 1) % images.count] : main

        guard mode == .show else {
            // The everyday effect: a simple round burst.
            guard sparks.count < cap else { return }
            let count = Int(CGFloat.random(in: 50...90) * CGFloat(style.amount + 0.5))
            let power = CGFloat.random(in: 140...260)
            for k in 0..<count {
                let v = power * CGFloat.random(in: 0.55...1)
                add(k % 5 == 0 ? second : main, size: CGFloat.random(in: 3...5.5) * flake, at: p,
                    v: direction(CGFloat.random(in: 0..<(2 * .pi))) * v, life: CGFloat.random(in: 1.2...2.0))
            }
            return
        }

        let room = cap - sparks.count - born.count
        guard room > 30 else { return }
        func n(_ range: ClosedRange<Int>) -> Int { min(room, Int.random(in: range)) }
        let r = reach

        switch shape {
        case .peony:
            let power = CGFloat.random(in: 220...330) * r
            for k in 0..<n(120...170) {
                let v = power * CGFloat.random(in: 0.5...1)
                add(k % 5 == 0 ? second : main, size: CGFloat.random(in: 3...5.5) * flake, at: p,
                    v: direction(.random(in: 0..<(2 * .pi))) * v, life: .random(in: 1.4...2.2))
            }
            flash(0.06)

        case .chrysanthemum:
            let power = CGFloat.random(in: 230...320) * r
            for k in 0..<n(90...120) {
                let v = power * CGFloat.random(in: 0.6...1)
                var s = spark(main, size: CGFloat.random(in: 3...5) * flake, at: p,
                              v: direction(.random(in: 0..<(2 * .pi))) * v, life: .random(in: 1.5...2.1))
                s.trails = k % 3 == 0
                s.trailClock = .random(in: 0...0.07)
                sparks.append(s)
            }
            flash(0.05)

        case .ring:
            let power = CGFloat.random(in: 230...300) * r
            let tilt = CGFloat.random(in: 0.35...1)
            let turn = CGFloat.random(in: 0..<(.pi))
            func ring(_ image: CGImage, count: Int, speed: CGFloat) {
                for k in 0..<count {
                    let a = 2 * .pi * CGFloat(k) / CGFloat(count)
                    let flat = CGVector(dx: cos(a), dy: sin(a) * tilt)
                    let d = CGVector(dx: flat.dx * cos(turn) - flat.dy * sin(turn),
                                     dy: flat.dx * sin(turn) + flat.dy * cos(turn))
                    add(image, size: CGFloat.random(in: 3.5...5.5) * flake, at: p,
                        v: d * (speed * CGFloat.random(in: 0.97...1)), life: .random(in: 1.3...1.8))
                }
            }
            let outer = n(64...84)
            ring(main, count: outer, speed: power)
            if Bool.random() { ring(second, count: min(outer / 2, room - outer), speed: power * 0.55) }
            flash(0.05)

        case .willow:
            let power = CGFloat.random(in: 150...230) * r
            for k in 0..<n(110...150) {
                let v = power * CGFloat.random(in: 0.5...1)
                var s = spark(gold, size: CGFloat.random(in: 3...4.5) * flake, at: p,
                              v: direction(.random(in: 0..<(2 * .pi))) * v, life: .random(in: 2.8...3.8))
                s.keep = 0.55
                s.gravity = 40
                s.trails = k % 4 == 0
                s.trailClock = .random(in: 0...0.07)
                sparks.append(s)
            }
            flash(0.07)

        case .crossette:
            let power = CGFloat.random(in: 230...300) * r
            let count = n(14...20)
            for k in 0..<count {
                let a = 2 * .pi * CGFloat(k) / CGFloat(count) + CGFloat.random(in: -0.1...0.1)
                var s = spark(main, size: CGFloat.random(in: 5.5...7) * flake, at: p,
                              v: direction(a) * (power * CGFloat.random(in: 0.85...1)), life: .random(in: 1.0...1.3))
                s.splits = true
                s.trails = true
                sparks.append(s)
            }
            flash(0.04)

        case .glitter:
            let power = CGFloat.random(in: 170...270) * r
            let count = n(150...200)
            for _ in 0..<count {
                let v = power * CGFloat.random(in: 0.4...1)
                var s = spark(white, size: CGFloat.random(in: 2.5...4) * flake, at: p,
                              v: direction(.random(in: 0..<(2 * .pi))) * v, life: .random(in: 1.6...2.4))
                s.flicker = true
                s.keep = 0.3
                sparks.append(s)
            }
            for _ in 0..<min(30, room - count) {
                add(main, size: CGFloat.random(in: 4...6) * flake, at: p,
                    v: direction(.random(in: 0..<(2 * .pi))) * (power * CGFloat.random(in: 0.2...0.45)), life: .random(in: 1.0...1.5))
            }
            flash(0.08)
        }
    }

    /// A crossette star breaks into four, at right angles to its path.
    private func split(_ s: Spark) {
        guard sparks.count + born.count < cap else { return }
        let base = atan2(s.v.dy, s.v.dx) + .pi / 4
        let speed = CGFloat.random(in: 110...150) * reach
        for j in 0..<4 {
            born.append(spark(s.image, size: s.size * 0.7, at: s.p,
                              v: direction(base + CGFloat(j) * .pi / 2) * speed + s.v * 0.3,
                              life: .random(in: 0.7...1.0)))
        }
        flash(0.03)
    }

    /// A short-lived glowing ember left behind by a rocket or a trailing spark.
    private func ember(at p: CGPoint, drift: CGVector, life: ClosedRange<CGFloat>) {
        guard sparks.count + born.count < cap else { return }
        var s = spark(gold, size: CGFloat.random(in: 2...3) * CGFloat(style.flakeSize), at: p,
                      v: drift + CGVector(dx: .random(in: -8...8), dy: .random(in: -8...8)), life: .random(in: life))
        s.keep = 0.2
        s.gravity = 30
        born.append(s)
    }

    private func flash(_ amount: CGFloat) {
        guard mode == .show, !reduceMotion else { return }
        // Kept soft, and never more than a couple of times a second.
        let now = CACurrentMediaTime()
        guard now - lastFlash > 0.4 else { return }
        lastFlash = now
        flashLevel = max(flashLevel, amount)
    }

    // MARK: - Sparks and layers

    private func direction(_ a: CGFloat) -> CGVector { CGVector(dx: cos(a), dy: sin(a)) }

    private func spark(_ image: CGImage, size d: CGFloat, at p: CGPoint, v: CGVector, life: CGFloat) -> Spark {
        Spark(layer: makeLayer(image, size: d, at: p), image: image, size: d, p: p, v: v, life: life, maxLife: life)
    }

    private func add(_ image: CGImage, size d: CGFloat, at p: CGPoint, v: CGVector, life: CGFloat) {
        sparks.append(spark(image, size: d, at: p, v: v, life: life))
    }

    /// Layers are reused rather than made and thrown away for every spark.
    private func makeLayer(_ image: CGImage, size d: CGFloat, at p: CGPoint) -> CALayer {
        let l: CALayer
        if let reused = pool.popLast() {
            l = reused
        } else {
            l = CALayer()
            l.contentsScale = scale
            layer.addSublayer(l)
        }
        l.contents = image
        l.bounds = CGRect(x: 0, y: 0, width: d, height: d)
        l.position = p
        l.opacity = 1
        l.isHidden = false
        return l
    }

    private func recycle(_ l: CALayer) {
        l.isHidden = true
        pool.append(l)
    }

    /// A glowing dot: white-hot centre fading through the colour.
    private static func sparkImage(_ colour: NSColor) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let c = colour.usingColorSpace(.sRGB) ?? colour
        let colours = [
            NSColor.white.cgColor,
            c.mixed(with: .white, 0.2).cgColor,
            c.withAlphaComponent(0).cgColor,
        ] as CFArray
        if let g = CGGradient(colorsSpace: space, colors: colours, locations: [0, 0.35, 1]) {
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: 16, y: 16), startRadius: 0,
                                   endCenter: CGPoint(x: 16, y: 16), endRadius: 16, options: [])
        }
        return ctx.makeImage()!
    }
}
