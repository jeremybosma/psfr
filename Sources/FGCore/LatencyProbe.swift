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

    public init() {}

    /// How long the picture has been unchanged.
    public var stillFor: Double { lock.lock(); defer { lock.unlock() }; return Clock.now() - lastChange }

    public func arm() { lock.lock(); armedAt = Clock.now(); stillBefore = Clock.now() - lastChange; changedArrival = nil; shownAt = nil; lock.unlock() }

    func frame(arrival: Double, distinct: Bool) {
        guard distinct else { return }
        lock.lock(); defer { lock.unlock() }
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
        armedAt = nil; lastChange = Clock.now()
        return r
    }
}
