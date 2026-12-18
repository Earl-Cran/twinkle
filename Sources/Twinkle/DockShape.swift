import AppKit
import QuartzCore

/// Where the Dock is, so snow can settle along its top. Worked out without the Accessibility
/// permission: the Dock's height comes from the screen's usable area, and its width from the
/// Dock's own settings (icon size, pinned apps and folders) and the apps that are running.
@MainActor
enum DockShape {
    private static var cached: (frame: CGRect?, at: CFTimeInterval)?

    /// The Dock's resting frame in Cocoa global coordinates, when it's along the bottom and showing.
    static func current() -> CGRect? {
        let now = CACurrentMediaTime()
        if let cached, now - cached.at < 2 { return cached.frame }
        let frame = measure()
        cached = (frame, now)
        return frame
    }

    /// Forget the cached frame, so the next look measures again (an app has just opened or quit).
    static func forget() { cached = nil }

    private static func pref(_ key: String) -> Any? {
        CFPreferencesCopyAppValue(key as CFString, "com.apple.dock" as CFString)
    }

    private static func measure() -> CGRect? {
        if let orientation = pref("orientation") as? String, orientation != "bottom" { return nil }
        if (pref("autohide") as? Bool) == true { return nil }
        // The screen whose usable area stops short of the bottom edge is the one with the Dock.
        guard let screen = NSScreen.screens.first(where: { $0.visibleFrame.minY - $0.frame.minY > 20 }) else { return nil }
        let strip = screen.visibleFrame.minY - screen.frame.minY

        let width = windowWidth(on: screen) ?? estimatedWidth(strip: strip, screen: screen)
        guard width > 60 else { return nil }
        // The drift's base tucks just under the Dock's top edge, which sits in front of it.
        let top = screen.visibleFrame.minY - 3
        return CGRect(x: screen.frame.midX - width / 2, y: screen.frame.minY, width: width, height: top - screen.frame.minY)
    }

    /// If the Dock has a window of its own exactly its size along the bottom, use that.
    private static func windowWidth(on screen: NSScreen) -> CGFloat? {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]],
              let primary = NSScreen.screens.first
        else { return nil }
        for w in info {
            guard (w[kCGWindowOwnerName as String] as? String) == "Dock",
                  (w[kCGWindowLayer as String] as? Int) == Int(CGWindowLevelForKey(.dockWindow)),
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: dict as CFDictionary)
            else { continue }
            let cocoa = CGRect(x: r.minX, y: primary.frame.maxY - r.maxY, width: r.width, height: r.height)
            // A full-width window tells us nothing; one hugging the bottom and narrower than the screen does.
            if cocoa.width < screen.frame.width * 0.97, cocoa.width > 100,
               abs(cocoa.minY - screen.frame.minY) < 3, cocoa.height < 200,
               screen.frame.contains(CGPoint(x: cocoa.midX, y: cocoa.midY)) {
                return cocoa.width
            }
        }
        return nil
    }

    /// Icons × icon size, plus the dividers and ends. Measured on real Docks of 7 to 21 icons at
    /// sizes 36 to 80: width ≈ icon size × (icons + 1.26), to within about 15 points, and a full
    /// Dock stops about 35 points short of each side of the screen (macOS shrinks the icons to fit).
    private static func estimatedWidth(strip: CGFloat, screen: NSScreen) -> CGFloat {
        var tile = (pref("tilesize") as? NSNumber).map { CGFloat($0.doubleValue) } ?? 48   // macOS's default
        tile = max(16, min(128, tile))

        func bundleIDs(_ key: String) -> [String] {
            (pref(key) as? [[String: Any]] ?? []).compactMap {
                ($0["tile-data"] as? [String: Any])?["bundle-identifier"] as? String
            }
        }
        let pinnedItems = (pref("persistent-apps") as? [Any])?.count ?? 0
        let pinned = Set(bundleIDs("persistent-apps"))
        let folders = (pref("persistent-others") as? [Any])?.count ?? 0
        let showRecents = (pref("show-recents") as? Bool) ?? true

        var extra = Set(NSWorkspace.shared.runningApplications.compactMap { app -> String? in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier,
                  id != "com.apple.finder", !pinned.contains(id) else { return nil }
            return id
        })
        if showRecents {
            for id in bundleIDs("recent-apps").prefix(3) where !pinned.contains(id) { extra.insert(id) }
        }

        let icons = CGFloat(1 + pinnedItems + extra.count + folders + 1)   // Finder … Trash
        let recentsDivider: CGFloat = extra.isEmpty ? 0 : 0.3
        let width = tile * (icons + 1.26 + recentsDivider)
        // Kept a touch short so the snow never hangs past the ends.
        return min(width - 10, screen.frame.width - 76)
    }
}
