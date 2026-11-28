import AppKit
import QuartzCore

/// Rockets rise from the bottom of the screen and burst into sparks in the theme's colours.
@MainActor
final class FireworksField: ParticleScene {
    let layer = CALayer()
    var isStopping = false

    private struct Rocket {
        let layer: CALayer
        var p: CGPoint
        var v: CGVector
        let burstY: CGFloat
        let colour: Int
    }

    private struct Spark {
        let layer: CALayer
        var p: CGPoint
        var v: CGVector
        var life: CGFloat
        let maxLife: CGFloat
    }

    private var rockets: [Rocket] = []
    private var sparks: [Spark] = []
    private var style: SnowStyle
    private var colours: [NSColor]
    private var images: [CGImage] = []
    private let size: CGSize
    private let scale: CGFloat
    private var nextLaunch: CFTimeInterval = 0

    init(size: CGSize, style: SnowStyle, colors: [NSColor], scale: CGFloat) {
        self.size = size
        self.style = style
        self.colours = colors.isEmpty ? [.white] : colors
        self.scale = scale
        layer.masksToBounds = true
        images = colours.map(Self.sparkImage)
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

    func step(time: Double, dt: CGFloat, mouse: CGPoint?) -> Bool {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let now = CACurrentMediaTime()
        if !isStopping && now >= nextLaunch {
            launch()
            // "Amount" sets how busy the sky is.
            let gap = Double.random(in: 0.6...2.4) / max(0.25, style.amount * 2)
            nextLaunch = now + gap
        }

        let wind = CGFloat(style.wind) * 40
        var i = 0
        while i < rockets.count {
            var r = rockets[i]
            r.v.dy -= 60 * dt
            r.v.dx += wind * dt
            r.p = r.p + r.v * dt
            r.layer.position = r.p
            if r.p.y >= r.burstY || r.v.dy <= 40 {
                burst(at: r.p, colour: r.colour)
                r.layer.removeFromSuperlayer()
                rockets.remove(at: i)
            } else {
                rockets[i] = r
                i += 1
            }
        }

        let drag = pow(0.35, dt)
        i = 0
        while i < sparks.count {
            var s = sparks[i]
            s.life -= dt
            if s.life <= 0 {
                s.layer.removeFromSuperlayer()
                sparks.remove(at: i)
                continue
            }
            s.v = s.v * drag
            s.v.dy -= 70 * dt
            s.v.dx += wind * dt
            s.p = s.p + s.v * dt
            s.layer.position = s.p
            let t = s.life / s.maxLife
            var opacity = Float(pow(t, 1.3))
            if t < 0.3 && Bool.random() { opacity *= 0.3 }   // crackle as it fades
            s.layer.opacity = opacity
            sparks[i] = s
            i += 1
        }

        return !isStopping || !rockets.isEmpty || !sparks.isEmpty
    }

    private func launch() {
        let colour = Int.random(in: 0..<images.count)
        let l = CALayer()
        l.contents = images[colour]
        l.contentsScale = scale
        let d = 5 * CGFloat(style.flakeSize)
        l.bounds = CGRect(x: 0, y: 0, width: d, height: d)
        let start = CGPoint(x: CGFloat.random(in: size.width * 0.1...size.width * 0.9), y: -10)
        l.position = start
        layer.addSublayer(l)
        let speed = CGFloat(style.speed)
        rockets.append(Rocket(
            layer: l,
            p: start,
            v: CGVector(dx: CGFloat.random(in: -30...30), dy: CGFloat.random(in: 430...560) * (0.6 + 0.4 * speed)),
            burstY: size.height * CGFloat.random(in: 0.45...0.8),
            colour: colour
        ))
    }

    private func burst(at p: CGPoint, colour: Int) {
        guard sparks.count < 900 else { return }
        let count = Int(CGFloat.random(in: 50...90) * CGFloat(style.amount + 0.5))
        // Mostly one colour, with a few sparks of a second.
        let second = images.count > 1 ? (colour + 1) % images.count : colour
        let power = CGFloat.random(in: 140...260)
        for k in 0..<count {
            let l = CALayer()
            l.contents = images[k % 5 == 0 ? second : colour]
            l.contentsScale = scale
            let d = CGFloat.random(in: 3...5.5) * CGFloat(style.flakeSize)
            l.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            l.position = p
            layer.addSublayer(l)
            let a = CGFloat.random(in: 0..<(2 * .pi))
            let v = power * CGFloat.random(in: 0.55...1)
            let life = CGFloat.random(in: 1.2...2.0)
            sparks.append(Spark(layer: l, p: p, v: CGVector(dx: cos(a) * v, dy: sin(a) * v), life: life, maxLife: life))
        }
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
