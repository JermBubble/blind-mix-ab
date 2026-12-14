import Foundation
import AudioToolbox

private let queueCallback: AudioQueueOutputCallback = { user, queue, buffer in
    guard let user = user else { return }
    let output = Unmanaged<AudioOutput>.fromOpaque(user).takeUnretainedValue()
    output.core.render(into: buffer.pointee.mAudioData.assumingMemoryBound(to: Float.self), frames: 256)
    buffer.pointee.mAudioDataByteSize = 256 * 8
    AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
}

final class AudioOutput {
    let core = MixCore()
    private var queue: AudioQueueRef?
    private var anchor: Int64 = 0
    var isPlaying: Bool { queue != nil }
    var currentFrame: Int64 {
        guard let queue = queue else { return core.framePosition }
        var stamp = AudioTimeStamp()
        if AudioQueueGetCurrentTime(queue, nil, &stamp, nil) == noErr, stamp.mSampleTime.isFinite {
            return core.positionAfterPlaying(Int64(max(0, stamp.mSampleTime)), from: anchor)
        }
        return core.framePosition
    }
    var seconds: Double { Double(currentFrame) / PreparedTrack.rate }
    func play() throws {
        guard core.ready, queue == nil else { return }
        if core.framePosition >= core.durationFrames { core.seek(0) }
        anchor = core.framePosition
        var format = AudioStreamBasicDescription(mSampleRate: PreparedTrack.rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagsNativeEndian,
            mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var created: AudioQueueRef?
        let status = AudioQueueNewOutput(&format, queueCallback, Unmanaged.passUnretained(self).toOpaque(), nil, nil, 0, &created)
        guard status == noErr, let created = created else { throw InspectionError("Audio output could not start (\(status)). Check your Mac’s selected output device.") }
        queue = created; core.setRunning(true)
        do {
            for _ in 0..<3 {
                var buffer: AudioQueueBufferRef?
                guard AudioQueueAllocateBuffer(created, 256 * 8, &buffer) == noErr, let buffer = buffer else { throw InspectionError("Audio output could not allocate a playback buffer.") }
                core.render(into: buffer.pointee.mAudioData.assumingMemoryBound(to: Float.self), frames: 256)
                buffer.pointee.mAudioDataByteSize = 256 * 8
                guard AudioQueueEnqueueBuffer(created, buffer, 0, nil) == noErr else { throw InspectionError("Audio output could not queue playback.") }
            }
            let start = AudioQueueStart(created, nil)
            guard start == noErr else { throw InspectionError("Audio output could not start (\(start)).") }
        } catch { pause(); throw error }
    }
    func pause() {
        let heard = currentFrame
        if let queue = queue {
            AudioQueueStop(queue, true)
            AudioQueueDispose(queue, true)
        }
        queue = nil; core.setRunning(false); core.seek(heard)
    }
    func stop() { pause(); core.seek(0) }
    func seek(seconds: Double) throws {
        let resume = isPlaying; pause()
        core.seek(Int64(max(0, seconds) * PreparedTrack.rate))
        if resume { try play() }
    }
    func setLoop(_ range: Range<Int64>?) throws {
        let resume = isPlaying; pause(); core.setLoop(range)
        if resume { try play() }
    }
    func setOffset(milliseconds: Double) throws {
        let resume = isPlaying; pause(); core.setOffset(Int64((milliseconds * 48).rounded()))
        if resume { try play() }
    }
    deinit { pause() }
}
