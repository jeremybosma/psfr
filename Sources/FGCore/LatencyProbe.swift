import Foundation

/// Times one synthetic input against the picture: from the moment the input is handed to the session
/// to the first stream frame whose picture differs, and to the moment that frame is confirmed on the display.
/// It only means something when the picture is still before the input and the input moves it at once.
public final class LatencyProbe: @unchecked Sendable {
    public struct Result {
        public var decodedMs: Double?, displayedMs: Double?, stillBeforeMs: Double
        init(decodedMs: Double?, displayedMs: Double?, stillBeforeMs: Double) { self.decodedMs = decodedMs; self.displayedMs = displayedMs; self.stillBeforeMs = stillBeforeMs }
    }
    private let lock = NSLock()
    private var armedAt: Double?
    private var changedArrival: Double?
    private var shownAt: Double?
    private var lastChange = 0.0, stillBefore = 0.0
    /// For a picture that is never still (gameplay): how much recent new pictures differed, and the level that counts as the input's effect.
    private var recentMotion: [Double] = []
    private var motionThreshold: Double?
    public private(set) var motionBaseline = 0.0

    public init() {}

    /// How long the picture has been unchanged.
    public var stillFor: Double { lock.lock(); defer { lock.unlock() }; return Clock.now() - lastChange }

    public func arm() { lock.lock(); armedAt = Clock.now(); stillBefore = Clock.now() - lastChange; changedArrival = nil; shownAt = nil; lock.unlock() }

    /// Arms for a moving picture: the input's effect is the first new picture that differs far more than the pictures before it did.
    /// Returns false when the picture was already moving too much or too unevenly to tell.
    public func armMotion() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard recentMotion.count >= 12 else { return false }
        let s = recentMotion.sorted()
        motionBaseline = s[s.count / 2]
        guard s.last! < 6 else { return false }
        motionThreshold = max(3 * s.last!, motionBaseline + 3)
        armedAt = Clock.now(); stillBefore = 0; changedArrival = nil; shownAt = nil
        return true
    }

    func frame(arrival: Double, distinct: Bool, mad: Double? = nil) {
        guard distinct else { return }
        lock.lock(); defer { lock.unlock() }
        if let threshold = motionThreshold, let a = armedAt {
            if changedArrival == nil, arrival >= a, let mad, mad > threshold { changedArrival = arrival }
            return
        }
        if let mad { recentMotion.append(mad); if recentMotion.count > 20 { recentMotion.removeFirst() } }
        if let a = armedAt, changedArrival == nil, arrival >= a { changedArrival = arrival } else if armedAt == nil || changedArrival != nil { lastChange = arrival }
    }

    public func shown(arrival: Double, at time: Double) {
        lock.lock(); defer { lock.unlock() }
        if shownAt == nil, let c = changedArrival, arrival >= c { shownAt = time }
    }

    /// Waits up to `timeout` seconds for the changed frame to reach the display, then disarms.
    public func wait(timeout: Double) -> Result {
        let deadline = Clock.now() + timeout
        while Clock.now() < deadline {
            lock.lock(); let done = shownAt != nil; lock.unlock()
            if done { break }
            usleep(2000)
        }
        lock.lock(); defer { lock.unlock() }
        let a = armedAt ?? 0
        let r = Result(decodedMs: changedArrival.map { ($0 - a) * 1000 }, displayedMs: shownAt.map { ($0 - a) * 1000 }, stillBeforeMs: stillBefore * 1000)
        armedAt = nil; lastChange = Clock.now(); motionThreshold = nil; recentMotion.removeAll()
        return r
    }
}
