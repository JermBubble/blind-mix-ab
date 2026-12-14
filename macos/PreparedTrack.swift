import Foundation
import AudioToolbox

enum TrackCache {
    static let root: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("BlindMixAB-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return url
    }()
    static func cleanup() { try? FileManager.default.removeItem(at: root) }
}

final class PreparedTrack {
    let sourceURL: URL
    let analysis: AudioAnalysis
    let cacheURL: URL
    let data: NSData
    let samples: UnsafePointer<Float>
    let frames: Int64
    let peak: Double
    let waveform: [Float]
    let playbackLUFS: Double?
    static let rate = 48000.0
    var duration: Double { Double(frames) / Self.rate }

    init(sourceURL: URL, analysis: AudioAnalysis, cacheURL: URL, peak: Double, waveform: [Float], playbackLUFS: Double?) throws {
        let data = try NSData(contentsOf: cacheURL, options: .alwaysMapped)
        guard data.length > 0, data.length % 8 == 0 else { throw InspectionError("The file contains no playable audio.") }
        self.sourceURL = sourceURL; self.analysis = analysis; self.cacheURL = cacheURL
        self.data = data; self.samples = data.bytes.assumingMemoryBound(to: Float.self)
        self.frames = Int64(data.length / 8); self.peak = peak; self.waveform = waveform
        self.playbackLUFS = playbackLUFS
    }
    deinit { try? FileManager.default.removeItem(at: cacheURL) }
}

private final class ConverterInput {
    let decoder: AudioDecoder
    let job: AnalysisJob
    let channels: Int
    let capacity = 16384
    var scratch: [Float]
    let pointer: UnsafeMutablePointer<Float>
    var error: Error?
    init(_ decoder: AudioDecoder, job: AnalysisJob) {
        self.decoder = decoder; self.job = job; channels = Int(decoder.channelCount)
        scratch = [Float](repeating: 0, count: capacity * channels)
        pointer = .allocate(capacity: capacity * channels)
    }
    deinit { pointer.deallocate() }
}

private let converterInput: AudioConverterComplexInputDataProc = { _, packets, buffers, descriptions, user in
    guard let user = user else { return -1 }
    let context = Unmanaged<ConverterInput>.fromOpaque(user).takeUnretainedValue()
    do {
        if context.job.isCancelled { throw AnalysisCancelled() }
        let count = try context.decoder.read(into: &context.scratch, maximumFrames: min(packets.pointee, UInt32(context.capacity)))
        context.scratch.withUnsafeBufferPointer { source in
            context.pointer.update(from: source.baseAddress!, count: count * context.channels)
        }
        packets.pointee = UInt32(count)
        buffers.pointee.mNumberBuffers = 1
        buffers.pointee.mBuffers = AudioBuffer(mNumberChannels: UInt32(context.channels), mDataByteSize: UInt32(count * context.channels * 4), mData: context.pointer)
        descriptions?.pointee = nil
        return noErr
    } catch {
        context.error = error; packets.pointee = 0; return -1
    }
}

enum TrackPreparer {
    static func prepare(_ url: URL, job: AnalysisJob, progress: @escaping (Double) -> Void) throws -> PreparedTrack {
        let analysis = try LoudnessAnalyzer.analyze(url, job: job) { progress($0 * 0.55) }
        guard analysis.audio.channels == 1 || analysis.audio.channels == 2 else { throw InspectionError("Use a mono or stereo WAV or MP3 mix.") }
        guard analysis.audio.duration_seconds > 0, analysis.audio.duration_seconds <= 3600 else { throw InspectionError("Choose a non-empty mix up to 60 minutes long.") }
        let decoder = try AudioDecoder(url)
        let channels = Int(decoder.channelCount)
        func format(_ rate: Double) -> AudioStreamBasicDescription {
            AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagsNativeEndian,
                mBytesPerPacket: UInt32(channels * 4), mFramesPerPacket: 1,
                mBytesPerFrame: UInt32(channels * 4), mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
        }
        var input = format(decoder.sampleRate), output = format(PreparedTrack.rate)
        var converter: AudioConverterRef?
        let status = AudioConverterNew(&input, &output, &converter)
        guard status == noErr, let converter = converter else { throw InspectionError("The playback sample-rate converter could not start (\(status)).") }
        defer { AudioConverterDispose(converter) }
        var quality = UInt32(kAudioConverterQuality_Max)
        let qualityStatus = AudioConverterSetProperty(converter, kAudioConverterSampleRateConverterQuality, UInt32(MemoryLayout.size(ofValue: quality)), &quality)
        guard decoder.sampleRate == PreparedTrack.rate || qualityStatus == noErr else { throw InspectionError("High-quality sample-rate conversion could not be configured.") }
        let context = ConverterInput(decoder, job: job)
        let cacheURL = TrackCache.root.appendingPathComponent(UUID().uuidString + ".f32")
        guard FileManager.default.createFile(atPath: cacheURL.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw InspectionError("A private playback cache could not be created.") }
        var succeeded = false
        defer { if !succeeded { try? FileManager.default.removeItem(at: cacheURL) } }
        let file = try FileHandle(forWritingTo: cacheURL)
        defer { try? file.close() }
        let capacity = 16384
        var converted = [Float](repeating: 0, count: capacity * channels)
        var stereo = [Float](repeating: 0, count: capacity * 2)
        let expectedFrames = Int64((analysis.audio.duration_seconds * PreparedTrack.rate).rounded())
        let bucketSize = max(1, expectedFrames / 600)
        var framesWritten: Int64 = 0, bucketFrames: Int64 = 0
        var peak = 0.0, bucketPeak: Float = 0
        var waveform: [Float] = []
        var meterState = ebur128_init(2, 48000, Int32(EBUR128_MODE_I.rawValue))
        guard let playbackMeter = meterState else { throw InspectionError("The playback loudness meter could not start.") }
        defer { ebur128_destroy(&meterState) }
        while true {
            if job.isCancelled { throw AnalysisCancelled() }
            var packets = UInt32(capacity)
            let code = converted.withUnsafeMutableBytes { bytes -> OSStatus in
                var buffers = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
                return AudioConverterFillComplexBuffer(converter, converterInput, Unmanaged.passUnretained(context).toOpaque(), &packets, &buffers, nil)
            }
            if let error = context.error { throw error }
            guard code == noErr else { throw InspectionError("Playback preparation failed during sample-rate conversion (\(code)).") }
            let frames = Int(packets)
            if frames == 0 { break }
            for frame in 0..<frames {
                let left = converted[frame * channels]
                let right = channels == 1 ? left : converted[frame * channels + 1]
                guard left.isFinite, right.isFinite else { throw InspectionError("The decoded mix contains invalid samples.") }
                stereo[frame * 2] = left; stereo[frame * 2 + 1] = right
                let value = max(abs(left), abs(right))
                peak = max(peak, Double(value)); bucketPeak = max(bucketPeak, value)
                bucketFrames += 1
                if bucketFrames >= bucketSize { waveform.append(bucketPeak); bucketPeak = 0; bucketFrames = 0 }
            }
            try stereo.withUnsafeBufferPointer { bytes in
                guard ebur128_add_frames_float(playbackMeter, bytes.baseAddress!, frames) == 0 else { throw InspectionError("Playback loudness measurement could not be completed.") }
                try file.write(contentsOf: Data(bytes: bytes.baseAddress!, count: frames * 8))
            }
            framesWritten += Int64(frames)
            guard framesWritten <= Int64(PreparedTrack.rate * 3601) else { throw InspectionError("The decoded file exceeds the playback length limit.") }
            progress(0.55 + 0.45 * min(0.999, Double(framesWritten) / Double(max(1, expectedFrames))))
        }
        if bucketFrames > 0 { waveform.append(bucketPeak) }
        try file.synchronize()
        guard abs(framesWritten - expectedFrames) <= 2 else { throw InspectionError("The prepared playback length does not match the decoded file. Re-export the mix and try again.") }
        var measured = -Double.infinity
        guard ebur128_loudness_global(playbackMeter, &measured) == 0 else { throw InspectionError("Playback loudness measurement failed.") }
        let playbackLUFS: Double? = framesWritten >= 19200 && measured.isFinite ? measured : nil
        let track = try PreparedTrack(sourceURL: url, analysis: analysis, cacheURL: cacheURL, peak: peak, waveform: waveform, playbackLUFS: playbackLUFS)
        succeeded = true
        progress(1)
        return track
    }
}
