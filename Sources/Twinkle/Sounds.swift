import AppKit
import QuartzCore

/// Soft sounds, all made in code: a bell chime when a twinkle arrives, a ping when one is seen,
/// a party pop for special days, sleigh bells on Christmas morning, and pops and crackles in the
/// New Year show. Off unless switched on, and always silent while paused or on a video call.
@MainActor
enum Sounds {
    enum Kind: CaseIterable {
        case chime, seen, party, sleighBells, pop, crackle
    }

    /// Several copies of each, so sounds can overlap (fireworks especially).
    private static var pools: [Kind: [NSSound]] = [:]
    private static var next: [Kind: Int] = [:]
    private static var lastPlayed: [Kind: CFTimeInterval] = [:]

    static func play(_ kind: Kind, force: Bool = false) {
        let settings = AppSettings.shared
        guard force || settings.prefs.sounds else { return }
        guard !settings.isPaused, !Conditions.shared.cameraOn else { return }
        // Don't stack up the same sound too tightly.
        let now = CACurrentMediaTime()
        let gap: CFTimeInterval = kind == .pop || kind == .crackle ? 0.12 : 0.5
        if let last = lastPlayed[kind], now - last < gap { return }
        lastPlayed[kind] = now

        if pools[kind] == nil { pools[kind] = make(kind) }
        guard let pool = pools[kind], !pool.isEmpty else { return }
        let i = (next[kind] ?? Int.random(in: 0..<pool.count)) % pool.count
        next[kind] = i + 1
        let sound = pool[i]
        if sound.isPlaying { sound.stop() }
        sound.play()
    }

    // MARK: - Making the sounds

    private static let rate = 44_100.0

    private static func make(_ kind: Kind) -> [NSSound] {
        switch kind {
        case .chime:
            // A rising three-note bell, like a little music box.
            return copies(3, volume: 0.5) { mix([
                (bell(1318.5, length: 1.4), 0.0),
                (bell(1661.2, length: 1.3), 0.11),
                (bell(1975.5, length: 1.6), 0.22),
            ]) }
        case .seen:
            return copies(2, volume: 0.35) { mix([(bell(2093.0, length: 0.9), 0.0), (bell(2637.0, length: 1.1), 0.08)]) }
        case .party:
            return copies(2, volume: 0.5) { mix([
                (pop(cutoff: 0.25, length: 0.35), 0.0),
                (bell(1046.5, length: 1.0), 0.12),
                (bell(1318.5, length: 1.0), 0.2),
                (bell(1568.0, length: 1.2), 0.28),
                (bell(2093.0, length: 1.6), 0.36),
            ]) }
        case .sleighBells:
            return copies(1, volume: 0.45) { mix([(sleigh(length: 2.2), 0.0), (bell(1568.0, length: 1.6), 0.5), (bell(2093.0, length: 1.8), 0.7)]) }
        case .pop:
            // A few variations so a volley doesn't sound mechanical.
            return [0.05, 0.08, 0.12, 0.06, 0.1, 0.07].compactMap { cutoff in
                sound(pop(cutoff: cutoff, length: 0.9), volume: 0.55)
            }
        case .crackle:
            return (0..<4).compactMap { _ in sound(crackle(length: 1.4), volume: 0.4) }
        }
    }

    private static func copies(_ n: Int, volume: Float, _ samples: () -> [Float]) -> [NSSound] {
        let data = samples()
        return (0..<n).compactMap { _ in sound(data, volume: volume) }
    }

    /// A struck bell: a few partials, each fading at its own pace.
    private static func bell(_ freq: Double, length: Double) -> [Float] {
        let n = Int(length * rate)
        let partials: [(ratio: Double, amp: Double, decay: Double)] = [
            (1.0, 1.0, 3.2), (2.0, 0.45, 5.0), (3.01, 0.22, 7.5), (4.2, 0.12, 10.0), (5.43, 0.06, 13.0),
        ]
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / rate
            let attack = min(1, t / 0.003)
            var v = 0.0
            for p in partials {
                v += p.amp * exp(-t * p.decay) * sin(2 * .pi * freq * p.ratio * t)
            }
            out[i] = Float(v * attack * 0.32)
        }
        return out
    }

    /// A firework's thump: noise through a low-pass filter, falling away quickly.
    private static func pop(cutoff: Double, length: Double) -> [Float] {
        let n = Int(length * rate)
        var out = [Float](repeating: 0, count: n)
        var low = 0.0
        var lower = 0.0
        for i in 0..<n {
            let t = Double(i) / rate
            let noise = Double.random(in: -1...1)
            low += cutoff * (noise - low)
            lower += cutoff * 0.5 * (low - lower)
            let env = exp(-t * 7) * min(1, t / 0.002)
            let click = t < 0.004 ? noise * (1 - t / 0.004) * 0.4 : 0
            out[i] = Float((lower * 3.2 + click) * env)
        }
        return out
    }

    /// Glitter: scattered tiny clicks that thin out.
    private static func crackle(length: Double) -> [Float] {
        let n = Int(length * rate)
        var out = [Float](repeating: 0, count: n)
        var i = Int(0.05 * rate)
        while i < n {
            let t = Double(i) / rate
            let amp = 0.5 * exp(-t * 2.2) * Double.random(in: 0.4...1)
            let len = Int(Double.random(in: 0.0008...0.0025) * rate)
            for k in 0..<len where i + k < n {
                out[i + k] += Float(Double.random(in: -1...1) * amp * (1 - Double(k) / Double(len)))
            }
            i += Int(Double.random(in: 0.006...0.04) * rate * (1 + t))
        }
        return out
    }

    /// Sleigh bells: quick shimmery jingles, shaken in a rhythm.
    private static func sleigh(length: Double) -> [Float] {
        let n = Int(length * rate)
        var out = [Float](repeating: 0, count: n)
        var shake = 0.0
        while shake < length - 0.3 {
            for _ in 0..<5 {
                let start = Int((shake + Double.random(in: 0...0.05)) * rate)
                let f = Double.random(in: 3800...6200)
                let len = Int(0.25 * rate)
                for k in 0..<len where start + k < n {
                    let t = Double(k) / rate
                    out[start + k] += Float(sin(2 * .pi * f * t) * exp(-t * 22) * 0.12)
                }
            }
            shake += 0.27
        }
        return out
    }

    /// Lays sounds over each other, each starting after its delay in seconds.
    private static func mix(_ parts: [([Float], Double)]) -> [Float] {
        let length = parts.map { $0.0.count + Int($0.1 * rate) }.max() ?? 0
        var out = [Float](repeating: 0, count: length)
        for (samples, delay) in parts {
            let start = Int(delay * rate)
            for (i, v) in samples.enumerated() { out[start + i] += v }
        }
        return out
    }

    /// 16-bit mono WAV in memory, played through NSSound.
    private static func sound(_ samples: [Float], volume: Float) -> NSSound? {
        let peak = samples.map { abs($0) }.max() ?? 1
        let gain: Float = peak > 0.95 ? 0.95 / peak : 1
        var pcm = Data(capacity: samples.count * 2)
        for s in samples {
            var v = Int16(max(-1, min(1, s * gain)) * Float(Int16.max)).littleEndian
            withUnsafeBytes(of: &v) { pcm.append(contentsOf: $0) }
        }
        var wav = Data()
        func add<T>(_ value: T) { var v = value; withUnsafeBytes(of: &v) { wav.append(contentsOf: $0) } }
        wav.append(contentsOf: Array("RIFF".utf8))
        add(UInt32(36 + pcm.count).littleEndian)
        wav.append(contentsOf: Array("WAVEfmt ".utf8))
        add(UInt32(16).littleEndian)
        add(UInt16(1).littleEndian)                 // PCM
        add(UInt16(1).littleEndian)                 // mono
        add(UInt32(rate).littleEndian)
        add(UInt32(rate * 2).littleEndian)          // bytes per second
        add(UInt16(2).littleEndian)                 // block align
        add(UInt16(16).littleEndian)                // bits per sample
        wav.append(contentsOf: Array("data".utf8))
        add(UInt32(pcm.count).littleEndian)
        wav.append(pcm)
        let sound = NSSound(data: wav)
        sound?.volume = volume
        return sound
    }
}
