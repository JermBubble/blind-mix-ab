import Foundation
import AudioToolbox

struct InspectionError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

struct AudioInfo: Codable {
    let filename: String
    var duration_seconds: Double
    let sample_rate_hz: UInt64
    let channels: UInt64
    let container_bits: UInt64?
    let valid_bits: UInt64?
    let sample_format: String
    var frames: UInt64
    let file_size_bytes: UInt64

    var durationLabel: String {
        let milliseconds = UInt64((duration_seconds * 1000).rounded())
        return String(format: "%llu:%02llu.%03llu", milliseconds / 60000,
                      (milliseconds / 1000) % 60, milliseconds % 1000)
    }
    var rateLabel: String { String(format: "%g kHz", Double(sample_rate_hz) / 1000) }
    var depthLabel: String { valid_bits.map { "\($0)-bit" } ?? "Lossy" }
    var channelLabel: String {
        switch channels {
        case 1: return "Mono"
        case 2: return "Stereo"
        default: return "\(channels) channels"
        }
    }
    var sizeLabel: String { String(format: "%.2f MiB", Double(file_size_bytes) / 1048576) }
    var report: String {
        let depth: String
        if let valid = valid_bits, let bits = container_bits {
            depth = valid == bits ? "\(bits)-bit" : "\(valid) valid bits in a \(bits)-bit container"
        } else { depth = "Not applicable (lossy encoding)" }
        return """
        \(filename)

        Duration: \(durationLabel) (\(String(format: "%.3f", duration_seconds)) seconds)
        Sample rate: \(sample_rate_hz) Hz
        Bit depth: \(depth)
        Channels: \(channels) (\(channelLabel))
        Encoding: \(sample_format)
        File size: \(sizeLabel)

        File format details.
        """
    }
}

enum AudioInspector {
    static func inspect(_ url: URL) throws -> AudioInfo {
        if url.pathExtension.lowercased() == "mp3" { return try inspectMP3(url) }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            throw InspectionError("Choose a WAV file rather than a folder or a missing file.")
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let fileSize = try file.seekToEnd()
        func read(_ offset: UInt64, _ count: Int) throws -> Data {
            try file.seek(toOffset: offset)
            let data = try file.read(upToCount: count) ?? Data()
            guard data.count == count else { throw InspectionError("This WAV file is truncated or could not be read completely.") }
            return data
        }
        guard fileSize >= 12 else { throw InspectionError("This file is too short to contain a WAV header.") }
        let header = try read(0, 12)
        let signature = String(decoding: header[0..<4], as: UTF8.self)
        if signature == "RF64" || signature == "BW64" {
            throw InspectionError("RF64 and BW64 files are not supported yet. Choose a standard RIFF WAV export.")
        }
        guard (signature == "RIFF" || signature == "RIFX"), String(decoding: header[8..<12], as: UTF8.self) == "WAVE" else {
            throw InspectionError("This is not a standard WAV file. Choose an uncompressed PCM or floating-point WAV export.")
        }
        let littleEndian = signature == "RIFF"
        func number(_ data: Data, _ offset: Int, _ size: Int) -> UInt64 {
            let bytes = data[offset..<(offset + size)]
            return littleEndian ? bytes.reversed().reduce(0) { ($0 << 8) | UInt64($1) }
                                : bytes.reduce(0) { ($0 << 8) | UInt64($1) }
        }
        let riffEnd = 8 + number(header, 4, 4)
        guard riffEnd >= 12, riffEnd <= fileSize else {
            throw InspectionError("The WAV header specifies an invalid or truncated file size.")
        }
        var cursor: UInt64 = 12
        var format: Data?
        var formatSize: UInt64 = 0
        var dataSizes: [UInt64] = []
        while cursor < riffEnd {
            guard riffEnd - cursor >= 8 else { throw InspectionError("This WAV contains an incomplete chunk header.") }
            let chunk = try read(cursor, 8)
            let name = String(decoding: chunk[0..<4], as: UTF8.self)
            let size = number(chunk, 4, 4)
            let next = cursor + 8 + size + size % 2
            guard next <= riffEnd else { throw InspectionError("A WAV chunk extends beyond the declared file size.") }
            if name == "fmt " {
                guard format == nil else { throw InspectionError("This WAV has multiple format headers and cannot be interpreted reliably.") }
                format = try read(cursor + 8, Int(min(size, 40)))
                formatSize = size
            } else if name == "data" {
                dataSizes.append(size)
            }
            cursor = next
        }
        guard let fmt = format, fmt.count >= 16 else { throw InspectionError("The WAV format header is missing or incomplete.") }
        guard !dataSizes.isEmpty else { throw InspectionError("This WAV has no audio data chunk.") }
        var tag = number(fmt, 0, 2)
        let channels = number(fmt, 2, 2)
        let sampleRate = number(fmt, 4, 4)
        let byteRate = number(fmt, 8, 4)
        let frameBytes = number(fmt, 12, 2)
        let bits = number(fmt, 14, 2)
        var validBits = bits
        if tag == 0xFFFE {
            guard littleEndian else { throw InspectionError("Big-endian extensible WAV is not supported yet.") }
            guard fmt.count >= 40 else { throw InspectionError("The extensible WAV format header is incomplete.") }
            let extensionSize = number(fmt, 16, 2)
            guard extensionSize >= 22, 18 + extensionSize <= formatSize else { throw InspectionError("The extensible WAV extension length is invalid.") }
            validBits = number(fmt, 18, 2)
            let guidSuffix = Data([0, 0, 0x10, 0, 0x80, 0, 0, 0xAA, 0, 0x38, 0x9B, 0x71])
            guard fmt.subdata(in: 28..<40) == guidSuffix else { throw InspectionError("This extensible WAV uses an unsupported encoding.") }
            tag = number(fmt, 24, 4)
        }
        guard tag == 1 || tag == 3 else { throw InspectionError("Compressed WAV encoding \(tag) is not supported. Choose a PCM or floating-point WAV export.") }
        guard channels > 0, sampleRate > 0 else { throw InspectionError("The channel count or sample rate is invalid.") }
        let allowedBits: [UInt64] = tag == 1 ? [8, 16, 24, 32, 64] : [32, 64]
        guard allowedBits.contains(bits), validBits > 0, validBits <= bits else { throw InspectionError("The bit depth is unsupported or invalid.") }
        guard tag != 3 || validBits == bits else { throw InspectionError("Floating-point WAV must use its full container bit depth.") }
        guard frameBytes == channels * (bits / 8), byteRate == sampleRate * frameBytes else {
            throw InspectionError("The WAV header contains inconsistent frame or byte-rate values.")
        }
        guard dataSizes.allSatisfy({ $0 % frameBytes == 0 }) else { throw InspectionError("The audio data ends with an incomplete sample frame.") }
        let frames = dataSizes.reduce(0, +) / frameBytes
        return AudioInfo(filename: url.lastPathComponent, duration_seconds: Double(frames) / Double(sampleRate),
                         sample_rate_hz: sampleRate, channels: channels, container_bits: bits, valid_bits: validBits,
                         sample_format: tag == 1 ? "PCM integer" : "IEEE floating point", frames: frames,
                         file_size_bytes: fileSize)
    }

    private static func inspectMP3(_ url: URL) throws -> AudioInfo {
        let audio = try AudioDecoder(url)
        guard audio.sourceFormat.mFormatID == kAudioFormatMPEGLayer3 else {
            throw InspectionError("This file does not contain MP3 audio. Choose a WAV or MP3 export.")
        }
        let rate = audio.sampleRate
        guard rate > 0 else { throw InspectionError("The MP3 sample rate is invalid.") }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
        return AudioInfo(filename: url.lastPathComponent, duration_seconds: Double(audio.estimatedFrames) / rate,
                         sample_rate_hz: UInt64(rate.rounded()), channels: UInt64(audio.channelCount),
                         container_bits: nil, valid_bits: nil, sample_format: "MP3 (lossy)",
                         frames: UInt64(audio.estimatedFrames), file_size_bytes: size)
    }
}
