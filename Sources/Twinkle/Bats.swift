import AppKit
import QuartzCore

extension Notification.Name {
    /// Send a few bats across the screen now (Settings' Preview button).
    static let twinklePreviewBats = Notification.Name("TwinklePreviewBats")
}

/// On Halloween nights, now and then a bat or a little colony flits across the screen.
@MainActor
final class BatFlights: NSObject {
    private var timer: Timer?
    private var flights: [OverlayWindow] = []
    private var enabled = false
    private var suspended = false
    private var hidden = false
    private var behindWindows = false
    private lazy var frames: [CGImage] = Self.drawFrames()

    func refresh(enabled: Bool, suspended: Bool, hidden: Bool, behindWindows: Bool) {
        self.hidden = hidden
        self.behindWindows = behindWindows
        self.suspended = suspended
        if suspended { endFlights() }
        guard enabled != self.enabled else { return }
        self.enabled = enabled
        if enabled {
            scheduleNext(after: Double.random(in: 4...12))
        } else {
            timer?.invalidate()
            timer = nil
            endFlights()
        }
    }

    /// Sends some bats across straight away.
    func flyNow(count: Int = 3) {
        launch(count: count)
    }

    private func scheduleNext(after seconds: Double) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(timeInterval: seconds, target: self, selector: #selector(tick),
                                     userInfo: nil, repeats: false)
        timer?.tolerance = 2
    }

    @objc private func tick() {
        guard enabled else { return }
        if !suspended {
            // Mostly a lone bat, sometimes a few together.
            launch(count: Int.random(in: 0..<10) < 7 ? 1 : Int.random(in: 2...4))
        }
        scheduleNext(after: Double.random(in: 35...110))
    }

    private func launch(count: Int) {
        let screen = NSScreen.active
        let frame = screen.frame
        // With Reduce Motion on, bats glide slowly on gentle curves without flapping.
        let calm = Motion.reduced
        let size = frame.size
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

        let now = CACurrentMediaTime()
        let fromLeft = Bool.random()
        let baseY = CGFloat.random(in: size.height * 0.45...size.height * 0.85)
        var longest = 0.0
        for i in 0..<count {
            let bat = CALayer()
            bat.contents = frames[0]
            bat.contentsScale = 2
            let s = CGFloat.random(in: 0.7...1.15) * (i == 0 ? 1.1 : 1)
            bat.bounds = CGRect(x: 0, y: 0, width: 60 * s, height: 40 * s)
            bat.shadowColor = NSColor(calibratedRed: 1, green: 0.55, blue: 0.1, alpha: 1).cgColor
            bat.shadowOpacity = 0.35
            bat.shadowRadius = 4
            bat.shadowOffset = .zero
            bat.opacity = 0.95

            // A swooping, uneven path from one side to the other.
            let startX: CGFloat = fromLeft ? -60 : size.width + 60
            let endX: CGFloat = fromLeft ? size.width + 60 : -60
            let y0 = baseY + CGFloat.random(in: -40...40)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: startX, y: y0))
            let swoops = Int.random(in: 2...4)
            for k in 1...swoops {
                let f = CGFloat(k) / CGFloat(swoops)
                let x = startX + (endX - startX) * f
                let swoop: CGFloat = calm ? 0.3 : 1
                let y = y0 + CGFloat.random(in: -110...110) * swoop
                let cx = startX + (endX - startX) * (f - 0.5 / CGFloat(swoops))
                let cy = y + CGFloat.random(in: -120...120) * swoop
                path.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy))
            }
            bat.position = CGPoint(x: endX, y: y0)
            root.addSublayer(bat)

            let duration = Double.random(in: 4.5...7.5) * Double(size.width / 1500)
            let fly = CAKeyframeAnimation(keyPath: "position")
            fly.path = path
            fly.duration = max(3.5, duration) * (calm ? 1.7 : 1)
            fly.beginTime = now + Double(i) * Double.random(in: 0.15...0.45)
            fly.fillMode = .backwards
            fly.calculationMode = .paced
            let flap = CAKeyframeAnimation(keyPath: "contents")
            flap.values = [frames[0], frames[1], frames[2], frames[1]]
            flap.duration = Double.random(in: 0.22...0.3)
            flap.repeatCount = .infinity
            flap.calculationMode = .discrete
            bat.add(fly, forKey: "fly")
            if calm {
                bat.contents = frames[1]
            } else {
                bat.add(flap, forKey: "flap")
            }
            longest = max(longest, fly.duration + Double(i) * 0.45)
        }
        w.orderFrontRegardless()
        flights.append(w)
        Timer.scheduledTimer(timeInterval: longest + 0.5, target: self, selector: #selector(endOldest),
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

    /// Three wing positions: up, level and down. 120 × 80 pixels, drawn at 2× for a 60 × 40 point bat.
    private static func drawFrames() -> [CGImage] {
        [1.0, 0.1, -0.9].map { lift -> CGImage in
            let ctx = CGContext(data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.translateBy(x: 60, y: 40)
            ctx.scaleBy(x: 2, y: 2)
            let ink = CGColor(srgbRed: 0.1, green: 0.07, blue: 0.13, alpha: 1)
            ctx.setFillColor(ink)

            // Wings: a leading edge out to the tip, then a scalloped trailing edge back to the body.
            for side in [-1.0, 1.0] as [CGFloat] {
                let up = CGFloat(lift)
                let tip = CGPoint(x: 27 * side, y: 11 * up)
                let wing = CGMutablePath()
                wing.move(to: CGPoint(x: 3 * side, y: 2))
                wing.addQuadCurve(to: tip, control: CGPoint(x: 15 * side, y: 6 + 10 * up))
                let scallops: [(CGFloat, CGFloat)] = [(21, -3), (14, -5), (7, -5)]
                var last = tip
                for (x, dy) in scallops {
                    let p = CGPoint(x: x * side, y: dy + 6 * up * (x / 27))
                    let c = CGPoint(x: (last.x + p.x) / 2, y: max(last.y, p.y) + 3)
                    wing.addQuadCurve(to: p, control: c)
                    last = p
                }
                wing.addLine(to: CGPoint(x: 3 * side, y: -3))
                wing.closeSubpath()
                ctx.addPath(wing)
                ctx.fillPath()
            }
            // Body, head and ears.
            ctx.fillEllipse(in: CGRect(x: -4, y: -7, width: 8, height: 12))
            ctx.fillEllipse(in: CGRect(x: -3.5, y: 2, width: 7, height: 6.5))
            for side in [-1.0, 1.0] as [CGFloat] {
                ctx.move(to: CGPoint(x: 1 * side, y: 7))
                ctx.addLine(to: CGPoint(x: 3.2 * side, y: 11.5))
                ctx.addLine(to: CGPoint(x: 3.4 * side, y: 6))
                ctx.closePath()
                ctx.fillPath()
            }
            // Two tiny glinting eyes.
            ctx.setFillColor(CGColor(srgbRed: 1, green: 0.62, blue: 0.2, alpha: 0.9))
            ctx.fillEllipse(in: CGRect(x: -2, y: 4.5, width: 1.3, height: 1.3))
            ctx.fillEllipse(in: CGRect(x: 0.7, y: 4.5, width: 1.3, height: 1.3))
            return ctx.makeImage()!
        }
    }
}
