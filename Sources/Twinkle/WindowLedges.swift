import AppKit
import CoreGraphics

/// The top edge of an on-screen window, where snow can settle.
struct WindowLedge {
    let id: CGWindowID
    /// Window frame in Cocoa global coordinates (origin bottom-left of the main display).
    let frame: CGRect
    /// Global x ranges along the top edge that aren't hidden behind a window in front.
    let visible: [ClosedRange<CGFloat>]
}

enum WindowLedges {
    /// Keep snow off the rounded window corners.
    static let inset: CGFloat = 14
    /// The Dock's drift is listed among the windows under this made-up number.
    static let dockID = CGWindowID.max - 1

    /// Ordinary app windows on screen, front to back, with their visible top edges.
    /// Window positions are readable without Screen Recording permission (titles aren't, but we don't need them).
    @MainActor
    static func current(maxDepth: CGFloat) -> [WindowLedge] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0

        var windows: [(id: CGWindowID, frame: CGRect)] = []
        for w in info {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let number = w[kCGWindowNumber as String] as? Int,
                  let boundsDict = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else { continue }
            if let alpha = w[kCGWindowAlpha as String] as? Double, alpha < 0.1 { continue }
            guard r.width >= 120, r.height >= 60 else { continue }
            // Window Server uses a top-left origin.
            let cocoa = CGRect(x: r.minX, y: mainHeight - r.maxY, width: r.width, height: r.height)
            windows.append((CGWindowID(number), cocoa))
        }

        var ledges: [WindowLedge] = []
        for (i, w) in windows.enumerated() {
            let top = w.frame.maxY
            var ranges: [ClosedRange<CGFloat>] = [(w.frame.minX + inset)...(w.frame.maxX - inset)]
            // Anything in front that covers the strip just above this edge hides the snow there.
            for j in 0..<i {
                let g = windows[j].frame
                guard g.minY <= top + maxDepth, g.maxY >= top else { continue }
                ranges = subtract(ranges, g.minX...g.maxX)
                if ranges.isEmpty { break }
            }
            ranges = ranges.filter { $0.upperBound - $0.lowerBound > 4 }
            // Fully covered windows are still listed, so their snow survives (hidden) until they come forward.
            ledges.append(WindowLedge(id: w.id, frame: w.frame, visible: ranges))
        }
        return ledges
    }

    /// Current frames (Cocoa global coordinates) of specific windows. Cheap enough to call every frame
    /// for the handful of windows that have snow on them, so drifts can follow a window being dragged.
    @MainActor
    static func frames(for ids: [CGWindowID]) -> [CGWindowID: CGRect] {
        guard !ids.isEmpty else { return [:] }
        var values: [UnsafeRawPointer?] = ids.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        let array: CFArray? = values.withUnsafeMutableBufferPointer { buf in
            CFArrayCreate(kCFAllocatorDefault, buf.baseAddress, buf.count, nil)
        }
        guard let array,
              let info = CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]]
        else { return [:] }
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        var out: [CGWindowID: CGRect] = [:]
        for w in info {
            guard let number = w[kCGWindowNumber as String] as? Int,
                  let boundsDict = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else { continue }
            if let onScreen = w[kCGWindowIsOnscreen as String] as? Bool, !onScreen { continue }
            out[CGWindowID(number)] = CGRect(x: r.minX, y: mainHeight - r.maxY, width: r.width, height: r.height)
        }
        return out
    }

    static func subtract(_ ranges: [ClosedRange<CGFloat>], _ cut: ClosedRange<CGFloat>) -> [ClosedRange<CGFloat>] {
        var out: [ClosedRange<CGFloat>] = []
        for r in ranges {
            if cut.upperBound <= r.lowerBound || cut.lowerBound >= r.upperBound {
                out.append(r)
                continue
            }
            if cut.lowerBound > r.lowerBound { out.append(r.lowerBound...cut.lowerBound) }
            if cut.upperBound < r.upperBound { out.append(cut.upperBound...r.upperBound) }
        }
        return out
    }
}
