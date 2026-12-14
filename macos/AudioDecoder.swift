import Foundation
import AudioToolbox

/// Streams native-rate Float32 through AudioToolbox (WAV) or minimp3 (MP3).
/// No temporary decoded file, playback device, or audio engine is created.
final class AudioDecoder {
    private let file: ExtAudioFileRef?
    private let mp3: OpaquePointer?
    let sourceFormat: AudioStreamBasicDescription
    let estimatedFrames: Int64
    var sampleRate: Double { sourceFormat.mSampleRate }
    var channelCount: UInt32 { sourceFormat.mChannelsPerFrame }

    init(_ url: URL) throws {
        if url.pathExtension.lowercased() == "mp3" {
            var rate: UInt32 = 0
            var channels: UInt32 = 0
            var frames: UInt64 = 0
            let decoder = url.path.withCString { aec_mp3_open($0, &rate, &channels, &frames) }
            guard let decoder = decoder, frames <= UInt64(Int64.max) else {
                throw InspectionError("This file could not be decoded as a valid MP3. Choose a WAV or MP3 export.")
            }
            var source = AudioStreamBasicDescription()
            source.mSampleRate = Double(rate)
            source.mChannelsPerFrame = channels
            source.mFormatID = kAudioFormatMPEGLayer3
            self.mp3 = decoder
            self.file = nil
            self.sourceFormat = source
            self.estimatedFrames = Int64(frames)
            return
        }
        var opened: ExtAudioFileRef?
        let status = ExtAudioFileOpenURL(url as CFURL, &opened)
        guard status == noErr, let file = opened else {
            throw InspectionError("macOS could not open this audio file (decoder error \(status)). Choose a valid WAV or MP3 export.")
        }
        var source = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: source))
        let formatStatus = ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat, &size, &source)
        guard formatStatus == noErr, source.mChannelsPerFrame > 0, source.mChannelsPerFrame <= 64,
              source.mSampleRate.isFinite, source.mSampleRate > 0 else {
            ExtAudioFileDispose(file)
            throw InspectionError("The audio file has an unsupported or invalid sample format.")
        }
        var length: Int64 = 0
        size = UInt32(MemoryLayout.size(ofValue: length))
        let lengthStatus = ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileLengthFrames, &size, &length)
        guard lengthStatus == noErr else {
            ExtAudioFileDispose(file)
            throw InspectionError("The audio file’s duration could not be read (decoder error \(lengthStatus)).")
        }
        var client = AudioStreamBasicDescription(mSampleRate: source.mSampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagsNativeEndian,
            mBytesPerPacket: 4 * source.mChannelsPerFrame, mFramesPerPacket: 1,
            mBytesPerFrame: 4 * source.mChannelsPerFrame, mChannelsPerFrame: source.mChannelsPerFrame,
            mBitsPerChannel: 32, mReserved: 0)
        let clientStatus = ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat,
                                                   UInt32(MemoryLayout.size(ofValue: client)), &client)
        guard clientStatus == noErr else {
            ExtAudioFileDispose(file)
            throw InspectionError("macOS could not decode this audio to floating-point samples (decoder error \(clientStatus)).")
        }
        self.file = file
        self.mp3 = nil
        self.sourceFormat = source
        self.estimatedFrames = max(0, length)
    }

    deinit {
        if let file = file { ExtAudioFileDispose(file) }
        if let mp3 = mp3 { aec_mp3_close(mp3) }
    }

    func read(into samples: inout [Float], maximumFrames: UInt32) throws -> Int {
        guard samples.count >= Int(maximumFrames) * Int(channelCount) else {
            throw InspectionError("The decoder’s working buffer is too small.")
        }
        if let mp3 = mp3 {
            var frames = 0
            let status = samples.withUnsafeMutableBufferPointer { aec_mp3_read(mp3, $0.baseAddress, Int(maximumFrames), &frames) }
            guard status == 0 else { throw InspectionError("MP3 decoding stopped before the end of the file. No partial loudness result is shown.") }
            return frames
        }
        guard let file = file else { throw InspectionError("The audio decoder is not open.") }
        var frames = maximumFrames
        let status = samples.withUnsafeMutableBytes { bytes -> OSStatus in
            var buffers = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: channelCount, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
            return ExtAudioFileRead(file, &frames, &buffers)
        }
        guard status == noErr else { throw InspectionError("Audio decoding stopped before the end of the file (decoder error \(status)). No partial loudness result is shown.") }
        return Int(frames)
    }
}
