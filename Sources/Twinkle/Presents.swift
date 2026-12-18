import AppKit
import SwiftUI

extension Notification.Name {
    /// A present has just been unwrapped. `userInfo["parcel"]` is the `Parcel`.
    static let twinkleUnwrapped = Notification.Name("TwinkleUnwrapped")
}

/// Presents from the paired Mac. Each waits here, unseen, until its day; then a little wrapped
/// parcel sits in the corner of the screen until it's clicked and unwrapped.
@MainActor
final class GiftBox: NSObject, ObservableObject {
    static let shared = GiftBox()

    /// Presents that have arrived and haven't been opened yet, earliest first.
    @Published private(set) var presents: [Parcel] = []
    private let presentsKey = "twinklePresents"

    private var panel: ReplyPanel?
    private var shownID: String?
    private var model: PresentModel?
    private var timer: Timer?
    private var suspended = false
    private var paused = false
    private var hidden = true

    private override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: presentsKey),
           let saved = try? JSONDecoder().decode([Parcel].self, from: data) {
            presents = saved
        }
        timer = Timer.scheduledTimer(timeInterval: 60, target: self, selector: #selector(update),
                                     userInfo: nil, repeats: true)
        timer?.tolerance = 10
    }

    // MARK: Arriving

    func receive(_ parcel: Parcel) {
        guard parcel.kind == .present, !presents.contains(where: { $0.id == parcel.id }) else { return }
        presents.append(parcel)
        presents.sort { ($0.opens ?? .distantPast) < ($1.opens ?? .distantPast) }
        save()
        update()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(presents) {
            UserDefaults.standard.set(data, forKey: presentsKey)
        }
    }

    /// The first present whose day has come.
    var due: Parcel? {
        presents.first { ($0.opens ?? .distantPast) <= Date() }
    }

    /// Presents still waiting for their day.
    var waiting: [Parcel] {
        presents.filter { ($0.opens ?? .distantPast) > Date() }
    }

    /// "opens on Christmas Day", "opens tomorrow", "opens in 3 days", "opens on 2 January".
    static func whenText(_ opens: Date) -> String {
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: opens)).day ?? 0
        let parts = cal.dateComponents([.month, .day], from: opens)
        if parts.month == 12 && parts.day == 25 { return "opens on Christmas Day" }
        switch days {
        case ...0: return "ready to open"
        case 1: return "opens tomorrow"
        case 2...6: return "opens in \(days) days"
        default: return "opens on " + opens.formatted(.dateTime.day().month(.wide))
        }
    }

    // MARK: Showing the parcel

    /// Called whenever settings or conditions change.
    func refresh(suspended: Bool, paused: Bool, hidden: Bool) {
        self.suspended = suspended
        self.paused = paused
        if hidden != self.hidden {
            self.hidden = hidden
            panel?.sharingType = hidden ? .none : .readOnly
        }
        update()
    }

    func screenAvailable() { update() }

    @objc private func update() {
        let visible = !suspended && !paused && TwinkleLink.screenIsVisible
        guard let present = due, visible else {
            if shownID != "preview" { hidePanel(animated: true) }
            return
        }
        if shownID != present.id { showPanel(for: present, preview: false) }
    }

    /// Shows a present on this Mac only, to see what it looks like.
    func preview(from name: String) {
        let parcel = Parcel(kind: .present, id: "preview", device: "", name: name,
                            text: "Happy Christmas! Here's to many more ♥", opens: Date())
        showPanel(for: parcel, preview: true)
    }

    /// Opens the present that's due now (from the menu, or by clicking the parcel).
    func openDue() {
        if let present = due { unwrap(present, preview: false) }
    }

    private func showPanel(for present: Parcel, preview: Bool) {
        hidePanel(animated: false)
        let screen = NSScreen.active
        let size = CGSize(width: 180, height: 200)
        let area = screen.visibleFrame
        let frame = CGRect(x: area.maxX - size.width - 16, y: area.minY + 12, width: size.width, height: size.height)
        let p = ReplyPanel(contentRect: frame)
        p.level = .floating
        p.sharingType = hidden ? .none : .readOnly
        let model = PresentModel(name: present.name)
        model.onOpen = { [weak self] in self?.unwrap(present, preview: preview) }
        p.contentView = FirstClickHostingView(rootView: PresentView(model: model))
        p.orderFrontRegardless()
        panel = p
        self.model = model
        shownID = present.id
        model.appear()
    }

    private func hidePanel(animated: Bool) {
        guard let p = panel else { return }
        panel = nil
        shownID = nil
        let model = self.model
        self.model?.stop()
        self.model = nil
        guard animated, let leaving = model else {
            p.orderOut(nil)
            p.close()
            return
        }
        // Back into the corner it came from, then gone.
        leaving.hide()
        Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { _ in
            MainActor.assumeIsolated {
                p.orderOut(nil)
                p.close()
            }
        }
    }

    private func unwrap(_ present: Parcel, preview: Bool) {
        Sounds.play(.pop)   // on the click, with the lid
        let model = self.model
        let p = panel
        panel = nil
        shownID = nil
        if !preview {
            presents.removeAll { $0.id == present.id }
            save()
            TwinkleLink.shared.presentOpened(present.id)
        }
        // The lid comes off, then the parcel fades as the celebration starts.
        model?.unwrap()
        Timer.scheduledTimer(withTimeInterval: Motion.reduced ? 0.2 : 0.45, repeats: false) { _ in
            MainActor.assumeIsolated {
                NotificationCenter.default.post(name: .twinkleUnwrapped, object: nil, userInfo: ["parcel": present])
                model?.stop()
                if let p {
                    NSAnimationContext.runAnimationGroup({ ctx in
                        ctx.duration = 0.3
                        p.animator().alphaValue = 0
                    }, completionHandler: {
                        MainActor.assumeIsolated {
                            p.orderOut(nil)
                            p.close()
                        }
                    })
                }
                // Another present may be waiting its turn.
                Timer.scheduledTimer(withTimeInterval: 14, repeats: false) { _ in
                    MainActor.assumeIsolated { GiftBox.shared.update() }
                }
            }
        }
    }
}

// MARK: - The parcel

/// The parcel's state. (An ObservableObject rather than @State; see the note in SettingsView.)
@MainActor
final class PresentModel: ObservableObject {
    @Published var shown = false
    @Published var tilt: Double = 0
    @Published var opening = false
    @Published var hovering = false
    let name: String
    var onOpen: (() -> Void)?
    private var wiggleTimer: Timer?

    init(name: String) { self.name = name }

    func appear() {
        withAnimation(Motion.reduced ? .easeOut(duration: 0.2) : .spring(duration: 0.45, bounce: 0)) { shown = true }
        guard !Motion.reduced else { return }
        // Every so often it gives a little shake, as if something's inside.
        wiggleTimer = Timer.scheduledTimer(withTimeInterval: 7, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.wiggle() }
        }
    }

    private func wiggle() {
        guard !opening else { return }
        let steps: [(Double, Double)] = [(5, 0), (-4, 0.12), (2.5, 0.24), (0, 0.36)]
        for (angle, delay) in steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                withAnimation(.spring(duration: 0.2, bounce: 0)) { self?.tilt = angle }
            }
        }
    }

    /// Shrinks back into the corner (the way it came).
    func hide() {
        withAnimation(Motion.reduced ? .easeIn(duration: 0.2) : .spring(duration: 0.35, bounce: 0)) { shown = false }
    }

    func unwrap() {
        wiggleTimer?.invalidate()
        withAnimation(Motion.reduced ? .easeOut(duration: 0.2) : .spring(duration: 0.45, bounce: 0)) {
            opening = true
            tilt = 0
        }
    }

    func stop() {
        wiggleTimer?.invalidate()
        wiggleTimer = nil
    }
}

struct PresentView: View {
    @ObservedObject var model: PresentModel

    private let red = [Color(red: 0.86, green: 0.16, blue: 0.24), Color(red: 0.62, green: 0.07, blue: 0.16)]
    private let gold = [Color(red: 1.0, green: 0.85, blue: 0.4), Color(red: 0.86, green: 0.6, blue: 0.12)]

    var body: some View {
        let who = model.name.trimmingCharacters(in: .whitespaces)
        VStack(spacing: 8) {
            Button { model.onOpen?() } label: { parcel }
                .buttonStyle(PressStyle())
                .accessibilityLabel(who.isEmpty ? "Open your present" : "Open your present from \(who)")
            VStack(spacing: 1) {
                Text(who.isEmpty ? "A present for you" : "From \(who)")
                    .font(.system(size: 12, weight: .semibold))
                Text("Click to open")
                    .font(.system(size: 11))
                    .opacity(0.85)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.black.opacity(Motion.clearer ? 0.85 : 0.55)))
            .opacity(model.opening ? 0 : 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, 6)
        .scaleEffect(model.shown || Motion.reduced ? 1 : 0.6, anchor: .bottom)
        .opacity(model.shown ? 1 : 0)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { model.hovering = inside }
        }
    }

    private var parcel: some View {
        ZStack(alignment: .bottom) {
            // Soft shadow on the "floor".
            Ellipse()
                .fill(Color.black.opacity(0.25))
                .frame(width: 96, height: 12)
                .blur(radius: 4)
                .offset(y: 5)

            // The box, with its ribbon.
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(LinearGradient(colors: red, startPoint: .top, endPoint: .bottom))
                Rectangle()
                    .fill(LinearGradient(colors: gold, startPoint: .top, endPoint: .bottom))
                    .frame(width: 13)
            }
            .frame(width: 84, height: 64)
            .opacity(model.opening ? 0.0 : 1)
            .scaleEffect(model.opening ? 0.9 : 1, anchor: .bottom)

            // The lid and bow, which come off when it's opened.
            ZStack(alignment: .bottom) {
                bow.offset(y: -17)
                ZStack {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(LinearGradient(colors: [red[0].opacity(0.95), red[1]], startPoint: .top, endPoint: .bottom))
                        .shadow(color: .black.opacity(0.25), radius: 2, y: 2)
                    Rectangle()
                        .fill(LinearGradient(colors: gold, startPoint: .top, endPoint: .bottom))
                        .frame(width: 14)
                }
                .frame(width: 94, height: 20)
            }
            .offset(y: model.opening ? -130 : -58)
            .rotationEffect(.degrees(model.opening ? 18 : 0))
            .opacity(model.opening ? 0 : 1)
        }
        .frame(width: 120, height: 130, alignment: .bottom)
        .rotationEffect(.degrees(model.tilt), anchor: .bottom)
        .scaleEffect(model.hovering && !model.opening ? 1.04 : 1, anchor: .bottom)
        .contentShape(Rectangle())
    }

    private var bow: some View {
        ZStack {
            ForEach([-1.0, 1.0], id: \.self) { side in
                Ellipse()
                    .strokeBorder(LinearGradient(colors: gold, startPoint: .top, endPoint: .bottom), lineWidth: 5)
                    .frame(width: 30, height: 18)
                    .rotationEffect(.degrees(-28 * side))
                    .offset(x: 13 * side, y: -4)
            }
            Circle()
                .fill(LinearGradient(colors: gold, startPoint: .top, endPoint: .bottom))
                .frame(width: 11, height: 11)
        }
    }
}

/// Eases down a touch while pressed (0.97, 100 ms).
private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1, anchor: .bottom)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

// MARK: - Writing a note, a party or a present

/// Small native prompts for what to send.
@MainActor
enum Compose {
    static func note() {
        ask(title: "Send a note", info: "It appears with a shower of hearts on the other Mac.",
            placeholder: "Dinner at 7? ♥", required: true) { text, _ in
            TwinkleLink.shared.send(.note, text: text)
        }
    }

    static func party() {
        ask(title: "Send a party", info: "Balloons and confetti on the other Mac. Add a line if you like.",
            placeholder: "We got the house! 🎉", required: false) { text, _ in
            TwinkleLink.shared.send(.party, text: text)
        }
    }

    static func present() {
        ask(title: "Send a present",
            info: "It waits, wrapped, on the other Mac until the day you choose, then sits in the corner of the screen to be opened.",
            placeholder: "Happy Christmas! ♥", required: true, date: defaultOpening()) { text, date in
            TwinkleLink.shared.sendPresent(text: text, opens: date ?? defaultOpening())
        }
    }

    /// Christmas Day if it's still to come this year, otherwise tomorrow.
    static func defaultOpening() -> Date {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let year = cal.component(.year, from: today)
        if let christmas = cal.date(from: DateComponents(year: year, month: 12, day: 25)), christmas > today {
            return christmas
        }
        return cal.date(byAdding: .day, value: 1, to: today) ?? today
    }

    private static func ask(title: String, info: String, placeholder: String, required: Bool, date: Date? = nil,
                            send: @escaping (String, Date?) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = info
        alert.addButton(withTitle: "Send")
        alert.addButton(withTitle: "Cancel")

        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = placeholder
        field.translatesAutoresizingMaskIntoConstraints = date == nil
        if date != nil { field.widthAnchor.constraint(equalToConstant: 300).isActive = true }
        field.lineBreakMode = .byTruncatingTail
        var picker: NSDatePicker?
        if let date {
            let p = NSDatePicker()
            p.datePickerStyle = .textFieldAndStepper
            p.datePickerElements = .yearMonthDay
            p.dateValue = date
            p.minDate = Calendar.current.startOfDay(for: Date())
            let label = NSTextField(labelWithString: "Opens on")
            let row = NSStackView(views: [label, p])
            row.orientation = .horizontal
            let stack = NSStackView(views: [field, row])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 10
            stack.frame = CGRect(x: 0, y: 0, width: 300, height: 62)
            alert.accessoryView = stack
            picker = p
        } else {
            alert.accessoryView = field
        }
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if required && text.isEmpty { return }
        var opens = picker.map { Calendar.current.startOfDay(for: $0.dateValue) }
        if let o = opens, o < Calendar.current.startOfDay(for: Date()) { opens = Calendar.current.startOfDay(for: Date()) }
        send(text, opens)
    }
}
