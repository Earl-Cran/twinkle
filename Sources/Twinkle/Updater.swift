import AppKit
import Combine

/// Keeps Twinkle up to date from the public downloads repo named in Info.plist
/// (`TwinkleUpdateRepo`, Earl-Cran/twinkle-releases): its latest.json for normal versions and its
/// GitHub pre-releases for test versions. When there's a new version it shows what's new and, on "Update Now",
/// downloads the new app, swaps it in and relaunches.
@MainActor
final class Updater: NSObject, ObservableObject {
    static let shared = Updater()

    /// A version on offer, with its release notes.
    struct Offer {
        let version: String
        let url: URL
        let notes: [String]
    }

    @Published private(set) var status = ""
    @Published private(set) var busy = false
    /// A newer version that hasn't been installed yet.
    @Published private(set) var pending: Offer?

    private var timer: Timer?
    private let defaults = UserDefaults.standard

    private enum Key {
        static let lastRunVersion = "lastRunVersion"
        static let notesShownFor = "whatsNewShownFor"
        static let promptedVersion = "updatePromptedVersion"
        static let promptedAt = "updatePromptedAt"
    }

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private var repo: String? {
        let r = Bundle.main.object(forInfoDictionaryKey: "TwinkleUpdateRepo") as? String
        return (r?.isEmpty ?? true) ? nil : r
    }

    func start() {
        guard timer == nil else { return }
        showNotesIfJustUpdated()
        timer = Timer.scheduledTimer(timeInterval: 6 * 3600, target: self, selector: #selector(scheduledCheck),
                                     userInfo: nil, repeats: true)
        timer?.tolerance = 600
        // Give the app a moment to settle after launch.
        Timer.scheduledTimer(timeInterval: 20, target: self, selector: #selector(scheduledCheck),
                             userInfo: nil, repeats: false)
    }

    @objc private func scheduledCheck() {
        guard AppSettings.shared.prefs.autoUpdate else { return }
        Task { await self.check(userInitiated: false) }
    }

    /// `report` shows a pop-up even when there's nothing new (for the menu's "Check for Updates…").
    func checkNow(report: Bool = false) {
        Task { await self.check(userInitiated: true, report: report) }
    }

    private func check(userInitiated: Bool, report: Bool = false) async {
        guard !busy else { return }
        guard let repo else {
            if userInitiated { status = "Updates aren't set up for this copy." }
            if report { tell(.offline) }
            return
        }
        busy = true
        defer { busy = false }
        if userInitiated { status = "Checking…" }

        do {
            let wantsTests = AppSettings.shared.prefs.betaUpdates
            let stable = try await Self.latestVersion(repo: repo)
            var best = stable
            if wantsTests {
                // The newest of the normal version and any test versions.
                let tests = try await Self.testVersions(repo: repo)
                for test in tests where best == nil || Self.isVersion(test.version, newerThan: best!.version) {
                    best = test
                }
            }
            // Switching test versions off steps back to the latest normal version.
            let onTestBuild = currentVersion.split(separator: ".").count > 3
            if !wantsTests, onTestBuild, let stable, stable.version != currentVersion {
                status = "Going back to Twinkle \(stable.version)…"
                defaults.set(stable.version, forKey: Key.notesShownFor)
                try await install(from: stable.url)
                return
            }
            guard let found = best, Self.isVersion(found.version, newerThan: currentVersion) else {
                pending = nil
                status = "Twinkle \(currentVersion) is up to date."
                if report { tell(.upToDate) }
                return
            }
            pending = found
            status = "Twinkle \(found.version) is ready to install."
            // Checks run a few times a day; after "Later", wait a day before asking again.
            let askedRecently = defaults.string(forKey: Key.promptedVersion) == found.version
                && Date().timeIntervalSince1970 - defaults.double(forKey: Key.promptedAt) < 20 * 3600
            if userInitiated || !askedRecently {
                offer(found)
            }
        } catch {
            status = userInitiated ? "Couldn't check for updates. Check your internet connection." : ""
            if report { tell(.offline) }
        }
    }

    private func tell(_ kind: WhatsNewModel.Kind) {
        WhatsNewWindow.shared.show(WhatsNewModel(kind: kind, version: currentVersion, notes: []))
    }

    // MARK: What's new

    /// Shows the pop-up for a version waiting to be installed.
    func offer(_ found: Offer? = nil) {
        guard let found = found ?? pending else { return }
        defaults.set(found.version, forKey: Key.promptedVersion)
        defaults.set(Date().timeIntervalSince1970, forKey: Key.promptedAt)
        let model = WhatsNewModel(kind: .available, version: found.version, notes: found.notes)
        model.onUpdate = { [weak self, weak model] in
            guard let self, let model else { return }
            model.installing = true
            model.problem = nil
            self.status = "Downloading Twinkle \(found.version)…"
            // It has just been read, so don't show it again after the restart.
            self.defaults.set(found.version, forKey: Key.notesShownFor)
            Task {
                do {
                    try await self.install(from: found.url)
                } catch {
                    model.installing = false
                    model.problem = "The update didn't download. Check your internet connection and try again."
                    self.status = ""
                }
            }
        }
        WhatsNewWindow.shared.show(model)
    }

    /// After an update that happened without the pop-up (an older Twinkle updated itself),
    /// show what's new once the new version starts.
    private func showNotesIfJustUpdated() {
        let last = defaults.string(forKey: Key.lastRunVersion)
        defaults.set(currentVersion, forKey: Key.lastRunVersion)
        guard defaults.bool(forKey: "hasLaunchedBefore"), last != currentVersion else { return }
        if let last, !Self.isVersion(currentVersion, newerThan: last) { return }
        guard defaults.string(forKey: Key.notesShownFor) != currentVersion else { return }
        let notes = ReleaseNotes.bundled()
        guard !notes.isEmpty else { return }
        defaults.set(currentVersion, forKey: Key.notesShownFor)
        Timer.scheduledTimer(timeInterval: 3, target: self, selector: #selector(showInstalledNotes),
                             userInfo: nil, repeats: false)
    }

    @objc private func showInstalledNotes() {
        WhatsNewWindow.shared.show(WhatsNewModel(kind: .installed, version: currentVersion,
                                                 notes: ReleaseNotes.bundled()))
    }

    // MARK: Installing

    private func install(from url: URL) async throws {
        let (download, _) = try await URLSession.shared.download(from: url)
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("TwinkleUpdate-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let zip = work.appendingPathComponent("Twinkle.zip")
        try fm.moveItem(at: download, to: zip)

        try Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
        let newApp = work.appendingPathComponent("Twinkle.app")
        guard fm.fileExists(atPath: newApp.appendingPathComponent("Contents/MacOS/Twinkle").path) else {
            throw URLError(.cannotDecodeContentData)
        }
        // Refuse anything whose code signature is broken.
        try Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", newApp.path])

        let current = Bundle.main.bundleURL
        _ = try fm.replaceItemAt(current, withItemAt: newApp)
        status = "Restarting with the new version…"
        relaunch(current)
    }

    private func relaunch(_ app: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", app.path]
        try? p.run()
        NSApp.terminate(nil)
    }

    private static func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 { throw CocoaError(.fileWriteUnknown) }
    }

    // MARK: GitHub

    struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
        }
        let tag_name: String
        let assets: [Asset]
        let prerelease: Bool?
        let body: String?
    }

    /// `latest.json` at the top of the repo:
    /// {"version": "1.2.0", "url": "https://…/Twinkle-1.2.0.zip", "notes": ["…", "…"]}.
    struct Manifest: Decodable {
        let version: String
        let url: String
        let notes: [String]?
    }

    private static func clean(_ tag: String) -> String {
        tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
    }

    /// The newest version on offer, from the repo's latest.json, or failing that its latest GitHub release.
    private static func latestVersion(repo: String) async throws -> Offer? {
        if let manifestURL = URL(string: "https://raw.githubusercontent.com/\(repo)/main/latest.json") {
            var request = URLRequest(url: manifestURL)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("Twinkle", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode == 200,
               let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
               let url = URL(string: manifest.url) {
                return Offer(version: clean(manifest.version), url: url, notes: manifest.notes ?? [])
            }
        }
        guard let release = try await latestRelease(repo: repo),
              let asset = release.assets.first(where: { $0.name.lowercased().hasSuffix(".zip") }),
              let url = URL(string: asset.browser_download_url)
        else { return nil }
        return Offer(version: clean(release.tag_name), url: url, notes: ReleaseNotes.parse(release.body ?? ""))
    }

    /// Test versions: GitHub pre-releases built from the beta branch, e.g. 1.2.1.57.
    private static func testVersions(repo: String) async throws -> [Offer] {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=100") else { return [] }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Twinkle", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, _) = try await URLSession.shared.data(for: request)
        let releases = (try? JSONDecoder().decode([Release].self, from: data)) ?? []
        return releases.compactMap { r in
            guard r.prerelease == true,
                  let asset = r.assets.first(where: { $0.name.lowercased().hasSuffix(".zip") }),
                  let zip = URL(string: asset.browser_download_url)
            else { return nil }
            return Offer(version: clean(r.tag_name), url: zip, notes: ReleaseNotes.parse(r.body ?? ""))
        }
    }

    private static func latestRelease(repo: String) async throws -> Release? {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("Twinkle", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode == 404 { return nil }   // no releases yet
        return try JSONDecoder().decode(Release.self, from: data)
    }

    static func isVersion(_ a: String, newerThan b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}
