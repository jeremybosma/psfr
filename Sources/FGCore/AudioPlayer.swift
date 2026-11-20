import AVFoundation
import Foundation

public struct AudioStatus: Codable {
    public var running = false
    public var sampleRate = 0.0
    public var channels = 0
    public var bufferedMs = 0.0
    public var targetMs = 0.0
    public var underruns = 0
    public var framesDropped = 0
    public var framesInserted = 0
    public var hardResyncs = 0
    public var framesReceived = 0
    public init() {}
}

/// Plays the stream's PCM audio through a small ring buffer whose depth follows the video pipeline's delay,
/// so sound stays aligned with the picture and its latency cannot grow without bound.
public final class AudioPlayer {
    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private let lock = NSLock()
    private var ring: [Int16] = []
    private var readIndex = 0, writeIndex = 0, filled = 0
    private var capacityFrames = 0
    private var channels = 2
    private var rate = 48000.0
    private var targetFrames = 1440
    private var primed = false
    private var status = AudioStatus()
    private var smoothedFill = 0.0
    public var baseBufferMs = 30.0
    public var muted = false

    public init() {}

    public func configure(channels: Int, sampleRate: Double) {
        stop()
        lock.lock()
        self.channels = max(1, channels); rate = sampleRate
        capacityFrames = Int(sampleRate)
        ring = [Int16](repeating: 0, count: capacityFrames * self.channels)
        readIndex = 0; writeIndex = 0; filled = 0; primed = false
        status = AudioStatus(); status.sampleRate = sampleRate; status.channels = channels
        lock.unlock()
        setVideoDelay(seconds: 0)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else { return }
        let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, bufferList -> OSStatus in
            self?.render(Int(frameCount), UnsafeMutableAudioBufferListPointer(bufferList))
            return noErr
        }
        source = node
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        do { try engine.start(); lock.lock(); status.running = true; lock.unlock() } catch { lock.lock(); status.running = false; lock.unlock() }
    }

    public func stop() {
        if engine.isRunning { engine.stop() }
        if let s = source { engine.detach(s); source = nil }
        lock.lock(); status.running = false; filled = 0; readIndex = 0; writeIndex = 0; primed = false; lock.unlock()
    }

    /// Audio is held back by the same delay the video pipeline adds, plus a small jitter buffer.
    public func setVideoDelay(seconds: Double) {
        lock.lock()
        targetFrames = Int((baseBufferMs / 1000 + max(0, seconds)) * rate)
        status.targetMs = Double(targetFrames) / rate * 1000
        lock.unlock()
    }

    public func push(_ samples: UnsafePointer<Int16>, frames: Int) {
        lock.lock(); defer { lock.unlock() }
        guard capacityFrames > 0 else { return }
        status.framesReceived += frames
        var n = frames
        if filled + n > capacityFrames { n = capacityFrames - filled }
        for i in 0..<(n * channels) {
            ring[writeIndex] = samples[i]
            writeIndex = (writeIndex + 1) % ring.count
        }
        filled += n
        // Far too much buffered means latency crept in (for example after a stall): jump back to the target.
        let limit = targetFrames + Int(rate * 0.12)
        if filled > limit {
            let drop = filled - targetFrames
            readIndex = (readIndex + drop * channels) % ring.count
            filled -= drop
            status.framesDropped += drop; status.hardResyncs += 1
        }
    }

    private func render(_ frames: Int, _ out: UnsafeMutableAudioBufferListPointer) {
        lock.lock(); defer { lock.unlock() }
        let left = out[0].mData!.assumingMemoryBound(to: Float.self)
        let right = out.count > 1 ? out[1].mData!.assumingMemoryBound(to: Float.self) : left
        if !primed, filled >= targetFrames { primed = true }
        guard primed, filled > 0 else {
            for i in 0..<frames { left[i] = 0; right[i] = 0 }
            return
        }
        smoothedFill += (Double(filled) - smoothedFill) * 0.02
        // Clock drift between console and Mac is absorbed one sample frame at a time, which is inaudible.
        // The further the buffer is from its target, the more often one frame is skipped or repeated: at most 1 in 64 (about 1.5%).
        let error = smoothedFill - Double(targetFrames)
        let slack = rate * 0.008
        let every = abs(error) > 4 * slack ? 64 : (abs(error) > slack ? 256 : 0)
        let direction = error > 0 ? 1 : -1
        let gain: Float = muted ? 0 : 1.0 / 32768
        var produced = 0
        while produced < frames, filled > 0 {
            let l = ring[readIndex], r = channels > 1 ? ring[readIndex + 1] : l
            left[produced] = Float(l) * gain; right[produced] = Float(r) * gain
            produced += 1
            let correct = every > 0 && produced % every == 0
            if correct, direction < 0, produced < frames {
                left[produced] = Float(l) * gain; right[produced] = Float(r) * gain
                produced += 1
                status.framesInserted += 1
            }
            readIndex = (readIndex + channels) % ring.count
            filled -= 1
            if correct, direction > 0, filled > 0 { readIndex = (readIndex + channels) % ring.count; filled -= 1; status.framesDropped += 1 }
        }
        if produced < frames {
            for i in produced..<frames { left[i] = 0; right[i] = 0 }
            status.underruns += 1
            primed = false
        }
        status.bufferedMs = Double(filled) / rate * 1000
    }

    public var snapshot: AudioStatus { lock.lock(); defer { lock.unlock() }; var s = status; s.bufferedMs = Double(filled) / rate * 1000; return s }
}
