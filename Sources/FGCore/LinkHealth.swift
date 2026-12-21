import Foundation

/// How steadily the stream has been arriving over the last minute.
public struct LinkHealth: Equatable, Sendable, Codable {
    /// Frames that arrived more than 25 ms after they were due, and those more than 100 ms after.
    public var stalls = 0, longStalls = 0
    public var longestMs = 0.0
    /// True once the stalls are frequent enough to see and hear; it clears only when the link has been calm again.
    public var poor = false
    public init() {}

    /// The bitrate to suggest for the next session, or nil. Only a poor link on a stream that asks for more than the default gets one,
    /// and a suggestion the person has turned down is not repeated for the same bitrate.
    public func suggestedBitrate(streamKbps: Int, defaultKbps: Int, declinedKbps: Int) -> Int? {
        poor && streamKbps > defaultKbps && streamKbps != declinedKbps ? defaultKbps : nil
    }
}

/// Counts stalls from frame arrival times. A frame is due one stream interval after the one before it;
/// the network delivering it late, with the backlog right behind, is what a stall looks like from here.
///
/// A 30 FPS game fills a 60 FPS stream with a large new picture and a tiny repeat, and the repeat overtakes its slot: frames arrive
/// 8 and 25 ms apart on a perfect link, which leaves a new picture only 17 of the 25 ms. So every second frame has its own usual interval,
/// learned from the frames that were on time. On an evenly spaced stream both are the stream interval.
///
/// The limits come from measurements on a home network with both ends on Wi-Fi: a link that played well showed
/// up to 11 stalls a minute, one that felt bad showed 18 to 35 by day and 60 in the evening, and the half-second
/// hangs came as 3 to 8 long stalls a minute.
public struct LinkMonitor {
    public static let stallMs = 25.0, longStallMs = 100.0
    public static let poorStalls = 20, poorLongStalls = 3, calmStalls = 10

    private var last: Double?, first: Double?
    private var usual: [Double] = [], odd = 0
    private var recent: [(at: Double, ms: Double)] = []
    private var poor = false
    public private(set) var total = 0, totalLong = 0

    public init() {}

    public mutating func reset() { self = LinkMonitor() }

    public mutating func frame(at t: Double, interval: Double) {
        defer { last = t }
        if first == nil { first = t; usual = [interval, interval] }
        odd = 1 - odd
        // A gap of seconds is a pause or a reconnection, not a stall.
        guard let l = last, t - l < 2 else { return }
        let late = (t - l - usual[odd]) * 1000
        if late < Self.stallMs { usual[odd] += (min(t - l, 2 * interval) - usual[odd]) / 32 }
        // The first seconds of a stream arrive unevenly while the console starts sending.
        guard t - first! > 5, late > Self.stallMs else { return }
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
