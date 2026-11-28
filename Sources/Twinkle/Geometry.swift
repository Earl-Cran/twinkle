import CoreGraphics
import Foundation

// Small vector helpers used by the strand and snow maths.

func + (a: CGPoint, b: CGVector) -> CGPoint { CGPoint(x: a.x + b.dx, y: a.y + b.dy) }
func - (a: CGPoint, b: CGVector) -> CGPoint { CGPoint(x: a.x - b.dx, y: a.y - b.dy) }
func - (a: CGPoint, b: CGPoint) -> CGVector { CGVector(dx: a.x - b.x, dy: a.y - b.y) }
func + (a: CGVector, b: CGVector) -> CGVector { CGVector(dx: a.dx + b.dx, dy: a.dy + b.dy) }
func - (a: CGVector, b: CGVector) -> CGVector { CGVector(dx: a.dx - b.dx, dy: a.dy - b.dy) }
func * (v: CGVector, s: CGFloat) -> CGVector { CGVector(dx: v.dx * s, dy: v.dy * s) }

extension CGVector {
    var length: CGFloat { (dx * dx + dy * dy).squareRoot() }

    var normalized: CGVector {
        let l = length
        return l > 0.000_001 ? CGVector(dx: dx / l, dy: dy / l) : .zero
    }

    func dot(_ o: CGVector) -> CGFloat { dx * o.dx + dy * o.dy }
}

/// Deterministic pseudo-random number in 0..<1 from two integers.
/// Used so bulbs keep the same "personality" every time the strand is rebuilt.
func hash01(_ a: Int, _ b: Int) -> Double {
    var h = (UInt64(bitPattern: Int64(a)) &* 0x9E37_79B9_7F4A_7C15) ^ (UInt64(bitPattern: Int64(b)) &* 0xBF58_476D_1CE4_E5B9)
    h ^= h >> 31
    h = h &* 0x94D0_49BB_1331_11EB
    h ^= h >> 29
    return Double(h % 1_000_000) / 1_000_000
}
