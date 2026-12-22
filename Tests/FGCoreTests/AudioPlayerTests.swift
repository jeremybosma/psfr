import AVFoundation
import XCTest
@testable import FGCore

/// Stands in for the Mac's sound output, so switching devices can be played out without any.
private final class FakeOutput: AudioOutput {
    static var made: [FakeOutput] = []
    static var available = true, latency = 0.02
    var onChange: (() -> Void)?
    var isCurrent = false
    var render: AudioRender?
    var latency: Double { Self.latency }
    init() { Self.made.append(self) }

    func start(sampleRate: Double, render: @escaping AudioRender) throws {
        guard Self.available else { throw NoAudioOutput() }
        self.render = render
        isCurrent = true
    }

    func stop() { isCurrent = false; render = nil }

    /// Plays `frames` and returns the left channel.
    func play(_ frames: Int) -> [Float] {
        let list = AudioBufferList.allocate(maximumBuffers: 2)
        var left = [Float](repeating: 0, count: frames), right = left
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: l.baseAddress)
                list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: r.baseAddress)
                render?(frames, list)
            }
        }
        free(list.unsafeMutablePointer)
        return left
    }
}

final class AudioPlayerTests: XCTestCase {
    override func setUp() { FakeOutput.made = []; FakeOutput.available = true; FakeOutput.latency = 0.02 }

    private func player(restartLimit: (count: Int, seconds: Double) = (100, 10)) -> AudioPlayer {
        let p = AudioPlayer(makeOutput: { FakeOutput() }, settle: 0.02, retryDelays: [0.02, 0.02], restartLimit: restartLimit)
        p.configure(channels: 2, sampleRate: 48000)
        p.flush()
        return p
    }

    private func wait(_ seconds: Double, _ p: AudioPlayer) { usleep(useconds_t(seconds * 1_000_000)); p.flush() }

    /// Waits for a new output to be open; a busy Mac can take longer than usual.
    private func waitForOutput(_ number: Int, _ p: AudioPlayer) {
        for _ in 0..<200 where FakeOutput.made.count < number || !p.snapshot.running { wait(0.01, p) }
    }

    /// Sends sound whose value counts up by one per 480 frames, so the test can tell how old a sample is.
    private func send(_ p: AudioPlayer, blocks: Range<Int>) {
        for b in blocks { p.push([Int16](repeating: Int16(b), count: 960), frames: 480) }
    }

    func testReopensTheOutputWhenSoundStopsOrTheDeviceChanges() {
        let p = player()
        XCTAssertEqual(FakeOutput.made.count, 1)
        // The engine reports one switch several times.
        FakeOutput.made[0].isCurrent = false
        for _ in 0..<5 { FakeOutput.made[0].onChange?() }
        waitForOutput(2, p)
        wait(0.1, p)
        XCTAssertEqual(FakeOutput.made.count, 2)
        XCTAssertTrue(p.snapshot.running)
        XCTAssertEqual(p.snapshot.outputRestarts, 1)
    }

    func testAChangeThatLeavesSoundPlayingRestartsNothing() {
        let p = player()
        for _ in 0..<5 { FakeOutput.made[0].onChange?(); wait(0.03, p) }
        XCTAssertEqual(FakeOutput.made.count, 1)
    }

    func testWhenTheSystemMovesTheOutputByItselfOnlyTheWaitChanges() {
        let p = player()
        p.setVideoDelay(seconds: 0.07)
        FakeOutput.latency = 0.06
        FakeOutput.made[0].onChange?()
        for _ in 0..<200 where p.snapshot.targetMs > 90 { wait(0.01, p) }
        XCTAssertEqual(p.snapshot.targetMs, 70, accuracy: 0.1)
        XCTAssertEqual(FakeOutput.made.count, 1)
        XCTAssertEqual(p.snapshot.outputRestarts, 0)
    }

    func testAnOutputThatKeepsStoppingCannotCauseARestartLoop() {
        let p = player(restartLimit: (3, 60))
        for _ in 0..<12 { let o = FakeOutput.made.last!; o.isCurrent = false; o.onChange?(); wait(0.03, p) }
        XCTAssertEqual(p.snapshot.outputRestarts, 3)
    }

    func testNoOutputIsRetriedAFewTimesAndAgainWhenOneAppears() {
        let p = player()
        FakeOutput.available = false
        FakeOutput.made[0].isCurrent = false; FakeOutput.made[0].onChange?()
        wait(0.3, p)
        XCTAssertEqual(FakeOutput.made.count, 4, "one attempt and two retries after the first output")
        XCTAssertFalse(p.snapshot.running)
        FakeOutput.available = true
        FakeOutput.made.last!.onChange?()
        waitForOutput(5, p)
        XCTAssertTrue(p.snapshot.running)
    }

    func testStoppingEndsRestarts() {
        let p = player()
        let o = FakeOutput.made[0]
        o.isCurrent = false; o.onChange?()
        p.stop()
        wait(0.1, p)
        XCTAssertEqual(FakeOutput.made.count, 1)
        XCTAssertFalse(p.snapshot.running)
    }

    func testSoundIsInStepAgainAfterASwitch() {
        let p = player()
        p.setVideoDelay(seconds: 0.07)   // 30 ms of buffer and 70 ms for the picture: 100 ms, or ten blocks
        send(p, blocks: 1..<11)
        XCTAssertEqual(FakeOutput.made[0].play(480).first! * 32768, 1, accuracy: 0.01)
        FakeOutput.made[0].isCurrent = false; FakeOutput.made[0].onChange?()
        send(p, blocks: 11..<61)         // half a second arrives while nothing plays
        waitForOutput(2, p)
        XCTAssertEqual(p.snapshot.bufferedMs, 100, accuracy: 1)
        XCTAssertEqual(FakeOutput.made[1].play(480).first! * 32768, 51, accuracy: 0.01, "ten blocks behind the newest, as before the switch")
    }

    func testWirelessLatencyIsTakenOffTheWait() {
        let p = player()
        p.setVideoDelay(seconds: 0.07)
        XCTAssertEqual(p.snapshot.targetMs, 100, accuracy: 0.1)
        FakeOutput.latency = 0.06
        FakeOutput.made[0].isCurrent = false; FakeOutput.made[0].onChange?()
        waitForOutput(2, p)
        XCTAssertEqual(p.snapshot.targetMs, 70, accuracy: 0.1)
        FakeOutput.latency = 0.2
        FakeOutput.made[1].isCurrent = false; FakeOutput.made[1].onChange?()
        waitForOutput(3, p)
        XCTAssertEqual(p.snapshot.targetMs, 60, accuracy: 0.1, "enough stays to cover gaps in the network")
        p.setVideoDelay(seconds: 0)
        XCTAssertEqual(p.snapshot.targetMs, 30, accuracy: 0.1, "never more than without wireless headphones")
    }
}
