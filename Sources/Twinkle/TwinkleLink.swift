import AppKit
import Combine
import QuartzCore
import SwiftUI

extension Notification.Name {
    /// A twinkle arrived from the paired Mac. `object` is the sender's name (possibly empty).
    /// `userInfo` may hold "count" (Int, for several caught up at once) and "sent" (Date, for
    /// twinkles that arrived while this Mac was off, asleep or locked).
    static let twinkleReceived = Notification.Name("TwinkleReceived")
    /// The other Mac saw a twinkle sent from here. `object` is its sender name; `userInfo["seen"]` a Date.
    static let twinkleSeen = Notification.Name("TwinkleSeen")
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
        /// A reply to one of ours ("Twinkle back").
        var back: Bool? = nil
    }

    /// Twinkles sent from here in the last 12 hours, so a "seen" note can be matched to them.
    private var sentIDs: [String: Date] = [:]
    private let sentKey = "twinkleSentIDs"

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
        if let saved = UserDefaults.standard.dictionary(forKey: sentKey) as? [String: Date] {
            sentIDs = saved.filter { Date().timeIntervalSince($0.value) < Self.keepFor }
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

    /// Sends a twinkle; `back` marks it as a reply to one that just arrived.
    func send(name: String, back: Bool = false) {
        let kind = back ? "twinkleback" : "twinkle"
        post("\(kind)|\(deviceID)|\(Self.clean(name))") { [weak self] id in
            guard let self else { return }
            guard let id else {
                self.status = "Couldn't send the twinkle. Check your internet connection."
                return
            }
            self.status = "Twinkle sent ♥"
            guard !id.isEmpty else { return }
            self.sentIDs[id] = Date()
            self.sentIDs = self.sentIDs.filter { Date().timeIntervalSince($0.value) < Self.keepFor }
            UserDefaults.standard.set(self.sentIDs, forKey: self.sentKey)
        }
    }

    /// Tells the other Mac its twinkles were seen. Only the message ids and this Mac's sender name go.
    private func acknowledge(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        post("seen|\(deviceID)|\(ids.joined(separator: ","))|\(Self.clean(AppSettings.shared.prefs.senderName))") { _ in }
    }

    private static func clean(_ name: String) -> String {
        name.replacingOccurrences(of: "|", with: " ").trimmingCharacters(in: .whitespaces)
    }

    /// Posts to the pair's topic; `done` gets the message id ntfy.sh gave it, or nil on failure.
    private func post(_ body: String, done: @escaping (String?) -> Void) {
        guard let code, let url = URL(string: "https://ntfy.sh/\(Self.topic(for: code))") else { return done(nil) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data(body.utf8)
        Task {
            do {
                let (data, _) = try await Self.session.data(for: request)
                let reply = try? JSONDecoder().decode(Event.self, from: data)
                done(reply?.id ?? "")
            } catch {
                done(nil)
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
        let parts = message.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, parts[1] != deviceID else { return }
        let sent = event.time.map { Date(timeIntervalSince1970: $0) } ?? Date()
        guard Date().timeIntervalSince(sent) < Self.keepFor else { return }

        if parts[0] == "seen" {
            // "seen|device|id,id|name": the other Mac showed some of our twinkles.
            let ids = parts.count > 2 ? parts[2].split(separator: ",").map(String.init) : []
            guard ids.contains(where: { sentIDs[$0] != nil }) else { return }
            for id in ids { sentIDs[id] = nil }
            UserDefaults.standard.set(sentIDs, forKey: sentKey)
            let name = parts.count > 3 ? parts[3] : ""
            let time = sent.formatted(date: .omitted, time: .shortened)
            status = name.isEmpty ? "Seen at \(time) ♥" : "\(name) saw it at \(time) ♥"
            NotificationCenter.default.post(name: .twinkleSeen, object: name, userInfo: ["seen": sent])
            return
        }

        guard parts[0] == "twinkle" || parts[0] == "twinkleback" else { return }
        if let id = event.id {
            guard !seenIDs.contains(id) else { return }
            seenIDs.insert(id)
        }
        // A name could have had a "|" in it before names were cleaned; keep the rest of it.
        let name = parts.count > 2 ? parts[2...].joined(separator: "|") : ""
        waiting.append(Arrival(id: event.id, name: name, sent: sent, back: parts[0] == "twinkleback" ? true : nil))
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
        if batch.count == 1, latest.back == true { info["back"] = true }
        NotificationCenter.default.post(name: .twinkleReceived, object: sameName ? latest.name : "", userInfo: info)
        acknowledge(batch.compactMap(\.id))
    }

    /// False while the screen is locked, asleep or switched to another user.
    static var screenIsVisible: Bool {
        if let session = CGSessionCopyCurrentDictionary() as? [String: Any] {
            if session["CGSSessionScreenIsLocked"] as? Bool == true { return false }
            if let onConsole = session["kCGSSessionOnConsoleKey"] as? Bool, !onConsole { return false }
        }
        return CGDisplayIsAsleep(CGMainDisplayID()) == 0
    }
}

/// A shower of hearts under the menu bar, with "A twinkle from …" and a Twinkle back button.
@MainActor
final class HeartBurst: NSObject {
    private var window: OverlayWindow?
    private var replyPanel: NSPanel?
    private var closeTimer: Timer?
    private var extensions = 0

    /// `count` > 1 for several caught up at once; `sent` labels a twinkle that waited to be seen;
    /// `back` for a reply to ours. `preview` shows the button without sending anything.
    func show(from name: String, count: Int = 1, sent: Date? = nil, back: Bool = false,
              preview: Bool = false, hidden: Bool) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let message: String
        if count > 1 {
            message = trimmed.isEmpty ? "\(count) twinkles for you ♥" : "\(count) twinkles from \(trimmed) ♥"
        } else if back {
            message = trimmed.isEmpty ? "You got a twinkle back ♥" : "\(trimmed) twinkled back ♥"
        } else {
            message = trimmed.isEmpty ? "A twinkle for you ♥" : "A twinkle from \(trimmed) ♥"
        }
        var detail: String?
        if let sent {
            let ago = RelativeDateTimeFormatter().localizedString(for: min(sent, Date()), relativeTo: Date())
            detail = count > 1 ? "While you were away · the latest \(ago)" : "Sent \(ago)"
        }
        present(message: message, detail: detail, hearts: min(60, 30 + 8 * (count - 1)),
                showFor: sent != nil ? 7 : 5, reply: preview ? .preview : .send, hidden: hidden)
    }

    /// A small note when the other Mac has seen our twinkle.
    func showSeen(by name: String, at seen: Date, hidden: Bool) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let message = trimmed.isEmpty ? "Your twinkle was seen ♥" : "\(trimmed) saw your twinkle ♥"
        var detail: String?
        if Date().timeIntervalSince(seen) > 90 {
            detail = RelativeDateTimeFormatter().localizedString(for: min(seen, Date()), relativeTo: Date())
        }
        present(message: message, detail: detail, hearts: 8, showFor: 3.5, reply: .none, hidden: hidden)
    }

    private enum Reply { case none, send, preview }

    private func present(message: String, detail: String?, hearts: Int, showFor: Double, reply: Reply, hidden: Bool) {
        close()
        let screen = NSScreen.active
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

        // Hearts drift down from the menu bar and fade (fewer, shorter and straighter with Reduce Motion).
        let calm = Motion.reduced
        for _ in 0..<(calm ? max(1, hearts / 2) : hearts) {
            let heart = CALayer()
            heart.contents = SnowArt.shared.hearts.randomElement()
            heart.contentsScale = scale
            let d = CGFloat.random(in: 12...26)
            heart.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            let startX = CGFloat.random(in: frame.width * 0.15...frame.width * 0.85)
            let start = CGPoint(x: startX, y: top - CGFloat.random(in: 0...20))
            let end = calm
                ? CGPoint(x: startX, y: top - CGFloat.random(in: 40...70))
                : CGPoint(x: startX + CGFloat.random(in: -60...60), y: top - CGFloat.random(in: 120...250))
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
            spin.fromValue = calm ? 0 : CGFloat.random(in: -0.4...0.4)
            spin.toValue = calm ? 0 : CGFloat.random(in: -0.6...0.6)
            let group = CAAnimationGroup()
            group.animations = [move, fade, spin]
            group.duration = Double.random(in: 2.6...3.8)
            group.beginTime = CACurrentMediaTime() + Double.random(in: 0...0.8)
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            heart.add(group, forKey: "fall")
        }

        // The message, on a rosy pill so it reads on light and dark backgrounds alike.
        let pill = MessagePill.make(message: message, detail: detail, maxWidth: frame.width - 40, scale: scale,
                                    colours: ["#FF5C88", "#D3195A"], shadowTint: NSColor(calibratedRed: 0.45, green: 0, blue: 0.15, alpha: 1))
        let pillHeight = pill.bounds.height
        pill.position = CGPoint(x: frame.width / 2, y: top - 74 - pillHeight / 2 + 22)
        pill.opacity = 0
        root.addSublayer(pill)
        MessagePill.animate(pill, showFor: showFor)

        w.orderFrontRegardless()
        window = w

        if reply != .none {
            let pillBottom = frame.minY + pill.position.y - pillHeight / 2
            showReplyButton(centreX: frame.midX, below: pillBottom - 10, preview: reply == .preview, hidden: hidden)
        }
        extensions = 0
        closeTimer = Timer.scheduledTimer(timeInterval: showFor - MessagePill.fadeOutTime, target: self,
                                          selector: #selector(closeNow), userInfo: nil, repeats: false)
    }

    /// A small clickable "Twinkle back ♥" button under the message. It doesn't take focus from your app.
    private func showReplyButton(centreX: CGFloat, below top: CGFloat, preview: Bool, hidden: Bool) {
        let size = CGSize(width: preview ? 250 : 190, height: 60)
        let panel = ReplyPanel(contentRect: CGRect(x: centreX - size.width / 2, y: top - size.height,
                                                   width: size.width, height: size.height))
        let button = ReplyButton(preview: preview) { [weak self] in
            if !preview {
                TwinkleLink.shared.send(name: AppSettings.shared.prefs.senderName, back: true)
            }
            self?.fadeOut(over: 0.2)
        }
        panel.contentView = FirstClickHostingView(rootView: button)
        panel.sharingType = hidden ? .none : .readOnly
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.reduced ? 0.2 : 0.3
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
        replyPanel = panel
    }

    @objc private func closeNow() {
        // Keep it a little longer while the pointer is on the button.
        if let panel = replyPanel, panel.frame.contains(NSEvent.mouseLocation), extensions < 10 {
            extensions += 1
            closeTimer = Timer.scheduledTimer(timeInterval: 1, target: self, selector: #selector(closeNow),
                                              userInfo: nil, repeats: false)
            return
        }
        fadeOut(over: MessagePill.fadeOutTime)
    }

    /// Fades the hearts, message and button out together, then closes them.
    private func fadeOut(over seconds: Double) {
        closeTimer?.invalidate()
        closeTimer = nil
        let leaving: [NSWindow] = [window as NSWindow?, replyPanel as NSWindow?].compactMap { $0 }
        window = nil
        replyPanel = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = seconds
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            leaving.forEach { $0.animator().alphaValue = 0 }
        }, completionHandler: {
            MainActor.assumeIsolated {
                leaving.forEach { $0.orderOut(nil); $0.close() }
            }
        })
    }

    private func close() {
        closeTimer?.invalidate()
        closeTimer = nil
        window?.orderOut(nil)
        window?.close()
        window = nil
        replyPanel?.orderOut(nil)
        replyPanel?.close()
        replyPanel = nil
    }
}

/// The rosy (or golden) label used for twinkles and celebrations.
@MainActor
enum MessagePill {
    static func make(message: String, detail: String?, maxWidth: CGFloat, scale: CGFloat,
                     colours: [String], shadowTint: NSColor) -> CALayer {
        let font = NSFont.systemFont(ofSize: 22, weight: .semibold)
        let detailFont = NSFont.systemFont(ofSize: 13, weight: .medium)
        let textSize = (message as NSString).size(withAttributes: [.font: font])
        let detailSize = detail.map { ($0 as NSString).size(withAttributes: [.font: detailFont]) } ?? .zero
        let titleHeight = ceil(textSize.height)
        let detailHeight = detail == nil ? 0 : ceil(detailSize.height)
        let gap: CGFloat = detail == nil ? 0 : 1
        let pillSize = CGSize(width: min(maxWidth, ceil(max(textSize.width, detailSize.width)) + 48),
                              height: titleHeight + gap + detailHeight + 20)
        let pillRect = CGRect(origin: .zero, size: pillSize)
        let corner = min(pillSize.height / 2, 24)

        let pill = CALayer()
        pill.bounds = pillRect
        pill.shadowColor = NSColor.black.cgColor
        pill.shadowOpacity = 0.3
        pill.shadowRadius = 10
        pill.shadowOffset = CGSize(width: 0, height: -3)
        pill.shadowPath = CGPath(roundedRect: pillRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

        let fill = CAGradientLayer()
        fill.frame = pillRect
        fill.colors = colours.compactMap { NSColor(hex: $0)?.cgColor }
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
            label.shadowColor = shadowTint.cgColor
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
        return pill
    }

    /// How long the pill takes to fade out at the end.
    static var fadeOutTime: Double { Motion.reduced ? 0.2 : 0.35 }

    /// Grows the pill in, holds it, then shrinks it back out the way it came, over `showFor` seconds.
    /// The grow is a settled spring (no overshoot). With Reduce Motion it only fades.
    static func animate(_ pill: CALayer, showFor: Double) {
        let fadeIn = Motion.reduced ? 0.2 : 0.3
        let fadeOut = fadeOutTime
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, NSNumber(value: fadeIn / showFor), NSNumber(value: 1 - fadeOut / showFor), 1]
        fade.duration = showFor
        pill.add(fade, forKey: "fade")
        guard !Motion.reduced else { return }

        let grow = CASpringAnimation(perceptualDuration: 0.4, bounce: 0)
        grow.keyPath = "transform.scale"
        grow.fromValue = 0.9
        grow.toValue = 1
        grow.duration = grow.settlingDuration
        pill.add(grow, forKey: "grow")

        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 1
        shrink.toValue = 0.94
        shrink.beginTime = CACurrentMediaTime() + showFor - fadeOut
        shrink.duration = fadeOut
        shrink.timingFunction = CAMediaTimingFunction(name: .easeIn)
        pill.add(shrink, forKey: "shrink")
    }
}

/// A borderless panel that takes clicks without taking focus from the app you're using.
final class ReplyPanel: NSPanel {
    init(contentRect: CGRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    }
}

/// Lets the button work on the first click, even though the panel never becomes active.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct ReplyButton: View {
    let preview: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(preview ? "Twinkle back (preview)" : "Twinkle back", systemImage: "heart.fill")
                .font(.system(size: 13, weight: .semibold))
        }
        .buttonStyle(RosyButtonStyle())
        .help(preview ? "In a real twinkle this sends one straight back" : "Send a twinkle straight back")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Matches the rosy message label. (System buttons go grey in a window that isn't in front,
/// and this one never is, so it draws its own.)
private struct RosyButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(
                Capsule().fill(LinearGradient(colors: [Color(red: 1, green: 0.36, blue: 0.53),
                                                       Color(red: 0.83, green: 0.1, blue: 0.35)],
                                              startPoint: .top, endPoint: .bottom))
            )
            .overlay(Capsule().strokeBorder(Color.white.opacity(configuration.isPressed ? 0.6 : 0.35), lineWidth: 1))
            .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}
