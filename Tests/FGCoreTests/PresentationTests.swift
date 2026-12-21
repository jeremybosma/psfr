import XCTest
@testable import FGCore

final class PresentationTests: XCTestCase {
    private let tick = 1.0 / 120

    func testLateInterpolationCannotFollowItsRealFrame() {
        let pipeline = FramePipeline()
        let buffer = PixelUtil.makeNV12(width: 64, height: 64)
        pipeline.enqueue(buffer, target: 1, generated: false, arrival: 0.96)
        XCTAssertEqual(pipeline.dequeue(vsync: 1, refreshInterval: tick)?.target, 1)

        pipeline.enqueue(buffer, target: 1 - 2 * tick, generated: true, arrival: 0.96)
        XCTAssertNil(pipeline.dequeue(vsync: 1 + tick, refreshInterval: tick))
        XCTAssertEqual(pipeline.stats.snapshot().droppedLate, 1)

        pipeline.enqueue(buffer, target: 1 + 4 * tick, generated: false, arrival: 0.99)
        pipeline.enqueue(buffer, target: 1 + 2 * tick, generated: true, arrival: 0.99)
        XCTAssertEqual(pipeline.dequeue(vsync: 1 + 2 * tick, refreshInterval: tick)?.generated, true)
        XCTAssertEqual(pipeline.dequeue(vsync: 1 + 4 * tick, refreshInterval: tick)?.generated, false)
    }

    /// Plays a steady 30 FPS game at 60 on a 60 Hz display, with each frame queued when it would really be ready. Returns the fewest frames
    /// shown at any alignment between the stream and the display. The clock is simulated, so the result is exact.
    private func fewestShown(earlyLimit: Double?, jitter: Double) -> Int {
        let refresh = 1.0 / 60, lead = 2.5 * refresh, pictures = 60
        let buffer = PixelUtil.makeNV12(width: 64, height: 64)
        return (0..<16).map { step in
            let pipeline = FramePipeline()
            pipeline.earlyLimit = earlyLimit
            var ready: [(at: Double, target: Double, generated: Bool)] = []
            for n in 0..<pictures {
                // The delay budget: one frame of holding, 11.8 ms to generate, 1 ms of jitter margin, the display's lead and 2 ms to spare.
                let due = Double(n) / 30, arrival = due + (n % 2 == 0 ? jitter : 0), target = due + refresh + 0.0118 + 0.001 + lead + 0.002
                ready.append((arrival, target, false))
                if n > 0 { ready.append((arrival + 0.0105, target - refresh, true)) }
            }
            ready.sort { $0.at < $1.at }
            var shown = 0
            for tick in 0..<(pictures * 2 + 10) {
                let vsync = Double(tick) * refresh + Double(step) / 1000
                while let f = ready.first, f.at <= vsync - lead { pipeline.enqueue(buffer, target: f.target, generated: f.generated, arrival: f.at); ready.removeFirst() }
                if pipeline.dequeue(vsync: vsync, refreshInterval: refresh) != nil { shown += 1 }
            }
            return shown
        }.min()!
    }

    func testResponsiveKeepsGeneratedFramesOnA60HzDisplayAtEveryAlignment() {
        XCTAssertGreaterThanOrEqual(fewestShown(earlyLimit: 0.002, jitter: 0.001), 118, "of 119 frames")
        XCTAssertLessThan(fewestShown(earlyLimit: nil, jitter: 0.001), 100, "asking half a refresh early loses generated frames that were on time")
    }

    func testOnlyResponsivePacingLimitsHowEarlyAFrameIsShown() {
        let scene = FixtureScene(width: 640, height: 360, panPerTick: 4)
        for (pacing, limit) in [(Pacing.smooth, nil), (.responsive, 0.002)] as [(Pacing, Double?)] {
            let pipeline = FramePipeline()
            pipeline.setPacing(pacing)
            for i in 0..<8 { pipeline.ingest(scene.render(tick: i / 2 * 2), context: FrameContext(index: i, streamFPS: 60, arrival: 100 + Double(i) / 60, encodedBytes: 0)) }
            XCTAssertEqual(pipeline.earlyLimit, limit)
        }
    }

    func testLateBatchCannotRewindPastANewerPicture() {
        let pipeline = FramePipeline(outputFPS: 120)
        let buffer = PixelUtil.makeNV12(width: 64, height: 64)
        pipeline.enqueue(buffer, target: 1, generated: false, arrival: 0.91)
        XCTAssertNotNil(pipeline.dequeue(vsync: 1, refreshInterval: tick))
        pipeline.enqueue(buffer, target: 1 + 4 * tick, generated: false, arrival: 0.94)
        for slot in 1...3 {
            pipeline.enqueue(buffer, target: 1 - Double(4 - slot) * tick, generated: true, arrival: 0.91)
        }
        XCTAssertNil(pipeline.dequeue(vsync: 1 + tick, refreshInterval: tick))
        XCTAssertEqual(pipeline.stats.snapshot().droppedLate, 3)
        XCTAssertEqual(pipeline.dequeue(vsync: 1 + 4 * tick, refreshInterval: tick)?.generated, false)

        pipeline.discontinuity()
        pipeline.enqueue(buffer, target: 0.5, generated: true, arrival: 0.45)
        XCTAssertEqual(pipeline.dequeue(vsync: 0.5, refreshInterval: tick)?.generated, true)
    }
}
