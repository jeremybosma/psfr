import CoreVideo
import Foundation

public struct FixtureFrame: Codable {
    /// Position in the stream; a jump of more than one means frames were lost before this one.
    public var streamIndex: Int
    /// Which 60 Hz content tick the picture shows.
    public var contentTick: Int
    public var scene: Int
    /// When the frame is delivered, relative to the start of playback.
    public var deliveryMs: Double
    public var duplicate: Bool
    public var cut: Bool
}

public struct FixtureManifest: Codable {
    public var name: String
    public var width: Int, height: Int
    public var streamFPS: Double
    public var codec: VideoCodec
    public var frames: [FixtureFrame]
}

/// Deterministic synthetic gameplay-like scenes with exactly known motion.
public final class FixtureScene {
    public let width: Int, height: Int
    private let luma: [UInt8]
    private let chroma: [UInt8]
    private let tileWidth: Int
    private let panPerTick: Int
    private let seed: UInt64
    private struct Sprite { var x0: Double, y0: Double, vx: Double, vy: Double, w: Int, h: Int, y: UInt8, cb: UInt8, cr: UInt8 }
    private let sprites: [Sprite]

    static func hash(_ x: Int, _ y: Int, _ seed: UInt64) -> UInt64 {
        var h = UInt64(bitPattern: Int64(x)) &* 0x9E3779B97F4A7C15 ^ UInt64(bitPattern: Int64(y)) &* 0xC2B2AE3D27D4EB4F ^ seed &* 0x165667B19E3779F9
        h ^= h >> 29; h &*= 0xBF58476D1CE4E5B9; h ^= h >> 32
        return h
    }

    /// - Parameter panPerTick: horizontal camera pan in pixels per 60 Hz tick (kept even so chroma stays aligned).
    public init(width: Int = 1920, height: Int = 1080, seed: UInt64 = 1, panPerTick: Int = 8) {
        self.width = width; self.height = height; self.seed = seed; self.panPerTick = panPerTick
        let tw = 4096
        tileWidth = tw
        var l = [UInt8](repeating: 0, count: tw * height)
        var c = [UInt8](repeating: 128, count: tw * (height / 2))
        func noise(_ x: Int, _ y: Int, _ cell: Int) -> Double {
            let gx = x / cell, gy = y / cell
            let fx = Double(x % cell) / Double(cell), fy = Double(y % cell) / Double(cell)
            let wrap = tw / cell
            func v(_ ix: Int, _ iy: Int) -> Double { Double(Self.hash(ix % wrap, iy, seed) & 0xffff) / 65535 }
            let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
            return (v(gx, gy) * (1 - sx) + v(gx + 1, gy) * sx) * (1 - sy) + (v(gx, gy + 1) * (1 - sx) + v(gx + 1, gy + 1) * sx) * sy
        }
        let horizon = height * 55 / 100
        for y in 0..<height {
            for x in 0..<tw {
                var v: Double
                // Buildings: 128 px wide blocks with their own height and a window grid, in front of a sky gradient.
                let b = x / 128
                let top = horizon - 60 - Int(Self.hash(b, 7, seed) % UInt64(height * 35 / 100))
                if y < horizon, y >= top {
                    let shade = 60 + Double(Self.hash(b, 11, seed) % 70)
                    let lit = (x % 128) % 24 > 6 && (x % 128) % 24 < 18 && (y - top) % 28 > 8 && (y - top) % 28 < 22 && Self.hash(x / 24, (y - top) / 28, seed) % 3 != 0
                    v = lit ? shade + 90 : shade
                } else if y < horizon {
                    v = 150 + 60 * Double(y) / Double(horizon) + 25 * noise(x, y, 256)
                } else {
                    // Road with texture and lane markings.
                    v = 70 + 30 * noise(x, y, 16) + 18 * noise(x, y, 64)
                    if (y - horizon) % 120 > 108, x % 256 < 128 { v = 215 }
                }
                v += 6 * (noise(x, y, 4) - 0.5)
                l[y * tw + x] = UInt8(max(16, min(235, v)))
            }
        }
        for y in 0..<(height / 2) {
            for x in 0..<(tw / 2) {
                let n = noise(x * 2, y * 2, 512)
                c[y * tw + x * 2] = UInt8(118 + 20 * n)
                c[y * tw + x * 2 + 1] = UInt8(138 - 20 * n)
            }
        }
        luma = l; chroma = c
        var s: [Sprite] = []
        for i in 0..<5 {
            let h = Self.hash(i, 99, seed)
            s.append(Sprite(x0: Double(h % UInt64(width)), y0: Double(Int(h >> 16) % (height - 200)) + 40,
                            vx: Double(Int(h >> 32 & 15) - 7) * 2, vy: Double(Int(h >> 40 & 7) - 3) * 2,
                            w: 80 + Int(h >> 44 & 127) & ~1, h: 60 + Int(h >> 52 & 63) & ~1,
                            y: UInt8(60 + (h >> 8) % 150), cb: UInt8(80 + (h >> 20) % 96), cr: UInt8(80 + (h >> 28) % 96)))
        }
        sprites = s
    }

    /// Renders the picture at a 60 Hz content tick.
    public func render(tick: Int) -> CVPixelBuffer {
        let pb = PixelUtil.makeNV12(width: width, height: height)
        CVPixelBufferLockBaseAddress(pb, [])
        let yp = CVPixelBufferGetBaseAddressOfPlane(pb, 0)!.assumingMemoryBound(to: UInt8.self)
        let cp = CVPixelBufferGetBaseAddressOfPlane(pb, 1)!.assumingMemoryBound(to: UInt8.self)
        let yr = CVPixelBufferGetBytesPerRowOfPlane(pb, 0), cr = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
        let pan = ((tick * panPerTick) % tileWidth + tileWidth) % tileWidth
        func copyRow(_ src: UnsafePointer<UInt8>, _ dst: UnsafeMutablePointer<UInt8>, _ offset: Int) {
            let first = min(width, tileWidth - offset)
            memcpy(dst, src + offset, first)
            if first < width { memcpy(dst + first, src, width - first) }
        }
        luma.withUnsafeBufferPointer { l in for y in 0..<height { copyRow(l.baseAddress! + y * tileWidth, yp + y * yr, pan) } }
        chroma.withUnsafeBufferPointer { c in for y in 0..<(height / 2) { copyRow(c.baseAddress! + y * tileWidth, cp + y * cr, pan & ~1) } }
        for s in sprites {
            let x = Int(s.x0 + s.vx * Double(tick)), y = Int(s.y0 + s.vy * Double(tick))
            let sx = ((x % (width + s.w)) + width + s.w) % (width + s.w) - s.w
            let range = height - s.h - 80
            var sy = ((y % (2 * range)) + 2 * range) % (2 * range)
            if sy > range { sy = 2 * range - sy }
            sy = (sy + 40) & ~1
            for yy in max(0, sy)..<min(height, sy + s.h) {
                for xx in max(0, sx)..<min(width, sx + s.w) {
                    let stripe = ((xx - sx) / 10 + (yy - sy) / 10) % 2 == 0
                    yp[yy * yr + xx] = stripe ? s.y : UInt8(min(235, Int(s.y) + 40))
                    cp[(yy / 2) * cr + (xx & ~1)] = s.cb
                    cp[(yy / 2) * cr + (xx & ~1) + 1] = s.cr
                }
            }
        }
        // A fixed HUD panel, like a minimap, that must stay still while everything behind it moves.
        let hx = 60, hy = height - 300, hs = 220
        for yy in hy..<(hy + hs) {
            for xx in hx..<(hx + hs) {
                let edge = xx - hx < 4 || yy - hy < 4 || hx + hs - xx <= 4 || hy + hs - yy <= 4
                let grid = (xx - hx) % 44 < 2 || (yy - hy) % 44 < 2
                yp[yy * yr + xx] = edge ? 235 : (grid ? 150 : 40)
                cp[(yy / 2) * cr + (xx & ~1)] = 128
                cp[(yy / 2) * cr + (xx & ~1) + 1] = 128
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        return pb
    }
}

public enum FixtureLibrary {
    public static let names = ["motion60", "dup30in60", "still", "cuts", "irregular"]

    public static func manifest(_ name: String, width: Int = 1920, height: Int = 1080) -> FixtureManifest {
        let tick = 1000.0 / 60
        var frames: [FixtureFrame] = []
        var rng: UInt64 = 0x1234_5678
        func rand() -> Double { rng = rng &* 6364136223846793005 &+ 1442695040888963407; return Double(rng >> 33) / Double(1 << 31) }
        func add(_ i: Int, content: Int, scene: Int = 0, at: Double? = nil, prevContent: Int?, prevScene: Int?) {
            frames.append(FixtureFrame(streamIndex: i, contentTick: content, scene: scene, deliveryMs: at ?? Double(i) * tick,
                                       duplicate: prevContent == content && prevScene == scene, cut: prevScene != nil && prevScene != scene))
        }
        switch name {
        case "motion60":
            for i in 0..<360 { add(i, content: i, prevContent: frames.last?.contentTick, prevScene: frames.last?.scene) }
        case "dup30in60":
            for i in 0..<360 { add(i, content: i / 2 * 2, prevContent: frames.last?.contentTick, prevScene: frames.last?.scene) }
        case "still":
            for i in 0..<300 { add(i, content: 40, prevContent: frames.last?.contentTick, prevScene: frames.last?.scene) }
        case "cuts":
            for i in 0..<450 { add(i, content: i / 2 * 2, scene: i / 90, prevContent: frames.last?.contentTick, prevScene: frames.last?.scene) }
        case "irregular":
            var index = 0
            for i in 0..<600 {
                var content: Int
                var at = Double(index) * tick
                switch i {
                case 0..<150: content = i / 2 * 2                      // 30 distinct in 60
                case 150..<300: content = i                            // native 60
                case 300..<420: content = i / 3 * 3                    // 20 distinct in 60
                default:
                    content = i / 2 * 2                                // 30 in 60 with network trouble
                    at += rand() * 7                                   // delivery jitter up to 7 ms
                    if i % 50 == 49 { at += 28 }                       // a stall followed by a burst
                    if i % 50 == 0 { at += 12 }
                    if i % 37 == 36 { index += 2 }                     // two frames lost on the network
                }
                add(index, content: content, at: at, prevContent: frames.last?.contentTick, prevScene: frames.last?.scene)
                index += 1
            }
        default: break
        }
        return FixtureManifest(name: name, width: width, height: height, streamFPS: 60, codec: .h264, frames: frames)
    }
}

/// Plays an encoded fixture (Annex-B elementary stream plus manifest) in real time into a decoder,
/// following the manifest's delivery schedule, so the whole live path except the network is exercised.
public final class FixturePlayer {
    public let manifest: FixtureManifest
    private let units: [Data]
    private var thread: Thread?
    private var stopped = false
    public var loop = false
    public var onFinished: (() -> Void)?

    public init(directory: URL, name: String) throws {
        manifest = try JSONDecoder().decode(FixtureManifest.self, from: Data(contentsOf: directory.appendingPathComponent(name + ".json")))
        let data = try Data(contentsOf: directory.appendingPathComponent(name + ".h264"))
        units = Self.splitAccessUnits(data)
    }

    /// Splits on access unit delimiters (the fixtures are encoded with aud=1).
    static func splitAccessUnits(_ data: Data) -> [Data] {
        var out: [Data] = []
        data.withUnsafeBytes { raw in
            let b = raw.bindMemory(to: UInt8.self)
            var starts: [Int] = []
            var i = 0
            while i + 4 < b.count {
                if b[i] == 0, b[i + 1] == 0, b[i + 2] == 1, b[i + 3] & 0x1f == 9 {
                    starts.append(i > 0 && b[i - 1] == 0 ? i - 1 : i)
                    i += 4
                } else { i += 1 }
            }
            for (n, s) in starts.enumerated() {
                let e = n + 1 < starts.count ? starts[n + 1] : b.count
                out.append(Data(UnsafeBufferPointer(rebasing: b[s..<e])))
            }
        }
        return out
    }

    public var frameCount: Int { min(units.count, manifest.frames.count) }

    public func start(decoder: VideoDecoder) {
        stopped = false
        let t = Thread { [weak self] in
            guard let self else { return }
            var base = Clock.now() + 0.1
            var indexBase = 0
            repeat {
                for i in 0..<self.frameCount {
                    if self.stopped { return }
                    let f = self.manifest.frames[i]
                    let due = base + f.deliveryMs / 1000
                    let wait = due - Clock.now()
                    if wait > 0 { Thread.sleep(forTimeInterval: wait) }
                    let arrival = Clock.now()
                    self.units[i].withUnsafeBytes { raw in
                        _ = decoder.decode(raw.bindMemory(to: UInt8.self), context: FrameContext(index: indexBase + f.streamIndex, streamFPS: self.manifest.streamFPS, arrival: arrival, encodedBytes: raw.count))
                    }
                }
                let last = self.manifest.frames[self.frameCount - 1]
                base += last.deliveryMs / 1000 + 1 / self.manifest.streamFPS
                indexBase += last.streamIndex + 1
            } while self.loop && !self.stopped
            self.onFinished?()
        }
        t.qualityOfService = .userInteractive
        thread = t
        t.start()
    }

    public func stop() { stopped = true }
}
