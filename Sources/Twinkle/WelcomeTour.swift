import AppKit
import SwiftUI

/// A few cards shown the first time Twinkle runs, saying where everything is.
/// (Also reachable from Settings › General.)
@MainActor
final class WelcomeTour {
    static let shared = WelcomeTour()

    private var window: NSWindow?
    private let model = WelcomeModel()

    func show() {
        model.page = 0
        if window == nil {
            let host = NSHostingController(rootView: WelcomeView(model: model))
            host.sizingOptions = .preferredContentSize
            let w = NSWindow(contentViewController: host)
            w.title = "Welcome to Twinkle"
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.level = .floating
            model.onClose = { [weak self] in self?.close() }
            model.onSettings = { [weak self] in
                self?.close()
                NotificationCenter.default.post(name: .twinkleOpenSettings, object: nil)
            }
            window = w
        }
        window?.center()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
    }
}

extension Notification.Name {
    static let twinkleOpenSettings = Notification.Name("TwinkleOpenSettings")
}

/// Which card is showing. (An ObservableObject rather than @State; see the note in SettingsView.)
@MainActor
final class WelcomeModel: ObservableObject {
    @Published var page = 0
    var onClose: (() -> Void)?
    var onSettings: (() -> Void)?
}

private struct WelcomeCard {
    let symbol: String
    let tint: Color
    let title: String
    let text: String
}

struct WelcomeView: View {
    @ObservedObject var model: WelcomeModel

    private let berry = Color(red: 0.86, green: 0.12, blue: 0.38)

    private let cards: [WelcomeCard] = [
        WelcomeCard(symbol: "sparkles", tint: Color(red: 0.98, green: 0.66, blue: 0.10),
                    title: "Welcome to Twinkle",
                    text: "Festive lights now hang from the top of your screen, and snow falls over your windows. Twinkle lives in the menu bar: look for its icon near the top-right corner."),
        WelcomeCard(symbol: "menubar.arrow.up.rectangle", tint: Color(red: 0.25, green: 0.62, blue: 0.98),
                    title: "Everything's in the menu",
                    text: "Click Twinkle's icon to switch the lights and snow on or off, change the theme, colours and bulbs, or pause it for a while. You can push the lights aside with the pointer, too."),
        WelcomeCard(symbol: "heart.fill", tint: Color(red: 0.93, green: 0.22, blue: 0.45),
                    title: "Send a Twinkle",
                    text: "Pair with someone else's Mac and send them a shower of hearts with your name, whenever you like. You'll see when it's been seen, and they can twinkle straight back."),
        WelcomeCard(symbol: "gift.fill", tint: Color(red: 1.0, green: 0.55, blue: 0.15),
                    title: "Special days",
                    text: "Add birthdays and anniversaries, and on the day balloons and confetti greet you. The dates stay on this Mac and are never sent anywhere."),
        WelcomeCard(symbol: "slider.horizontal.3", tint: Color(white: 0.55),
                    title: "Make it yours",
                    text: "Settings has everything else: snow that settles on windows and the Dock, real weather, a schedule, sounds, and Shortcuts actions."),
    ]

    var body: some View {
        let card = cards[min(model.page, cards.count - 1)]
        let last = model.page >= cards.count - 1
        VStack(spacing: 22) {
            Image(systemName: card.symbol)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 76, height: 76)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(card.tint.gradient))
                .padding(.top, 8)

            VStack(spacing: 10) {
                Text(card.title)
                    .font(.title2.weight(.semibold))
                Text(card.text)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minHeight: 130, alignment: .top)

            HStack(spacing: 7) {
                ForEach(0..<cards.count, id: \.self) { i in
                    Circle()
                        .fill(i == model.page ? berry : Color.secondary.opacity(0.3))
                        .frame(width: 7, height: 7)
                }
            }

            HStack {
                if model.page > 0 {
                    Button("Back") { model.page -= 1 }
                        .glassButton()
                } else {
                    Button("Skip") { model.onClose?() }
                        .glassButton()
                }
                Spacer()
                if last {
                    Button("Open Settings") { model.onSettings?() }
                        .glassButton()
                    Button("Done") { model.onClose?() }
                        .glassButton(prominent: true)
                        .tint(berry)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Next") { model.page += 1 }
                        .glassButton(prominent: true)
                        .tint(berry)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(28)
        .frame(width: 440)
    }
}
