import AppKit
import QuartzCore

/// What happened to the snowman this frame, for the snow scene to react to.
enum SnowmanEvent {
    /// Knocked over by the pointer at `point` (field coordinates); bits fly in direction `away`.
    case knockedDown(point: CGPoint, away: CGVector)
}

/// Once the snow along the bottom of the screen is deep enough, a snowman builds itself
/// in the corner, piece by piece. Touch it with the pointer and it falls apart.
/// It melts away with the snow, and builds itself again later if the snow is still deep.
@MainActor
final class SnowmanBuilder {
    let layer = CALayer()

    private struct Piece {
        let layer: CALayer
        let appearsAt: CGFloat   // seconds into the build
        let home: CGPoint        // resting position in the snowman's own coordinates
        let hitRect: CGRect      // what the pointer can bump into
        var shown = false
        var velocity = CGVector.zero
        var spin: CGFloat = 0
        var angle: CGFloat = 0
    }

    private var pieces: [Piece] = []
    private var building = false
    private var buildClock: CGFloat = 0
    private var meltLevel: CGFloat = 1   // 1 = whole, 0 = gone
    private var tumbling = false
    private var tumbleClock: CGFloat = 0
    private var cooldown: CGFloat = 0
    private let x: CGFloat
    private let scale: CGFloat
    private static let width: CGFloat = 120

    init(size: CGSize, scale: CGFloat) {
        self.scale = scale
        x = size.width - 110
        layer.bounds = CGRect(x: 0, y: 0, width: Self.width, height: 150)
        layer.anchorPoint = CGPoint(x: 0.5, y: 0)
        layer.position = CGPoint(x: x, y: 0)
        layer.zPosition = 5
        layer.isHidden = true
        assemble()
    }

    /// The x position (field coordinates) the snowman stands at.
    var standX: CGFloat { x }

    /// `fullness` is how deep the ground snow is, 0…1 of its maximum. `groundY` is the snow surface at `standX`.
    /// `mouse` is the pointer in field coordinates.
    func step(dt: CGFloat, fullness: CGFloat, groundY: CGFloat, enabled: Bool, mouse: CGPoint?) -> SnowmanEvent? {
        if cooldown > 0 { cooldown -= dt }

        if tumbling {
            stepTumble(dt)
            return nil
        }

        if enabled && !building && cooldown <= 0 && fullness >= 0.6 {
            building = true
            buildClock = 0
            meltLevel = 1
            layer.isHidden = false
            layer.opacity = 1
        }
        guard building else { return nil }

        // Stand in the snow, a little sunk in.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.position = CGPoint(x: x, y: max(0, groundY - 8))
        CATransaction.commit()

        buildClock += dt
        for i in pieces.indices where !pieces[i].shown && buildClock >= pieces[i].appearsAt {
            pieces[i].shown = true
            pop(pieces[i].layer)
        }

        // Bumped by the pointer?
        if let m = mouse, meltLevel >= 1 {
            let local = CGPoint(x: m.x - (x - Self.width / 2), y: m.y - layer.position.y)
            if let hit = pieces.first(where: { $0.shown && $0.hitRect.insetBy(dx: -3, dy: -3).contains(local) }) {
                let centre = CGPoint(x: hit.hitRect.midX, y: hit.hitRect.midY)
                var away = (centre - local).normalized
                if away == .zero { away = CGVector(dx: 1, dy: 0) }
                knockDown(from: local, away: away)
                return .knockedDown(point: m, away: away)
            }
        }

        // Melt when the ground snow goes (or the snowman is switched off).
        if !enabled || fullness < 0.2 {
            meltLevel -= dt / 4
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.opacity = Float(max(0, meltLevel))
            layer.setAffineTransform(CGAffineTransform(scaleX: 1, y: max(0.3, meltLevel)))
            CATransaction.commit()
            if meltLevel <= 0 { reset() }
        }
        return nil
    }

    // MARK: Falling apart

    private func knockDown(from local: CGPoint, away: CGVector) {
        tumbling = true
        tumbleClock = 0
        for i in pieces.indices where pieces[i].shown {
            let l = pieces[i].layer
            l.removeAllAnimations()
            // Each bit flies away from the pointer, with a little hop and a spin.
            var dir = (CGPoint(x: pieces[i].hitRect.midX, y: pieces[i].hitRect.midY) - local).normalized
            if dir == .zero { dir = away }
            let push = (dir + away) * 0.5
            pieces[i].velocity = CGVector(dx: push.dx * CGFloat.random(in: 140...280),
                                          dy: max(0, push.dy) * 120 + CGFloat.random(in: 90...230))
            pieces[i].spin = CGFloat.random(in: -7...7)
            pieces[i].angle = 0
        }
    }

    private func stepTumble(_ dt: CGFloat) {
        tumbleClock += dt
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in pieces.indices where pieces[i].shown {
            var piece = pieces[i]
            piece.velocity.dy -= 650 * dt
            var p = piece.layer.position
            p.x += piece.velocity.dx * dt
            p.y += piece.velocity.dy * dt
            // Bounce in the snow, losing energy.
            let floor = 8 + piece.hitRect.height * 0.3
            if p.y < floor {
                p.y = floor
                piece.velocity.dy = abs(piece.velocity.dy) * 0.3
                piece.velocity.dx *= 0.6
                piece.spin *= 0.5
            }
            piece.angle += piece.spin * dt
            piece.layer.position = p
            piece.layer.setAffineTransform(CGAffineTransform(rotationAngle: piece.angle))
            if tumbleClock > 1.0 {
                piece.layer.opacity = Float(max(0, 1 - (tumbleClock - 1.0) / 1.2))
            }
            pieces[i] = piece
        }
        CATransaction.commit()
        if tumbleClock > 2.3 {
            reset()
            cooldown = 25   // then it can build itself again, if the snow is still deep
        }
    }

    private func reset() {
        building = false
        tumbling = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.isHidden = true
        layer.opacity = 1
        layer.setAffineTransform(.identity)
        for i in pieces.indices {
            pieces[i].shown = false
            pieces[i].velocity = .zero
            pieces[i].spin = 0
            pieces[i].angle = 0
            let l = pieces[i].layer
            l.removeAllAnimations()
            l.isHidden = true
            l.opacity = 1
            l.setAffineTransform(.identity)
            l.position = pieces[i].home
        }
        CATransaction.commit()
    }

    private func pop(_ l: CALayer) {
        l.isHidden = false
        if Motion.reduced {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.2
            l.add(fade, forKey: "pop")
            return
        }
        let a = CAKeyframeAnimation(keyPath: "transform.scale")
        a.values = [0.2, 1.12, 1.0]
        a.keyTimes = [0, 0.7, 1]
        a.duration = 0.45
        a.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        l.add(a, forKey: "pop")
    }

    // MARK: Building blocks (an original, generic snowman)

    private func assemble() {
        let cx: CGFloat = 60
        func add(_ l: CALayer, at t: CGFloat) {
            l.isHidden = true
            l.contentsScale = scale
            var hit = l.frame
            if let shape = l as? CAShapeLayer, let path = shape.path {
                // Pivot around the shape's own middle, so it spins in place when knocked off.
                hit = path.boundingBoxOfPath.insetBy(dx: -2, dy: -2)
                let b = l.bounds
                l.anchorPoint = CGPoint(x: hit.midX / b.width, y: hit.midY / b.height)
                l.position = CGPoint(x: hit.midX, y: hit.midY)
            }
            layer.addSublayer(l)
            pieces.append(Piece(layer: l, appearsAt: t, home: l.position, hitRect: hit))
        }

        add(ball(diameter: 56, centre: CGPoint(x: cx, y: 28)), at: 0)
        add(ball(diameter: 42, centre: CGPoint(x: cx, y: 72)), at: 3)
        add(ball(diameter: 32, centre: CGPoint(x: cx, y: 105)), at: 6)

        // Twig arms
        let arms = CAShapeLayer()
        arms.frame = layer.bounds
        let path = CGMutablePath()
        path.move(to: CGPoint(x: cx - 18, y: 78)); path.addLine(to: CGPoint(x: cx - 46, y: 96))
        path.move(to: CGPoint(x: cx - 38, y: 91)); path.addLine(to: CGPoint(x: cx - 44, y: 104))
        path.move(to: CGPoint(x: cx + 18, y: 78)); path.addLine(to: CGPoint(x: cx + 44, y: 92))
        path.move(to: CGPoint(x: cx + 36, y: 88)); path.addLine(to: CGPoint(x: cx + 46, y: 82))
        arms.path = path
        arms.strokeColor = (NSColor(hex: "#5B3A22") ?? .brown).cgColor
        arms.lineWidth = 2.5
        arms.lineCap = .round
        arms.fillColor = nil
        add(arms, at: 9)

        // Coal eyes and buttons
        let coal = CAShapeLayer()
        coal.frame = layer.bounds
        let dots = CGMutablePath()
        for p in [CGPoint(x: cx - 6, y: 109), CGPoint(x: cx + 6, y: 109),
                  CGPoint(x: cx, y: 80), CGPoint(x: cx, y: 70), CGPoint(x: cx, y: 60)] {
            dots.addEllipse(in: CGRect(x: p.x - 2.2, y: p.y - 2.2, width: 4.4, height: 4.4))
        }
        coal.path = dots
        coal.fillColor = (NSColor(hex: "#222222") ?? .black).cgColor
        add(coal, at: 11)

        // Carrot nose
        let nose = CAShapeLayer()
        nose.frame = layer.bounds
        let carrot = CGMutablePath()
        carrot.move(to: CGPoint(x: cx, y: 104))
        carrot.addLine(to: CGPoint(x: cx + 15, y: 101))
        carrot.addLine(to: CGPoint(x: cx, y: 99))
        carrot.closeSubpath()
        nose.path = carrot
        nose.fillColor = (NSColor(hex: "#F07A1A") ?? .orange).cgColor
        add(nose, at: 12.5)

        // Red scarf
        let scarf = CAShapeLayer()
        scarf.frame = layer.bounds
        let s = CGMutablePath()
        s.addRoundedRect(in: CGRect(x: cx - 17, y: 87, width: 34, height: 8), cornerWidth: 4, cornerHeight: 4)
        s.addRoundedRect(in: CGRect(x: cx + 6, y: 70, width: 8, height: 20), cornerWidth: 3, cornerHeight: 3)
        scarf.path = s
        scarf.fillColor = (NSColor(hex: "#D7263D") ?? .red).cgColor
        add(scarf, at: 14)

        // Woolly hat with a bobble
        let hat = CAShapeLayer()
        hat.frame = layer.bounds
        let h = CGMutablePath()
        h.addRoundedRect(in: CGRect(x: cx - 15, y: 115, width: 30, height: 7), cornerWidth: 3, cornerHeight: 3)
        h.move(to: CGPoint(x: cx - 13, y: 121))
        h.addCurve(to: CGPoint(x: cx + 13, y: 121), control1: CGPoint(x: cx - 12, y: 136), control2: CGPoint(x: cx + 12, y: 136))
        h.closeSubpath()
        h.addEllipse(in: CGRect(x: cx - 5, y: 131, width: 10, height: 10))
        hat.path = h
        hat.fillColor = (NSColor(hex: "#2F6B4F") ?? .green).cgColor
        add(hat, at: 16)
    }

    /// A shaded snowball.
    private func ball(diameter d: CGFloat, centre: CGPoint) -> CALayer {
        let l = CALayer()
        l.frame = CGRect(x: centre.x - d / 2, y: centre.y - d / 2, width: d, height: d)
        let px = Int(d * scale)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        if let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                               space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            let r = CGFloat(px) / 2
            let colours = [
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
                CGColor(srgbRed: 0.93, green: 0.95, blue: 0.99, alpha: 1),
                CGColor(srgbRed: 0.74, green: 0.8, blue: 0.9, alpha: 1),
            ] as CFArray
            if let g = CGGradient(colorsSpace: space, colors: colours, locations: [0, 0.6, 1]) {
                ctx.addEllipse(in: CGRect(x: 0, y: 0, width: px, height: px))
                ctx.clip()
                ctx.drawRadialGradient(g, startCenter: CGPoint(x: r * 0.75, y: r * 1.3), startRadius: 0,
                                       endCenter: CGPoint(x: r, y: r), endRadius: r * 1.05,
                                       options: [.drawsAfterEndLocation])
            }
            l.contents = ctx.makeImage()
        }
        l.shadowColor = NSColor(srgbRed: 0.2, green: 0.3, blue: 0.5, alpha: 1).cgColor
        l.shadowOpacity = 0.25
        l.shadowRadius = 2
        l.shadowOffset = CGSize(width: 0, height: -1)
        return l
    }
}
