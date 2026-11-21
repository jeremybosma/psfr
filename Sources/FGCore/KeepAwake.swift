import Foundation
import Metal

/// Whether the GPU is held at full clock speed for frame generation.
public enum GenerationSpeed: String, Codable, CaseIterable {
    /// Nothing extra. At one job per 33 ms the GPU clocks down between jobs and each takes about 17 ms at 1080p.
    case normal
    /// Trivial GPU work in the few milliseconds before each expected job, so the job starts at full speed (about 10 ms).
    case fast
    /// Trivial GPU work the whole time: the same speed when frames arrive unpredictably, for more power.
    case fastest
}

/// The interpolation model runs about 75% slower when the GPU has been idle for a few milliseconds (measured on an M5:
/// 9.8 ms back to back, 17.5 ms at one job per 33 ms). This keeps the GPU awake with tiny blits, timed around the jobs.
public final class GPUKeepAwake: @unchecked Sendable {
    private let lock = NSLock()
    private var mode = GenerationSpeed.normal
    private var from = Double.infinity, until = 0.0
    private var busy = false
    private var thread: Thread?
    private let queue: MTLCommandQueue?
    private let texture: MTLTexture?
    /// Seconds spent spinning, for reporting the duty cycle.
    public private(set) var activeSeconds = 0.0

    public init() {
        let device = MTLCreateSystemDefaultDevice()
        queue = device?.makeCommandQueue()
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 512, height: 512, mipmapped: true)
        d.usage = [.shaderRead, .renderTarget]
        texture = device?.makeTexture(descriptor: d)
    }

    public func setMode(_ m: GenerationSpeed) {
        lock.lock(); mode = m
        if m != .normal, thread == nil {
            let t = Thread { [weak self] in self?.loop() }
            t.name = "gpu.keepawake"; t.qualityOfService = .userInitiated
            thread = t; t.start()
        }
        lock.unlock()
    }

    /// The next generation job is expected at `time`; stay awake from shortly before it until it starts, or for at most 40 ms.
    public func expectJob(at time: Double) { lock.lock(); from = time - 0.012; until = time + 0.040; lock.unlock() }
    /// The awaited job has begun, so its window closes; a window for a later job is left alone.
    public func jobStarted() { lock.lock(); busy = true; if Clock.now() >= from { from = .infinity }; lock.unlock() }
    public func jobFinished() { lock.lock(); busy = false; lock.unlock() }
    /// Nothing is expected, for example after the stream stops or generation is switched off.
    public func idle() { lock.lock(); from = .infinity; until = 0; lock.unlock() }

    private func loop() {
        while true {
            lock.lock()
            let now = Clock.now()
            let m = mode
            let spin = !busy && (m == .fastest ? now < until : (m == .fast && now >= from && now < until))
            // With no job expected (nothing is streaming) there is nothing to time, so check far less often.
            let nothingExpected = from == .infinity && now >= until
            lock.unlock()
            guard spin, let queue, let texture, let cb = queue.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() else { usleep(m == .normal ? 50_000 : (nothingExpected ? 2_000 : 200)); continue }
            blit.generateMipmaps(for: texture); blit.endEncoding()
            cb.commit(); cb.waitUntilCompleted()
            let spent = Clock.now() - now
            lock.lock(); activeSeconds += spent; lock.unlock()
        }
    }
}
