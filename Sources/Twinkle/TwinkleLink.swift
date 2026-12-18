import AppKit
import Combine
import CryptoKit
import QuartzCore
import SwiftUI

extension Notification.Name {
    /// A twinkle arrived from the paired Mac. `object` is the sender's name (possibly empty).
    /// `userInfo` may hold "count" (Int, for several caught up at once) and "sent" (Date, for
    /// twinkles that arrived while this Mac was off, asleep or locked).
    static let twinkleReceived = Notification.Name("TwinkleReceived")
    /// The other Mac saw a twinkle sent from here. `object` is its sender name; `userInfo["seen"]` a Date,
    /// and `userInfo["message"]` the words to show when it was a note, party, goodnight or present.
    static let twinkleSeen = Notification.Name("TwinkleSeen")
    /// A note, party or goodnight to show now. `userInfo["parcel"]` is the `Parcel`;
    /// `userInfo["preview"]` is true for Settings' previews.
    static let twinkleParcel = Notification.Name("TwinkleParcel")
}

/// A private message between the two paired Macs: a note, a party, a goodnight or a present, or a
/// reply to one. It's sealed (AES-GCM) before it leaves the Mac; see `TwinkleLink.sendParcel`.
struct Parcel: Codable, Sendable {
    enum Kind: String, Codable, Sendable {
        case note, party, goodnight, present
        /// Replies: a present has arrived, something was shown, a present was unwrapped.
        case got, read, opened
    }
    var kind: Kind
    var id = UUID().uuidString
    var device: String
    var name: String
    var text: String? = nil
    /// When a present may be opened.
    var opens: Date? = nil
    /// The parcels a reply is about.
    var refs: [String]? = nil
    var sent = Date()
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
    private var listeners: [Task<Void, Never>] = []
    /// The key private messages are sealed with, worked out from the pairing code.
    private var key: SymmetricKey?
    private let deviceID: String = {
        let key = "twinkleDeviceID"
        if let id = UserDefaults.standard.string(forKey: key) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }()
    private let lastIDKey = "twinkleLastMessageID"
    private let lastSecureIDKey = "twinkleLastSecureID"
    private let waitingKey = "twinkleWaiting"

    /// Notes, parties and goodnights that haven't been shown yet.
    private var deliveries: [Parcel] = []
    private let deliveriesKey = "twinkleDeliveries"
    /// Parcels already taken in, so a repeat isn't shown twice.
    private var takenIn: [String: Date] = [:]
    private let takenInKey = "twinkleTakenIn"
    /// Parcels sent from here (id → kind), so replies can be matched to them.
    private var sentParcels: [String: String] = [:]
    private let sentParcelsKey = "twinkleSentParcels"

    /// Presents sent from here. Each is sent again every couple of hours until the other Mac says
    /// it has it, since ntfy.sh only keeps messages for 12 hours and that Mac might be off.
    private struct OutgoingPresent: Codable {
        var parcel: Parcel
        var delivered = false
        var lastSent: Date
    }
    private var outgoing: [OutgoingPresent] = []
    private let outgoingKey = "twinkleOutgoingPresents"
    private var resendTimer: Timer?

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
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: deliveriesKey),
           let saved = try? JSONDecoder().decode([Parcel].self, from: data) {
            deliveries = saved.filter { !Self.stale($0) }
        }
        if let saved = defaults.dictionary(forKey: takenInKey) as? [String: Date] {
            takenIn = saved.filter { Date().timeIntervalSince($0.value) < 30 * 86400 }
        }
        sentParcels = defaults.dictionary(forKey: sentParcelsKey) as? [String: String] ?? [:]
        if let data = defaults.data(forKey: outgoingKey),
           let saved = try? JSONDecoder().decode([OutgoingPresent].self, from: data) {
            outgoing = saved.filter { ($0.parcel.opens ?? .distantFuture).addingTimeInterval(7 * 86400) > Date() }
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
        if !waiting.isEmpty || !deliveries.isEmpty { scheduleFlush(after: 5) }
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
        listeners.forEach { $0.cancel() }
        listeners = []
        resendTimer?.invalidate()
        resendTimer = nil
        guard let newCode else {
            key = nil
            status = ""
            return
        }
        status = "Connecting…"
        key = Self.key(for: newCode)
        let topic = Self.topic(for: newCode)
        let secure = Self.secureTopic(for: newCode)
        let plainKey = lastIDKey
        let secureKey = lastSecureIDKey
        listeners = [
            Task { [weak self] in await self?.listen(topic: topic, lastKey: plainKey, secure: false) },
            Task { [weak self] in await self?.listen(topic: secure, lastKey: secureKey, secure: true) },
        ]
        resendTimer = Timer.scheduledTimer(timeInterval: 20 * 60, target: self, selector: #selector(resendPresents),
                                           userInfo: nil, repeats: true)
        resendTimer?.tolerance = 60
        Timer.scheduledTimer(timeInterval: 15, target: self, selector: #selector(resendPresents),
                             userInfo: nil, repeats: false)
    }

    /// Twinkles go on a topic named after the code (so older copies of Twinkle still get them).
    private static func topic(for code: String) -> String {
        "twinkle-" + code.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func canonical(_ code: String) -> String {
        code.uppercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Private messages go on a second topic named after a fingerprint of the code, sealed with a key
    /// worked out from it. ntfy.sh only ever sees the fingerprint and the sealed message, and the
    /// code has 60 random bits, so only the two paired Macs can read them.
    private static func secureTopic(for code: String) -> String {
        let digest = SHA256.hash(data: Data(("twinkle-topic-v2|" + canonical(code)).utf8))
        return "twinkle-" + digest.map { String(format: "%02x", $0) }.joined().prefix(32)
    }

    private static func key(for code: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(canonical(code).utf8)),
                               salt: Data("twinkle-salt-v2".utf8), info: Data("twinkle-key-v2".utf8),
                               outputByteCount: 32)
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

    // MARK: Private messages

    /// Sends a note, a party or a goodnight. The text is optional for parties and goodnights.
    func send(_ kind: Parcel.Kind, text: String?) {
        let parcel = Parcel(kind: kind, device: deviceID, name: Self.clean(AppSettings.shared.prefs.senderName),
                            text: Self.tidy(text))
        // Say so at once; the network takes a moment, and almost always says yes.
        Self.confirm(kind.sentStatus, detail: nil, kind: kind)
        noteSent(parcel)
        sendParcel(parcel) { [weak self] ok in
            guard let self else { return }
            guard ok else {
                self.status = "Couldn't send it. Check your internet connection."
                Self.confirm("Couldn't send it", detail: "Check your internet connection", kind: kind)
                return
            }
            self.status = kind.sentStatus
        }
    }

    /// A quick word on this Mac that it's gone (or hasn't).
    private static func confirm(_ message: String, detail: String?, kind: Parcel.Kind) {
        let colours: [String]
        let shadow: NSColor
        switch kind {
        case .goodnight:
            colours = ["#4A5DA8", "#1E2760"]
            shadow = NSColor(calibratedRed: 0, green: 0.02, blue: 0.15, alpha: 1)
        case .present, .party:
            colours = ["#FFC94A", "#FF7A45"]
            shadow = NSColor(calibratedRed: 0.5, green: 0.2, blue: 0, alpha: 1)
        default:
            colours = ["#FF5C88", "#D3195A"]
            shadow = NSColor(calibratedRed: 0.45, green: 0, blue: 0.15, alpha: 1)
        }
        Toast.show(message, detail: detail, colours: colours, shadow: shadow,
                   hidden: AppSettings.shared.prefs.hideFromCapture, seconds: 3)
    }

    /// Sends a present that waits, wrapped, on the other Mac until `opens`.
    func sendPresent(text: String, opens: Date) {
        let parcel = Parcel(kind: .present, device: deviceID, name: Self.clean(AppSettings.shared.prefs.senderName),
                            text: Self.tidy(text), opens: opens)
        outgoing.append(OutgoingPresent(parcel: parcel, lastSent: Date()))
        saveOutgoing()
        noteSent(parcel)
        Self.confirm("Present sent 🎁", detail: "It \(GiftBox.whenText(opens))", kind: .present)
        sendParcel(parcel) { [weak self] ok in
            self?.status = ok ? "Present sent 🎁 Waiting for the other Mac to say it's arrived…"
                              : "Couldn't send the present yet. Twinkle will keep trying."
            if !ok {
                Self.confirm("Your present will go when you're online",
                             detail: "Twinkle keeps trying until it's arrived", kind: .present)
            }
        }
    }

    /// Called when a present here is unwrapped, so the sender can be told.
    func presentOpened(_ id: String) {
        reply(.opened, to: [id])
    }

    private func noteSent(_ parcel: Parcel) {
        sentParcels[parcel.id] = parcel.kind.rawValue
        if sentParcels.count > 60 { sentParcels.removeAll() ; sentParcels[parcel.id] = parcel.kind.rawValue }
        UserDefaults.standard.set(sentParcels, forKey: sentParcelsKey)
    }

    private func reply(_ kind: Parcel.Kind, to refs: [String]) {
        guard !refs.isEmpty else { return }
        let parcel = Parcel(kind: kind, device: deviceID, name: Self.clean(AppSettings.shared.prefs.senderName),
                            refs: refs)
        sendParcel(parcel) { _ in }
    }

    /// Up to 200 characters, without leading or trailing spaces; nil when there's nothing.
    private static func tidy(_ text: String?) -> String? {
        guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return String(t.prefix(200))
    }

    /// Seals the parcel with the pair's key and posts it to the private topic.
    private func sendParcel(_ parcel: Parcel, done: @escaping (Bool) -> Void) {
        guard let code, let key,
              let json = try? JSONEncoder().encode(parcel),
              let sealed = try? AES.GCM.seal(json, using: key).combined
        else { return done(false) }
        post("v2:" + sealed.base64EncodedString(), topic: Self.secureTopic(for: code)) { id in done(id != nil) }
    }

    @objc private func resendPresents() {
        let now = Date()
        for i in outgoing.indices where !outgoing[i].delivered && now.timeIntervalSince(outgoing[i].lastSent) > 2 * 3600 {
            outgoing[i].lastSent = now
            sendParcel(outgoing[i].parcel) { _ in }
        }
        saveOutgoing()
    }

    private func saveOutgoing() {
        if let data = try? JSONEncoder().encode(outgoing) {
            UserDefaults.standard.set(data, forKey: outgoingKey)
        }
    }

    /// Presents sent from here that haven't been opened yet: who they're from (us), when they open,
    /// and whether they've arrived.
    var presentsSent: [(opens: Date, delivered: Bool)] {
        outgoing.compactMap { o in o.parcel.opens.map { ($0, o.delivered) } }
    }

    /// Posts to the pair's topic; `done` gets the message id ntfy.sh gave it, or nil on failure.
    private func post(_ body: String, topic: String? = nil, done: @escaping (String?) -> Void) {
        guard let code, let url = URL(string: "https://ntfy.sh/\(topic ?? Self.topic(for: code))") else { return done(nil) }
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

    private func listen(topic: String, lastKey: String, secure: Bool) async {
        var failures = 0
        while !Task.isCancelled {
            var components = URLComponents(string: "https://ntfy.sh/\(topic)/json")!
            if let last = UserDefaults.standard.string(forKey: lastKey) {
                components.queryItems = [URLQueryItem(name: "since", value: last)]
            } else if secure {
                // First time on the private topic (say, just after updating): pick up anything from
                // the last 12 hours, such as a present sent before this Mac had the new version.
                components.queryItems = [URLQueryItem(name: "since", value: "12h")]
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
                    if let id = event.id { UserDefaults.standard.set(id, forKey: lastKey) }
                    if secure { handleSecure(event) } else { handle(event) }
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

    /// A private message: open it and act on it.
    private func handleSecure(_ event: Event) {
        guard let message = event.message, message.hasPrefix("v2:"), let key,
              let data = Data(base64Encoded: String(message.dropFirst(3))),
              let box = try? AES.GCM.SealedBox(combined: data),
              let json = try? AES.GCM.open(box, using: key),
              let parcel = try? JSONDecoder().decode(Parcel.self, from: json),
              parcel.device != deviceID
        else { return }

        switch parcel.kind {
        case .note, .party, .goodnight:
            guard takenIn[parcel.id] == nil, !Self.stale(parcel) else { return }
            takeIn(parcel.id)
            deliveries.append(parcel)
            saveDeliveries()
            scheduleFlush(after: 1)
        case .present:
            // Presents are sent again until we say they've arrived, so always say so.
            if takenIn[parcel.id] == nil {
                takeIn(parcel.id)
                GiftBox.shared.receive(parcel)
            }
            reply(.got, to: [parcel.id])
        case .got:
            var arrived = false
            for i in outgoing.indices where parcel.refs?.contains(outgoing[i].parcel.id) == true && !outgoing[i].delivered {
                outgoing[i].delivered = true
                arrived = true
            }
            guard arrived else { return }
            saveOutgoing()
            let who = parcel.name.isEmpty ? "the other Mac" : "\(parcel.name)'s Mac"
            status = "Your present is waiting on \(who) 🎁"
            postReceipt(name: parcel.name, message: "Your present is waiting on \(who) 🎁")
        case .read:
            let kinds = (parcel.refs ?? []).compactMap { sentParcels.removeValue(forKey: $0) }
            guard let kind = kinds.first.flatMap(Parcel.Kind.init(rawValue:)) else { return }
            UserDefaults.standard.set(sentParcels, forKey: sentParcelsKey)
            let who = parcel.name.isEmpty ? "They" : parcel.name
            postReceipt(name: parcel.name, message: kind.receipt(who))
        case .opened:
            let before = outgoing.count
            outgoing.removeAll { parcel.refs?.contains($0.parcel.id) == true }
            guard outgoing.count != before else { return }
            saveOutgoing()
            let who = parcel.name.isEmpty ? "They" : parcel.name
            status = "\(who) opened your present 🎁"
            postReceipt(name: parcel.name, message: "\(who) opened your present 🎁")
        }
    }

    private func postReceipt(name: String, message: String) {
        NotificationCenter.default.post(name: .twinkleSeen, object: name,
                                        userInfo: ["seen": Date(), "message": message])
    }

    private func takeIn(_ id: String) {
        takenIn[id] = Date()
        UserDefaults.standard.set(takenIn, forKey: takenInKey)
    }

    /// A goodnight is only worth showing the same night; notes and parties keep for three days.
    private static func stale(_ parcel: Parcel) -> Bool {
        let age = Date().timeIntervalSince(parcel.sent)
        return parcel.kind == .goodnight ? age > keepFor : age > 3 * 86400
    }

    private func saveDeliveries() {
        if let data = try? JSONEncoder().encode(deliveries) {
            UserDefaults.standard.set(data, forKey: deliveriesKey)
        }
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
        if !waiting.isEmpty || !deliveries.isEmpty { scheduleFlush(after: 1.5) }
        GiftBox.shared.screenAvailable()
    }

    @objc private func flush() {
        flushTimer = nil
        waiting.removeAll { Date().timeIntervalSince($0.sent) >= Self.keepFor }
        deliveries.removeAll { Self.stale($0) }
        // Keep them until the screen is on and unlocked.
        guard Self.screenIsVisible else { return }
        guard !waiting.isEmpty else {
            saveWaiting()
            showNextDelivery()
            return
        }
        // Twinkles first; any notes, parties or goodnights follow once the hearts have settled.
        if !deliveries.isEmpty { scheduleFlush(after: 9) }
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

    /// Shows the next note, party or goodnight, then the one after a little later.
    private func showNextDelivery() {
        guard !deliveries.isEmpty else {
            saveDeliveries()
            return
        }
        let next = deliveries.removeFirst()
        saveDeliveries()
        NotificationCenter.default.post(name: .twinkleParcel, object: nil, userInfo: ["parcel": next])
        reply(.read, to: [next.id])
        if !deliveries.isEmpty { scheduleFlush(after: next.kind == .party ? 14 : 10) }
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
                showFor: sent != nil ? 7 : 5, reply: .twinkleBack(preview: preview), hidden: hidden)
    }

    /// A note: the words themselves on the pill, with who it's from underneath.
    func showNote(from name: String, text: String, sent: Date?, preview: Bool, hidden: Bool) {
        let who = name.trimmingCharacters(in: .whitespaces)
        var detail = who.isEmpty ? "A note for you ♥" : "A note from \(who) ♥"
        if let sent, Date().timeIntervalSince(sent) > 90 {
            detail += " · " + RelativeDateTimeFormatter().localizedString(for: min(sent, Date()), relativeTo: Date())
        }
        let showFor = max(6, min(12, 4 + Double(text.count) / 12))
        present(message: text, detail: detail, hearts: 24, showFor: showFor,
                reply: .twinkleBack(preview: preview), wrap: true, hidden: hidden)
    }

    /// A goodnight: a moon and twinkling stars instead of hearts.
    func showGoodnight(from name: String, text: String?, sleeps: Bool, preview: Bool, hidden: Bool) {
        let who = name.trimmingCharacters(in: .whitespaces)
        let greeting = who.isEmpty ? "Goodnight 🌙" : "Goodnight from \(who) 🌙"
        let message: String
        let detail: String
        if let text, !text.isEmpty {
            message = text
            detail = greeting
        } else {
            message = greeting
            detail = sleeps ? "Your lights are going to sleep until morning" : "Sleep well"
        }
        present(message: message, detail: detail, hearts: 0, showFor: 8, reply: .goodnightBack(preview: preview),
                look: .night, wrap: text != nil, hidden: hidden)
    }

    /// A small note when the other Mac has seen our twinkle (or read a note, opened a present…).
    func showSeen(by name: String, at seen: Date, message custom: String? = nil, hidden: Bool) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let message = custom ?? (trimmed.isEmpty ? "Your twinkle was seen ♥" : "\(trimmed) saw your twinkle ♥")
        var detail: String?
        if Date().timeIntervalSince(seen) > 90 {
            detail = RelativeDateTimeFormatter().localizedString(for: min(seen, Date()), relativeTo: Date())
        }
        present(message: message, detail: detail, hearts: 8, showFor: 3.5, reply: .none, hidden: hidden)
    }

    private enum Reply: Equatable {
        case none
        case twinkleBack(preview: Bool)
        case goodnightBack(preview: Bool)
    }

    private enum Look { case hearts, night }

    private func present(message: String, detail: String?, hearts: Int, showFor: Double, reply: Reply,
                         look: Look = .hearts, wrap: Bool = false, hidden: Bool) {
        close()
        let screen = NSScreen.active
        let height: CGFloat = 320
        let frame = CGRect(x: screen.frame.minX, y: screen.frame.maxY - height,
                           width: screen.frame.width, height: height)
        let w = OverlayWindow(level: NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1))
        w.identifier = HeartBurst.windowID
        w.setFrame(frame, display: false)
        w.hideFromCapture(hidden)
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        let root = CALayer()
        view.layer = root
        view.wantsLayer = true
        w.contentView = view
        let scale = screen.backingScaleFactor
        let top = height - screen.menuBarHeight
        if look == .night { Self.addNightSky(to: root, width: frame.width, top: top, scale: scale, showFor: showFor) }

        // Hearts drift down from the menu bar and fade (fewer, shorter and straighter with Reduce Motion).
        let calm = Motion.reduced
        for _ in 0..<(calm && hearts > 0 ? max(1, hearts / 2) : hearts) {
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

        // The message, on a rosy (or midnight) pill so it reads on light and dark backgrounds alike.
        let pill = look == .night
            ? MessagePill.make(message: message, detail: detail, maxWidth: frame.width - 40, scale: scale,
                               colours: ["#4A5DA8", "#1E2760"], shadowTint: NSColor(calibratedRed: 0, green: 0.02, blue: 0.15, alpha: 1),
                               wrapWidth: wrap ? 520 : nil)
            : MessagePill.make(message: message, detail: detail, maxWidth: frame.width - 40, scale: scale,
                               colours: ["#FF5C88", "#D3195A"], shadowTint: NSColor(calibratedRed: 0.45, green: 0, blue: 0.15, alpha: 1),
                               wrapWidth: wrap ? 520 : nil)
        let pillHeight = pill.bounds.height
        pill.position = CGPoint(x: frame.width / 2, y: top - 74 - pillHeight / 2 + 22)
        pill.opacity = 0
        root.addSublayer(pill)
        MessagePill.animate(pill, showFor: showFor)

        w.orderFrontRegardless()
        window = w

        if reply != .none {
            let pillBottom = frame.minY + pill.position.y - pillHeight / 2
            showReplyButton(centreX: frame.midX, below: pillBottom - 10, reply: reply, hidden: hidden)
        }
        extensions = 0
        closeTimer = Timer.scheduledTimer(timeInterval: showFor - MessagePill.fadeOutTime, target: self,
                                          selector: #selector(closeNow), userInfo: nil, repeats: false)
    }

    /// Windows showing a message: left alone when everything else fades for the night.
    static let windowID = NSUserInterfaceItemIdentifier("twinkle.message")

    /// A crescent moon rising beside the message, and stars twinkling across the top of the screen.
    private static func addNightSky(to root: CALayer, width: CGFloat, top: CGFloat, scale: CGFloat, showFor: Double) {
        let calm = Motion.reduced
        let now = CACurrentMediaTime()

        let moon = CALayer()
        moon.contents = moonArt
        moon.contentsScale = 2
        moon.bounds = CGRect(x: 0, y: 0, width: 64, height: 64)
        moon.position = CGPoint(x: width / 2 - 210, y: top - 70)
        moon.shadowColor = NSColor(calibratedRed: 1, green: 0.92, blue: 0.6, alpha: 1).cgColor
        moon.shadowOpacity = 0.7
        moon.shadowRadius = 14
        moon.shadowOffset = .zero
        moon.opacity = 0
        root.addSublayer(moon)
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, 0.12, 0.9, 1]
        fade.duration = showFor
        moon.add(fade, forKey: "fade")
        if !calm {
            let rise = CASpringAnimation(perceptualDuration: 1.2, bounce: 0)
            rise.keyPath = "position.y"
            rise.fromValue = moon.position.y - 24
            rise.toValue = moon.position.y
            rise.duration = rise.settlingDuration
            moon.add(rise, forKey: "rise")
            let sink = CABasicAnimation(keyPath: "position.y")
            sink.fromValue = moon.position.y
            sink.toValue = moon.position.y - 16
            sink.beginTime = now + showFor * 0.9
            sink.duration = showFor * 0.1
            sink.timingFunction = CAMediaTimingFunction(name: .easeIn)
            sink.fillMode = .forwards
            sink.isRemovedOnCompletion = false
            moon.add(sink, forKey: "sink")
        }

        for _ in 0..<(calm ? 14 : 28) {
            let star = CALayer()
            star.contents = starArt
            star.contentsScale = 2
            let d = CGFloat.random(in: 8...18)
            star.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            star.position = CGPoint(x: CGFloat.random(in: width * 0.12...width * 0.88),
                                    y: top - CGFloat.random(in: 10...230))
            star.opacity = 0
            root.addSublayer(star)
            let appear = Double.random(in: 0...1.2)
            let glow = CAKeyframeAnimation(keyPath: "opacity")
            glow.duration = showFor
            glow.beginTime = now
            if calm {
                glow.values = [0, 0, 0.9, 0.9, 0]
                glow.keyTimes = [0, NSNumber(value: appear / showFor), NSNumber(value: (appear + 0.4) / showFor), 0.88, 1]
            } else {
                // Fade in, twinkle a few times, fade out.
                let twinkles = 6
                var values: [Double] = [0, 0]
                var times: [Double] = [0, appear / showFor]
                let span = (0.88 - (appear + 0.3) / showFor) / Double(twinkles)
                for k in 0..<twinkles {
                    values.append(k % 2 == 0 ? 1 : Double.random(in: 0.25...0.5))
                    times.append((appear + 0.3) / showFor + span * Double(k))
                }
                values += [0.9, 0]
                times += [0.88, 1]
                glow.values = values
                glow.keyTimes = times.map { NSNumber(value: min(1, $0)) }
            }
            star.add(glow, forKey: "glow")
        }
    }

    /// A pale gold crescent, 128 pixels square.
    private static let moonArt: CGImage? = {
        let ctx = CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let ctx else { return nil }
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0.93, blue: 0.68, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 14, y: 14, width: 100, height: 100))
        ctx.setBlendMode(.clear)
        ctx.fillEllipse(in: CGRect(x: 44, y: 30, width: 92, height: 92))
        return ctx.makeImage()
    }()

    /// A soft four-pointed star, 48 pixels square.
    private static let starArt: CGImage? = {
        let ctx = CGContext(data: nil, width: 48, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let ctx else { return nil }
        let c = CGPoint(x: 24, y: 24)
        let path = CGMutablePath()
        let long: CGFloat = 22, waist: CGFloat = 4
        path.move(to: CGPoint(x: c.x, y: c.y + long))
        path.addQuadCurve(to: CGPoint(x: c.x + long, y: c.y), control: CGPoint(x: c.x + waist, y: c.y + waist))
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y - long), control: CGPoint(x: c.x + waist, y: c.y - waist))
        path.addQuadCurve(to: CGPoint(x: c.x - long, y: c.y), control: CGPoint(x: c.x - waist, y: c.y - waist))
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y + long), control: CGPoint(x: c.x - waist, y: c.y + waist))
        ctx.setShadow(offset: .zero, blur: 6, color: CGColor(srgbRed: 1, green: 0.95, blue: 0.75, alpha: 0.9))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0.97, blue: 0.85, alpha: 1))
        ctx.addPath(path)
        ctx.fillPath()
        return ctx.makeImage()
    }()

    /// A small clickable "Twinkle back ♥" button under the message. It doesn't take focus from your app.
    private func showReplyButton(centreX: CGFloat, below top: CGFloat, reply: Reply, hidden: Bool) {
        let preview: Bool
        let button: ReplyButton
        switch reply {
        case .none:
            return
        case .twinkleBack(let p):
            preview = p
            button = ReplyButton(title: p ? "Twinkle back (preview)" : "Twinkle back", symbol: "heart.fill",
                                 help: p ? "In a real twinkle this sends one straight back" : "Send a twinkle straight back",
                                 colours: ReplyButton.rosy) { [weak self] in
                if !p { TwinkleLink.shared.send(name: AppSettings.shared.prefs.senderName, back: true) }
                self?.fadeOut(over: 0.2)
            }
        case .goodnightBack(let p):
            preview = p
            button = ReplyButton(title: p ? "Goodnight back (preview)" : "Goodnight back", symbol: "moon.stars.fill",
                                 help: p ? "In a real goodnight this says goodnight back" : "Say goodnight back",
                                 colours: ReplyButton.midnight) { [weak self] in
                if !p { TwinkleLink.shared.send(.goodnight, text: nil) }
                self?.fadeOut(over: 0.2)
            }
        }
        let size = CGSize(width: preview ? 260 : 200, height: 60)
        let panel = ReplyPanel(contentRect: CGRect(x: centreX - size.width / 2, y: top - size.height,
                                                   width: size.width, height: size.height))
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
    /// `wrapWidth` lets a longer message (a note) run over several lines.
    static func make(message: String, detail: String?, maxWidth: CGFloat, scale: CGFloat,
                     colours: [String], shadowTint: NSColor, wrapWidth: CGFloat? = nil) -> CALayer {
        let font = NSFont.systemFont(ofSize: wrapWidth == nil ? 22 : 20, weight: .semibold)
        let detailFont = NSFont.systemFont(ofSize: 13, weight: .medium)
        var textSize = (message as NSString).size(withAttributes: [.font: font])
        if let wrapWidth {
            let limit = max(120, min(wrapWidth, maxWidth - 48))
            let r = (message as NSString).boundingRect(with: CGSize(width: limit, height: 600),
                                                       options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                       attributes: [.font: font])
            textSize = CGSize(width: ceil(r.width), height: ceil(r.height))
        }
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
        if wrapWidth != nil, let title = pill.sublayers?.last as? CATextLayer {
            title.isWrapped = true
            title.truncationMode = .none
        }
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
    static let rosy = [Color(red: 1, green: 0.36, blue: 0.53), Color(red: 0.83, green: 0.1, blue: 0.35)]
    static let midnight = [Color(red: 0.32, green: 0.4, blue: 0.72), Color(red: 0.13, green: 0.17, blue: 0.42)]

    let title: String
    let symbol: String
    let help: String
    let colours: [Color]
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 13, weight: .semibold))
        }
        .buttonStyle(RosyButtonStyle(colours: colours))
        .help(help)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Matches the rosy message label. (System buttons go grey in a window that isn't in front,
/// and this one never is, so it draws its own.)
private struct RosyButtonStyle: ButtonStyle {
    let colours: [Color]

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(
                Capsule().fill(LinearGradient(colors: colours, startPoint: .top, endPoint: .bottom))
            )
            .overlay(Capsule().strokeBorder(Color.white.opacity(configuration.isPressed ? 0.6 : 0.35), lineWidth: 1))
            .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

extension Parcel.Kind {
    /// The settings' status line after sending.
    var sentStatus: String {
        switch self {
        case .note: return "Note sent ♥"
        case .party: return "Party sent 🎉"
        case .goodnight: return "Goodnight sent 🌙"
        case .present: return "Present sent 🎁"
        case .got, .read, .opened: return ""
        }
    }

    /// What the sender sees once the other Mac has shown it.
    func receipt(_ who: String) -> String {
        switch self {
        case .note: return "\(who) read your note ♥"
        case .party: return "\(who) got your party 🎉"
        case .goodnight: return "\(who) got your goodnight 🌙"
        default: return "\(who) saw it ♥"
        }
    }
}
