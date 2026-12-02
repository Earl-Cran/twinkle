import AppKit
func pref(_ k: String) -> Any? { CFPreferencesCopyAppValue(k as CFString, "com.apple.dock" as CFString) }
let screen = NSScreen.screens.first(where: { $0.visibleFrame.minY - $0.frame.minY > 20 })!
let strip = screen.visibleFrame.minY - screen.frame.minY
var tile = (pref("tilesize") as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
if tile < 16 { tile = max(16, strip - 14) }
func ids(_ k: String) -> [String] { (pref(k) as? [[String: Any]] ?? []).compactMap { ($0["tile-data"] as? [String: Any])?["bundle-identifier"] as? String } }
let pinnedItems = (pref("persistent-apps") as? [Any])?.count ?? 0
let pinned = Set(ids("persistent-apps"))
let folders = (pref("persistent-others") as? [Any])?.count ?? 0
var extra = Set(NSWorkspace.shared.runningApplications.compactMap { app -> String? in
    guard app.activationPolicy == .regular, let id = app.bundleIdentifier, id != "com.apple.finder", !pinned.contains(id) else { return nil }
    return id })
for id in ids("recent-apps").prefix(3) where !pinned.contains(id) { extra.insert(id) }
let icons = CGFloat(1 + pinnedItems + extra.count + folders + 1)
let dividers = CGFloat(1 + (extra.isEmpty ? 0 : 1))
let full = icons * tile + dividers * tile * 0.3 + tile * 0.3
print("screen \(screen.frame.width)x\(screen.frame.height) strip \(strip) tile \(tile) pinned \(pinnedItems) extra \(extra.sorted()) folders \(folders)")
print("estimate before trimming \(full) pt, after trimming \(min(full - tile * 0.6, screen.frame.width - 76)) pt")
print("\(screen.frame.width) \(strip)")
