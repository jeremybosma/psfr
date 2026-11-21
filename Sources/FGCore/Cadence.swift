import CoreVideo
import Foundation

/// A subsampled luma image used to compare consecutive frames cheaply.
public struct LumaSignature {
    public let width: Int
    public let height: Int
    public var data: [UInt8]
    public var histogram: [Float]

    public init(_ pb: CVPixelBuffer, targetWidth: Int = 240) {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let w = CVPixelBufferGetWidthOfPlane(pb, 0), h = CVPixelBufferGetHeightOfPlane(pb, 0)
        let step = max(2, w / targetWidth)
        let sw = w / step, sh = h / step
        let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0)!.assumingMemoryBound(to: UInt8.self)
        let bpr = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        var out = [UInt8](repeating: 0, count: sw * sh)
        var hist = [Int](repeating: 0, count: 32)
        out.withUnsafeMutableBufferPointer { o in
            for y in 0..<sh {
                let r0 = base + (y * step) * bpr, r1 = r0 + bpr
                for x in 0..<sw {
                    let sx = x * step
                    let v = (Int(r0[sx]) + Int(r0[sx + 1]) + Int(r1[sx]) + Int(r1[sx + 1]) + 2) >> 2
                    o[y * sw + x] = UInt8(v)
                    hist[v >> 3] += 1
                }
            }
        }
        width = sw; height = sh; data = out
        let n = Float(sw * sh)
        histogram = hist.map { Float($0) / n }
    }
}

public struct FrameDifference {
    /// Mean absolute luma difference over the whole frame, 0...255.
    public var mad: Float
    /// Fraction of samples that changed by more than 8 levels.
    public var changedFraction: Float
    /// Largest mean absolute difference of any tile in a 16x9 grid: catches small moving objects.
    public var maxTile: Float
    /// L1 distance between luma histograms, 0...2: high on a cut, low on a pan.
    public var histogramDistance: Float

    public init(_ a: LumaSignature, _ b: LumaSignature) {
        guard a.width == b.width, a.height == b.height else { mad = 255; changedFraction = 1; maxTile = 255; histogramDistance = 2; return }
        let tw = max(1, a.width / 16), th = max(1, a.height / 9)
        let tilesX = a.width / tw, tilesY = a.height / th
        var tiles = [Int](repeating: 0, count: tilesX * tilesY)
        var total = 0, changed = 0
        a.data.withUnsafeBufferPointer { pa in
            b.data.withUnsafeBufferPointer { pb in
                for y in 0..<(tilesY * th) {
                    let ty = y / th, row = y * a.width
                    for tx in 0..<tilesX {
                        var s = 0
                        for x in (tx * tw)..<((tx + 1) * tw) {
                            let d = abs(Int(pa[row + x]) - Int(pb[row + x]))
                            s += d
                            if d > 8 { changed += 1 }
                        }
                        tiles[ty * tilesX + tx] += s
                    }
                }
            }
        }
        for t in tiles { total += t }
        let n = Float(tilesX * tw * tilesY * th)
        mad = Float(total) / n
        changedFraction = Float(changed) / n
        maxTile = Float(tiles.max() ?? 0) / Float(tw * th)
        var hd: Float = 0
        for i in 0..<32 { hd += abs(a.histogram[i] - b.histogram[i]) }
        histogramDistance = hd
    }
}

public enum CadencePattern: String, Codable {
    case unknown, still, native, half, irregular
}

public struct FrameVerdict {
    public var distinct: Bool
    public var sceneCut: Bool
    public var difference: FrameDifference?
    public var threshold: Float
}

/// Classifies each incoming frame as a new picture or a repeat of the previous one,
/// and estimates the cadence of new pictures in the stream.
public final class CadenceDetector {
    public private(set) var threshold: Float = 0.25
    public private(set) var pattern: CadencePattern = .unknown
    private var last: LumaSignature?
    private var scores: [Float] = []
    private var flags: [Bool] = []
    private var recentMotion: [Float] = []
    private let window = 120
    private let floorThreshold: Float = 0.25
    private let ceilThreshold: Float = 3.0

    public init() {}

    public func reset() { last = nil; scores.removeAll(); flags.removeAll(); recentMotion.removeAll(); pattern = .unknown; threshold = floorThreshold }

    public func classify(_ pb: CVPixelBuffer) -> FrameVerdict {
        let sig = LumaSignature(pb)
        guard let prev = last else {
            last = sig
            return FrameVerdict(distinct: true, sceneCut: true, difference: nil, threshold: threshold)
        }
        let d = FrameDifference(prev, sig)
        let score = d.maxTile
        scores.append(score)
        if scores.count > window { scores.removeFirst() }
        updateThreshold()
        var thr = threshold
        // With an established alternating cadence, lean toward the expected class so a noisy repeat or a slow-moving new frame is not misread.
        if pattern == .half, let lastFlag = flags.last { thr *= lastFlag ? 1.6 : 0.6 }
        let distinct = score > thr
        // A cut changes the brightness distribution or jumps far above the motion seen just before it; a pan does neither.
        let typical = recentMotion.isEmpty ? 0 : recentMotion.sorted()[recentMotion.count / 2]
        let cut = distinct && ((d.mad > 14 && d.histogramDistance > 0.18 && d.changedFraction > 0.4)
            || (recentMotion.count >= 8 && d.mad > 18 && d.changedFraction > 0.45 && d.mad > 1.8 * typical)
            || d.mad > 48)
        if distinct, !cut {
            recentMotion.append(d.mad)
            if recentMotion.count > 30 { recentMotion.removeFirst() }
        }
        flags.append(distinct)
        if flags.count > window { flags.removeFirst() }
        updatePattern()
        // Always compare against the newest picture so slow drift cannot accumulate into a false "distinct".
        last = sig
        return FrameVerdict(distinct: distinct, sceneCut: cut, difference: d, threshold: thr)
    }

    /// Splits recent scores into a "repeat" and a "motion" cluster when the stream is bimodal.
    private func updateThreshold() {
        guard scores.count >= 12 else { threshold = floorThreshold; return }
        let logs = scores.map { log($0 + 0.02) }.sorted()
        var best: (gap: Float, split: Int) = (0, 0)
        // The widest gap in sorted log scores, ignoring the extreme 8% on each side.
        let lo = max(1, logs.count / 12), hi = logs.count - lo
        guard hi > lo else { return }
        for i in lo..<hi where logs[i] - logs[i - 1] > best.gap { best = (logs[i] - logs[i - 1], i) }
        if best.gap > 1.1 {
            let mid = exp((logs[best.split] + logs[best.split - 1]) / 2) - 0.02
            threshold = min(ceilThreshold, max(floorThreshold, mid))
        } else if let mid = Self.twoClusterSplit(logs) {
            threshold = min(ceilThreshold, max(floorThreshold, exp(mid) - 0.02))
        } else {
            threshold = floorThreshold
        }
    }

    /// Finds two well-separated groups in sorted log scores even when a few values lie between them.
    /// HEVC repeats are re-encoded with small corrections (scores 0.2 to 1.2 against 20 to 30 for new pictures), and the
    /// frames where motion starts fill the space between, so no single gap is wide. Returns the log score that divides the groups.
    static func twoClusterSplit(_ logs: [Float]) -> Float? {
        let n = logs.count
        guard n >= 24 else { return nil }
        var prefix = [Float](repeating: 0, count: n + 1)
        for i in 0..<n { prefix[i + 1] = prefix[i] + logs[i] }
        var best: (score: Float, k: Int) = (0, 0)
        for k in (n / 5)...(n - n / 5) {
            let m1 = prefix[k] / Float(k), m2 = (prefix[n] - prefix[k]) / Float(n - k)
            let between = Float(k) * Float(n - k) * (m2 - m1) * (m2 - m1)
            if between > best.score { best = (between, k) }
        }
        guard best.k > 0 else { return nil }
        let k = best.k
        let m1 = prefix[k] / Float(k), m2 = (prefix[n] - prefix[k]) / Float(n - k)
        var within: Float = 0
        for i in 0..<n { let d = logs[i] - (i < k ? m1 : m2); within += d * d }
        let spread = max(0.25, (within / Float(n)).squareRoot())
        // The groups must be at least fivefold apart and far apart compared with their own spread.
        guard m2 - m1 > 1.6, m2 - m1 > 3 * spread else { return nil }
        return (logs[k] + logs[k - 1]) / 2
    }

    private func updatePattern() {
        let recent = flags.suffix(40)
        guard recent.count >= 16 else { pattern = .unknown; return }
        let distinctCount = recent.filter { $0 }.count
        let ratio = Float(distinctCount) / Float(recent.count)
        var alternations = 0
        var prev: Bool?
        for f in recent { if let p = prev, p != f { alternations += 1 }; prev = f }
        let altRatio = Float(alternations) / Float(recent.count - 1)
        if ratio < 0.08 { pattern = .still }
        else if ratio > 0.92 { pattern = .native }
        else if altRatio > 0.85 { pattern = .half }
        else { pattern = .irregular }
    }
}
