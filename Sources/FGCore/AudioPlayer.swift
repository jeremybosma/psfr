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
    /// Times the output was reopened because the Mac's sound output changed.
    public var outputRestarts = 0
    public var outputLatencyMs = 0.0
    public init() {}
}

/// Plays the stream's PCM audio through a small ring buffer whose depth follows the video pipeline's delay,
/// so sound stays aligned with the picture and its latency cannot grow without bound.
public final class AudioPlayer {
    /// Opening, closing and reopening the output happen one after another here, never on the thread that delivers sound.
    private let control = DispatchQueue(label: "audio.output", qos: .userInitiated)
    private let makeOutput: () -> AudioOutput
    private let settle: Double, retryDelays: [Double], restartLimit: (count: Int, seconds: Double)
    private var output: AudioOutput?
    private var wanted = false
    private var check: DispatchWorkItem?
    private var restarts: [Double] = []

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
    private var videoDelay = 0.0, outputLatency = 0.0
    public var baseBufferMs = 30.0
    public var muted = false

    public convenience init() { self.init(makeOutput: { EngineOutput() }) }

    /// One change of output is reported several times, so it is acted on once it has been quiet for `settle` seconds.
    init(makeOutput: @escaping () -> AudioOutput, settle: Double = 0.15, retryDelays: [Double] = [0.25, 0.5, 1, 2, 4], restartLimit: (count: Int, seconds: Double) = (4, 10)) {
        self.makeOutput = makeOutput; self.settle = settle; self.retryDelays = retryDelays; self.restartLimit = restartLimit
    }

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
        control.async { self.wanted = true; self.restarts.removeAll(); self.open(attempt: 0) }
    }

    public func stop() {
        control.async { self.wanted = false; self.check?.cancel(); self.close() }
        lock.lock(); status.running = false; filled = 0; readIndex = 0; writeIndex = 0; primed = false; lock.unlock()
    }

    /// Waits until everything asked of the output so far has happened.
    func flush() { control.sync {} }

    private func close() {
        output?.onChange = nil
        output?.stop()
        output = nil
    }

    private func open(attempt: Int) {
        close()
        let next = makeOutput()
        next.onChange = { [weak self, weak next] in
            guard let self, let next else { return }
            self.control.async { if self.output === next { self.recheck(after: self.settle) } }
        }
        output = next
        lock.lock(); let rate = rate; lock.unlock()
        let started = (try? next.start(sampleRate: rate) { [weak self] in self?.render($0, $1) }) != nil
        setLatency(started ? next.latency : 0)
        lock.lock()
        // Sound that arrived while nothing played would now be heard late.
        if filled > targetFrames { discard(filled - targetFrames) }
        primed = false; smoothedFill = Double(targetFrames)
        status.running = started
        lock.unlock()
        // Without a usable output this gives up after the last delay; the next change of output starts it again.
        if !started, attempt < retryDelays.count { recheck(after: retryDelays[attempt], attempt: attempt + 1) }
    }

    /// Reopens the output if sound stopped or still plays on the previous device. Reopening can itself report a change,
    /// so nothing happens while the output is fine, and repeated restarts are spread out.
    private func recheck(after delay: Double, attempt: Int = 0) {
        check?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.wanted else { return }
            // Usually the system moves a playing output to the new device by itself; only the wait has to follow then.
            if let output = self.output, output.isCurrent { self.setLatency(output.latency); return }
            let now = Clock.now()
            self.restarts.removeAll { $0 < now - self.restartLimit.seconds }
            if attempt == 0, self.restarts.count >= self.restartLimit.count {
                self.recheck(after: self.restarts[0] + self.restartLimit.seconds - now + 0.01)
                return
            }
            if attempt == 0 { self.restarts.append(now) }
            self.lock.lock(); self.status.outputRestarts += 1; self.lock.unlock()
            self.open(attempt: attempt)
        }
        check = item
        control.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func setLatency(_ seconds: Double) {
        lock.lock()
        outputLatency = seconds; status.outputLatencyMs = seconds * 1000
        updateTarget()
        lock.unlock()
    }

    /// Audio is held back by the same delay the video pipeline adds, plus a small jitter buffer.
    public func setVideoDelay(seconds: Double) {
        lock.lock()
        videoDelay = max(0, seconds)
        updateTarget()
        lock.unlock()
    }

    /// Wireless headphones play sound 100 ms or more after they get it. What they add beyond an ordinary output is taken off the wait,
    /// but not below 60 ms: over Wi-Fi sound arrives with gaps of about 50 ms, and with less in hand it was measured to drop out.
    private func updateTarget() {
        let wait = baseBufferMs / 1000 + videoDelay, extra = max(0, outputLatency - 0.03)
        targetFrames = Int(max(wait - extra, min(wait, 0.06)) * rate)
        status.targetMs = Double(targetFrames) / rate * 1000
    }

    private func discard(_ frames: Int) {
        readIndex = (readIndex + frames * channels) % ring.count
        filled -= frames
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
            discard(drop)
            if status.running { status.framesDropped += drop; status.hardResyncs += 1 }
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
