import AppKit
import EventKit

extension Notification.Name {
    /// Something in the calendar is about to start. `object` is its title; userInfo["start"] its start.
    static let twinkleMeetingSoon = Notification.Name("TwinkleMeetingSoon")
}

/// Pulses the lights a few minutes before anything in your calendar starts.
/// Reads the calendars on this Mac (only once you've allowed it); nothing is sent anywhere.
@MainActor
final class MeetingWatcher: NSObject, ObservableObject {
    static let shared = MeetingWatcher()

    enum Access { case notAsked, allowed, denied }
    @Published private(set) var access: Access = .notAsked

    private var store = EKEventStore()
    private var timer: Timer?
    private var enabled = false
    private var minutes = 5
    private var asking = false
    /// Events already warned about (identifier + start), so each gets one nudge.
    private var warned: [String: Date] = [:]

    private override init() {
        super.init()
        refreshAccess()
        NotificationCenter.default.addObserver(self, selector: #selector(check), name: .EKEventStoreChanged, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(check),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
        // Access may have been given in System Settings since; look again when Twinkle comes forward.
        NotificationCenter.default.addObserver(self, selector: #selector(recheck),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    /// Looks again at whether Twinkle may read the calendars.
    @objc func recheck() {
        let prefs = AppSettings.shared.prefs
        configure(enabled: prefs.meetingWarning, minutes: prefs.meetingMinutes)
    }

    private func refreshAccess() {
        let status = EKEventStore.authorizationStatus(for: .event)
        let now: Access
        if status == .fullAccess {
            now = .allowed
        } else if status == .notDetermined {
            now = .notAsked
        } else {
            now = .denied
        }
        if now != access { access = now }
    }

    /// Called whenever settings change. Asks for Calendar access the first time it's switched on.
    func configure(enabled: Bool, minutes: Int) {
        self.minutes = minutes
        refreshAccess()
        let on = enabled && access == .allowed
        if enabled, access == .notAsked { requestAccess() }
        guard on != self.enabled else { return }
        self.enabled = on
        timer?.invalidate()
        timer = nil
        if on {
            timer = Timer.scheduledTimer(timeInterval: 30, target: self, selector: #selector(check),
                                         userInfo: nil, repeats: true)
            timer?.tolerance = 5
            check()
        }
    }

    private func requestAccess() {
        guard !asking else { return }
        asking = true
        NSApp.activate()
        Task { @MainActor in
            let granted = (try? await store.requestFullAccessToEvents()) ?? false
            asking = false
            if granted { store = EKEventStore() }   // a fresh store sees the calendars straight away
            refreshAccess()
            recheck()
        }
    }

    @objc private func check() {
        guard enabled, access == .allowed else { return }
        let now = Date()
        let lead = TimeInterval(minutes * 60)
        let predicate = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(lead + 60), calendars: nil)
        let due = store.events(matching: predicate)
            .filter { event in
                guard !event.isAllDay, event.status != .canceled, let start = event.startDate,
                      start > now, start.timeIntervalSince(now) <= lead + 1 else { return false }
                let me = event.attendees?.first(where: \.isCurrentUser)
                return me?.participantStatus != .declined
            }
            .sorted { $0.startDate < $1.startDate }

        warned = warned.filter { $0.value > now.addingTimeInterval(-3600) }
        let fresh = due.filter { warned[Self.key($0)] == nil }
        guard let first = fresh.first else { return }
        for event in fresh { warned[Self.key(event)] = event.startDate }

        var title = (first.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { title = "Something in your calendar" }
        if fresh.count > 1 { title += " and \(fresh.count - 1) more" }
        NotificationCenter.default.post(name: .twinkleMeetingSoon, object: title,
                                        userInfo: ["start": first.startDate as Any])
    }

    private static func key(_ event: EKEvent) -> String {
        (event.calendarItemIdentifier) + "@" + String(event.startDate.timeIntervalSince1970)
    }

    /// "In 5 minutes, at 14:30"
    static func whenText(_ start: Date) -> String {
        let left = Int((start.timeIntervalSinceNow / 60).rounded())
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        let at = f.string(from: start)
        switch left {
        case ..<1: return "Starting now, at \(at)"
        case 1: return "In 1 minute, at \(at)"
        default: return "In \(left) minutes, at \(at)"
        }
    }

    /// Opens System Settings at Privacy & Security › Calendars.
    static func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }
}
