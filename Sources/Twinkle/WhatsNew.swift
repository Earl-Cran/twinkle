import AppKit
import SwiftUI

/// Release notes: short sentences, one per change. They come from WHATSNEW.md, which is bundled
/// into the app and copied into latest.json when a version is published.
enum ReleaseNotes {
    /// The notes for the version that's running.
    static func bundled() -> [String] {
        guard let url = Bundle.main.url(forResource: "WhatsNew", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return [] }
        return parse(text)
    }

    /// Bullet lines ("- …") if there are any, otherwise every line that isn't a heading.
    static func parse(_ text: String) -> [String] {
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        let bullets = lines
            .filter { $0.hasPrefix("- ") || $0.hasPrefix("* ") }
            .map { String($0.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
        return Array((bullets.isEmpty ? lines : bullets).prefix(10))
    }
}

/// What the pop-up shows: a new version waiting to be installed, or one that just was.
@MainActor
final class WhatsNewModel: ObservableObject {
    enum Kind { case available, installed, upToDate, offline, current }

    let kind: Kind
    let version: String
    let notes: [String]
    @Published var installing = false
    @Published var problem: String?

    var onUpdate: (() -> Void)?
    var onClose: (() -> Void)?

    init(kind: Kind, version: String, notes: [String]) {
        self.kind = kind
        self.version = version
        self.notes = notes
    }

    var isTest: Bool { version.split(separator: ".").count > 3 }

    var title: String {
        switch kind {
        case .available: return isTest ? "A new test version is ready" : "A new version of Twinkle is ready"
        case .installed: return "Twinkle has been updated"
        case .upToDate: return "You're up to date"
        case .current: return isTest ? "What's new in this test version" : "What's new in Twinkle \(version)"
        case .offline: return "Couldn't check for updates"
        }
    }

    var subtitle: String {
        let name = isTest ? "test version \(version)" : "Twinkle \(version)"
        switch kind {
        case .available: return "Update to \(name). It only takes a moment."
        case .installed: return "You're now on \(name)."
        case .upToDate: return "You have \(name), the newest version."
        case .current: return "You're on \(name)."
        case .offline: return "Check your internet connection and try again."
        }
    }
}

struct WhatsNewView: View {
    @ObservedObject var model: WhatsNewModel

    private let berry = Color(red: 0.86, green: 0.12, blue: 0.38)

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.title)
                        .font(.title2.weight(.semibold))
                    Text(model.subtitle)
                        .foregroundStyle(.secondary)
                }
            }

            if !model.notes.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("What's new")
                        .font(.headline)
                    ForEach(Array(model.notes.enumerated()), id: \.offset) { _, note in
                        HStack(alignment: .firstTextBaseline, spacing: 9) {
                            Image(systemName: "sparkle")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(berry)
                            Text(Self.styled(note))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
            }

            if let problem = model.problem {
                Text(problem)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            HStack(spacing: 10) {
                if model.installing {
                    ProgressView().controlSize(.small)
                    Text("Updating…").foregroundStyle(.secondary)
                }
                Spacer()
                if model.kind == .available {
                    Button("Later") { model.onClose?() }
                        .glassButton()
                        .keyboardShortcut(.cancelAction)
                        .disabled(model.installing)
                    Button("Update Now") { model.onUpdate?() }
                        .glassButton(prominent: true)
                        .keyboardShortcut(.defaultAction)
                        .tint(berry)
                        .disabled(model.installing)
                } else {
                    Button(model.kind == .installed ? "Lovely" : "OK") { model.onClose?() }
                        .glassButton(prominent: true)
                        .keyboardShortcut(.defaultAction)
                        .tint(berry)
                }
            }
        }
        .padding(24)
        .frame(width: 440)
    }

    /// Lets the notes use **bold** and *italics*.
    private static func styled(_ note: String) -> AttributedString {
        (try? AttributedString(markdown: note)) ?? AttributedString(note)
    }
}

/// The pop-up window itself. Only one at a time.
@MainActor
final class WhatsNewWindow {
    static let shared = WhatsNewWindow()

    private var window: NSWindow?
    private(set) var model: WhatsNewModel?

    func show(_ model: WhatsNewModel) {
        close()
        let host = NSHostingController(rootView: WhatsNewView(model: model))
        host.sizingOptions = .preferredContentSize
        let w = NSWindow(contentViewController: host)
        w.title = "What's New in Twinkle"
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.center()
        model.onClose = { [weak self] in self?.close() }
        self.model = model
        window = w
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
        window = nil
        model = nil
    }
}
