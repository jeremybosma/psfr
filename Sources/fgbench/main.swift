import CoreVideo
import FGCore
import Foundation
import Metal

final class SpinGate: @unchecked Sendable { var window = 0.0, from = 0.0, busy = false }
let spinGate = SpinGate()

// Offline fixture generation and measurement. Nothing here touches a PS5.

let args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String, _ fallback: String) -> String {
    guard let i = args.firstIndex(of: "--" + name), i + 1 < args.count else { return fallback }
    return args[i + 1]
}
func printJSON<T: Encodable>(_ value: T) {
    let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(data: try! enc.encode(value), encoding: .utf8)!)
}

func generate(directory: URL, width: Int, height: Int) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    guard let ffmpeg = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
        throw NSError(domain: "fgbench", code: 1, userInfo: [NSLocalizedDescriptionKey: "ffmpeg not found; install it with: brew install ffmpeg"])
    }
    for name in FixtureLibrary.names {
        let manifest = FixtureLibrary.manifest(name, width: width, height: height)
        let out = directory.appendingPathComponent(name + ".h264")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ffmpeg)
        p.arguments = ["-loglevel", "error", "-y", "-f", "rawvideo", "-pix_fmt", "nv12", "-s", "\(width)x\(height)", "-r", "60", "-i", "pipe:0",
                       "-c:v", "libx264", "-preset", "veryfast", "-tune", "zerolatency",
                       "-x264-params", "keyint=100000:min-keyint=100000:scenecut=0:bframes=0:aud=1",
                       "-b:v", "15M", "-maxrate", "15M", "-bufsize", "1500k", "-pix_fmt", "yuv420p",
                       "-color_range", "tv", "-colorspace", "bt709", "-f", "h264", out.path]
        let pipe = Pipe()
        p.standardInput = pipe
        try p.run()
        var scenes: [Int: FixtureScene] = [:]
        var cache: (key: String, buffer: CVPixelBuffer)?
        for f in manifest.frames {
            let scene = scenes[f.scene] ?? FixtureScene(width: width, height: height, seed: UInt64(f.scene + 1), panPerTick: f.scene % 2 == 0 ? 8 : -6)
            scenes[f.scene] = scene
            let key = "\(f.scene)/\(f.contentTick)"
            let pb = cache?.key == key ? cache!.buffer : scene.render(tick: f.contentTick)
            cache = (key, pb)
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            var raw = Data(capacity: width * height * 3 / 2)
            for plane in 0..<2 {
                let base = CVPixelBufferGetBaseAddressOfPlane(pb, plane)!
                let bpr = CVPixelBufferGetBytesPerRowOfPlane(pb, plane)
                for y in 0..<CVPixelBufferGetHeightOfPlane(pb, plane) { raw.append(Data(bytesNoCopy: base + y * bpr, count: width, deallocator: .none)) }
            }
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            pipe.fileHandleForWriting.write(raw)
        }
        try pipe.fileHandleForWriting.close()
        p.waitUntilExit()
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        try enc.encode(manifest).write(to: directory.appendingPathComponent(name + ".json"))
        let size = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0
        FileHandle.standardError.write("generated \(name): \(manifest.frames.count) frames, \(size / 1024) KiB\n".data(using: .utf8)!)
    }
}

struct RunReport: Codable {
    var fixture: String
    var enhancement: Bool
    var simulatedRefreshHz: Double
    var framesDelivered: Int
    var truthDistinct: Int
    var truthRepeated: Int
    var detectedDistinct: Int
    var repeatsReadAsDistinct: Int
    var distinctReadAsRepeat: Int
    var truthCuts: Int
    var cutsDetected: Int
    var cutsMissed: Int
    var falseCuts: Int
    var framesSubmitted: Int
    var generatedSubmitted: Int
    var submitIntervalMs: Series
    var submitIntervalOffCadence: Int
    var finalPattern: String
    var stats: StatsSnapshot
}

func run(directory: URL, name: String, enhancement: Bool, refresh: Double, inferenceScale: Double) throws -> RunReport {
    let player = try FixturePlayer(directory: directory, name: name)
    let decoder = VideoDecoder(codec: player.manifest.codec)
    let pipeline = FramePipeline(enhancement: enhancement, outputFPS: 60, inferenceScale: inferenceScale)
    var verdicts: [Int: FrameVerdict] = [:]
    let verdictLock = NSLock()
    pipeline.onVerdict = { i, v in verdictLock.lock(); verdicts[i] = v; verdictLock.unlock() }
    decoder.onFrame = { pb, ctx, ms in
        pipeline.stats.sample("decode", ms: ms)
        pipeline.ingest(pb, context: ctx)
    }
    decoder.onError = { _ in pipeline.stats.update { $0.decodeErrors += 1 } }
    let done = DispatchSemaphore(value: 0)
    player.onFinished = { done.signal() }
    var finished = false
    var submits: [(time: Double, generated: Bool)] = []
    let interval = 1 / refresh
    // A stand-in for the display: wakes once per refresh and asks which frame belongs to the next one.
    let display = Thread {
        var next = Clock.now()
        while !finished {
            next += interval
            let wait = next - Clock.now()
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
            let vsync = next + interval
            if let f = pipeline.dequeue(vsync: vsync, refreshInterval: interval) {
                pipeline.stats.submitted(at: Clock.now(), generated: f.generated)
                submits.append((vsync, f.generated))
            }
        }
    }
    display.qualityOfService = .userInteractive
    display.start()
    player.start(decoder: decoder)
    done.wait()
    Thread.sleep(forTimeInterval: 0.3)
    finished = true
    Thread.sleep(forTimeInterval: 0.05)

    var report = RunReport(fixture: name, enhancement: enhancement, simulatedRefreshHz: refresh, framesDelivered: player.frameCount,
                           truthDistinct: 0, truthRepeated: 0, detectedDistinct: 0, repeatsReadAsDistinct: 0, distinctReadAsRepeat: 0,
                           truthCuts: 0, cutsDetected: 0, cutsMissed: 0, falseCuts: 0, framesSubmitted: submits.count,
                           generatedSubmitted: submits.filter { $0.generated }.count, submitIntervalMs: Series([]), submitIntervalOffCadence: 0,
                           finalPattern: "", stats: pipeline.stats.snapshot())
    for (n, f) in player.manifest.frames.prefix(player.frameCount).enumerated() where n > 0 {
        guard let v = verdicts[f.streamIndex] else { continue }
        if f.duplicate { report.truthRepeated += 1 } else { report.truthDistinct += 1 }
        if v.distinct { report.detectedDistinct += 1 }
        if f.duplicate, v.distinct { report.repeatsReadAsDistinct += 1 }
        if !f.duplicate, !v.distinct { report.distinctReadAsRepeat += 1 }
        if ProcessInfo.processInfo.environment["FG_DEBUG"] != nil, let d = v.difference, f.cut || d.mad > 10 || v.sceneCut {
            FileHandle.standardError.write(String(format: "frame %d cut=%d detected=%d mad=%.1f changed=%.2f tile=%.1f hist=%.2f" + String(UnicodeScalar(10)), f.streamIndex, f.cut ? 1 : 0, v.sceneCut ? 1 : 0, d.mad, d.changedFraction, d.maxTile, d.histogramDistance).data(using: .utf8)!)
        }
        if f.cut { report.truthCuts += 1; if v.sceneCut { report.cutsDetected += 1 } else { report.cutsMissed += 1 } }
        else if v.sceneCut { report.falseCuts += 1 }
    }
    let intervals = zip(submits.dropFirst(), submits).map { ($0.time - $1.time) * 1000 }
    report.submitIntervalMs = Series(intervals)
    let expected = report.submitIntervalMs.p50
    report.submitIntervalOffCadence = intervals.filter { abs($0 - expected) > expected * 0.25 }.count
    report.finalPattern = report.stats.cadencePattern
    return report
}

struct QualityRow: Codable {
    var source: String
    var panPixelsBetweenSources: Int
    var inferenceSize: String
    var pairs: Int
    var psnrGenerated: Double
    var psnrBlend: Double
    var psnrRepeatPrevious: Double
    var interpolationMsMedian: Double
    var interpolationMsP95: Double
}

/// Withholds every second frame of true 60 fps motion, regenerates it, and compares against the withheld original.
func quality(evidence: URL?, fixtures: URL?) async throws -> [QualityRow] {
    var rows: [QualityRow] = []
    func evaluate(label: String, pan: Int, scale: Double, frames: (Int) -> CVPixelBuffer, pairs: Int, save: String?) async throws {
        let first = frames(0)
        let engine = try VTInterpolator(width: CVPixelBufferGetWidth(first), height: CVPixelBufferGetHeight(first), inferenceScale: scale)
        var gen: [Double] = [], blend: [Double] = [], rep: [Double] = [], times: [Double] = []
        for k in 0..<pairs {
            let prev = frames(2 * k), truth = frames(2 * k + 1), cur = frames(2 * k + 2)
            let t0 = Clock.now()
            let out = try await engine.interpolate(previous: prev, current: cur)
            times.append((Clock.now() - t0) * 1000)
            gen.append(PixelUtil.lumaMSE(out, truth))
            let b = PixelUtil.blend(prev, cur)
            blend.append(PixelUtil.lumaMSE(b, truth))
            rep.append(PixelUtil.lumaMSE(prev, truth))
            if k == pairs / 2, let save, let evidence {
                let crop = CGRect(x: CVPixelBufferGetWidth(first) / 2 - 320, y: CVPixelBufferGetHeight(first) / 2 - 80, width: 640, height: 360)
                if let im = ImageExport.sideBySide([prev, out, truth, b], crop: crop) { ImageExport.writePNG(im, to: evidence.appendingPathComponent(save + "_prev_generated_truth_blend.png")) }
                ImageExport.writePNG(out, to: evidence.appendingPathComponent(save + "_generated_full.png"))
                ImageExport.writePNG(truth, to: evidence.appendingPathComponent(save + "_truth_full.png"))
            }
        }
        func mean(_ v: [Double]) -> Double { PixelUtil.psnr(mse: v.reduce(0, +) / Double(v.count)) }
        let t = Series(Array(times.dropFirst(3)))
        rows.append(QualityRow(source: label, panPixelsBetweenSources: pan, inferenceSize: "\(engine.inferenceWidth)x\(engine.inferenceHeight)", pairs: pairs,
                               psnrGenerated: mean(gen), psnrBlend: mean(blend), psnrRepeatPrevious: mean(rep), interpolationMsMedian: t.p50, interpolationMsP95: t.p95))
    }
    for pan in [8, 24] {
        let scene = FixtureScene(width: 1920, height: 1080, seed: 1, panPerTick: pan)
        var cache: [Int: CVPixelBuffer] = [:]
        let frames: (Int) -> CVPixelBuffer = { i in if let c = cache[i] { return c }; let b = scene.render(tick: i); cache[i] = b; return b }
        for scale in [1.0, 0.6667, 0.5] {
            try await evaluate(label: "synthetic lossless 1080p", pan: pan * 2, scale: scale, frames: frames, pairs: 40, save: scale == 1 ? "quality_pan\(pan * 2)" : nil)
        }
    }
    if let fixtures, let player = try? FixturePlayer(directory: fixtures, name: "motion60") {
        // The same test on frames that went through a 15 Mbit/s H.264 encode and the hardware decoder.
        let decoder = VideoDecoder(codec: .h264)
        var decoded: [CVPixelBuffer] = []
        decoder.onFrame = { pb, _, _ in decoded.append(pb) }
        let data = try Data(contentsOf: fixtures.appendingPathComponent("motion60.h264"))
        for unit in splitUnits(data).prefix(122) {
            unit.withUnsafeBytes { _ = decoder.decode($0.bindMemory(to: UInt8.self), context: FrameContext(index: 0, streamFPS: 60, arrival: 0, encodedBytes: 0)) }
        }
        _ = player
        if decoded.count >= 121 {
            try await evaluate(label: "H.264 15 Mbit/s decoded 1080p", pan: 16, scale: 1, frames: { decoded[$0 + 30] }, pairs: 40, save: "quality_h264")
        }
    }
    return rows
}

func splitUnits(_ data: Data) -> [Data] {
    var out: [Data] = []
    data.withUnsafeBytes { raw in
        let b = raw.bindMemory(to: UInt8.self)
        var starts: [Int] = []
        var i = 0
        while i + 4 < b.count {
            if b[i] == 0, b[i + 1] == 0, b[i + 2] == 1, b[i + 3] & 0x1f == 9 { starts.append(i > 0 && b[i - 1] == 0 ? i - 1 : i); i += 4 } else { i += 1 }
        }
        for (n, s) in starts.enumerated() { out.append(Data(UnsafeBufferPointer(rebasing: b[s..<(n + 1 < starts.count ? starts[n + 1] : b.count)]))) }
    }
    return out
}

let fixtureDir = URL(fileURLWithPath: option("fixtures", "fixtures"))
do {
    switch args.first {
    case "gen":
        try generate(directory: fixtureDir, width: Int(option("width", "1920"))!, height: Int(option("height", "1080"))!)
    case "run":
        let names = option("fixture", "all") == "all" ? FixtureLibrary.names : [option("fixture", "all")]
        var reports: [RunReport] = []
        for name in names {
            for mode in option("enhance", "both") == "both" ? [true, false] : [option("enhance", "on") == "on"] {
                reports.append(try run(directory: fixtureDir, name: name, enhancement: mode, refresh: Double(option("refresh", "120"))!, inferenceScale: Double(option("scale", "1"))!))
            }
        }
        printJSON(reports)
    case "timing":
        // Generation time when jobs run back to back and when they arrive at the 30-per-second rhythm of a live stream.
        let scale = Double(option("scale", "1"))!
        let scene = FixtureScene(width: 1920, height: 1080, seed: 1, panPerTick: 8)
        let frames = (0..<12).map { scene.render(tick: $0 * 2) }
        let engine = try VTInterpolator(width: 1920, height: 1080, inferenceScale: scale)
        let warmLead = Double(option("warm", "0"))!
        spinGate.window = Double(option("spin-window", "0"))! / 1000
        let small = try VTInterpolator(width: 1920, height: 1080, inferenceScale: 0.34)
        let warmEngine = option("warm-engine", "full") == "small" ? small : engine
        func power() -> Double {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg"); p.arguments = ["-r", "-n", "AppleSmartBattery", "-w0"]
            let pipe = Pipe(); p.standardOutput = pipe; try? p.run()
            let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            guard let r = text.range(of: "\"SystemLoad\"=") else { return -1 }
            return Double(text[r.upperBound...].prefix { $0.isNumber }) ?? -1
        }
        if let size = Int(option("spin", "0")), size > 0, let dev = MTLCreateSystemDefaultDevice(), let q = dev.makeCommandQueue() {
            // Continuous small GPU jobs, to see whether GPU load alone keeps the model at full speed.
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: size, height: size, mipmapped: true)
            d.usage = [.shaderRead, .renderTarget]
            let tex = dev.makeTexture(descriptor: d)!
            let pause = UInt32(option("spin-pause-us", "0"))!
            Thread.detachNewThread {
                while true {
                    if spinGate.window > 0, Clock.now() < spinGate.from || spinGate.busy { usleep(200); continue }
                    let cb = q.makeCommandBuffer()!
                    let blit = cb.makeBlitCommandEncoder()!
                    blit.generateMipmaps(for: tex); blit.endEncoding()
                    cb.commit(); cb.waitUntilCompleted()
                    if pause > 0 { usleep(pause) }
                }
            }
        }
        for gapMs in [0.0, 33.3, 16.7, 8.3] {
            var times: [Double] = []
            var next = Clock.now()
            var watts: [Double] = []
            for i in 0..<(gapMs == 33.3 ? 240 : 70) {
                if gapMs == 33.3, warmLead > 0 {
                    // A throwaway job timed to end as the real one starts, to keep the hardware at speed.
                    let w = next + gapMs / 1000 - warmLead / 1000 - Clock.now(); if w > 0 { usleep(useconds_t(w * 1_000_000)) }
                    _ = try await warmEngine.interpolate(previous: frames[0], current: frames[1])
                }
                if gapMs == 33.3, i % 40 == 39 { watts.append(power()) }
                if gapMs > 0 { next += gapMs / 1000; spinGate.from = next - spinGate.window; spinGate.busy = false; let w = next - Clock.now(); if w > 0 { usleep(useconds_t(w * 1_000_000)) } }
                let t0 = Clock.now()
                spinGate.busy = option("spin-through", "no") != "yes"
                _ = try await engine.interpolate(previous: frames[i % 11], current: frames[i % 11 + 1])
                spinGate.busy = true
                times.append((Clock.now() - t0) * 1000)
            }
            let s = Series(Array(times.dropFirst(10)))
            print(String(format: "inference %dx%d, one job every %5.1f ms: median %5.2f ms, p95 %5.2f ms", engine.inferenceWidth, engine.inferenceHeight, gapMs, s.p50, s.p95)
                  + (watts.isEmpty ? "" : "  system load mW: \(watts.map { Int($0) })"))
        }
    case "upscale":
        try await upscaleBench(image: URL(fileURLWithPath: option("image", "evidence/remote/05_gameplay_unpaused.png")), evidence: args.contains("--evidence") ? URL(fileURLWithPath: option("evidence", "evidence")) : nil)
    case "quality4":
        // Withholds three of every four frames of true 120 fps motion and regenerates them at 0.25, 0.5 and 0.75.
        for pan in [4, 12] {
            let scene = FixtureScene(width: 1920, height: 1080, seed: 1, panPerTick: pan)
            for scale in [1.0, 0.6667, 0.5] {
                let engine = try VTInterpolator(width: 1920, height: 1080, inferenceScale: scale, frames: 3)
                var mse = [[Double]](repeating: [], count: 3), rep = [[Double]](repeating: [], count: 3), times: [Double] = []
                for k in 0..<24 {
                    let prev = scene.render(tick: 4 * k), cur = scene.render(tick: 4 * k + 4)
                    let t0 = Clock.now()
                    let outs = try await engine.interpolate(previous: prev, current: cur, phases: [0.25, 0.5, 0.75])
                    times.append((Clock.now() - t0) * 1000)
                    for i in 0..<3 {
                        let truth = scene.render(tick: 4 * k + 1 + i)
                        mse[i].append(PixelUtil.lumaMSE(outs[i], truth)); rep[i].append(PixelUtil.lumaMSE(prev, truth))
                    }
                }
                func mean(_ v: [Double]) -> String { String(format: "%.1f", PixelUtil.psnr(mse: v.reduce(0, +) / Double(v.count))) }
                let t = Series(Array(times.dropFirst(3)))
                print("pan \(pan * 4) px between sources, inference \(engine.inferenceWidth)x\(engine.inferenceHeight): generated dB at 0.25/0.5/0.75 \(mse.map(mean).joined(separator: " / ")); repeat previous \(rep.map(mean).joined(separator: " / ")); time p50 \(String(format: "%.1f", t.p50)) p95 \(String(format: "%.1f", t.p95)) ms")
            }
        }
    case "quality":
        let evidence = args.contains("--evidence") ? URL(fileURLWithPath: option("evidence", "evidence")) : nil
        printJSON(try await quality(evidence: evidence, fixtures: fixtureDir))
    default:
        print("usage: fgbench gen|run|quality [--fixtures DIR] [--fixture NAME|all] [--enhance on|off|both] [--refresh HZ] [--scale S] [--evidence DIR]")
    }
} catch {
    FileHandle.standardError.write("error: \(error.localizedDescription)\n".data(using: .utf8)!)
    exit(1)
}
