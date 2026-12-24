import AudioToolbox
import Foundation

// For devices that do not answer Fast Pair. Use a finite buffer, bound to
// the exact output UID, without changing the user's device or volume.
final class LocatorTone {
    static let rate = 44100
    private var queue: AudioQueueRef?

    static func samples(for target: EarbudTarget) -> [Float] {
        var samples = [Float](repeating: 0, count: rate * 2 * Int(FastPairStream.seconds))
        for frame in 0 ..< samples.count / 2 {
            let time = Double(frame) / Double(rate)
            let phase = time.truncatingRemainder(dividingBy: 0.8)
            guard phase < 0.45 else { continue }
            let envelope = min(1, phase / 0.06, (0.45 - phase) / 0.08) * min(1, time / 2)
            let tone = Float(0.09 * envelope * sin(2 * .pi * phase * (1250 + 650 * phase)))
            if target != .right { samples[frame * 2] = tone }
            if target != .left { samples[frame * 2 + 1] = tone }
        }
        return samples
    }

    func start(_ target: EarbudTarget, on output: BluetoothOutput) -> Bool {
        guard output.isCurrent, output.connectedDevice != nil else { return false }
        var format = AudioStreamBasicDescription(mSampleRate: Double(Self.rate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: 8, mFramesPerPacket: 1,
            mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        guard AudioQueueNewOutput(&format, { _, _, _ in }, nil, nil, nil, 0, &queue) == noErr,
              let queue else { return false }
        var uid = output.uid as CFString
        let samples = Self.samples(for: target)
        let size = UInt32(samples.count * MemoryLayout<Float>.stride)
        var buffer: AudioQueueBufferRef?
        let bound = withUnsafePointer(to: &uid) {
            AudioQueueSetProperty(queue, kAudioQueueProperty_CurrentDevice, $0, UInt32(MemoryLayout<CFString>.size))
        }
        var selected: Unmanaged<CFString>?
        var length = UInt32(MemoryLayout<CFString>.size)
        guard bound == noErr, AudioQueueGetProperty(queue, kAudioQueueProperty_CurrentDevice, &selected, &length) == noErr,
              selected?.takeRetainedValue() as String? == output.uid,
              AudioQueueAllocateBuffer(queue, size, &buffer) == noErr, let buffer
        else { stop(); return false }
        samples.withUnsafeBytes { bytes in buffer.pointee.mAudioData.copyMemory(from: bytes.baseAddress!, byteCount: bytes.count) }
        buffer.pointee.mAudioDataByteSize = size
        guard AudioQueueEnqueueBuffer(queue, buffer, 0, nil) == noErr, output.isCurrent,
              output.connectedDevice != nil,
              AudioQueueStart(queue, nil) == noErr else { stop(); return false }
        return true
    }

    func stop() {
        guard let queue else { return }
        self.queue = nil
        AudioQueueDispose(queue, true)
    }

    deinit { stop() }
}
