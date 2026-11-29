import AppKit
import Combine

/// Keeps Twinkle up to date from the GitHub releases of the repo named in Info.plist
/// (`TwinkleUpdateRepo`). It downloads the new app, swaps it in and relaunches.
@MainActor
final class Updater: NSObject, ObservableObject {
    static let shared = Updater()

    @Published private(set) var status = ""
    @Published private(set) var busy = false

    private var timer: Timer?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private var repo: String? {
        let r = Bundle.main.object(forInfoDictionaryKey: "TwinkleUpdateRepo") as? String
        return (r?.isEmpty ?? true) ? nil : r
    }

    func start() {
        guard timer == nil else { return }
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

    func checkNow() {
        Task { await self.check(userInitiated: true) }
    }

    private func check(userInitiated: Bool) async {
        guard !busy else { return }
        guard let repo else {
            if userInitiated { status = "Updates aren't set up for this copy." }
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
                for test in tests where best == nil || Self.isVersion(test.0, newerThan: best!.0) {
                    best = test
                }
            }
            // Switching test versions off steps back to the latest normal version.
            let onTestBuild = currentVersion.split(separator: ".").count > 3
            if !wantsTests, onTestBuild, let stable, stable.0 != currentVersion {
                status = "Going back to Twinkle \(stable.0)…"
                try await install(from: stable.1)
                return
            }
            guard let found = best, Self.isVersion(found.0, newerThan: currentVersion) else {
                status = "Twinkle \(currentVersion) is up to date."
                return
            }
            let (latest, url) = found
            status = "Downloading Twinkle \(latest)…"
            try await install(from: url)
        } catch {
            status = userInitiated ? "Couldn't check for updates. Check your internet connection." : ""
        }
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
    }

    /// `latest.json` at the top of the repo: {"version": "1.2.0", "url": "https://…/Twinkle-1.2.0.zip"}.
    struct Manifest: Decodable {
        let version: String
        let url: String
    }

    /// The newest version on offer, from the repo's latest.json, or failing that its latest GitHub release.
    private static func latestVersion(repo: String) async throws -> (String, URL)? {
        if let manifestURL = URL(string: "https://raw.githubusercontent.com/\(repo)/main/latest.json") {
            var request = URLRequest(url: manifestURL)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("Twinkle", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode == 200,
               let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
               let url = URL(string: manifest.url) {
                return (manifest.version.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")), url)
            }
        }
        guard let release = try await latestRelease(repo: repo),
              let asset = release.assets.first(where: { $0.name.lowercased().hasSuffix(".zip") }),
              let url = URL(string: asset.browser_download_url)
        else { return nil }
        return (release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")), url)
    }

    /// Test versions: GitHub pre-releases built from the beta branch, e.g. 1.2.1.57.
    private static func testVersions(repo: String) async throws -> [(String, URL)] {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=20") else { return [] }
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
            return (r.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")), zip)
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
