import Foundation

enum NativeDiagnostics {
    static func run() -> Bool {
        let args = CommandLine.arguments
        guard args.count > 1, ["--prepare", "--render"].contains(args[1]) else { return false }
        defer { TrackCache.cleanup() }
        do {
            if args[1] == "--prepare", args.count == 3 {
                let track = try TrackPreparer.prepare(URL(fileURLWithPath: args[2]), job: AnalysisJob(), progress: { _ in })
                let info: [String: Any] = ["frames": track.frames, "rate": PreparedTrack.rate, "peak": track.peak, "duration": track.duration,
                                         "waveform_points": track.waveform.count, "lufs": track.playbackLUFS as Any? ?? NSNull()]
                let data = try JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys])
                print(String(decoding: data, as: UTF8.self)); return true
            }
            if args[1] == "--render", args.count == 9 {
                let a = try TrackPreparer.prepare(URL(fileURLWithPath: args[2]), job: AnalysisJob(), progress: { _ in })
                let b = try TrackPreparer.prepare(URL(fileURLWithPath: args[3]), job: AnalysisJob(), progress: { _ in })
                guard let modeNumber = Int(args[4]), let mode = ComparisonMode(rawValue: modeNumber), let start = Double(args[6]), let seconds = Double(args[7]), seconds > 0, seconds <= 60 else { throw InspectionError("Invalid render arguments.") }
                let core = MixCore(); core.setTracks([a, b]); core.configure(mode: mode, match: args[5] == "on", volume: 1)
                core.seek(Int64(max(0, start) * PreparedTrack.rate)); core.setRunning(true)
                var samples = [Float](repeating: 0, count: Int(seconds * PreparedTrack.rate) * 2)
                samples.withUnsafeMutableBufferPointer { core.render(into: $0.baseAddress!, frames: $0.count / 2) }
                let bytes = samples.withUnsafeBytes { Data($0) }
                var wave = Data()
                func u16(_ value: UInt16) { var v = value.littleEndian; withUnsafeBytes(of: &v) { wave.append(contentsOf: $0) } }
                func u32(_ value: UInt32) { var v = value.littleEndian; withUnsafeBytes(of: &v) { wave.append(contentsOf: $0) } }
                wave.append(Data("RIFF".utf8)); u32(UInt32(bytes.count + 36)); wave.append(Data("WAVEfmt ".utf8)); u32(16)
                u16(3); u16(2); u32(48000); u32(48000 * 8); u16(8); u16(32)
                wave.append(Data("data".utf8)); u32(UInt32(bytes.count)); wave.append(bytes)
                try wave.write(to: URL(fileURLWithPath: args[8]))
                print("Rendered \(samples.count / 2) frames through the playback renderer."); return true
            }
            throw InspectionError("Usage: --prepare FILE, or --render A B MODE MATCH START SECONDS OUTPUT.wav")
        } catch {
            fputs("\(error.localizedDescription)\n", stderr); exit(1)
        }
    }
}
