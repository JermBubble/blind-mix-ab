import Foundation

struct TestFailure: Error { let message: String }

@main struct CoreTests {
    static var passed = 0
    static func check(_ value: Bool, _ message: String) throws { if !value { throw TestFailure(message: message) }; passed += 1 }
    static func near(_ actual: Double, _ expected: Double, _ message: String, tolerance: Double = 0.00001) throws { try check(abs(actual - expected) <= tolerance, "\(message): \(actual), expected \(expected)") }
    static func track(_ name: String, samples: [Float], lufs: Double? = -20) throws -> PreparedTrack {
        let path = TrackCache.root.appendingPathComponent(UUID().uuidString + ".f32")
        try samples.withUnsafeBytes { try Data($0).write(to: path) }
        let info = AudioInfo(filename: name, duration_seconds: Double(samples.count / 2) / 48000,
            sample_rate_hz: 48000, channels: 2, container_bits: 32, valid_bits: 32,
            sample_format: "IEEE floating point", frames: UInt64(samples.count / 2), file_size_bytes: UInt64(samples.count * 4))
        let analysis = AudioAnalysis(audio: info, loudness: nil, measurement_error: nil)
        return try PreparedTrack(sourceURL: URL(fileURLWithPath: name), analysis: analysis, cacheURL: path,
                                 peak: Double(samples.map(abs).max() ?? 0), waveform: [], playbackLUFS: lufs)
    }
    static func render(_ core: MixCore, _ frames: Int) -> [Float] {
        var samples = [Float](repeating: 0, count: frames * 2)
        samples.withUnsafeMutableBufferPointer { core.render(into: $0.baseAddress!, frames: frames) }
        return samples
    }
    static func main() {
        defer { TrackCache.cleanup() }
        do {
            let a = try track("Original A.wav", samples: Array(repeating: [Float(0.2), Float(0.1)], count: 8000).flatMap { $0 })
            let b = try track("Original B.wav", samples: Array(repeating: [Float(0.4), Float(0.3)], count: 8000).flatMap { $0 })
            let core = MixCore(); core.setTracks([a, b]); core.configure(match: false, volume: 1); core.setRunning(true)
            let soloA = render(core, 1000)
            try near(Double(soloA[1998]), 0.2, "A left channel is preserved")
            try near(Double(soloA[1999]), 0.1, "A right channel is preserved")
            let before = core.framePosition; core.configure(mode: .b)
            try check(core.framePosition == before, "Switching mode must not move the shared playhead")
            let soloB = render(core, 1000)
            try near(Double(soloB[1998]), 0.4, "B left channel is selected")
            try near(Double(soloB[1999]), 0.3, "B right channel is selected")
            try check(core.framePosition == before + 1000, "The clock advances by exactly the rendered frames")
            core.configure(mode: .both); let both = render(core, 1000)
            try near(Double(both[1998]), 0.3, "Both sources receive a 0.5 weight")
            try near(Double(both[1999]), 0.2, "Both preserves stereo channels while summing")
            core.configure(mode: .split, spread: 0.25); let split = render(core, 1000)
            try near(Double(split[1998]), 0.2 * 0.5 + 0.4 * 0.5 * 0.75, "Split balances B away from left")
            try near(Double(split[1999]), 0.1 * 0.5 * 0.75 + 0.3 * 0.5, "Split balances A away from right")
            core.configure(mode: .a, swapped: true); let swapped = render(core, 1000)
            try near(Double(swapped[1998]), 0.4, "Randomized label A maps to physical B")
            core.setRunning(false); let pausedAt = core.framePosition
            try check(render(core, 100).allSatisfy { $0 == 0 }, "Paused rendering is silent")
            try check(core.framePosition == pausedAt, "Pausing never advances the song")
            core.seek(2000); try check(core.framePosition == 2000, "Seeking sets the shared position")
            core.setLoop(1000..<2000); core.seek(1990); core.setRunning(true); _ = render(core, 40)
            try check(core.framePosition == 1030, "Looping wraps both mixes on the same sample")
            try check(core.positionAfterPlaying(40, from: 1990) == 1030, "Audible clock agrees with looped renderer")
            core.seek(0); try check(core.framePosition == 1000, "Seeking while looped keeps clock and samples consistent")
            core.setLoop(nil); core.seek(0); core.configure(mode: .b, swapped: false)
            core.setOffset(9000); _ = render(core, 1000)
            try check(render(core, 10).allSatisfy { $0 == 0 }, "An ended or out-of-range B reads silence safely")

            let matched = GainPlan.make(aLUFS: -10, bLUFS: -16, aPeak: 0.7, bPeak: 0.7, match: true)
            try near(20 * log10(matched.sourceA), -6, "Louder source is attenuated by the LUFS difference")
            try near(matched.sourceB, 1, "Quieter source is never boosted")
            let fallback = GainPlan.make(aLUFS: nil, bLUFS: -16, aPeak: 0.7, bPeak: 0.7, match: true)
            try check(!fallback.matchingAvailable, "Unavailable LUFS is explicitly identified")
            try near(fallback.sourceA, 1, "Unavailable matching does not invent a gain")
            let headroom = GainPlan.make(aLUFS: -12, bLUFS: -12, aPeak: 2, bPeak: 1.2, match: false)
            try check(headroom.common * 2 <= pow(10, -1 / 20.0) + 0.000001, "A shared headroom trim prevents sample overload")

            let loud = try track("overs.wav", samples: [Float](repeating: 2, count: 16000))
            let guarded = MixCore(); guarded.setTracks([loud, loud]); guarded.configure(mode: .both, match: false, volume: 1); guarded.setRunning(true)
            let guardedSamples = render(guarded, 2000)
            try check(guardedSamples.map(abs).max()! <= 0.891252, "Layered identical overs cannot overload output")

            let opposite = try track("inverted.wav", samples: Array(repeating: [Float(-0.2), Float(-0.1)], count: 8000).flatMap { $0 })
            let cancellation = MixCore(); cancellation.setTracks([a, opposite]); cancellation.configure(mode: .both, match: false, volume: 1); cancellation.setRunning(true)
            try check(render(cancellation, 1000).allSatisfy { abs($0) < 0.000001 }, "Opposite-polarity layers cancel, demonstrating why Both changes the result")
            let indexed = try track("indexed.wav", samples: (0..<8000).flatMap { [Float($0) * 0.00002, Float($0) * -0.00001] })
            let offsetCore = MixCore(); offsetCore.setTracks([a, indexed]); offsetCore.configure(mode: .b, match: false, volume: 1)
            offsetCore.setOffset(300); offsetCore.seek(1000); offsetCore.setRunning(true)
            let shifted = render(offsetCore, 1000)
            try near(Double(shifted[1998]), 2299 * 0.00002, "Positive B offset reads the correctly advanced B sample")
            try near(Double(shifted[1999]), 2299 * -0.00001, "B alignment applies equally to both stereo channels")

            var blind = BlindRound(); blind.start(swap: true)
            try check(blind.source(for: 0) == 1 && blind.source(for: 1) == 0, "Blind labels swap source mapping")
            try check(!blind.visibleName(for: 0, names: ["secretA.wav", "secretB.wav"]).contains("secret"), "Blind presentation does not leak source names")
            blind.reveal(); try check(blind.visibleName(for: 0, names: ["secretA.wav", "secretB.wav"]) == "secretB.wav", "Reveal preserves the coded assignment")
            try check(blind.swapped, "Reveal does not reshuffle or move the audio")
            blind.reset(); try check(!blind.hidden && !blind.swapped, "Replacing mixes resets the blind round")
            print("\(passed) core assertions passed: sync, pause, seek, looping, blend, split, matching, headroom, and blind identity.")
        } catch {
            fputs("Core test failed: \(error)\n", stderr); exit(1)
        }
    }
}
