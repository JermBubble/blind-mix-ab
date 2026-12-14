import Foundation

enum ComparisonMode: Int, CaseIterable {
    case a, b, both, split
    var title: String { ["A", "B", "Both", "Split"][rawValue] }
    var explanation: String {
        switch self {
        case .a, .b: return "Solo audition. Switching A/B keeps the same position and preserves each mix’s stereo image."
        case .both: return "Both mixes are layered at −6 dB each. Summing related mixes can reinforce or cancel frequencies."
        case .split: return "Both mixes at −6 dB each, balanced A left and B right. This changes the original stereo balance."
        }
    }
}

struct GainPlan {
    let sourceA: Double
    let sourceB: Double
    let common: Double
    let matchingAvailable: Bool
    static func make(aLUFS: Double?, bLUFS: Double?, aPeak: Double, bPeak: Double, match: Bool) -> GainPlan {
        let available = aLUFS?.isFinite == true && bLUFS?.isFinite == true
        var a = 1.0, b = 1.0
        if match, available, let la = aLUFS, let lb = bLUFS {
            let target = min(la, lb)
            a = pow(10, (target - la) / 20); b = pow(10, (target - lb) / 20)
        }
        let peak = max(aPeak * a, bPeak * b)
        let common = peak > 0 ? min(1, pow(10, -1 / 20.0) / peak) : 1
        return GainPlan(sourceA: a, sourceB: b, common: common, matchingAvailable: available)
    }
}

struct BlindRound {
    private(set) var hidden = false
    private(set) var swapped = false
    mutating func start(swap: Bool? = nil) { hidden = true; swapped = swap ?? Bool.random() }
    mutating func reveal() { hidden = false }
    mutating func reset() { hidden = false; swapped = false }
    func source(for label: Int) -> Int { swapped ? 1 - label : label }
    func visibleName(for label: Int, names: [String]) -> String { hidden ? "Mix \(label == 0 ? "A" : "B") · identity hidden" : names[source(for: label)] }
}

/// The same renderer is used by device playback and the offline tests.
/// Both sources are read at a single integer frame position at 48 kHz.
final class MixCore {
    private let lock = NSLock()
    private var tracks: [PreparedTrack] = []
    private var position: Int64 = 0
    private var running = false
    private var mode: ComparisonMode = .a
    private var match = true
    private var swapped = false
    private var spread = 0.25
    private var volume = 0.5
    private var offsetB: Int64 = 0
    private var loop: Range<Int64>?
    private var coefficients = [Double](repeating: 0, count: 4)
    private var target = [Double](repeating: 0, count: 4)
    private var rampRemaining = 0
    private let rampFrames = 480

    func setTracks(_ newTracks: [PreparedTrack]) {
        lock.lock()
        let old = tracks
        tracks = newTracks; position = 0; running = false; loop = nil; offsetB = 0
        coefficients = [0, 0, 0, 0]; updateTarget(); rampRemaining = rampFrames
        lock.unlock()
        withExtendedLifetime(old) {}
    }
    var ready: Bool { lock.lock(); defer { lock.unlock() }; return tracks.count == 2 }
    var framePosition: Int64 { lock.lock(); defer { lock.unlock() }; return position }
    var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }
    var durationFrames: Int64 { lock.lock(); defer { lock.unlock() }; return durationLocked() }
    var loopRange: Range<Int64>? { lock.lock(); defer { lock.unlock() }; return loop }
    var gains: GainPlan? { lock.lock(); defer { lock.unlock() }; return gainsLocked() }
    func setRunning(_ value: Bool) { lock.lock(); running = value && tracks.count == 2; lock.unlock() }
    func seek(_ frame: Int64) {
        lock.lock(); defer { lock.unlock() }
        position = max(0, min(frame, durationLocked()))
        if let loop = loop { position = max(loop.lowerBound, min(position, loop.upperBound - 1)) }
    }
    func configure(mode: ComparisonMode? = nil, match: Bool? = nil, swapped: Bool? = nil, spread: Double? = nil, volume: Double? = nil) {
        lock.lock(); defer { lock.unlock() }
        if let mode = mode { self.mode = mode }
        if let match = match { self.match = match }
        if let swapped = swapped { self.swapped = swapped }
        if let spread = spread { self.spread = max(0, min(1, spread)) }
        if let volume = volume { self.volume = max(0, min(1, volume)) }
        updateTarget(); rampRemaining = rampFrames
    }
    func setOffset(_ frames: Int64) { lock.lock(); offsetB = max(-1440000, min(1440000, frames)); position = min(position, durationLocked()); lock.unlock() }
    func setLoop(_ value: Range<Int64>?) {
        lock.lock(); defer { lock.unlock() }
        if let value = value, value.lowerBound >= 0, value.upperBound <= durationLocked(), value.count >= 480 {
            loop = value
            if position < value.lowerBound || position >= value.upperBound { position = value.lowerBound }
        } else { loop = nil }
    }
    func positionAfterPlaying(_ frames: Int64, from start: Int64) -> Int64 {
        lock.lock(); defer { lock.unlock() }
        if let loop = loop {
            let normalized = max(start, loop.lowerBound)
            let value = normalized + max(0, frames)
            if value >= loop.upperBound { return loop.lowerBound + (value - loop.lowerBound) % Int64(loop.count) }
            return value
        }
        return min(durationLocked(), start + max(0, frames))
    }
    private func durationLocked() -> Int64 {
        guard tracks.count == 2 else { return 0 }
        return max(tracks[0].frames, max(0, tracks[1].frames - offsetB))
    }
    private func gainsLocked() -> GainPlan? {
        guard tracks.count == 2 else { return nil }
        return GainPlan.make(aLUFS: tracks[0].playbackLUFS, bLUFS: tracks[1].playbackLUFS,
                             aPeak: tracks[0].peak, bPeak: tracks[1].peak, match: match)
    }
    private func updateTarget() {
        guard let gains = gainsLocked() else { target = [0, 0, 0, 0]; return }
        var logicalA = mode == .b ? 0.0 : (mode == .a ? 1.0 : 0.5)
        var logicalB = mode == .a ? 0.0 : (mode == .b ? 1.0 : 0.5)
        logicalA *= volume * gains.common; logicalB *= volume * gains.common
        let aBalance = mode == .split ? 1 - spread : 1
        let bBalance = mode == .split ? 1 - spread : 1
        let a = [logicalA, logicalA * aBalance]
        let b = [logicalB * bBalance, logicalB]
        if swapped { target = [b[0] * gains.sourceA, b[1] * gains.sourceA, a[0] * gains.sourceB, a[1] * gains.sourceB] }
        else { target = [a[0] * gains.sourceA, a[1] * gains.sourceA, b[0] * gains.sourceB, b[1] * gains.sourceB] }
    }
    func render(into output: UnsafeMutablePointer<Float>, frames: Int) {
        lock.lock(); defer { lock.unlock() }
        guard tracks.count == 2, running else { output.update(repeating: 0, count: frames * 2); return }
        let a = tracks[0], b = tracks[1]
        let end = durationLocked()
        for frame in 0..<frames {
            if let loop = loop, position >= loop.upperBound { position = loop.lowerBound }
            if position >= end {
                running = false
                output.advanced(by: frame * 2).update(repeating: 0, count: (frames - frame) * 2)
                break
            }
            if rampRemaining > 0 {
                for index in 0..<4 { coefficients[index] += (target[index] - coefficients[index]) / Double(rampRemaining) }
                rampRemaining -= 1
            }
            let bFrame = position + offsetB
            let ai = Int(position) * 2
            let bi = max(0, Int(bFrame)) * 2
            let validA = position < a.frames
            let validB = bFrame >= 0 && bFrame < b.frames
            let al = validA ? Double(a.samples[ai]) : 0
            let ar = validA ? Double(a.samples[ai + 1]) : 0
            let bl = validB ? Double(b.samples[bi]) : 0
            let br = validB ? Double(b.samples[bi + 1]) : 0
            output[frame * 2] = Float(al * coefficients[0] + bl * coefficients[2])
            output[frame * 2 + 1] = Float(ar * coefficients[1] + br * coefficients[3])
            position += 1
        }
    }
}
