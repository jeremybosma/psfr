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
