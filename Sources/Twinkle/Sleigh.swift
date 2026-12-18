import AppKit
import QuartzCore

extension Notification.Name {
    /// Send the sleigh across the screen now (Settings' Preview button).
    static let twinklePreviewSleigh = Notification.Name("TwinklePreviewSleigh")
}

/// After dark on Christmas Eve, now and then a sleigh pulled by four reindeer crosses the top of
/// the screen, leaving a trail of gold sparkles (and sleigh bells, if sounds are on).
/// The artwork is original and drawn in code.
@MainActor
final class SleighFlights: NSObject {
    private var timer: Timer?
    private var flights: [OverlayWindow] = []
    private var enabled = false
    private var suspended = false
    private var hidden = false
    private var behindWindows = false
    /// Two galloping frames, facing right and facing left.
    private lazy var right: [CGImage] = Self.drawFrames(facingRight: true)
    private lazy var left: [CGImage] = Self.drawFrames(facingRight: false)
    private lazy var sparkle: CGImage? = Self.drawSparkle()

    func refresh(enabled: Bool, suspended: Bool, hidden: Bool, behindWindows: Bool) {
        self.hidden = hidden
        self.behindWindows = behindWindows
        self.suspended = suspended
        if suspended { endFlights() }
        guard enabled != self.enabled else { return }
        self.enabled = enabled
        if enabled {
            scheduleNext(after: Double.random(in: 20...60))
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    /// Sends the sleigh across straight away.
    func flyNow() { launch() }

    private func scheduleNext(after seconds: Double) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(timeInterval: seconds, target: self, selector: #selector(tick),
                                     userInfo: nil, repeats: false)
        timer?.tolerance = 5
    }

    @objc private func tick() {
        guard enabled else { return }
        if !suspended { launch() }
        scheduleNext(after: Double.random(in: 8 * 60...20 * 60))
    }

    private func launch() {
        let screen = NSScreen.active
        let frame = screen.frame
        let size = frame.size
        let calm = Motion.reduced
        let level = behindWindows
            ? NSWindow.Level.behindWindows
            : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 2)
        let w = OverlayWindow(level: level)
        w.setFrame(frame, display: false)
        w.hideFromCapture(hidden)
        let view = NSView(frame: CGRect(origin: .zero, size: size))
        let root = CALayer()
        view.layer = root
        view.wantsLayer = true
        w.contentView = view

        let goingRight = Bool.random()
        let frames = goingRight ? right : left
        let team = CALayer()
        team.contents = frames[0]
        team.contentsScale = 2
        team.bounds = CGRect(x: 0, y: 0, width: 300, height: 72)
        team.shadowColor = NSColor(calibratedRed: 1, green: 0.85, blue: 0.45, alpha: 1).cgColor
        team.shadowOpacity = 0.55
        team.shadowRadius = 5
        team.shadowOffset = .zero

        // A gentle arc across the top of the screen, under the lights.
        let top = size.height - screen.menuBarHeight
        let y0 = top - CGFloat.random(in: 130...210)
        let startX: CGFloat = goingRight ? -170 : size.width + 170
        let endX: CGFloat = goingRight ? size.width + 170 : -170
        let path = CGMutablePath()
        path.move(to: CGPoint(x: startX, y: y0))
        path.addQuadCurve(to: CGPoint(x: endX, y: y0 + CGFloat.random(in: -20...40)),
                          control: CGPoint(x: size.width / 2, y: y0 + CGFloat.random(in: 40...90)))
        team.position = CGPoint(x: endX, y: y0)
        root.addSublayer(team)

        let speed: Double = calm ? 120 : 200   // points a second
        let duration = Double(size.width + 340) / speed
        let now = CACurrentMediaTime()
        let fly = CAKeyframeAnimation(keyPath: "position")
        fly.path = path
        fly.duration = duration
        fly.beginTime = now
        fly.fillMode = .backwards
        fly.calculationMode = .paced
        team.add(fly, forKey: "fly")
        if !calm {
            let gallop = CAKeyframeAnimation(keyPath: "contents")
            gallop.values = frames
            gallop.duration = 0.36
            gallop.repeatCount = .infinity
            gallop.calculationMode = .discrete
            team.add(gallop, forKey: "gallop")
            let bob = CABasicAnimation(keyPath: "position.y")
            bob.fromValue = -3
            bob.toValue = 3
            bob.isAdditive = true
            bob.duration = 0.36
            bob.autoreverses = true
            bob.repeatCount = .infinity
            bob.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            team.add(bob, forKey: "bob")
        }

        // A trail of gold sparkles from the back of the sleigh, drifting down as they fade.
        if !calm, let sparkle {
            let trail = CAEmitterLayer()
            trail.emitterShape = .point
            trail.renderMode = .additive
            let cell = CAEmitterCell()
            cell.contents = sparkle
            cell.birthRate = 45
            cell.lifetime = 1.8
            cell.velocity = 12
            cell.emissionRange = .pi * 2
            cell.yAcceleration = -18
            cell.scale = 0.35
            cell.scaleRange = 0.2
            cell.alphaSpeed = -0.55
            cell.spin = 1.5
            cell.spinRange = 3
            trail.emitterCells = [cell]
            root.insertSublayer(trail, below: team)
            var shift = CGAffineTransform(translationX: goingRight ? -140 : 140, y: -12)
            let trailPath = path.copy(using: &shift) ?? path
            let follow = CAKeyframeAnimation(keyPath: "emitterPosition")
            follow.path = trailPath
            follow.duration = duration
            follow.beginTime = now
            follow.fillMode = .both
            follow.calculationMode = .paced
            trail.add(follow, forKey: "follow")
            trail.emitterPosition = trailPath.currentPoint
        }

        w.orderFrontRegardless()
        flights.append(w)
        Sounds.play(.sleighBells)
        Timer.scheduledTimer(timeInterval: duration + 2.5, target: self, selector: #selector(endOldest),
                             userInfo: nil, repeats: false)
    }

    @objc private func endOldest() {
        guard !flights.isEmpty else { return }
        let w = flights.removeFirst()
        w.orderOut(nil)
        w.close()
    }

    private func endFlights() {
        for w in flights {
            w.orderOut(nil)
            w.close()
        }
        flights.removeAll()
    }

    // MARK: Artwork (original, drawn in code)

    /// Two frames of four reindeer pulling a sleigh: alternate reindeer reach out, then tuck in.
    /// 600 × 144 pixels, for a 300 × 72 point layer.
    private static func drawFrames(facingRight: Bool) -> [CGImage] {
        [false, true].map { swap -> CGImage in
            let ctx = CGContext(data: nil, width: 600, height: 144, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.scaleBy(x: 2, y: 2)
            if !facingRight {
                ctx.translateBy(x: 300, y: 0)
                ctx.scaleBy(x: -1, y: 1)
            }
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            let xs: [CGFloat] = [112, 152, 192, 232]
            // The reins, from Santa's hands through the team.
            ctx.setStrokeColor(colour(0.91, 0.72, 0.29))
            ctx.setLineWidth(0.9)
            ctx.move(to: CGPoint(x: 68, y: 37))
            for (i, x) in xs.enumerated() {
                let lift: CGFloat = (i % 2 == 0) != swap ? 1.5 : 0
                ctx.addLine(to: CGPoint(x: x + 24, y: 22 + lift))
            }
            ctx.strokePath()

            drawSleigh(ctx)
            for (i, x) in xs.enumerated() {
                let reaching = (i % 2 == 0) != swap
                drawReindeer(ctx, at: CGPoint(x: x, y: reaching ? 9.5 : 8), reaching: reaching)
            }
            return ctx.makeImage()!
        }
    }

    private static func colour(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    private static func drawSleigh(_ ctx: CGContext) {
        let gold = colour(0.91, 0.72, 0.29)
        // Runner with a curl at the front, and two struts.
        ctx.setStrokeColor(gold)
        ctx.setLineWidth(2.4)
        ctx.move(to: CGPoint(x: 10, y: 8))
        ctx.addLine(to: CGPoint(x: 84, y: 8))
        ctx.addQuadCurve(to: CGPoint(x: 98, y: 22), control: CGPoint(x: 98, y: 8))
        ctx.addQuadCurve(to: CGPoint(x: 91, y: 24), control: CGPoint(x: 96, y: 28))
        ctx.strokePath()
        ctx.setLineWidth(2)
        for x in [24.0, 70.0] as [CGFloat] {
            ctx.move(to: CGPoint(x: x, y: 8))
            ctx.addLine(to: CGPoint(x: x, y: 16))
        }
        ctx.strokePath()

        // A sack of presents behind the seat.
        ctx.setFillColor(colour(0.18, 0.45, 0.25))
        ctx.fillEllipse(in: CGRect(x: 13, y: 33, width: 24, height: 21))
        ctx.setFillColor(gold)
        ctx.fillEllipse(in: CGRect(x: 22, y: 51, width: 6, height: 4))

        // The sleigh's body: a high back, a dip for the seat and a rolled front.
        let body = CGMutablePath()
        body.move(to: CGPoint(x: 8, y: 16))
        body.addLine(to: CGPoint(x: 82, y: 16))
        body.addQuadCurve(to: CGPoint(x: 92, y: 30), control: CGPoint(x: 91, y: 16))
        body.addQuadCurve(to: CGPoint(x: 85, y: 34), control: CGPoint(x: 94, y: 37))
        body.addLine(to: CGPoint(x: 62, y: 30))
        body.addLine(to: CGPoint(x: 40, y: 30))
        body.addQuadCurve(to: CGPoint(x: 17, y: 46), control: CGPoint(x: 19, y: 30))
        body.addQuadCurve(to: CGPoint(x: 8, y: 42), control: CGPoint(x: 9, y: 50))
        body.closeSubpath()
        ctx.setFillColor(colour(0.78, 0.13, 0.18))
        ctx.addPath(body)
        ctx.fillPath()
        ctx.setStrokeColor(gold)
        ctx.setLineWidth(1.2)
        ctx.move(to: CGPoint(x: 12, y: 21))
        ctx.addLine(to: CGPoint(x: 85, y: 21))
        ctx.strokePath()

        // Santa: red coat, belt, white beard and trim, a hat flopping back.
        ctx.setFillColor(colour(0.85, 0.12, 0.16))
        ctx.fillEllipse(in: CGRect(x: 41, y: 27, width: 21, height: 23))
        ctx.setFillColor(colour(0.12, 0.1, 0.1))
        ctx.fill(CGRect(x: 41.5, y: 34, width: 20, height: 3))
        ctx.setFillColor(colour(0.97, 0.95, 0.92))
        ctx.fillEllipse(in: CGRect(x: 51, y: 37, width: 12, height: 12))
        ctx.setFillColor(colour(0.95, 0.78, 0.65))
        ctx.fillEllipse(in: CGRect(x: 52.5, y: 45, width: 9, height: 9))
        let hat = CGMutablePath()
        hat.move(to: CGPoint(x: 51, y: 53))
        hat.addLine(to: CGPoint(x: 62, y: 53))
        hat.addQuadCurve(to: CGPoint(x: 47, y: 62), control: CGPoint(x: 58, y: 64))
        hat.closeSubpath()
        ctx.setFillColor(colour(0.85, 0.12, 0.16))
        ctx.addPath(hat)
        ctx.fillPath()
        ctx.setFillColor(colour(0.97, 0.95, 0.92))
        ctx.fill(CGRect(x: 50.5, y: 51.5, width: 12, height: 3))
        ctx.fillEllipse(in: CGRect(x: 44.5, y: 59.5, width: 5, height: 5))
        // An arm out to the reins.
        ctx.setStrokeColor(colour(0.85, 0.12, 0.16))
        ctx.setLineWidth(4)
        ctx.move(to: CGPoint(x: 57, y: 40))
        ctx.addLine(to: CGPoint(x: 66, y: 37))
        ctx.strokePath()
        ctx.setFillColor(colour(0.12, 0.1, 0.1))
        ctx.fillEllipse(in: CGRect(x: 65, y: 35, width: 4.5, height: 4.5))
    }

    /// One reindeer facing right, its back hooves at `o`. `reaching` stretches the legs out.
    private static func drawReindeer(_ ctx: CGContext, at o: CGPoint, reaching: Bool) {
        let brown = colour(0.5, 0.33, 0.2)
        let light = colour(0.72, 0.55, 0.38)
        let antler = colour(0.86, 0.75, 0.56)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x, y: o.y + y) }

        // Legs first, so the body sits over them.
        ctx.setStrokeColor(brown)
        ctx.setLineWidth(2.4)
        let legs: [[CGPoint]] = reaching
            ? [[p(25, 14), p(36, 8)], [p(23, 14), p(33, 5)], [p(8, 14), p(-3, 9)], [p(10, 14), p(0, 6)]]
            : [[p(25, 14), p(28, 8), p(24, 5)], [p(23, 14), p(25, 7), p(21, 5)],
               [p(8, 14), p(6, 7), p(11, 5)], [p(10, 14), p(9, 7), p(14, 6)]]
        for leg in legs {
            ctx.move(to: leg[0])
            for point in leg.dropFirst() { ctx.addLine(to: point) }
        }
        ctx.strokePath()
        ctx.setFillColor(colour(0.15, 0.1, 0.08))
        for leg in legs {
            let end = leg.last!
            ctx.fillEllipse(in: CGRect(x: end.x - 1.3, y: end.y - 1.3, width: 2.6, height: 2.6))
        }

        // Body, neck, head and muzzle.
        ctx.setFillColor(brown)
        ctx.fillEllipse(in: CGRect(x: o.x + 3, y: o.y + 11, width: 27, height: 12))
        let neck = CGMutablePath()
        neck.move(to: p(23, 19))
        neck.addLine(to: p(30, 32))
        neck.addLine(to: p(35, 31))
        neck.addLine(to: p(29, 16))
        neck.closeSubpath()
        ctx.addPath(neck)
        ctx.fillPath()
        ctx.fillEllipse(in: CGRect(x: o.x + 29, y: o.y + 28.5, width: 11, height: 7))
        ctx.setFillColor(light)
        ctx.fillEllipse(in: CGRect(x: o.x + 36, y: o.y + 28.5, width: 6, height: 4.5))
        ctx.fillEllipse(in: CGRect(x: o.x + 1, y: o.y + 18, width: 4.5, height: 3.5))
        // An ear and a dark eye.
        ctx.setFillColor(brown)
        ctx.move(to: p(30, 34.5))
        ctx.addLine(to: p(26.5, 38))
        ctx.addLine(to: p(32, 35.5))
        ctx.closePath()
        ctx.fillPath()
        ctx.setFillColor(colour(0.1, 0.07, 0.05))
        ctx.fillEllipse(in: CGRect(x: o.x + 33.5, y: o.y + 32, width: 1.6, height: 1.6))

        // Antlers: two branching beams.
        ctx.setStrokeColor(antler)
        ctx.setLineWidth(1.3)
        ctx.move(to: p(32, 35))
        ctx.addQuadCurve(to: p(28, 46), control: p(34, 42))
        ctx.move(to: p(31, 40))
        ctx.addLine(to: p(35, 44))
        ctx.move(to: p(29.5, 43.5))
        ctx.addLine(to: p(33, 48))
        ctx.move(to: p(30.5, 35))
        ctx.addQuadCurve(to: p(24, 44), control: p(28, 42))
        ctx.move(to: p(27, 40))
        ctx.addLine(to: p(23.5, 40.5))
        ctx.strokePath()

        // A red harness with a little gold bell.
        ctx.setStrokeColor(colour(0.8, 0.12, 0.16))
        ctx.setLineWidth(1.6)
        ctx.move(to: p(21, 12.5))
        ctx.addLine(to: p(23.5, 23))
        ctx.strokePath()
        ctx.setFillColor(colour(0.95, 0.78, 0.3))
        ctx.fillEllipse(in: CGRect(x: o.x + 22, y: o.y + 11.5, width: 3.2, height: 3.2))
    }

    /// A tiny four-pointed gold sparkle for the trail.
    private static func drawSparkle() -> CGImage? {
        let ctx = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let ctx else { return nil }
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 16, y: 31))
        path.addQuadCurve(to: CGPoint(x: 31, y: 16), control: CGPoint(x: 18, y: 18))
        path.addQuadCurve(to: CGPoint(x: 16, y: 1), control: CGPoint(x: 18, y: 14))
        path.addQuadCurve(to: CGPoint(x: 1, y: 16), control: CGPoint(x: 14, y: 14))
        path.addQuadCurve(to: CGPoint(x: 16, y: 31), control: CGPoint(x: 14, y: 18))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0.86, blue: 0.45, alpha: 1))
        ctx.addPath(path)
        ctx.fillPath()
        return ctx.makeImage()
    }
}
