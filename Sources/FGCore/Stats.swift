import Foundation

/// A bounded series of samples with percentile summaries.
public struct Series: Codable {
    public var count = 0
    public var mean = 0.0, p50 = 0.0, p80 = 0.0, p90 = 0.0, p95 = 0.0, p99 = 0.0, max = 0.0, min = 0.0
    public init(_ v: [Double]) {
        guard !v.isEmpty else { return }
        let s = v.sorted()
        count = s.count
        mean = s.reduce(0, +) / Double(s.count)
        p50 = s[s.count / 2]
        p80 = s[Swift.min(s.count - 1, Int(Double(s.count) * 0.80))]
        p90 = s[Swift.min(s.count - 1, Int(Double(s.count) * 0.90))]
        p95 = s[Swift.min(s.count - 1, Int(Double(s.count) * 0.95))]
        p99 = s[Swift.min(s.count - 1, Int(Double(s.count) * 0.99))]
        max = s.last!; min = s.first!
    }
}

public struct StatsSnapshot: Codable {
    public var uptimeSeconds = 0.0
    public var enhancement = false
    public var targetFPS = 60.0
    public var displayRefreshHz = 0.0
    public var width = 0, height = 0
    public var inferenceWidth = 0, inferenceHeight = 0
    public var interpolator = "none"
    public var pacing = "smooth"
    public var generationSpeed = "fast"
    /// How long after the display link fires the frame is chosen, in refreshes; it steps down if frames miss their refresh.
    public var presentChooseAfter = 0.0
    public var scaling = "standard"
    /// False only in the measurement mode that paces real frames through the buffer without generating any.
    public var generation = true
    public var cadencePattern = "unknown"
    public var cadenceThreshold = 0.0
    // Rates over the last second.
    public var streamFPS = 0.0
    public var distinctFPS = 0.0
    public var generatedFPS = 0.0
    public var submittedFPS = 0.0
    public var presentedFPS = 0.0
    // Lifetime counters.
    public var framesReceived = 0
    public var framesDistinct = 0
    public var framesRepeated = 0
    public var framesGenerated = 0
    public var generatedLate = 0
    public var generatedFailed = 0
    public var framesSubmitted = 0
    public var framesSubmittedGenerated = 0
    public var framesPresentedConfirmed = 0
    public var framesPresentedGenerated = 0
    public var droppedLate = 0
    public var droppedOverflow = 0
    public var sceneCuts = 0
    public var timelineResets = 0
    public var networkFramesLost = 0
    /// Stalls in the stream arriving: the last minute, and counts since the session began.
    public var link = LinkHealth()
    public var linkStalls = 0, linkLongStalls = 0
    public var decodeErrors = 0
    /// Frames libchiaki could not rebuild from the packets that arrived.
    public var fecFailures = 0
    public var queueDepth = 0
    public var targetDelayMs = 0.0
    public var jitterMarginMs = 0.0
    // Distributions over the recent window (about the last 10 seconds), milliseconds.
    public var presentIntervalMs = Series([])
    public var presentIntervalOutliers = 0
    /// From handing the frame to Metal until the display showed it, GPU time for the draw, and commit until the GPU finished.
    public var commitToDisplayMs = Series([]), renderGPUMs = Series([]), commitToRenderedMs = Series([])
    /// Generation time split into preparing inputs (copies, scaling) and the model itself.
    public var interpolationPrepareMs = Series([]), interpolationModelMs = Series([])
    public var presentIntervalSamples = 0
    public var softwareDelayMs = Series([])
    public var interpolationMs = Series([])
    public var cadenceAnalysisMs = Series([])
    public var decodeMs = Series([])
    public var arrivalIntervalMs = Series([])
    public var distinctIntervalMs = Series([])
    public var displayTickMs = Series([])
    /// How long before its display time the presenter is asked for a frame.
    public var presentLeadMs = Series([])
    /// Confirmed display time minus the time the frame was aimed at.
    public var presentErrorMs = Series([])
    /// How much later than the steadiest recent delivery each new picture arrived.
    public var arrivalJitterMs = Series([])
    /// From a physical controller's event to this app handling it.
    public var controllerLagMs = Series([])
    /// Diagnostic only (FG_MEASURE_MAIN): how long work queued on the main thread waited.
    public var mainThreadLagMs = Series([])
    public init() {}
}

public final class PipelineStats {
    private let lock = NSLock()
    private var snap = StatsSnapshot()
    private var start = Clock.now()
    private var events: [String: [Double]] = [:]
    private var series: [String: [Double]] = [:]
    private var lastPresented: Double?
    private var lastArrival: Double?
    private var lastDistinct: Double?
    private var linkMonitor = LinkMonitor()
    private let keep = 1200

    public init() {}

    public func reset() {
        lock.lock(); defer { lock.unlock() }
        let keepStatic = snap
        snap = StatsSnapshot(); linkMonitor.reset()
        snap.enhancement = keepStatic.enhancement; snap.targetFPS = keepStatic.targetFPS
        snap.displayRefreshHz = keepStatic.displayRefreshHz; snap.width = keepStatic.width; snap.height = keepStatic.height
        snap.inferenceWidth = keepStatic.inferenceWidth; snap.inferenceHeight = keepStatic.inferenceHeight
        snap.interpolator = keepStatic.interpolator; snap.pacing = keepStatic.pacing; snap.generation = keepStatic.generation; snap.generationSpeed = keepStatic.generationSpeed; snap.presentChooseAfter = keepStatic.presentChooseAfter
        // The audio buffer follows the target delay, so clearing the measurements must not clear it.
        snap.targetDelayMs = keepStatic.targetDelayMs; snap.jitterMarginMs = keepStatic.jitterMarginMs; snap.scaling = keepStatic.scaling
        events.removeAll(); series.removeAll(); lastPresented = nil; lastArrival = nil; lastDistinct = nil
        start = Clock.now()
    }

    public func update(_ f: (inout StatsSnapshot) -> Void) { lock.lock(); f(&snap); lock.unlock() }

    private func mark(_ name: String, _ t: Double) {
        var e = events[name, default: []]
        e.append(t)
        if e.count > 400 { e.removeFirst(e.count - 400) }
        events[name] = e
    }

    private func add(_ name: String, _ v: Double) {
        var s = series[name, default: []]
        s.append(v)
        if s.count > keep { s.removeFirst(s.count - keep) }
        series[name] = s
    }

    public func sample(_ name: String, ms: Double) { lock.lock(); add(name, ms); lock.unlock() }

    public func received(at t: Double, distinct: Bool, interval: Double = 1.0 / 60) {
        lock.lock(); defer { lock.unlock() }
        snap.framesReceived += 1
        linkMonitor.frame(at: t, interval: interval)
        mark("stream", t)
        if let l = lastArrival { add("arrival", (t - l) * 1000) }
        lastArrival = t
        if distinct {
            snap.framesDistinct += 1
            mark("distinct", t)
            if let l = lastDistinct { add("distinctInterval", (t - l) * 1000) }
            lastDistinct = t
        } else { snap.framesRepeated += 1 }
    }

    public func generated(at t: Double, ms: Double, late: Bool) {
        lock.lock(); defer { lock.unlock() }
        snap.framesGenerated += 1
        if late { snap.generatedLate += 1 }
        mark("generated", t); add("interp", ms)
    }

    public func submitted(at t: Double, generated: Bool) {
        lock.lock(); defer { lock.unlock() }
        snap.framesSubmitted += 1
        if generated { snap.framesSubmittedGenerated += 1 }
        mark("submitted", t)
    }

    /// Called from the drawable's presented handler with the time the frame actually reached the display.
    public func presented(at t: Double, generated: Bool, arrival: Double?) {
        lock.lock(); defer { lock.unlock() }
        snap.framesPresentedConfirmed += 1
        if generated { snap.framesPresentedGenerated += 1 }
        mark("presented", t)
        if let l = lastPresented, t > l { add("presentInterval", (t - l) * 1000) }
        lastPresented = t
        if let a = arrival, !generated { add("delay", (t - a) * 1000) }
    }

    public func snapshot() -> StatsSnapshot {
        lock.lock(); defer { lock.unlock() }
        let now = Clock.now()
        var s = snap
        s.uptimeSeconds = now - start
        s.link = linkMonitor.health(at: now); s.linkStalls = linkMonitor.total; s.linkLongStalls = linkMonitor.totalLong
        func rate(_ n: String) -> Double { Double(events[n, default: []].filter { $0 > now - 1 }.count) }
        s.streamFPS = rate("stream"); s.distinctFPS = rate("distinct"); s.generatedFPS = rate("generated")
        s.submittedFPS = rate("submitted"); s.presentedFPS = rate("presented")
        let pi = series["presentInterval", default: []]
        s.presentIntervalMs = Series(pi)
        // The expected interval is the most common one; an outlier deviates from it by more than a quarter.
        let expected = Series(pi).p50
        s.presentIntervalSamples = pi.count
        s.presentIntervalOutliers = pi.filter { abs($0 - expected) > expected * 0.25 }.count
        s.softwareDelayMs = Series(series["delay", default: []])
        s.interpolationMs = Series(series["interp", default: []])
        s.interpolationPrepareMs = Series(series["conform", default: []]); s.interpolationModelMs = Series(series["process", default: []])
        s.cadenceAnalysisMs = Series(series["cadence", default: []])
        s.decodeMs = Series(series["decode", default: []])
        s.arrivalIntervalMs = Series(series["arrival", default: []])
        s.distinctIntervalMs = Series(series["distinctInterval", default: []])
        s.displayTickMs = Series(series["tick", default: []])
        s.presentLeadMs = Series(series["lead", default: []])
        s.presentErrorMs = Series(series["presentError", default: []])
        s.commitToDisplayMs = Series(series["commitToGlass", default: []]); s.renderGPUMs = Series(series["gpuRender", default: []]); s.commitToRenderedMs = Series(series["commitToGpuDone", default: []])
        s.arrivalJitterMs = Series(series["jitter", default: []])
        s.controllerLagMs = Series(series["padLag", default: []]); s.mainThreadLagMs = Series(series["mainLag", default: []])
        return s
    }
}
