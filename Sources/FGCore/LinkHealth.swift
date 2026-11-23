import Foundation

/// How steadily the stream has been arriving over the last minute.
public struct LinkHealth: Equatable, Sendable, Codable {
    /// Frames that arrived more than 25 ms after they were due, and those more than 100 ms after.
    public var stalls = 0, longStalls = 0
    public var longestMs = 0.0
    /// True once the stalls are frequent enough to see and hear; it clears only when the link has been calm again.
    public var poor = false
    public init() {}
}

/// Counts stalls from frame arrival times. A frame is due one stream interval after the one before it;
/// the network delivering it late, with the backlog right behind, is what a stall looks like from here.
///
/// The limits come from measurements on a home network with both ends on Wi-Fi: a link that played well showed
/// up to 11 stalls a minute, one that felt bad showed 18 to 35 by day and 60 in the evening, and the half-second
/// hangs came as 3 to 8 long stalls a minute.
public struct LinkMonitor {
    public static let stallMs = 25.0, longStallMs = 100.0
    public static let poorStalls = 20, poorLongStalls = 3, calmStalls = 10

    private var last: Double?, first: Double?
    private var recent: [(at: Double, ms: Double)] = []
    private var poor = false
    public private(set) var total = 0, totalLong = 0

    public init() {}

    public mutating func reset() { self = LinkMonitor() }

    public mutating func frame(at t: Double, interval: Double) {
        defer { last = t }
        if first == nil { first = t }
        // The first seconds of a stream arrive unevenly while the console starts sending.
        guard t - first! > 5 else { return }
        // A gap of seconds is a pause or a reconnection, not a stall.
        guard let l = last, t - l < 2 else { return }
        let late = (t - l - interval) * 1000
        guard late > Self.stallMs else { return }
        recent.append((t, late))
        total += 1
        if late > Self.longStallMs { totalLong += 1 }
    }

    public mutating func health(at now: Double) -> LinkHealth {
        recent.removeAll { $0.at < now - 60 }
        var h = LinkHealth()
        h.stalls = recent.count
        h.longStalls = recent.filter { $0.ms > Self.longStallMs }.count
        h.longestMs = recent.map(\.ms).max() ?? 0
        if h.stalls >= Self.poorStalls || h.longStalls >= Self.poorLongStalls { poor = true }
        else if h.stalls < Self.calmStalls, h.longStalls == 0 { poor = false }
        h.poor = poor
        return h
    }
}
