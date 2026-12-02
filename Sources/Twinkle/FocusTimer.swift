import AppKit
import Combine

extension Notification.Name {
    /// A focus timer has just run out.
    static let twinkleFocusDone = Notification.Name("TwinkleFocusDone")
}

/// A focus timer shown on the lights: the bulbs go out one by one as it runs down, and the
/// minutes left show beside the menu bar icon. It carries on if Twinkle restarts (say, to update).
@MainActor
final class FocusTimer: NSObject, ObservableObject {
    static let shared = FocusTimer()

    /// The lengths offered in the menu and settings, in minutes.
    static let lengths = [15, 25, 45, 60]

    @Published private(set) var endsAt: Date?
    @Published private(set) var minutesLeft = 0
    private(set) var length: TimeInterval = 25 * 60
    private var ticker: Timer?

    private let endsKey = "focusEndsAt"
    private let lengthKey = "focusLength"

    var isRunning: Bool { endsAt != nil }

    /// How much of each string is still lit: 1 with no timer running, falling to 0 as time runs out.
    var litFraction: Double {
        guard let endsAt else { return 1 }
        return max(0, min(1, endsAt.timeIntervalSinceNow / length))
    }

    private override init() {
        super.init()
        let defaults = UserDefaults.standard
        if let ends = defaults.object(forKey: endsKey) as? Date, ends > Date() {
            let saved = defaults.double(forKey: lengthKey)
            length = saved > 0 ? saved : 25 * 60
            endsAt = ends
            startTicking()
        } else {
            defaults.removeObject(forKey: endsKey)
        }
    }

    func start(minutes: Int) {
        length = TimeInterval(max(1, min(240, minutes)) * 60)
        let ends = Date().addingTimeInterval(length)
        endsAt = ends
        UserDefaults.standard.set(ends, forKey: endsKey)
        UserDefaults.standard.set(length, forKey: lengthKey)
        startTicking()
    }

    func stop() {
        ticker?.invalidate()
        ticker = nil
        endsAt = nil
        minutesLeft = 0
        UserDefaults.standard.removeObject(forKey: endsKey)
    }

    private func startTicking() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(timeInterval: 1, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        ticker?.tolerance = 0.3
        tick()
    }

    @objc private func tick() {
        guard let endsAt else { return }
        let left = endsAt.timeIntervalSinceNow
        if left <= 0 {
            stop()
            // If the Mac slept through the end, finish quietly rather than celebrating late.
            if left > -300 { NotificationCenter.default.post(name: .twinkleFocusDone, object: nil) }
            return
        }
        let m = Int((left / 60).rounded(.up))
        if m != minutesLeft { minutesLeft = m }
    }

    /// "18 minutes left"
    static func leftText(_ minutes: Int) -> String {
        minutes == 1 ? "1 minute left" : "\(minutes) minutes left"
    }

    /// "25 Minutes", "1 Hour"
    static func title(_ minutes: Int) -> String {
        switch minutes {
        case 60: return "1 Hour"
        case 90: return "1½ Hours"
        default: return "\(minutes) Minutes"
        }
    }
}
