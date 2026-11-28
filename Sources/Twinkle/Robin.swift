import AppKit
import QuartzCore

/// A stretch of snow the robin could stand on.
struct Perch {
    let id: CGWindowID
    /// Absolute x ranges (field coordinates) with visible snow at least a few points deep.
    let ranges: [ClosedRange<CGFloat>]
}

/// What the robin needs to know about the snow.
@MainActor
protocol PerchProvider: AnyObject {
    func perches() -> [Perch]
    /// Height of the snow surface at x on a perch, or nil if the perch has gone.
    func surface(of id: CGWindowID, at x: CGFloat) -> CGFloat?
    /// True while a perch's window is moving, or the snow has just been blown or brushed off.
    func isDisturbed(_ id: CGWindowID) -> Bool
}

/// Now and then a robin flies in, lands on a snowy window edge, hops about and flies off.
@MainActor
final class RobinVisitor {
    let layer = CALayer()
    weak var provider: PerchProvider?

    private enum Phase { case away, flyingIn, perched, hopping, flyingOut }

    private let size: CGSize
    private var phase = Phase.away
    private var wait: CGFloat = CGFloat.random(in: 25...60)
    private var t: CGFloat = 0
    private var duration: CGFloat = 1
    private var from = CGPoint.zero
    private var to = CGPoint.zero
    private var control = CGPoint.zero
    private var perchID: CGWindowID = 0
    private var range: ClosedRange<CGFloat> = 0...0
    private var hopsLeft = 0
    private var facing: CGFloat = -1      // -1 faces left (as drawn), +1 faces right
    private var flap: CGFloat = 0
    private var peckUntil: CGFloat = 0
    private var clock: CGFloat = 0

    init(size: CGSize, scale: CGFloat) {
        self.size = size
        layer.bounds = CGRect(x: 0, y: 0, width: 30, height: 30)
        layer.anchorPoint = CGPoint(x: 0.5, y: 3.0 / 48)   // the feet
        layer.contentsScale = scale
        layer.contents = RobinArt.shared.stand
        layer.isHidden = true
        layer.zPosition = 10
    }

    /// Called every frame. `mouse` is in field coordinates.
    func step(dt: CGFloat, mouse: CGPoint?, enabled: Bool) {
        clock += dt
        guard let provider else { return }

        switch phase {
        case .away:
            guard enabled else { return }
            wait -= dt
            if wait <= 0 { tryToArrive(provider) }

        case .flyingIn:
            t += dt / duration
            fly(progress: min(1, t), dt: dt)
            if provider.surface(of: perchID, at: to.x) == nil || provider.isDisturbed(perchID) {
                leave(); return
            }
            if t >= 1 {
                phase = .perched
                wait = CGFloat.random(in: 1.5...4)
                hopsLeft = Int.random(in: 2...5)
                land()
            }

        case .perched:
            guard let y = provider.surface(of: perchID, at: from.x), !provider.isDisturbed(perchID), enabled else {
                leave(); return
            }
            if startled(mouse) { leave(); return }
            from.y = y
            layer.position = from
            // Now and then, a peck at the snow.
            if clock < peckUntil {
                layer.setAffineTransform(CGAffineTransform(scaleX: -facing, y: 1).rotated(by: 0.45))
            } else {
                layer.setAffineTransform(CGAffineTransform(scaleX: -facing, y: 1))
                if Int.random(in: 0..<240) == 0 { peckUntil = clock + 0.35 }
            }
            wait -= dt
            if wait <= 0 {
                if hopsLeft > 0 { startHop() } else { leave() }
            }

        case .hopping:
            guard !provider.isDisturbed(perchID), enabled else { leave(); return }
            if startled(mouse) { leave(); return }
            t += dt / duration
            let p = min(1, t)
            let x = from.x + (to.x - from.x) * p
            guard let y = provider.surface(of: perchID, at: x) else { leave(); return }
            layer.position = CGPoint(x: x, y: y + sin(p * .pi) * 7)
            layer.contents = RobinArt.shared.stand
            if t >= 1 {
                from = CGPoint(x: to.x, y: y)
                hopsLeft -= 1
                phase = .perched
                wait = CGFloat.random(in: 0.6...3)
            }

        case .flyingOut:
            t += dt / duration
            fly(progress: min(1, t), dt: dt)
            if t >= 1 {
                phase = .away
                layer.isHidden = true
                wait = CGFloat.random(in: 60...150)
            }
        }
    }

    // MARK: Behaviour

    private func tryToArrive(_ provider: PerchProvider) {
        let choices = provider.perches().flatMap { perch in
            perch.ranges.filter { $0.upperBound - $0.lowerBound > 70 }.map { (perch.id, $0) }
        }
        guard let choice = choices.randomElement() else {
            wait = CGFloat.random(in: 20...40)
            return
        }
        let (id, r) = choice
        let landX = CGFloat.random(in: (r.lowerBound + 25)...(r.upperBound - 25))
        guard let y = provider.surface(of: id, at: landX) else {
            wait = CGFloat.random(in: 20...40)
            return
        }
        perchID = id
        range = r
        let fromLeft = Bool.random()
        facing = fromLeft ? 1 : -1
        from = CGPoint(x: fromLeft ? -30 : size.width + 30, y: min(size.height - 40, y + CGFloat.random(in: 80...220)))
        to = CGPoint(x: landX, y: y)
        control = CGPoint(x: (from.x + to.x) / 2, y: max(from.y, to.y) + 60)
        duration = max(1.4, abs(to.x - from.x) / 420)
        t = 0
        phase = .flyingIn
        layer.isHidden = false
        layer.position = from
    }

    private func land() {
        from = to
        layer.contents = RobinArt.shared.stand
        layer.position = from
        layer.setAffineTransform(CGAffineTransform(scaleX: -facing, y: 1))
    }

    private func startHop() {
        var target = from.x + CGFloat.random(in: 12...26) * (Bool.random() ? 1 : -1)
        target = min(max(target, range.lowerBound + 12), range.upperBound - 12)
        facing = target >= from.x ? 1 : -1
        layer.setAffineTransform(CGAffineTransform(scaleX: -facing, y: 1))
        to = CGPoint(x: target, y: from.y)
        t = 0
        duration = 0.32
        phase = .hopping
    }

    private func leave() {
        guard phase != .away, phase != .flyingOut else { return }
        let start = layer.position
        let goRight = Bool.random()
        facing = goRight ? 1 : -1
        from = start
        to = CGPoint(x: goRight ? size.width + 40 : -40, y: min(size.height + 40, start.y + CGFloat.random(in: 160...320)))
        control = CGPoint(x: start.x + (to.x - start.x) * 0.3, y: start.y + 40)
        duration = max(1.2, abs(to.x - from.x) / 520)
        t = 0
        phase = .flyingOut
    }

    private func startled(_ mouse: CGPoint?) -> Bool {
        guard let m = mouse else { return false }
        let p = layer.position
        return hypot(m.x - p.x, m.y - p.y) < 70
    }

    private func fly(progress p: CGFloat, dt: CGFloat) {
        let u = 1 - p
        let pos = CGPoint(x: u * u * from.x + 2 * u * p * control.x + p * p * to.x,
                          y: u * u * from.y + 2 * u * p * control.y + p * p * to.y)
        layer.position = pos
        flap += dt
        let up = Int(flap / 0.07) % 2 == 0
        layer.contents = up ? RobinArt.shared.wingsUp : RobinArt.shared.wingsDown
        layer.setAffineTransform(CGAffineTransform(scaleX: -facing, y: 1))
    }
}

/// An original robin, drawn in code: round brown body, orange-red breast, little dark eye.
@MainActor
final class RobinArt {
    static let shared = RobinArt()

    let stand: CGImage
    let wingsUp: CGImage
    let wingsDown: CGImage

    private init() {
        stand = Self.draw(wing: .folded)
        wingsUp = Self.draw(wing: .up)
        wingsDown = Self.draw(wing: .down)
    }

    private enum Wing { case folded, up, down }

    /// Drawn facing left in a 48 × 48 box (y up), feet at y ≈ 3.
    private static func draw(wing: Wing) -> CGImage {
        let scale: CGFloat = 4
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: Int(48 * scale), height: Int(48 * scale), bitsPerComponent: 8,
                            bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
        func colour(_ hex: String) -> CGColor { (NSColor(hex: hex) ?? .brown).cgColor }

        let brown = colour("#7E5C3E")
        let darkBrown = colour("#5A3F29")
        let breast = colour("#E25A2C")
        let belly = colour("#F1E7D9")

        // Legs (tucked away in flight)
        if wing == .folded {
            ctx.setStrokeColor(colour("#3A2A20"))
            ctx.setLineWidth(1.2)
            ctx.setLineCap(.round)
            for x in [21.0, 26.0] as [CGFloat] {
                ctx.move(to: CGPoint(x: x, y: 11))
                ctx.addLine(to: CGPoint(x: x - 0.5, y: 3))
                ctx.move(to: CGPoint(x: x - 3, y: 3))
                ctx.addLine(to: CGPoint(x: x + 2, y: 3))
            }
            ctx.strokePath()
        }

        // Tail
        ctx.setFillColor(darkBrown)
        ctx.move(to: CGPoint(x: 35, y: 21))
        ctx.addLine(to: CGPoint(x: 46, y: 28))
        ctx.addLine(to: CGPoint(x: 47, y: 23))
        ctx.addLine(to: CGPoint(x: 36, y: 16))
        ctx.closePath()
        ctx.fillPath()

        // Body
        let body = CGRect(x: 10, y: 9, width: 28, height: 22)
        ctx.setFillColor(brown)
        ctx.fillEllipse(in: body)
        ctx.saveGState()
        ctx.addEllipse(in: body)
        ctx.clip()
        ctx.setFillColor(belly)
        ctx.fillEllipse(in: CGRect(x: 14, y: 5, width: 20, height: 12))
        ctx.setFillColor(breast)
        ctx.fillEllipse(in: CGRect(x: 7, y: 12, width: 17, height: 19))
        ctx.restoreGState()

        // Head
        ctx.setFillColor(brown)
        ctx.fillEllipse(in: CGRect(x: 6, y: 22, width: 17, height: 16))
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: 6, y: 22, width: 17, height: 16))
        ctx.clip()
        ctx.setFillColor(breast)
        ctx.fillEllipse(in: CGRect(x: 3, y: 19, width: 13, height: 14))
        ctx.restoreGState()

        // Beak and eye
        ctx.setFillColor(colour("#3A2A20"))
        ctx.move(to: CGPoint(x: 7, y: 31.5))
        ctx.addLine(to: CGPoint(x: 2.5, y: 30.5))
        ctx.addLine(to: CGPoint(x: 7, y: 29.2))
        ctx.closePath()
        ctx.fillPath()
        ctx.setFillColor(colour("#111111"))
        ctx.fillEllipse(in: CGRect(x: 10.2, y: 30.2, width: 3, height: 3))
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: 10.9, y: 31.7, width: 1, height: 1))

        // Wing
        ctx.setFillColor(darkBrown)
        switch wing {
        case .folded:
            ctx.saveGState()
            ctx.translateBy(x: 28, y: 20)
            ctx.rotate(by: -0.25)
            ctx.fillEllipse(in: CGRect(x: -8, y: -4.5, width: 16, height: 9))
            ctx.restoreGState()
        case .up:
            ctx.move(to: CGPoint(x: 22, y: 26))
            ctx.addCurve(to: CGPoint(x: 38, y: 46), control1: CGPoint(x: 26, y: 38), control2: CGPoint(x: 32, y: 45))
            ctx.addCurve(to: CGPoint(x: 34, y: 24), control1: CGPoint(x: 41, y: 38), control2: CGPoint(x: 39, y: 29))
            ctx.closePath()
            ctx.fillPath()
        case .down:
            ctx.move(to: CGPoint(x: 22, y: 21))
            ctx.addCurve(to: CGPoint(x: 36, y: 3), control1: CGPoint(x: 25, y: 11), control2: CGPoint(x: 31, y: 4))
            ctx.addCurve(to: CGPoint(x: 34, y: 22), control1: CGPoint(x: 40, y: 9), control2: CGPoint(x: 38, y: 17))
            ctx.closePath()
            ctx.fillPath()
        }
        return ctx.makeImage()!
    }
}
