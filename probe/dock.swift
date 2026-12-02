import AppKit
import CoreGraphics

for s in NSScreen.screens {
    print("screen frame=\(s.frame) visible=\(s.visibleFrame)")
}
let opts: CGWindowListOption = [.optionAll]
if let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] {
    for w in list where (w[kCGWindowOwnerName as String] as? String) == "Dock" {
        let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
        print("Dock window layer=\(w[kCGWindowLayer as String] ?? "?") name=\(w[kCGWindowName as String] ?? "-") onscreen=\(w[kCGWindowIsOnscreen as String] ?? "-") alpha=\(w[kCGWindowAlpha as String] ?? "-") bounds=\(b)")
    }
}
for key in ["tilesize", "magnification", "largesize", "orientation", "autohide", "show-recents", "persistent-apps", "persistent-others", "recent-apps"] {
    let v = CFPreferencesCopyAppValue(key as CFString, "com.apple.dock" as CFString)
    if let arr = v as? [Any] { print("pref \(key): \(arr.count) items") } else { print("pref \(key): \(String(describing: v))") }
}
