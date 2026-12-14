import Foundation

final class AnalysisJob {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
}

struct AnalysisCancelled: Error {}

struct LoudnessResult: Codable {
    let integrated_lufs: Double?
    let true_peak_dbtp: Double?
    let sample_peak_dbfs: Double?
    let duration_seconds: Double
    let frames: UInt64
    let integrated_status: String
    let decoder: String
    let engine: String

    var integratedLabel: String {
        if let value = integrated_lufs { return String(format: "%.1f", value) }
        return integrated_status == "too_short" ? "N/A" : "−∞"
    }
    var truePeakLabel: String { true_peak_dbtp.map { String(format: "%.1f", $0) } ?? "−∞" }
    var note: String {
        if integrated_status == "too_short" { return "Too short for integrated LUFS (at least 400 ms is needed). True peak covers all decoded samples." }
        if integrated_status == "below_gate" { return "No audio passed the loudness gate. Peak values cover the full decoded file." }
        if decoder == "MP3 decoded by minimp3" { return "MP3 measured after decoding. Encoding can change peak levels; check the final MP3 as well as your WAV." }
        return "Full-file integrated LUFS and maximum true peak. Your audio has not been changed."
    }
    var report: String {
        let sample = sample_peak_dbfs.map { String(format: "%.2f dBFS", $0) } ?? "−∞ dBFS"
        let integrated = integrated_lufs.map { String(format: "%.2f LUFS", $0) } ?? (integrated_status == "too_short" ? "N/A (less than 400 ms)" : "−∞ LUFS (below gate)")
        let peak = true_peak_dbtp.map { String(format: "%.2f dBTP", $0) } ?? "−∞ dBTP (silence)"
        return "Integrated loudness: \(integrated)\nTrue peak: \(peak)\nSample peak: \(sample)\nMeasurement: \(decoder); \(engine)\n\n\(note)"
    }
}

struct AudioAnalysis: Codable {
    var audio: AudioInfo
    let loudness: LoudnessResult?
    let measurement_error: String?
    var report: String {
        audio.report + "\n\n" + (loudness?.report ?? "Loudness measurement unavailable: \(measurement_error ?? "Unknown error")")
    }
}

enum LoudnessAnalyzer {
    static func analyze(_ url: URL, job: AnalysisJob = AnalysisJob(), progress: @escaping (Double) -> Void = { _ in }) throws -> AudioAnalysis {
        var audio = try AudioInspector.inspect(url)
        guard audio.channels == 1 || audio.channels == 2 else {
            return AudioAnalysis(audio: audio, loudness: nil, measurement_error: "Loudness and true-peak measurement currently support mono and stereo files. This file’s format details are shown below.")
        }
        let file = try AudioDecoder(url)
        let count = Int(file.channelCount)
        let rate = file.sampleRate
        guard count == Int(audio.channels), rate == Double(audio.sample_rate_hz), rate >= 8000, rate <= 384000 else {
            throw InspectionError("The audio decoder returned an unsupported or inconsistent sample rate or channel count.")
        }
        var state = ebur128_init(UInt32(count), UInt(rate), Int32(EBUR128_MODE_I.rawValue | EBUR128_MODE_TRUE_PEAK.rawValue))
        guard let meter = state else { throw InspectionError("The loudness meter could not be initialized.") }
        defer { ebur128_destroy(&state) }
        let capacity: UInt32 = 16384
        var interleaved = [Float](repeating: 0, count: Int(capacity) * count)
        var totalFrames: UInt64 = 0
        var lastProgress = -1
        while true {
            if job.isCancelled { throw AnalysisCancelled() }
            let frames = try file.read(into: &interleaved, maximumFrames: capacity)
            if frames == 0 { break }
            for sample in interleaved.prefix(frames * count) {
                guard sample.isFinite else { throw InspectionError("The audio contains NaN or infinite samples. Export a valid audio file before measuring it.") }
            }
            let status = interleaved.withUnsafeBufferPointer { ebur128_add_frames_float(meter, $0.baseAddress, frames) }
            guard status == 0 else { throw InspectionError("The loudness meter ran out of resources while reading this file.") }
            totalFrames += UInt64(frames)
            let fraction = min(0.99, Double(totalFrames) / Double(max(1, file.estimatedFrames)))
            let percent = Int(fraction * 100)
            if percent != lastProgress { progress(fraction); lastProgress = percent }
        }
        if job.isCancelled { throw AnalysisCancelled() }
        if audio.sample_format != "MP3 (lossy)", totalFrames != audio.frames {
            throw InspectionError("The decoder did not read the WAV’s expected number of frames. No partial loudness result is shown.")
        }
        let seconds = Double(totalFrames) / rate
        // Read the gated result before flushing the FIR tail: padding must not
        // contribute artificial samples to integrated loudness or duration.
        var integrated = -Double.infinity
        guard ebur128_loudness_global(meter, &integrated) == 0 else { throw InspectionError("Integrated loudness could not be calculated.") }
        // libebur128's true-peak FIR has a delay. Flush it so peaks in the final
        // samples are counted; keep the original LUFS and decoded frame count.
        let tail = [Float](repeating: 0, count: 64 * count)
        let flushStatus = tail.withUnsafeBufferPointer { ebur128_add_frames_float(meter, $0.baseAddress, 64) }
        guard flushStatus == 0 else { throw InspectionError("The true-peak filter could not be completed.") }
        var maximumPeak = 0.0
        var maximumSample = 0.0
        for channel in 0..<count {
            var peak = 0.0
            var sample = 0.0
            guard ebur128_true_peak(meter, UInt32(channel), &peak) == 0,
                  ebur128_sample_peak(meter, UInt32(channel), &sample) == 0 else {
                throw InspectionError("Peak measurement could not be completed.")
            }
            maximumPeak = max(maximumPeak, peak)
            maximumSample = max(maximumSample, sample)
        }
        let status = seconds < 0.4 ? "too_short" : (integrated.isFinite ? "measured" : "below_gate")
        let result = LoudnessResult(integrated_lufs: status == "measured" ? integrated : nil,
                                    true_peak_dbtp: maximumPeak > 0 ? 20 * log10(maximumPeak) : nil,
                                    sample_peak_dbfs: maximumSample > 0 ? 20 * log10(maximumSample) : nil,
                                    duration_seconds: seconds, frames: totalFrames, integrated_status: status,
                                    decoder: audio.sample_format == "MP3 (lossy)" ? "MP3 decoded by minimp3" : "PCM decoded by macOS",
                                    engine: "libebur128 1.2.6 · BS.1770 / EBU R128")
        audio.duration_seconds = seconds
        audio.frames = totalFrames
        progress(1)
        return AudioAnalysis(audio: audio, loudness: result, measurement_error: nil)
    }
}
