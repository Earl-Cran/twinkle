import AppKit
import QuartzCore

/// At 23:59:50 on 31 December: a ten-second countdown, then "Happy New Year!" and a big fireworks show.
@MainActor
final class NewYearShow: NSObject {
    private var timer: Timer?
    private var scheduledFor: Date?
    private var overlays: [NewYearOverlay] = []
    private var enabled = false
    private var hidden = true

    func configure(enabled: Bool, hidden: Bool) {
        self.hidden = hidden
        guard enabled != self.enabled || (enabled && timer == nil) else { return }
        self.enabled = enabled
        schedule()
    }

    /// A shorter version, to see what it looks like.
    func preview() {
        play(countdownFrom: 5, showLength: 25)
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard enabled, let start = Self.nextCountdownStart() else { return }
        scheduledFor = start
        let t = Timer(fireAt: start, interval: 0, target: self, selector: #selector(fire), userInfo: nil, repeats: false)
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    static func nextCountdownStart(after now: Date = Date()) -> Date? {
        var c = DateComponents()
        c.month = 12
        c.day = 31
        c.hour = 23
        c.minute = 59
        c.second = 50
        return Calendar.current.nextDate(after: now, matching: c, matchingPolicy: .nextTime)
    }

    @objc private func fire() {
        timer = nil
        // If the Mac was asleep and the timer fired late, don't start a countdown in the middle of January.
        if let due = scheduledFor, Date().timeIntervalSince(due) < 60 {
            play(countdownFrom: 10, showLength: 75)
        }
        schedule()   // next year
    }

    private func play(countdownFrom n: Int, showLength: Double) {
        guard overlays.isEmpty else { return }
        let year = Calendar.current.component(.year, from: Date().addingTimeInterval(Double(n) + 1))
        for screen in NSScreen.screens {
            let overlay = NewYearOverlay(screen: screen, countdown: n, showLength: showLength, year: year)
            overlay.hideFromCapture(hidden)
            overlay.onFinished = { [weak self, weak overlay] in
                guard let self, let overlay else { return }
                overlay.close()
                self.overlays.removeAll { $0 === overlay }
            }
            overlays.append(overlay)
        }
    }
}

@MainActor
final class NewYearOverlay {
    var onFinished: (() -> Void)?

    private let window: OverlayWindow
    private let view: AnimationView
    private let fireworks: FireworksField
    private let dimmer = CALayer()
    private let number = CATextLayer()
    private let greeting = CATextLayer()
    private let yearText = CATextLayer()
    private let start = CACurrentMediaTime()
    private let countdown: Int
    private let showLength: Double
    private var shownNumber = Int.max
    private var greeted = false
    private var stopped = false
    private var finished = false

    init(screen: NSScreen, countdown: Int, showLength: Double, year: Int) {
        self.countdown = countdown
        self.showLength = showLength
        window = OverlayWindow(level: NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1))
        window.setFrame(screen.frame, display: false)
        view = AnimationView(fps: 60)
        window.contentView = view
        let size = screen.frame.size
        let scale = screen.backingScaleFactor

        var style = SnowStyle()
        style.amount = 2          // a busy sky
        style.flakeSize = 1.4
        style.speed = 1.1
        let colours = (Palette.champagne.hexes + Palette.classic.hexes).compactMap { NSColor(hex: $0) }
        fireworks = FireworksField(size: size, style: style, colors: colours, scale: scale)
        fireworks.isStopping = true   // nothing launches until midnight

        let root = view.layer
        dimmer.frame = CGRect(origin: .zero, size: size)
        dimmer.backgroundColor = NSColor.black.cgColor
        dimmer.opacity = 0
        root?.addSublayer(dimmer)
        fireworks.layer.frame = CGRect(origin: .zero, size: size)
        root?.addSublayer(fireworks.layer)

        func text(_ l: CATextLayer, size fontSize: CGFloat, weight: NSFont.Weight, height: CGFloat, y: CGFloat) {
            l.font = NSFont.systemFont(ofSize: fontSize, weight: weight)
            l.fontSize = fontSize
            l.alignmentMode = .center
            l.foregroundColor = NSColor.white.cgColor
            l.contentsScale = scale
            l.frame = CGRect(x: 0, y: y, width: size.width, height: height)
            l.shadowColor = (NSColor(hex: "#FFD27A") ?? .yellow).cgColor
            l.shadowOpacity = 0.9
            l.shadowRadius = 18
            l.shadowOffset = .zero
            l.opacity = 0
            root?.addSublayer(l)
        }
        text(number, size: 220, weight: .heavy, height: 270, y: size.height / 2 - 135)
        text(greeting, size: 84, weight: .bold, height: 110, y: size.height / 2 + 30)
        text(yearText, size: 150, weight: .heavy, height: 190, y: size.height / 2 - 170)
        greeting.string = "Happy New Year!"
        yearText.string = String(year)

        view.onFrame = { [weak self] link in self?.tick(link) }
        window.orderFrontRegardless()
    }

    func hideFromCapture(_ hidden: Bool) { window.hideFromCapture(hidden) }

    private func tick(_ link: CADisplayLink) {
        guard !finished else { return }
        let t = CACurrentMediaTime() - start
        let remaining = countdown - Int(t)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if remaining > 0 {
            dimmer.opacity = Float(min(0.25, t * 0.1))
            if remaining != shownNumber {
                shownNumber = remaining
                number.string = String(remaining)
                number.opacity = 0.9
                pop(number, from: 1.5)
            }
        } else if !greeted {
            greeted = true
            number.opacity = 0
            greeting.opacity = 1
            yearText.opacity = 1
            pop(greeting, from: 0.4)
            pop(yearText, from: 0.4)
            fireworks.isStopping = false
        } else {
            let after = t - Double(countdown)
            if after > 9 {
                let fade = Float(max(0, 1 - (after - 9) / 3))
                greeting.opacity = fade
                yearText.opacity = fade
                dimmer.opacity = 0.25 * fade
            }
            if after > showLength && !stopped {
                stopped = true
                fireworks.isStopping = true
            }
        }
        CATransaction.commit()

        let alive = fireworks.step(time: t, dt: link.clampedDelta, mouse: nil)
        if stopped && !alive {
            finished = true
            onFinished?()
        }
    }

    private func pop(_ l: CALayer, from startScale: CGFloat) {
        let a = CABasicAnimation(keyPath: "transform.scale")
        a.fromValue = startScale
        a.toValue = 1
        a.duration = 0.45
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        l.add(a, forKey: "pop")
    }

    func close() {
        view.stop()
        view.onFrame = nil
        window.orderOut(nil)
        window.close()
    }
}

extension Notification.Name {
    /// Ask the app to play a short preview of the New Year's Eve show.
    static let twinklePreviewNewYear = Notification.Name("TwinklePreviewNewYear")
}
