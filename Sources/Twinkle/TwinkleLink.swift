import AppKit
import Combine
import QuartzCore

extension Notification.Name {
    /// A twinkle arrived from the paired Mac. `object` is the sender's name (possibly empty).
    /// `userInfo` may hold "count" (Int, for several caught up at once) and "sent" (Date, for
    /// twinkles that arrived while this Mac was off, asleep or locked).
    static let twinkleReceived = Notification.Name("TwinkleReceived")
}

/// Sends and receives "twinkles" between two paired Macs through ntfy.sh, a free
/// publish/subscribe service (no account). The two Macs share a random pairing code,
/// which names a private topic; only the sender's name and a random device id are sent.
@MainActor
final class TwinkleLink: NSObject, ObservableObject {
    static let shared = TwinkleLink()

    /// Text in the settings' "code from the other Mac" box.
    @Published var codeEntry = ""
    @Published private(set) var status = ""

    private var code: String?
    private var listener: Task<Void, Never>?
    private let deviceID: String = {
        let key = "twinkleDeviceID"
        if let id = UserDefaults.standard.string(forKey: key) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }()
    private let lastIDKey = "twinkleLastMessageID"
    private let waitingKey = "twinkleWaiting"

    /// A twinkle that hasn't been shown yet.
    private struct Arrival: Codable {
        let id: String?
        let name: String
        let sent: Date
    }

    /// ntfy.sh keeps messages for 12 hours, so that's how far back missed twinkles can go.
    private static let keepFor: TimeInterval = 12 * 3600
    private var waiting: [Arrival] = []
    private var seenIDs = Set<String>()
    private var flushTimer: Timer?

    override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: waitingKey),
           let saved = try? JSONDecoder().decode([Arrival].self, from: data) {
            waiting = saved.filter { Date().timeIntervalSince($0.sent) < Self.keepFor }
            seenIDs = Set(waiting.compactMap(\.id))
        }
        // Twinkles that came in while the screen was locked or asleep wait until someone can see them.
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(screenAvailable),
                              name: NSWorkspace.screensDidWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screenAvailable),
                              name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(screenAvailable),
                                                            name: NSNotification.Name("com.apple.screenIsUnlocked"),
                                                            object: nil)
        if !waiting.isEmpty { scheduleFlush(after: 5) }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 120   // the stream sends a keep-alive every 45s
        config.timeoutIntervalForResource = 24 * 3600
        config.waitsForConnectivity = true
        return URLSession(configuration: config)
    }()

    // MARK: Pairing

    /// A fresh code like "K7QF-M2XP-9WDR" (60 random bits, so nobody can guess it).
    static func newCode() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        let chars = (0..<12).map { _ in alphabet[Int.random(in: 0..<alphabet.count)] }
        return stride(from: 0, to: 12, by: 4).map { String(chars[$0..<$0 + 4]) }.joined(separator: "-")
    }

    /// Tidies whatever was typed: letters and digits only, upper case, grouped in fours.
    static func normalise(_ typed: String) -> String? {
        let chars = typed.uppercased().filter { $0.isLetter || $0.isNumber }
        guard chars.count == 12 else { return nil }
        let a = Array(chars)
        return stride(from: 0, to: 12, by: 4).map { String(a[$0..<$0 + 4]) }.joined(separator: "-")
    }

    /// Starts (or stops) listening for twinkles with this code. Safe to call often.
    func configure(code newCode: String?) {
        guard newCode != code else { return }
        code = newCode
        listener?.cancel()
        listener = nil
        guard let newCode else {
            status = ""
            return
        }
        status = "Connecting…"
        let topic = Self.topic(for: newCode)
        listener = Task { [weak self] in await self?.listen(topic: topic) }
    }

    private static func topic(for code: String) -> String {
        "twinkle-" + code.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    // MARK: Sending

    func send(name: String) {
        guard let code, let url = URL(string: "https://ntfy.sh/\(Self.topic(for: code))") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let cleanName = name.replacingOccurrences(of: "|", with: " ").trimmingCharacters(in: .whitespaces)
        request.httpBody = Data("twinkle|\(deviceID)|\(cleanName)".utf8)
        Task { [weak self] in
            do {
                _ = try await Self.session.data(for: request)
                self?.status = "Twinkle sent ♥"
            } catch {
                self?.status = "Couldn't send the twinkle. Check your internet connection."
            }
        }
    }

    // MARK: Listening

    private struct Event: Decodable {
        let id: String?
        let time: Double?
        let event: String
        let message: String?
    }

    private func listen(topic: String) async {
        var failures = 0
        while !Task.isCancelled {
            var components = URLComponents(string: "https://ntfy.sh/\(topic)/json")!
            if let last = UserDefaults.standard.string(forKey: lastIDKey) {
                components.queryItems = [URLQueryItem(name: "since", value: last)]
            }
            guard let url = components.url else { return }
            do {
                let (bytes, _) = try await Self.session.bytes(from: url)
                failures = 0
                status = "Paired and listening"
                for try await line in bytes.lines {
                    if Task.isCancelled { return }
                    guard let data = line.data(using: .utf8),
                          let event = try? JSONDecoder().decode(Event.self, from: data),
                          event.event == "message"
                    else { continue }
                    if let id = event.id { UserDefaults.standard.set(id, forKey: lastIDKey) }
                    handle(event)
                }
            } catch {
                if Task.isCancelled { return }
                failures += 1
                status = "Waiting for the internet…"
            }
            // Reconnect, backing off gently.
            let delay = min(60.0, 2.0 * pow(2.0, Double(min(failures, 5))))
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
    }

    private func handle(_ event: Event) {
        guard let message = event.message else { return }
        let parts = message.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, parts[0] == "twinkle", parts[1] != deviceID else { return }
        let sent = event.time.map { Date(timeIntervalSince1970: $0) } ?? Date()
        guard Date().timeIntervalSince(sent) < Self.keepFor else { return }
        if let id = event.id {
            guard !seenIDs.contains(id) else { return }
            seenIDs.insert(id)
        }
        waiting.append(Arrival(id: event.id, name: parts.count > 2 ? parts[2] : "", sent: sent))
        saveWaiting()
        // Missed twinkles arrive in a rush after waking up; gather them into one shower.
        scheduleFlush(after: 1)
    }

    private func saveWaiting() {
        if let data = try? JSONEncoder().encode(waiting) {
            UserDefaults.standard.set(data, forKey: waitingKey)
        }
    }

    private func scheduleFlush(after delay: TimeInterval) {
        flushTimer?.invalidate()
        let t = Timer(timeInterval: delay, target: self, selector: #selector(flush), userInfo: nil, repeats: false)
        RunLoop.main.add(t, forMode: .common)
        flushTimer = t
    }

    @objc private func screenAvailable() {
        if !waiting.isEmpty { scheduleFlush(after: 1.5) }
    }

    @objc private func flush() {
        flushTimer = nil
        waiting.removeAll { Date().timeIntervalSince($0.sent) >= Self.keepFor }
        guard !waiting.isEmpty else {
            saveWaiting()
            return
        }
        // Keep them until the screen is on and unlocked.
        guard Self.screenIsVisible else { return }
        let batch = waiting
        waiting = []
        saveWaiting()

        let latest = batch.max { $0.sent < $1.sent }!
        let sameName = batch.allSatisfy { $0.name == latest.name }
        var info: [String: Any] = ["count": batch.count]
        // Only label it with a time if it's been waiting a while.
        if Date().timeIntervalSince(latest.sent) > 90 || batch.count > 1 {
            info["sent"] = latest.sent
        }
        NotificationCenter.default.post(name: .twinkleReceived, object: sameName ? latest.name : "", userInfo: info)
    }

    /// False while the screen is locked, asleep or switched to another user.
    private static var screenIsVisible: Bool {
        if let session = CGSessionCopyCurrentDictionary() as? [String: Any] {
            if session["CGSSessionScreenIsLocked"] as? Bool == true { return false }
            if let onConsole = session["kCGSSessionOnConsoleKey"] as? Bool, !onConsole { return false }
        }
        return CGDisplayIsAsleep(CGMainDisplayID()) == 0
    }
}

/// A shower of hearts under the menu bar, with "A twinkle from …".
@MainActor
final class HeartBurst {
    private var window: OverlayWindow?
    private var closeTimer: Timer?

    /// `count` > 1 for several caught up at once; `sent` labels a twinkle that waited to be seen.
    func show(from name: String, count: Int = 1, sent: Date? = nil, hidden: Bool) {
        close()
        let missed = sent != nil
        let showFor: Double = missed ? 7 : 4.2
        guard let screen = NSScreen.screens.first else { return }
        let height: CGFloat = 320
        let frame = CGRect(x: screen.frame.minX, y: screen.frame.maxY - height,
                           width: screen.frame.width, height: height)
        let w = OverlayWindow(level: NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1))
        w.setFrame(frame, display: false)
        w.hideFromCapture(hidden)
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        let root = CALayer()
        view.layer = root
        view.wantsLayer = true
        w.contentView = view
        let scale = screen.backingScaleFactor
        let top = height - screen.menuBarHeight

        // Hearts drift down from the menu bar and fade.
        for _ in 0..<min(60, 30 + 8 * (count - 1)) {
            let heart = CALayer()
            heart.contents = SnowArt.shared.hearts.randomElement()
            heart.contentsScale = scale
            let d = CGFloat.random(in: 12...26)
            heart.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            let startX = CGFloat.random(in: frame.width * 0.15...frame.width * 0.85)
            let start = CGPoint(x: startX, y: top - CGFloat.random(in: 0...20))
            let end = CGPoint(x: startX + CGFloat.random(in: -60...60), y: top - CGFloat.random(in: 120...250))
            heart.position = end
            heart.opacity = 0
            root.addSublayer(heart)

            let move = CABasicAnimation(keyPath: "position")
            move.fromValue = NSValue(point: start)
            move.toValue = NSValue(point: end)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 1, 0]
            fade.keyTimes = [0, 0.15, 0.7, 1]
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = CGFloat.random(in: -0.4...0.4)
            spin.toValue = CGFloat.random(in: -0.6...0.6)
            let group = CAAnimationGroup()
            group.animations = [move, fade, spin]
            group.duration = Double.random(in: 2.6...3.8)
            group.beginTime = CACurrentMediaTime() + Double.random(in: 0...0.8)
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            heart.add(group, forKey: "fall")
        }

        // The message, on a rosy pill so it reads on light and dark backgrounds alike.
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let message: String
        if count > 1 {
            message = trimmed.isEmpty ? "\(count) twinkles for you ♥" : "\(count) twinkles from \(trimmed) ♥"
        } else {
            message = trimmed.isEmpty ? "A twinkle for you ♥" : "A twinkle from \(trimmed) ♥"
        }
        var detail: String?
        if let sent {
            let ago = RelativeDateTimeFormatter().localizedString(for: min(sent, Date()), relativeTo: Date())
            detail = count > 1 ? "While you were away · the latest \(ago)" : "Sent \(ago)"
        }

        let font = NSFont.systemFont(ofSize: 22, weight: .semibold)
        let detailFont = NSFont.systemFont(ofSize: 13, weight: .medium)
        let textSize = (message as NSString).size(withAttributes: [.font: font])
        let detailSize = detail.map { ($0 as NSString).size(withAttributes: [.font: detailFont]) } ?? .zero
        let titleHeight = ceil(textSize.height)
        let detailHeight = detail == nil ? 0 : ceil(detailSize.height)
        let gap: CGFloat = detail == nil ? 0 : 1
        let pillSize = CGSize(width: min(frame.width - 40, ceil(max(textSize.width, detailSize.width)) + 48),
                              height: titleHeight + gap + detailHeight + 20)
        let pillRect = CGRect(origin: .zero, size: pillSize)
        let corner = min(pillSize.height / 2, 24)

        let pill = CALayer()
        pill.bounds = pillRect
        pill.position = CGPoint(x: frame.width / 2, y: top - 74 - pillSize.height / 2 + 22)
        pill.shadowColor = NSColor.black.cgColor
        pill.shadowOpacity = 0.3
        pill.shadowRadius = 10
        pill.shadowOffset = CGSize(width: 0, height: -3)
        pill.shadowPath = CGPath(roundedRect: pillRect, cornerWidth: corner, cornerHeight: corner, transform: nil)
        pill.opacity = 0

        let fill = CAGradientLayer()
        fill.frame = pillRect
        fill.colors = [(NSColor(hex: "#FF5C88") ?? .systemPink).cgColor,
                       (NSColor(hex: "#D3195A") ?? .systemPink).cgColor]
        fill.startPoint = CGPoint(x: 0.5, y: 1)
        fill.endPoint = CGPoint(x: 0.5, y: 0)
        fill.cornerRadius = corner
        fill.masksToBounds = true
        fill.borderWidth = 1
        fill.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
        pill.addSublayer(fill)

        func line(_ text: String, font: NSFont, alpha: CGFloat, y: CGFloat, height: CGFloat) {
            let label = CATextLayer()
            label.string = text
            label.font = font
            label.fontSize = font.pointSize
            label.alignmentMode = .center
            label.truncationMode = .end
            label.foregroundColor = NSColor.white.withAlphaComponent(alpha).cgColor
            label.shadowColor = NSColor(calibratedRed: 0.45, green: 0, blue: 0.15, alpha: 1).cgColor
            label.shadowOpacity = 0.5
            label.shadowRadius = 1.5
            label.shadowOffset = CGSize(width: 0, height: -1)
            label.contentsScale = scale
            label.frame = CGRect(x: 16, y: y, width: pillSize.width - 32, height: height)
            pill.addSublayer(label)
        }
        // Layer coordinates run upwards, so the detail line sits at the bottom.
        if let detail {
            line(detail, font: detailFont, alpha: 0.9, y: 10, height: detailHeight)
        }
        line(message, font: font, alpha: 1, y: 10 + detailHeight + gap, height: titleHeight)
        root.addSublayer(pill)

        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, NSNumber(value: 0.4 / showFor), NSNumber(value: 1 - 0.8 / showFor), 1]
        fade.duration = showFor
        let pop = CABasicAnimation(keyPath: "transform.scale")
        pop.fromValue = 0.8
        pop.toValue = 1
        pop.duration = 0.4
        pop.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 1.4, 0.5, 1)
        pill.add(fade, forKey: "fade")
        pill.add(pop, forKey: "pop")

        w.orderFrontRegardless()
        window = w
        closeTimer = Timer.scheduledTimer(timeInterval: showFor + 0.8, target: self, selector: #selector(closeNow),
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
}
