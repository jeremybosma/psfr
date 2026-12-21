import CoreVideo
import Foundation

public struct ScheduledFrame {
    public let buffer: CVPixelBuffer
    /// Host time at which the frame should reach the display.
    public let target: Double
    public let generated: Bool
    /// Arrival time of the source frame this picture came from (the newer one for a generated frame).
    public let arrival: Double
    public let serial: Int
}

/// How much network jitter the pacer absorbs before a frame counts as late.
public enum Pacing: String, Codable {
    /// Covers 95% of measured arrival jitter, up to 25 ms: the most even motion.
    case smooth
    /// Covers the median jitter, up to 8 ms: less delay, more frames shown late on an uneven network.
    case responsive
}

/// Turns decoded stream frames into a paced queue of frames to present:
/// repeats are recognised, missing in-between frames are generated, and every frame gets a display deadline.
public final class FramePipeline {
    public let stats = PipelineStats()
    public let probe = LatencyProbe()
    public var onVerdict: ((Int, FrameVerdict) -> Void)?

    private let lock = NSLock()
    private var queue: [ScheduledFrame] = []
    private var serial = 0
    private var enhancement: Bool
    private var outputFPS: Double
    private var inferenceScale: Double
    private var pacing = Pacing.smooth
    private var generate = true
    private let keepAwake = GPUKeepAwake()
    private var maxQueue: Int { outputFPS > 90 ? 14 : 6 }
    /// How long a new picture waits for the generated frames shown before it.
    private var hold = 1.0 / 60
    private var interpolator3: VTInterpolator?

    private let ingestLock = NSLock()
    private let detector = CadenceDetector()
    private var offsets: [(arrival: Double, offset: Double)] = []
    private var previous: (buffer: CVPixelBuffer, media: Double, target: Double, index: Int)?
    private var delay = 0.0
    private var lastInterpolationGap = 0.0
    private var lastRealEnqueue = 0.0
    private var interpolationEstimate = 0.012
    private var recentInterpolation: [Double] = []

    private var interpolator: VTInterpolator?
    private var interpolatorPending = false
    private var jobs: AsyncStream<Job>.Continuation?
    private var pendingJobs = 0
    private var generation = 0

    private var lastSelection: (vsync: Double, target: Double)?
    private var presentLead = 0.0
    /// How long before its target a frame may be shown when every refresh needs one; nil for the usual half refresh.
    var earlyLimit: Double?
    private var latestSourceBuffer: CVPixelBuffer?
    private var latestPresentedBuffer: CVPixelBuffer?
    private var latestGeneratedSet: [CVPixelBuffer] = []
    private var traceRing: [[String: Any]] = []

    private struct Job { let previous: CVPixelBuffer; let current: CVPixelBuffer; let target: Double; let targets: [Double]; let phases: [Float]; let arrival: Double; let generation: Int }

    public init(enhancement: Bool = true, outputFPS: Double = 60, inferenceScale: Double = 1) {
        self.enhancement = enhancement; self.outputFPS = outputFPS; self.inferenceScale = inferenceScale
        stats.update { $0.enhancement = enhancement; $0.targetFPS = outputFPS }
        let stream = AsyncStream<Job> { self.jobs = $0 }
        Task.detached(priority: .userInitiated) { [weak self] in
            for await job in stream { await self?.run(job) }
        }
    }

    deinit { jobs?.finish() }

    public var isEnhancementOn: Bool { lock.lock(); defer { lock.unlock() }; return enhancement }
    public var latestSource: CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return latestSourceBuffer }
    public var latestPresented: CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return latestPresentedBuffer }
    /// The last frames received, oldest first: arrival time, stream index, verdict, and encoded size.
    public var trace: [[String: Any]] { lock.lock(); defer { lock.unlock() }; return traceRing }
    /// The most recent generated frame between the two real frames it was made from: [previous, generated, current].
    public var latestGenerated: [CVPixelBuffer] { lock.lock(); defer { lock.unlock() }; return latestGeneratedSet }

    public func setEnhancement(_ on: Bool) {
        lock.lock()
        let changed = enhancement != on
        enhancement = on
        if changed { queue.removeAll(); generation += 1; lastSelection = nil }
        lock.unlock()
        if changed { resetTimeline(countReset: false) }
        stats.update { $0.enhancement = on }
    }

    /// With generation off and enhancement on, real frames are still paced through the jitter buffer but nothing is generated.
    /// It exists to measure the buffer's effect apart from generation's.
    public func setGeneration(_ on: Bool) { ingestLock.lock(); generate = on; ingestLock.unlock(); stats.update { $0.generation = on } }

    public func setGenerationSpeed(_ s: GenerationSpeed) {
        keepAwake.setMode(s)
        ingestLock.lock(); recentInterpolation.removeAll(); ingestLock.unlock()
        stats.update { $0.generationSpeed = s.rawValue }
    }

    public func setPacing(_ p: Pacing) { ingestLock.lock(); pacing = p; ingestLock.unlock(); stats.update { $0.pacing = p.rawValue } }

    public func setInferenceScale(_ scale: Double) {
        ingestLock.lock(); inferenceScale = scale; interpolator = nil; interpolator3 = nil; recentInterpolation.removeAll(); ingestLock.unlock()
    }

    /// 60, or 120 on a 120 Hz display: a 30 FPS game then gets three generated frames per picture and a 60 FPS game one.
    public func setOutputFPS(_ fps: Double) {
        lock.lock(); queue.removeAll(); generation += 1; lastSelection = nil; lock.unlock()
        ingestLock.lock(); outputFPS = fps; hold = 1 / fps; interpolator = nil; interpolator3 = nil; recentInterpolation.removeAll(); offsets.removeAll(); previous = nil; ingestLock.unlock()
        stats.update { $0.targetFPS = fps }
    }

    /// Clears all history after a stream discontinuity, so nothing is interpolated across it and no stale frame is shown.
    public func discontinuity() {
        lock.lock(); queue.removeAll(); generation += 1; lastSelection = nil; lock.unlock()
        ingestLock.lock(); detector.reset(); ingestLock.unlock()
        resetTimeline(countReset: true)
    }

    private func resetTimeline(countReset: Bool) {
        ingestLock.lock()
        offsets.removeAll(); previous = nil
        interpolator?.resetHistory()
        ingestLock.unlock()
        if countReset { stats.update { $0.timelineResets += 1 } }
    }

    // MARK: Ingest

    public func ingest(_ buffer: CVPixelBuffer, context: FrameContext) {
        ingestLock.lock(); defer { ingestLock.unlock() }
        let t0 = Clock.now()
        let verdict = detector.classify(buffer)
        stats.sample("cadence", ms: (Clock.now() - t0) * 1000)
        stats.received(at: context.arrival, distinct: verdict.distinct, interval: 1 / context.streamFPS)
        probe.frame(arrival: context.arrival, distinct: verdict.distinct, mad: verdict.difference.map { Double($0.mad) })
        onVerdict?(context.index, verdict)
        lock.lock()
        traceRing.append(["t_ms": (context.arrival * 1000).rounded() , "index": context.index, "distinct": verdict.distinct, "cut": verdict.sceneCut, "bytes": context.encodedBytes,
                          "score": Double(verdict.difference?.maxTile ?? -1), "mad": Double(verdict.difference?.mad ?? -1)])
        if traceRing.count > 600 { traceRing.removeFirst() }
        lock.unlock()
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        lock.lock(); latestSourceBuffer = buffer; let enhance = enhancement; lock.unlock()
        stats.update { $0.width = width; $0.height = height; $0.cadencePattern = self.detector.pattern.rawValue; $0.cadenceThreshold = Double(self.detector.threshold) }

        guard enhance else {
            enqueue(buffer, target: context.arrival, generated: false, arrival: context.arrival)
            return
        }
        prepareInterpolator(width: width, height: height)
        guard verdict.distinct else {
            // A long run of "repeats" still refreshes the picture, so a misread slow fade can never freeze the image.
            if context.arrival - lastRealEnqueue > 0.25 {
                lastRealEnqueue = context.arrival
                enqueue(buffer, target: context.arrival + delay, generated: false, arrival: context.arrival)
            }
            return
        }

        let period = 1 / outputFPS
        let media = Double(context.index) / context.streamFPS
        let offset = context.arrival - media
        var reset = offsets.isEmpty
        if let minOffset = offsets.map({ $0.offset }).min(), abs(offset - minOffset) > 0.12 { reset = true }
        if let p = previous, context.index <= p.index { reset = true }
        if reset {
            offsets.removeAll(); previous = nil
            if detector.pattern != .native { lastInterpolationGap = context.arrival }
            stats.update { $0.timelineResets += 1 }
        }
        offsets.append((context.arrival, offset))
        offsets.removeAll { $0.arrival < context.arrival - 1.5 }
        let minOffset = offsets.map { $0.offset }.min()!
        stats.sample("jitter", ms: (offset - minOffset) * 1000)
        let jitters = offsets.map { $0.offset - minOffset }.sorted()
        let (percentile, cap) = pacing == .smooth ? (0.95, 0.025) : (0.5, 0.008)
        let jitterMargin = min(cap, max(0.001, jitters[min(jitters.count - 1, Int(Double(jitters.count) * percentile))]))
        let interpolating = context.arrival - lastInterpolationGap < 1.0
        lock.lock(); let lead = presentLead; earlyLimit = interpolating && pacing == .responsive ? 0.002 : nil; lock.unlock()
        let wanted = (interpolating ? hold + interpolationEstimate : 0) + jitterMargin + lead + 0.002
        delay = reset ? wanted : delay + min(0.002, max(-0.0005, wanted - delay))
        let target = media + minOffset + delay

        if verdict.sceneCut {
            stats.update { $0.sceneCuts += 1 }
            interpolator?.resetHistory()
        } else if let p = previous {
            let gap = Int(((media - p.media) / period).rounded())
            let fast = outputFPS > 90
            if gap >= 2, gap <= (fast ? 8 : 4), generate {
                lastInterpolationGap = context.arrival
                // At 120 FPS output a picture held for four or more output frames gets three in-between frames; anything else gets the halfway frame.
                let phases: [Float] = fast && gap >= 4 && interpolator3 != nil ? [0.25, 0.5, 0.75] : [0.5]
                let slots = phases.map { fast ? max(1, Int((Double(gap) * Double(1 - $0)).rounded())) : 1 }
                hold = Double(slots[0]) * period
                submit(Job(previous: p.buffer, current: buffer, target: target - hold, targets: slots.map { target - Double($0) * period }, phases: phases, arrival: context.arrival, generation: currentGeneration()))
                keepAwake.expectJob(at: context.arrival + Double(gap) * period)
            } else if gap > (fast ? 8 : 4) {
                interpolator?.resetHistory()
            }
        }
        lastRealEnqueue = context.arrival
        enqueue(buffer, target: target, generated: false, arrival: context.arrival)
        previous = (buffer, media, target, context.index)
        let d = delay
        stats.update { $0.targetDelayMs = d * 1000; $0.jitterMarginMs = jitterMargin * 1000 }
    }

    private func currentGeneration() -> Int { lock.lock(); defer { lock.unlock() }; return generation }

    private func prepareInterpolator(width: Int, height: Int) {
        if let i = interpolator, i.width == width, i.height == height { return }
        guard !interpolatorPending else { return }
        interpolatorPending = true
        let scale = inferenceScale, fast = outputFPS > 90
        // Model loading can take longer than a frame, so it never runs on the decode path.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let made = try? VTInterpolator(width: width, height: height, inferenceScale: scale)
            let made3 = fast ? try? VTInterpolator(width: width, height: height, inferenceScale: scale, frames: 3) : nil
            guard let self else { return }
            self.ingestLock.lock()
            // A setting changed while the model was loading: drop this one and load again on the next frame.
            guard self.inferenceScale == scale, (self.outputFPS > 90) == fast else { self.interpolatorPending = false; self.ingestLock.unlock(); return }
            self.interpolator = made
            self.interpolator3 = made3
            self.interpolatorPending = made == nil
            self.ingestLock.unlock()
            self.stats.update {
                $0.interpolator = made == nil ? "unavailable" : "VTLowLatencyFrameInterpolation"
                $0.inferenceWidth = made?.inferenceWidth ?? 0; $0.inferenceHeight = made?.inferenceHeight ?? 0
            }
        }
    }

    private func submit(_ job: Job) {
        guard interpolator != nil else { return }
        lock.lock()
        let busy = pendingJobs >= 2
        if !busy { pendingJobs += 1 }
        lock.unlock()
        // A backlog means generation cannot keep up; skipping keeps delay bounded.
        if busy { stats.update { $0.generatedFailed += 1 }; return }
        jobs?.yield(job)
    }

    private func run(_ job: Job) async {
        defer { jobFinished() }
        guard let engine = currentEngine(frames: job.phases.count), job.generation == currentGeneration() else { return }
        let start = Clock.now()
        if start > job.target + 0.5 / outputFPS { stats.update { $0.generatedLate += 1; $0.generatedFailed += 1 }; return }
        do {
            keepAwake.jobStarted()
            defer { keepAwake.jobFinished() }
            let outs = try await engine.interpolate(previous: job.previous, current: job.current, phases: job.phases)
            stats.sample("conform", ms: engine.lastConformMs); stats.sample("process", ms: engine.lastProcessMs)
            let done = Clock.now()
            let ms = (done - start) * 1000
            for t in job.targets { stats.generated(at: done, ms: ms, late: done > t) }
            recordInterpolation(seconds: ms / 1000)
            guard job.generation == currentGeneration() else { return }
            setLatestGenerated([job.previous, outs[outs.count / 2], job.current])
            for (out, t) in zip(outs, job.targets) { enqueue(out, target: t, generated: true, arrival: job.arrival) }
        } catch {
            stats.update { $0.generatedFailed += 1 }
        }
    }

    private func setLatestGenerated(_ set: [CVPixelBuffer]) { lock.lock(); latestGeneratedSet = set; lock.unlock() }

    private func jobFinished() { lock.lock(); pendingJobs -= 1; lock.unlock() }

    private func currentEngine(frames: Int) -> VTInterpolator? { ingestLock.lock(); defer { ingestLock.unlock() }; return frames == 3 ? interpolator3 : interpolator }

    private func recordInterpolation(seconds: Double) {
        ingestLock.lock(); defer { ingestLock.unlock() }
        recentInterpolation.append(seconds)
        if recentInterpolation.count > 60 { recentInterpolation.removeFirst() }
        let sorted = recentInterpolation.sorted()
        interpolationEstimate = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))] + 0.0015
    }

    func enqueue(_ buffer: CVPixelBuffer, target: Double, generated: Bool, arrival: Double) {
        lock.lock(); defer { lock.unlock() }
        if generated, let lastSelection, target <= lastSelection.target {
            stats.update { $0.droppedLate += 1 }
            return
        }
        serial += 1
        let f = ScheduledFrame(buffer: buffer, target: target, generated: generated, arrival: arrival, serial: serial)
        let i = queue.firstIndex { $0.target > target } ?? queue.count
        queue.insert(f, at: i)
        if queue.count > maxQueue {
            let drop = queue.count - 2
            queue.removeFirst(drop)
            stats.update { $0.droppedOverflow += drop }
        }
    }

    // MARK: Presentation

    /// How far ahead of its display time the presenter must pick a frame. A generated frame has to be ready this early, so it is part of the delay budget.
    public func setPresentLead(_ seconds: Double) {
        lock.lock()
        let v = min(0.05, max(0, seconds))
        presentLead = v > presentLead ? v : presentLead * 0.995 + v * 0.005
        lock.unlock()
        stats.sample("lead", ms: seconds * 1000)
    }

    /// Returns the frame to show at the display refresh that will be visible at `vsync`, or nil to keep the current picture.
    public func dequeue(vsync: Double, refreshInterval: Double) -> ScheduledFrame? {
        lock.lock(); defer { lock.unlock() }
        var dropped = 0
        let ticksPerFrame = enhancement ? max(1, Int((1 / outputFPS / refreshInterval).rounded())) : 1
        // A frame may be shown up to half a refresh before its target. When every refresh needs a frame (60 FPS on a 60 Hz display), a generated
        // one that is not finished by then has no second refresh to go to: the real frame after it takes its place. Smooth pacing's jitter margin
        // covers those milliseconds; Responsive's is used up by every second frame, so it asks no earlier than the fixed 2 ms in the delay budget.
        let early = ticksPerFrame == 1 ? min(0.5, (earlyLimit ?? .infinity) / refreshInterval) : 0.5
        while queue.count >= 2, queue[1].target <= vsync + min(0.25, early) * refreshInterval { queue.removeFirst(); dropped += 1 }
        if dropped > 0 { stats.update { $0.droppedLate += dropped } }
        guard let head = queue.first else {
            stats.update { $0.queueDepth = 0 }
            return nil
        }
        let ticksSince = lastSelection.map { Int(((vsync - $0.vsync) / refreshInterval).rounded()) } ?? Int.max
        let lateness = vsync - head.target
        // Staying exactly on cadence gets a little slack, so a deadline drifting across a refresh boundary costs one hiccup rather than a run of them.
        let slack = ticksSince == ticksPerFrame ? early + 0.1 : early
        let due = (ticksSince >= ticksPerFrame && lateness >= -slack * refreshInterval) || (ticksSince >= 1 && lateness > 0.9 * refreshInterval)
        let depth = queue.count
        stats.update { $0.queueDepth = depth }
        guard due else { return nil }
        queue.removeFirst()
        lastSelection = (vsync, head.target)
        latestPresentedBuffer = head.buffer
        return head
    }
}
