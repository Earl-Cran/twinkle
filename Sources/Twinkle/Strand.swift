import AppKit
import QuartzCore

/// Where a string of lights is hung, in the overlay view's coordinates (origin bottom-left, y up).
struct StrandPlan {
    /// Points the cable is hooked to, in order.
    var anchors: [CGPoint]
    /// Which way the cable sags between hooks (unit vector).
    var sagDirection: CGVector
    var sag: CGFloat
    /// Which way the bulbs point (unit vector), e.g. down for the menu bar.
    var bulbDirection: CGVector
    /// 0 = bulbs ignore the curve of the cable, 1 = bulbs sit at right angles to it.
    var followCurve: CGFloat
    /// Alternating tilt in radians, for a less mechanical look.
    var tilt: CGFloat
    /// Whether the pointer can push the lights around.
    var interactive: Bool
    /// Extra room the cable may be pushed away from its resting place.
    var maxPush: CGFloat = 40
}

/// One string of lights: a cable plus bulbs, built from Core Animation layers.
/// Brightness animation is cheap (opacity changes); the cable geometry is only
/// recomputed while the pointer is pushing it about.
@MainActor
final class Strand {
    let layer = CALayer()

    private let glowGroup = CALayer()
    private let cable = CAShapeLayer()
    private let drops = CAShapeLayer()      // icicle wires
    private let bulbGroup = CALayer()

    private let plan: StrandPlan
    private let style: StrandStyle
    private let geo: BulbGeometry

    // Cable samples (every ~3pt) with simple spring physics.
    private var rest: [CGPoint] = []
    private var offset: [CGVector] = []
    private var velocity: [CGVector] = []
    private var pin: [CGFloat] = []   // 0 at hooks, 1 mid-span
    private var bounds = CGRect.null
    private var settled = true
    private var appliedSteady = false
    private var sparkleUntil: CFTimeInterval = 0
    private var sparkleStart: CFTimeInterval = 0
    private var heartbeatStart: CFTimeInterval = 0
    private var heartbeatUntil: CFTimeInterval = 0
    private var pulseStart: CFTimeInterval = 0
    private var pulseUntil: CFTimeInterval = 0
    /// The focus timer's progress last drawn (see `focusStep`).
    private var appliedFocus = -1

    private struct Bulb {
        let container: CALayer
        let lit: CALayer
        let glow: CALayer
        let sample: Int
        let index: Int
        let tilt: CGFloat
        let drop: CGFloat
        let phase: Double
        let rate: Double
    }

    private var bulbs: [Bulb] = []

    init(plan: StrandPlan, style: StrandStyle, colors: [NSColor], scale: CGFloat, dim: CGFloat = 1) {
        self.plan = plan
        self.style = style
        self.geo = BulbGeometry(length: CGFloat(style.bulbSize), style: style.bulbStyle)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        layer.opacity = Float(style.opacity * Double(dim))
        layer.addSublayer(glowGroup)
        layer.addSublayer(cable)
        layer.addSublayer(drops)
        layer.addSublayer(bulbGroup)

        let cableColor = NSColor(hex: style.cableColorHex) ?? .black
        cable.fillColor = nil
        cable.strokeColor = cableColor.cgColor
        cable.lineWidth = CGFloat(style.cableThickness)
        cable.lineCap = .round
        cable.lineJoin = .round
        cable.contentsScale = scale

        drops.fillColor = nil
        drops.strokeColor = cableColor.cgColor
        drops.lineWidth = max(0.6, CGFloat(style.cableThickness) * 0.6)
        drops.lineCap = .round
        drops.contentsScale = scale

        buildSamples()
        buildBulbs(colors: colors, socketColor: cableColor.mixed(with: .white, 0.2), scale: scale)
        applyGeometry()

        CATransaction.commit()
    }

    // MARK: Building

    private func buildSamples() {
        let a = plan.anchors
        guard a.count >= 2 else { return }
        let dir = plan.sagDirection.normalized

        for s in 0..<(a.count - 1) {
            let p0 = a[s]
            let p2 = a[s + 1]
            let mid = CGPoint(x: (p0.x + p2.x) / 2, y: (p0.y + p2.y) / 2)
            // A quadratic curve's midpoint sits halfway to its control point,
            // so push the control point out by twice the wanted sag.
            let c = mid + dir * (2 * plan.sag)
            let chord = (p2 - p0).length
            let n = max(6, Int((chord + plan.sag) / 3))
            for k in 0..<n {
                let t = CGFloat(k) / CGFloat(n)
                let u = 1 - t
                rest.append(CGPoint(
                    x: u * u * p0.x + 2 * u * t * c.x + t * t * p2.x,
                    y: u * u * p0.y + 2 * u * t * c.y + t * t * p2.y
                ))
                pin.append(sin(.pi * t))
            }
        }
        rest.append(a[a.count - 1])
        pin.append(0)
        offset = Array(repeating: .zero, count: rest.count)
        velocity = Array(repeating: .zero, count: rest.count)

        let xs = rest.map(\.x)
        let ys = rest.map(\.y)
        if let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() {
            bounds = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                .insetBy(dx: -geo.reach, dy: -geo.reach)
        }
    }

    private func buildBulbs(colors: [NSColor], socketColor: NSColor, scale: CGFloat) {
        guard rest.count > 1 else { return }
        var cumulative = [CGFloat](repeating: 0, count: rest.count)
        for i in 1..<rest.count {
            cumulative[i] = cumulative[i - 1] + (rest[i] - rest[i - 1]).length
        }
        let total = cumulative[cumulative.count - 1]
        let spacing = max(geo.minSpacing, CGFloat(style.spacing))
        let count = Int(total / spacing)
        guard count > 0 else { return }
        let start = (total - CGFloat(count - 1) * spacing) / 2

        var j = 0
        for k in 0..<count {
            let target = start + CGFloat(k) * spacing
            while j < rest.count - 2 && cumulative[j + 1] < target { j += 1 }
            let idx = abs(cumulative[j + 1] - target) < abs(cumulative[j] - target) ? j + 1 : j
            let color = colors[k % colors.count]
            bulbs.append(makeBulb(index: k, sample: idx, color: color, socketColor: socketColor, scale: scale))
        }
    }

    private func makeBulb(index: Int, sample: Int, color: NSColor, socketColor: NSColor, scale: CGFloat) -> Bulb {
        let art = BulbArt.shared.images(for: color, geometry: geo)

        let container = CALayer()
        container.bounds = .zero

        let glassFrame = CGRect(x: -geo.glassWidth / 2, y: -geo.socketLength - geo.glassLength,
                                width: geo.glassWidth, height: geo.glassLength)
        let dim = CALayer()
        dim.contents = art.dim
        dim.frame = glassFrame
        dim.contentsScale = scale

        let lit = CALayer()
        lit.contents = art.lit
        lit.frame = glassFrame
        lit.contentsScale = scale

        let neck = geo.glassLength * 0.08
        let socket = CALayer()
        socket.frame = CGRect(x: -geo.socketWidth / 2, y: -geo.socketLength - neck,
                              width: geo.socketWidth, height: geo.socketLength + neck)
        socket.backgroundColor = socketColor.cgColor
        socket.cornerRadius = geo.socketWidth * 0.22

        container.addSublayer(dim)
        container.addSublayer(lit)
        container.addSublayer(socket)
        bulbGroup.addSublayer(container)

        let glow = CALayer()
        glow.contents = art.glow
        glow.bounds = CGRect(x: 0, y: 0, width: geo.glowSize, height: geo.glowSize)
        glow.contentsScale = scale
        glowGroup.addSublayer(glow)

        let side: CGFloat = index.isMultiple(of: 2) ? 1 : -1
        let jitter = CGFloat(hash01(index, 3) - 0.5) * plan.tilt * 0.6
        let drop = geo.maxDrop > 0 ? 4 + CGFloat(hash01(index, 23)) * (geo.maxDrop - 4) : 0
        return Bulb(
            container: container, lit: lit, glow: glow, sample: sample, index: index,
            tilt: side * plan.tilt + jitter, drop: drop,
            phase: hash01(index, 11) * .pi * 2,
            rate: 0.6 + hash01(index, 17) * 0.9
        )
    }

    // MARK: Geometry

    private func position(_ i: Int) -> CGPoint { rest[i] + offset[i] }

    private func angle(at i: Int, tilt: CGFloat) -> CGFloat {
        let a = position(max(0, i - 1))
        let b = position(min(rest.count - 1, i + 1))
        var t = (b - a).normalized
        if t == .zero { t = CGVector(dx: 1, dy: 0) }
        var n = CGVector(dx: -t.dy, dy: t.dx)
        if n.dot(plan.bulbDirection) < 0 { n = n * -1 }
        var d = (plan.bulbDirection * (1 - plan.followCurve) + n * plan.followCurve).normalized
        if d == .zero { d = plan.bulbDirection }
        // Rotating the local "down" vector (0, -1) by θ gives (sin θ, -cos θ).
        return atan2(d.dx, -d.dy) + tilt
    }

    private func applyGeometry() {
        guard !rest.isEmpty else { return }
        let path = CGMutablePath()
        path.addLines(between: (0..<rest.count).map(position))
        cable.path = path

        let wires = CGMutablePath()
        for b in bulbs {
            var p = position(b.sample)
            let θ: CGFloat
            if b.drop > 0 {
                // Icicle: the bulb dangles straight down on its own short wire.
                let end = p + plan.bulbDirection * b.drop
                wires.move(to: p)
                wires.addLine(to: end)
                p = end
                θ = atan2(plan.bulbDirection.dx, -plan.bulbDirection.dy) + b.tilt * 0.3
            } else {
                θ = angle(at: b.sample, tilt: b.tilt)
            }
            b.container.position = p
            b.container.setAffineTransform(CGAffineTransform(rotationAngle: θ))
            b.glow.position = CGPoint(x: p.x + sin(θ) * geo.glassCentreOffset,
                                      y: p.y - cos(θ) * geo.glassCentreOffset)
        }
        drops.path = wires
    }

    // MARK: Animation

    func step(time: Double, dt: CGFloat, mouse: CGPoint?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if plan.interactive, stepPhysics(dt: dt, mouse: mouse) {
            applyGeometry()
        }
        applyBrightness(time: time)
        CATransaction.commit()
    }

    /// Nothing will change on screen until something happens: steady lights, at rest, with no
    /// sparkle or heartbeat going. (Pumpkins flicker, so they never rest.)
    var isIdle: Bool {
        let wall = CACurrentMediaTime()
        return settled && appliedSteady && style.pattern == .steady && style.bulbStyle != .pumpkin
            && wall >= sparkleUntil && wall >= heartbeatUntil && wall >= pulseUntil
            && focusStep() == appliedFocus
    }

    /// While a focus timer runs: how many bulbs are lit, counting from the left, in eighths of a
    /// bulb (so the last one fades out in a few steps rather than every frame). -1 with no timer.
    private func focusStep() -> Int {
        let timer = FocusTimer.shared
        guard timer.isRunning else { return -1 }
        return Int((timer.litFraction * Double(bulbs.count) * 8).rounded(.up))
    }

    /// How lit a bulb is for the focus timer: 1, then fading to 0 as its turn comes.
    private func focusLevel(_ index: Int, step: Int) -> Float {
        guard step >= 0 else { return 1 }
        return Float(max(0, min(1, Double(step) / 8 - Double(index))))
    }

    /// Whether the pointer is close enough that the lights should be awake to answer it. `margin`
    /// wakes them a little before it arrives, so they respond on its very first frame. Up in the
    /// menu bar it never counts: the lights ignore the pointer there.
    func pointerNear(_ m: CGPoint, margin: CGFloat = 0) -> Bool {
        guard plan.interactive, !bounds.isNull, let anchor = plan.anchors.first else { return false }
        let up = plan.sagDirection.normalized * -1
        if (m - anchor).dot(up) > 0 { return false }
        let radius = 46 + geo.length * 2.2 + margin
        return bounds.insetBy(dx: -radius, dy: -radius).contains(m)
    }

    /// Returns true when the cable moved this frame.
    private func stepPhysics(dt: CGFloat, mouse: CGPoint?) -> Bool {
        guard let anchor = plan.anchors.first else { return false }
        let up = plan.sagDirection.normalized * -1
        let radius = 46 + geo.length * 2.2

        // Only react to the pointer on the hanging side of the cable
        // (so using the menu bar itself doesn't jiggle the lights).
        var pointer = mouse
        if let m = mouse, (m - anchor).dot(up) > 0 { pointer = nil }
        if let m = pointer, !bounds.insetBy(dx: -radius, dy: -radius).contains(m) { pointer = nil }
        if settled && pointer == nil { return false }

        let k: CGFloat = 70        // spring back to rest
        // A gentle swing back (damping ratio 0.6), or none at all with Reduce Motion.
        let damping: CGFloat = Motion.reduced ? 2 * k.squareRoot() : 10
        let strength: CGFloat = 4200
        // Past this, the cable resists more and more instead of stopping dead at the edge.
        let soft = plan.maxPush * 0.55
        let edgeRange = max(plan.maxPush - soft, 1)
        var motion: CGFloat = 0
        var pushed = false

        for i in 0..<rest.count {
            let w = pin[i]
            if w < 0.001 { continue }
            var ax = -k * offset[i].dx - damping * velocity[i].dx
            var ay = -k * offset[i].dy - damping * velocity[i].dy
            let stretch = offset[i].length
            if stretch > soft {
                let excess = stretch - soft
                let f = 170 * excess * excess / edgeRange / stretch
                ax -= offset[i].dx * f
                ay -= offset[i].dy * f
            }

            if let m = pointer {
                let p = position(i)
                let dx = p.x - m.x
                let dy = p.y - m.y
                let d2 = dx * dx + dy * dy
                if d2 < radius * radius {
                    let d = max(d2.squareRoot(), 0.5)
                    let falloff = 1 - d / radius
                    let f = strength * falloff * falloff / d
                    ax += dx * f * w
                    ay += dy * f * w
                    pushed = true
                }
            }

            velocity[i].dx += ax * dt
            velocity[i].dy += ay * dt
            offset[i].dx += velocity[i].dx * dt
            offset[i].dy += velocity[i].dy * dt

            // Never lift the cable above the line it hangs from.
            let over = (position(i) - anchor).dot(up)
            if over > 0 {
                offset[i] = offset[i] - up * over
                let vUp = velocity[i].dot(up)
                if vUp > 0 { velocity[i] = velocity[i] - up * vUp }
            }
            // Keep it inside the overlay (a backstop: the resistance above means it's rarely reached).
            let len = offset[i].length
            if len > plan.maxPush { offset[i] = offset[i] * (plan.maxPush / len) }

            motion = max(motion, abs(velocity[i].dx) + abs(velocity[i].dy) + (abs(offset[i].dx) + abs(offset[i].dy)) * 4)
        }

        if !pushed && motion < 0.4 {
            for i in 0..<rest.count { offset[i] = .zero; velocity[i] = .zero }
            settled = true
        } else {
            settled = false
        }
        return true
    }

    /// A burst of random twinkling, e.g. on the hour.
    func sparkle(for seconds: Double = 4) {
        sparkleStart = CACurrentMediaTime()
        sparkleUntil = sparkleStart + (Motion.reduced ? max(seconds, 6) : seconds)
    }

    /// Three slow, soft pulses: something's about to start.
    func remind(for seconds: Double = 4.5) {
        pulseStart = CACurrentMediaTime()
        pulseUntil = pulseStart + (Motion.reduced ? max(seconds, 6) : seconds)
    }

    /// "Ba-dum, ba-dum": every bulb pulses together like a heartbeat (when a twinkle arrives).
    func heartbeat(for seconds: Double = 4) {
        heartbeatStart = CACurrentMediaTime()
        heartbeatUntil = heartbeatStart + (Motion.reduced ? max(seconds, 6) : seconds)
    }

    /// With Reduce Motion: one slow dip and back, starting and ending at full brightness.
    private static func calmDip(_ wall: CFTimeInterval, from start: CFTimeInterval, to end: CFTimeInterval,
                                depth: Double) -> Float {
        let t = max(0, min(1, (wall - start) / max(end - start, 0.1)))
        return Float(1 - depth * sin(.pi * t))
    }

    private func applyBrightness(time: Double) {
        let wall = CACurrentMediaTime()
        let focus = focusStep()
        if wall < pulseUntil {
            appliedSteady = false
            let t = wall - pulseStart
            var v = Float(0.25 + 0.75 * (0.5 + 0.5 * cos(2 * .pi * t / 1.5)))
            if Motion.reduced {
                v = Self.calmDip(wall, from: pulseStart, to: pulseUntil, depth: 0.5)
            }
            for b in bulbs {
                let f = focusLevel(b.index, step: focus)
                b.lit.opacity = v * f
                b.glow.opacity = v * f
            }
            return
        }
        if wall < heartbeatUntil {
            appliedSteady = false
            let beat = (wall - heartbeatStart).truncatingRemainder(dividingBy: 1.0)
            var v: Float = (beat < 0.12 || (beat > 0.24 && beat < 0.38)) ? 1 : 0.15
            if Motion.reduced {
                // A slow, soft dip instead of a quick double flash.
                v = Self.calmDip(wall, from: heartbeatStart, to: heartbeatUntil, depth: 0.45)
            }
            for b in bulbs {
                let f = focusLevel(b.index, step: focus)
                b.lit.opacity = v * f
                b.glow.opacity = v * f
            }
            return
        }
        if wall < sparkleUntil {
            appliedSteady = false
            let frame = Int(wall * 14)
            for b in bulbs {
                var v: Float = hash01(b.index, frame) > 0.45 ? 1 : 0.12
                if Motion.reduced {
                    // A slow ripple along the string instead of random flashing, eased in and out.
                    let envelope = 1 - Double(Self.calmDip(wall, from: sparkleStart, to: sparkleUntil, depth: 1))
                    v = Float(1 - 0.4 * envelope * (0.5 + 0.5 * sin(wall * 1.0 - Double(b.index) * 0.5)))
                }
                let f = focusLevel(b.index, step: focus)
                b.lit.opacity = v * f
                b.glow.opacity = v * f
            }
            return
        }
        // Pumpkins flicker like candles inside them, whatever the pattern.
        let candles = style.bulbStyle == .pumpkin
        if style.pattern == .steady && !candles {
            if appliedSteady && appliedFocus == focus { return }
            appliedSteady = true
        }
        appliedSteady = appliedSteady && !candles
        appliedFocus = focus
        let t = time * style.speed
        for b in bulbs {
            var v = Self.brightness(style.pattern, bulb: b.index, phase: b.phase, rate: b.rate, t: t)
            if candles { v *= Self.candle(wall, phase: b.phase) }
            let f = Double(focusLevel(b.index, step: focus))
            b.lit.opacity = Float(v * f)
            b.glow.opacity = Float(v * 0.9 * f)
        }
    }

    /// A candle's unsteady glow: mostly bright, with quick uneven dips. Between about 0.55 and 1.
    static func candle(_ t: Double, phase: Double) -> Double {
        let p = phase * 17
        let slow = sin(t * 2.3 + p) * sin(t * 0.9 + p * 0.7)
        let quick = sin(t * 11.7 + p * 3) * sin(t * 7.9 + p * 1.3)
        let gutter = max(0, sin(t * 0.37 + p * 0.5) - 0.85) * 2.5   // now and then the flame gutters
        return max(0.5, min(1, 0.86 + 0.08 * slow + 0.07 * quick - gutter))
    }

    static func brightness(_ pattern: LightPattern, bulb i: Int, phase: Double, rate: Double, t: Double) -> Double {
        switch pattern {
        case .steady:
            return 1
        case .twinkle:
            let v = 0.5 + 0.5 * sin(t * rate * 2.2 + phase)
            return 0.35 + 0.65 * pow(v, 0.6)
        case .chase:
            let c = 0.5 + 0.5 * cos(2 * .pi * (Double(i) / 3 - t * 1.2))
            return 0.12 + 0.88 * pow(c, 3)
        case .alternate:
            let s = 0.5 + 0.5 * tanh(3 * sin(t * 2.0))
            return i.isMultiple(of: 2) ? 0.1 + 0.9 * s : 0.1 + 0.9 * (1 - s)
        case .breathe:
            return 0.2 + 0.8 * (0.5 + 0.5 * sin(t * 1.3))
        case .wave:
            return 0.15 + 0.85 * (0.5 + 0.5 * sin(t * 2.5 - Double(i) * 0.45))
        case .sparkle:
            let cycle = t * rate * 1.5 + phase
            let n = floor(cycle)
            let f = cycle - n
            let now = hash01(i, Int(n)) > 0.45 ? 1.0 : 0.1
            let before = hash01(i, Int(n) - 1) > 0.45 ? 1.0 : 0.1
            return before + (now - before) * min(1, f * 4)
        }
    }
}
