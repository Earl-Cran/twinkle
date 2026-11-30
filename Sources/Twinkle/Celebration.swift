import AppKit
import Combine
import QuartzCore

extension Notification.Name {
    /// Show a celebration now. `object` is the banner text.
    static let twinkleCelebrate = Notification.Name("TwinkleCelebrate")
}

/// Watches for special days and greets each one, once, the first time the Mac is in use after 7am.
/// The dates themselves never leave this Mac.
@MainActor
final class SpecialDayWatcher: NSObject {
    private let settings: AppSettings
    private var timer: Timer?
    private let celebratedKey = "specialDaysCelebrated"
    /// Don't celebrate a day while it's still being typed in.
    private var lastEdit = Date.distantPast
    private var watching: AnyCancellable?

    init(settings: AppSettings) {
        self.settings = settings
        super.init()
        watching = settings.$specialDays.dropFirst().sink { [weak self] _ in self?.lastEdit = Date() }
        timer = Timer.scheduledTimer(timeInterval: 60, target: self, selector: #selector(check),
                                     userInfo: nil, repeats: true)
        timer?.tolerance = 10
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(checkSoon), name: NSWorkspace.screensDidWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(checkSoon), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(checkSoon),
                                                            name: NSNotification.Name("com.apple.screenIsUnlocked"),
                                                            object: nil)
        Timer.scheduledTimer(timeInterval: 6, target: self, selector: #selector(check), userInfo: nil, repeats: false)
    }

    @objc private func checkSoon() {
        Timer.scheduledTimer(timeInterval: 2, target: self, selector: #selector(check), userInfo: nil, repeats: false)
    }

    @objc private func check() {
        guard settings.prefs.celebrateSpecialDays, !settings.isPaused, TwinkleLink.screenIsVisible,
              !Conditions.frontAppFillsAScreen(),
              Calendar.current.component(.hour, from: Date()) >= 7,
              Date().timeIntervalSince(lastEdit) > 120
        else { return }
        let stamp = Self.dayStamp(Date())
        var done = UserDefaults.standard.dictionary(forKey: celebratedKey) as? [String: String] ?? [:]
        let due = settings.specialDaysToday.filter { done[$0.id.uuidString] != stamp }
        guard !due.isEmpty else { return }
        for day in due { done[day.id.uuidString] = stamp }
        // Forget days that have been deleted.
        let ids = Set(settings.specialDays.map(\.id.uuidString))
        done = done.filter { ids.contains($0.key) }
        UserDefaults.standard.set(done, forKey: celebratedKey)
        NotificationCenter.default.post(name: .twinkleCelebrate, object: due.map { $0.banner() }.joined(separator: "  ·  "))
    }

    private static func dayStamp(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }
}

/// Balloons float up, confetti falls and a golden banner says what the day is.
@MainActor
final class Celebration: NSObject {
    private var window: OverlayWindow?
    private var closeTimer: Timer?
    private var balloonArt: [CGImage] = []

    static let partyHexes = ["#FF2E8A", "#FFB000", "#18D6C6", "#7C4DFF", "#2BE35E", "#FF6A00", "#2F8CFF"]

    func show(_ banner: String, hidden: Bool) {
        close()
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let frame = screen.frame
        let size = frame.size
        let scale = screen.backingScaleFactor
        let w = OverlayWindow(level: NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1))
        w.setFrame(frame, display: false)
        w.hideFromCapture(hidden)
        let view = NSView(frame: CGRect(origin: .zero, size: size))
        let root = CALayer()
        view.layer = root
        view.wantsLayer = true
        w.contentView = view
        if balloonArt.isEmpty {
            balloonArt = Self.partyHexes.compactMap { NSColor(hex: $0) }.map(Self.balloon)
        }
        let now = CACurrentMediaTime()

        // Balloons rise from below the screen, swaying, and drift off the top.
        for i in 0..<16 {
            let b = CALayer()
            b.contents = balloonArt[i % balloonArt.count]
            b.contentsScale = scale
            let s = CGFloat.random(in: 0.8...1.25)
            b.bounds = CGRect(x: 0, y: 0, width: 56 * s, height: 120 * s)
            let x = CGFloat.random(in: size.width * 0.05...size.width * 0.95)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: x, y: -80 * s))
            let sway = CGFloat.random(in: 20...60) * (Bool.random() ? 1 : -1)
            path.addCurve(to: CGPoint(x: x + sway * 0.3, y: size.height + 140 * s),
                          control1: CGPoint(x: x + sway, y: size.height * 0.33),
                          control2: CGPoint(x: x - sway, y: size.height * 0.66))
            b.position = CGPoint(x: x, y: size.height + 140 * s)
            root.addSublayer(b)
            let rise = CAKeyframeAnimation(keyPath: "position")
            rise.path = path
            rise.duration = Double.random(in: 7...10) / Double(s)
            rise.beginTime = now + Double.random(in: 0...2.5)
            rise.fillMode = .backwards
            rise.timingFunction = CAMediaTimingFunction(name: .easeIn)
            let tilt = CABasicAnimation(keyPath: "transform.rotation.z")
            tilt.fromValue = CGFloat.random(in: -0.15...0.15)
            tilt.toValue = CGFloat.random(in: -0.15...0.15)
            tilt.duration = 1.6
            tilt.autoreverses = true
            tilt.repeatCount = 8
            b.add(rise, forKey: "rise")
            b.add(tilt, forKey: "tilt")
        }

        // Confetti from the top edge for a few seconds.
        let confetti = CAEmitterLayer()
        confetti.emitterPosition = CGPoint(x: size.width / 2, y: size.height + 10)
        confetti.emitterSize = CGSize(width: size.width, height: 1)
        confetti.emitterShape = .line
        confetti.beginTime = now
        confetti.emitterCells = Self.partyHexes.compactMap { NSColor(hex: $0) }.flatMap { colour in
            [Self.confettiCell(colour, round: false), Self.confettiCell(colour, round: true)]
        }
        confetti.birthRate = 0
        let burst = CAKeyframeAnimation(keyPath: "birthRate")
        burst.values = [1, 1, 0]
        burst.keyTimes = [0, 0.75, 1]
        burst.duration = 3.5
        confetti.add(burst, forKey: "burst")
        root.addSublayer(confetti)

        // The banner, a third of the way down.
        let pill = MessagePill.make(message: banner, detail: nil, maxWidth: size.width - 60, scale: scale,
                                    colours: ["#FFC94A", "#FF7A45"], shadowTint: NSColor(calibratedRed: 0.5, green: 0.2, blue: 0, alpha: 1))
        pill.position = CGPoint(x: size.width / 2, y: size.height * 0.64)
        pill.opacity = 0
        root.addSublayer(pill)
        MessagePill.animate(pill, showFor: 8)

        w.orderFrontRegardless()
        window = w
        closeTimer = Timer.scheduledTimer(timeInterval: 13, target: self, selector: #selector(closeNow),
                                          userInfo: nil, repeats: false)
    }

    @objc private func closeNow() { close() }

    private func close() {
        closeTimer?.invalidate()
        closeTimer = nil
        window?.orderOut(nil)
        window?.close()
        window = nil
    }

    private static func confettiCell(_ colour: NSColor, round: Bool) -> CAEmitterCell {
        let cell = CAEmitterCell()
        cell.contents = confettiPiece(colour, round: round)
        cell.birthRate = 6
        cell.lifetime = 7
        cell.velocity = 140
        cell.velocityRange = 80
        cell.emissionLongitude = -.pi / 2
        cell.emissionRange = .pi / 5
        cell.yAcceleration = -120
        cell.xAcceleration = 6
        cell.spin = 3
        cell.spinRange = 6
        cell.scale = 0.6
        cell.scaleRange = 0.3
        cell.alphaSpeed = -0.08
        return cell
    }

    private static func confettiPiece(_ colour: NSColor, round: Bool) -> CGImage {
        let ctx = CGContext(data: nil, width: 20, height: 12, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(colour.cgColor)
        if round {
            ctx.fillEllipse(in: CGRect(x: 4, y: 0, width: 12, height: 12))
        } else {
            ctx.fill(CGRect(x: 0, y: 2, width: 20, height: 8))
        }
        return ctx.makeImage()!
    }

    /// A shiny balloon with a knot and a wavy string, 56 × 120 points (drawn at 2×).
    private static func balloon(_ colour: NSColor) -> CGImage {
        let w = 112, h = 240
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let c = colour.usingColorSpace(.sRGB) ?? colour
        // String
        ctx.setStrokeColor(NSColor(white: 0.55, alpha: 0.9).cgColor)
        ctx.setLineWidth(2)
        ctx.move(to: CGPoint(x: 56, y: 104))
        ctx.addCurve(to: CGPoint(x: 56, y: 0), control1: CGPoint(x: 40, y: 70), control2: CGPoint(x: 72, y: 34))
        ctx.strokePath()
        // Knot
        ctx.setFillColor(c.mixed(with: .black, 0.2).cgColor)
        ctx.move(to: CGPoint(x: 50, y: 104))
        ctx.addLine(to: CGPoint(x: 62, y: 104))
        ctx.addLine(to: CGPoint(x: 56, y: 114))
        ctx.closePath()
        ctx.fillPath()
        // Body
        let body = CGRect(x: 6, y: 110, width: 100, height: 126)
        ctx.saveGState()
        ctx.addEllipse(in: body)
        ctx.clip()
        let colours = [c.mixed(with: .white, 0.45).cgColor, c.cgColor, c.mixed(with: .black, 0.3).cgColor] as CFArray
        if let g = CGGradient(colorsSpace: space, colors: colours, locations: [0, 0.45, 1]) {
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: 38, y: 200), startRadius: 2,
                                   endCenter: CGPoint(x: 56, y: 172), endRadius: 80, options: [.drawsAfterEndLocation])
        }
        ctx.restoreGState()
        // Shine
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.55).cgColor)
        ctx.fillEllipse(in: CGRect(x: 28, y: 190, width: 16, height: 26))
        return ctx.makeImage()!
    }
}
