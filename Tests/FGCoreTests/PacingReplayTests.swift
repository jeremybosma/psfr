import CoreVideo
import XCTest
@testable import FGCore

/// Plays a 30 FPS game inside a 60 FPS stream through the real pipeline, in real time and with real frame generation, against
/// a simulated display. Slow and dependent on the GPU, so it runs only when asked: PSFR_REPLAY=1 swift test --filter PacingReplayTests
final class PacingReplayTests: XCTestCase {
    struct Arrival { let at: Double; let index: Int; let picture: Int }

    static func fixture(_ name: String) throws -> [Double] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name).json")
        return try JSONDecoder().decode([Double].self, from: Data(contentsOf: url)).map { $0 / 1000 }
    }

    /// Frame arrivals for a scenario. The console sends 59.94 frames a second, so the stream drifts through every phase of a 60 Hz display in 17 s.
    static func arrivals(_ scenario: String, seconds: Double) throws -> [Arrival] {
        let frame = 1.001 / 60
        var out: [Arrival] = []
        var rng: UInt64 = 0x5eed
        func rand() -> Double { rng = rng &* 6364136223846793005 &+ 1442695040888963407; return Double(rng >> 33) / Double(1 << 31) }
        if scenario.hasPrefix("arrivals") {
            let gaps = try fixture(scenario)
            // The new picture is the larger frame, so it is the one that ends the longer gap.
            let odd = stride(from: 1, to: 400, by: 2).map { gaps[$0] }.reduce(0, +), even = stride(from: 0, to: 400, by: 2).map { gaps[$0] }.reduce(0, +)
            let shift = even > odd ? 1 : 0
            var t = 0.0, i = 0
            while t < seconds { out.append(Arrival(at: t, index: i, picture: (i + shift) / 2)); t += gaps[i % gaps.count]; i += 1 }
            return out
        }
        var clear = 0.0, nextShort = 4.0, nextLong = 9.0
        for i in 0..<Int(seconds / frame) {
            // A new picture leaves 8 ms after its slot because it is many times larger than a repeat.
            var t = Double(i) * frame + (i % 2 == 0 ? 0.008 : 0) + rand() * 0.002
            if scenario == "bursty" {
                if t > nextShort { clear = t + 0.03 + rand() * 0.04; nextShort = t + 0.7 + rand() * 1.0 }
                if t > nextLong { clear = t + 0.1 + rand() * 0.12; nextLong = t + 5 + rand() * 5 }
            }
            t = max(t, clear + Double(i % 8) * 0.0005, (out.last?.at ?? 0) + 0.0005)
            // "still": the picture stops for eight seconds in the middle.
            let picture = scenario == "still" && t > 8 && t < 16 ? 240 : i / 2
            out.append(Arrival(at: t, index: i, picture: picture))
        }
        return out
    }

    func testReplay() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["PSFR_REPLAY"] != nil else { throw XCTSkip("set PSFR_REPLAY=1 to run") }
        let seconds = Double(env["PSFR_REPLAY_SECONDS"] ?? "") ?? 24
        let scene = FixtureScene(panPerTick: 8)
        let pictures = (0..<40).map { scene.render(tick: $0 * 2) }
        for scenario in (env["PSFR_REPLAY_SCENARIOS"] ?? "steady,bursty,arrivals_evening_drive,arrivals_day,still").split(separator: ",").map(String.init) {
            for hz in (env["PSFR_REPLAY_HZ"] ?? "60,120").split(separator: ",").compactMap({ Double($0) }) {
                for pacing in [Pacing.smooth, .responsive] {
                    let r = try replay(scenario, seconds: seconds, pacing: pacing, hz: hz, output: Double(env["PSFR_REPLAY_OUTPUT"] ?? "") ?? 60, pictures: pictures)
                    print("REPLAY \(scenario) \(Int(hz))Hz \(pacing.rawValue): \(r)")
                }
            }
        }
    }

    private func replay(_ scenario: String, seconds: Double, pacing: Pacing, hz: Double, output: Double, pictures: [CVPixelBuffer]) throws -> String {
        let frames = try Self.arrivals(scenario, seconds: seconds)
        let p = FramePipeline(enhancement: true, outputFPS: output)
        p.setPacing(pacing); p.setGenerationSpeed(.fast)
        var stop = false
        let interval = 1 / hz, start = Clock.now() + 0.1
        var shown: [(at: Double, generated: Bool, arrival: Double)] = []
        let display = Thread {
            // As in the app: the frame is chosen two and a half refreshes before it is visible.
            var k = 0
            while !stop {
                let vsync = start + Double(k) * interval
                k += 1
                let wait = vsync - 2.5 * interval - Clock.now()
                if wait > 0 { usleep(useconds_t(wait * 1_000_000)) }
                p.setPresentLead(vsync - Clock.now())
                if let f = p.dequeue(vsync: vsync, refreshInterval: interval) { shown.append((vsync, f.generated, f.arrival)) }
            }
        }
        display.qualityOfService = .userInteractive
        display.start()
        let done = expectation(description: "played")
        var slept: [Double] = [], spent: [Double] = []
        let feed = Thread {
            for f in frames {
                let wait = start + f.at - Clock.now()
                if wait > 0 { usleep(useconds_t(wait * 1_000_000)) }
                // Forwards and back, so the scene never jumps.
                let n = pictures.count, q = f.picture % (2 * n - 2)
                let called = Clock.now(); slept.append((called - start - f.at) * 1000)
                p.ingest(pictures[q < n ? q : 2 * n - 2 - q], context: FrameContext(index: f.index, streamFPS: 60, arrival: Clock.now(), encodedBytes: 0))
                spent.append((Clock.now() - called) * 1000)
            }
            done.fulfill()
        }
        feed.qualityOfService = .userInteractive
        feed.start()
        wait(for: [done], timeout: seconds + 10)
        usleep(200_000); stop = true; usleep(50_000)
        let s = p.stats.snapshot()
        let from = start + 3, body = shown.filter { $0.at >= from && $0.at < start + seconds }
        let span = seconds - 3
        let gaps = Series(zip(body.dropFirst(), body).map { ($0.at - $1.at) * 1000 })
        let perSecond = (0..<Int(span)).map { n in body.filter { $0.at >= from + Double(n) && $0.at < from + Double(n + 1) }.count }
        let delay = Series(body.filter { !$0.generated }.map { ($0.at - $0.arrival) * 1000 })
        func f(_ v: Double) -> String { String(format: "%.1f", v) }
        return "shown \(f(Double(body.count) / span)) low \(perSecond.min() ?? 0) generated \(f(Double(body.filter(\.generated).count) / span)) new \(f(Double(s.framesDistinct) / seconds)) interval p50 \(f(gaps.p50)) p95 \(f(gaps.p95)) p99 \(f(gaps.p99)) delay p50 \(f(delay.p50)) p95 \(f(delay.p95)) late \(s.generatedLate) failed \(s.generatedFailed) dropped \(s.droppedLate)+\(s.droppedOverflow) resets \(s.timelineResets) cuts \(s.sceneCuts) gen \(f(s.interpolationMs.p50))/\(f(s.interpolationMs.p95)) margin \(f(s.jitterMarginMs)) stalls \(s.linkStalls)+\(s.linkLongStalls) poor \(s.link.poor) feed late p99 \(f(Series(slept).p99)) max \(f(Series(slept).max)) ingest p99 \(f(Series(spent).p99)) max \(f(Series(spent).max)) \(perSecond)"
    }
}
