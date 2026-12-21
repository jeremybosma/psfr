import CoreVideo
import XCTest
@testable import FGCore

final class CadenceTests: XCTestCase {
    private func verdicts(_ ticks: [(scene: Int, tick: Int)]) -> (CadenceDetector, [FrameVerdict]) {
        var scenes: [Int: FixtureScene] = [:]
        let detector = CadenceDetector()
        var out: [FrameVerdict] = []
        for t in ticks {
            let scene = scenes[t.scene] ?? FixtureScene(width: 640, height: 360, seed: UInt64(t.scene + 1), panPerTick: 4)
            scenes[t.scene] = scene
            out.append(detector.classify(scene.render(tick: t.tick)))
        }
        return (detector, out)
    }

    func testRepeatedFramesAreRecognisedInHalfRateStream() {
        let (detector, v) = verdicts((0..<80).map { (0, $0 / 2 * 2) })
        for i in 1..<80 { XCTAssertEqual(v[i].distinct, i % 2 == 0, "frame \(i)") }
        XCTAssertEqual(detector.pattern, .half)
    }

    func testNativeRateStreamKeepsEveryFrame() {
        let (detector, v) = verdicts((0..<60).map { (0, $0) })
        XCTAssertTrue(v.allSatisfy { $0.distinct })
        XCTAssertEqual(detector.pattern, .native)
        XCTAssertFalse(v.dropFirst().contains { $0.sceneCut }, "a steady pan is not a cut")
    }

    func testStillSceneHasNoNewPictures() {
        let (detector, v) = verdicts((0..<60).map { _ in (0, 10) })
        XCTAssertFalse(v.dropFirst().contains { $0.distinct })
        XCTAssertEqual(detector.pattern, .still)
    }

    func testCadenceChangeIsFollowed() {
        let ticks = (0..<60).map { (0, $0 / 2 * 2) } + (60..<140).map { (0, $0) }
        let (detector, v) = verdicts(ticks)
        XCTAssertEqual(detector.pattern, .native)
        XCTAssertTrue(v[100...].allSatisfy { $0.distinct })
    }

    func testSceneCutIsFlagged() {
        let ticks = (0..<40).map { (0, $0) } + (40..<60).map { (1, $0) }
        let (_, v) = verdicts(ticks)
        XCTAssertTrue(v[40].sceneCut)
        XCTAssertFalse(v[1..<40].contains { $0.sceneCut })
        XCTAssertFalse(v[41...].contains { $0.sceneCut })
    }
}

final class InputTests: XCTestCase {
    private func wait(_ s: Double) { Thread.sleep(forTimeInterval: s) }

    func testEveryPressEndsByItself() throws {
        let m = InputMixer(); m.setStreamActive(true)
        try m.run([SyntheticStep(durationMs: 80, buttons: ["cross"])], owner: 1)
        wait(0.03)
        XCTAssertEqual(m.status.state.buttons, PadButton.cross.mask)
        wait(0.12)
        XCTAssertEqual(m.status.state, .neutral)
    }

    func testSticksAndTriggers() throws {
        let m = InputMixer(); m.setStreamActive(true)
        try m.run([SyntheticStep(durationMs: 200, stick: "right", x: 0.5, y: -1), SyntheticStep(durationMs: 200, trigger: "r2", value: 0.5)], owner: 1)
        wait(0.03)
        let s = m.status.state
        XCTAssertEqual(s.rx, 16383); XCTAssertEqual(s.ry, -32767); XCTAssertEqual(s.r2, 127)
    }

    func testSequenceRunsStepsAtTheirTimes() throws {
        let m = InputMixer(); m.setStreamActive(true)
        let total = try m.run([SyntheticStep(atMs: 0, durationMs: 60, buttons: ["dpad_up"]), SyntheticStep(atMs: 120, durationMs: 60, buttons: ["dpad_down"])], owner: 1)
        XCTAssertEqual(total, 180)
        wait(0.03); XCTAssertEqual(m.status.buttons, ["dpad_up"])
        wait(0.06); XCTAssertEqual(m.status.buttons, [])
        wait(0.06); XCTAssertEqual(m.status.buttons, ["dpad_down"])
        wait(0.08); XCTAssertEqual(m.status.buttons, [])
    }

    func testEmergencyStopLatchesUntilResume() throws {
        let m = InputMixer(); m.setStreamActive(true)
        try m.run([SyntheticStep(durationMs: 5000, buttons: ["r1"])], owner: 1)
        m.emergencyStop()
        XCTAssertEqual(m.status.state, .neutral)
        XCTAssertThrowsError(try m.run([SyntheticStep(durationMs: 50, buttons: ["r1"])], owner: 1))
        m.resume()
        XCTAssertNoThrow(try m.run([SyntheticStep(durationMs: 50, buttons: ["r1"])], owner: 1))
    }

    func testClientDisconnectReleasesItsInput() throws {
        let m = InputMixer(); m.setStreamActive(true)
        try m.run([SyntheticStep(durationMs: 5000, stick: "left", x: 1, y: 0)], owner: 7)
        wait(0.02)
        XCTAssertNotEqual(m.status.state, .neutral)
        m.ownerDisconnected(7)
        XCTAssertEqual(m.status.state, .neutral)
    }

    func testStreamLossReleasesAndBlocks() throws {
        let m = InputMixer(); m.setStreamActive(true)
        try m.run([SyntheticStep(durationMs: 5000, buttons: ["l1"])], owner: 1)
        m.setStreamActive(false)
        wait(0.02)
        XCTAssertEqual(m.status.state, .neutral)
        XCTAssertThrowsError(try m.run([SyntheticStep(durationMs: 50, buttons: ["l1"])], owner: 1))
    }

    func testPhysicalControllerTakesOver() throws {
        let m = InputMixer(); m.setStreamActive(true)
        try m.run([SyntheticStep(durationMs: 5000, stick: "right", x: 1, y: 0)], owner: 1)
        var pad = ControllerState(); pad.buttons = PadButton.circle.mask
        m.setPhysical(pad, connected: true, name: "Test pad")
        wait(0.02)
        XCTAssertEqual(m.status.state, pad, "only the physical state is sent")
        XCTAssertEqual(m.status.syntheticActions, 0)
        XCTAssertThrowsError(try m.run([SyntheticStep(durationMs: 50, buttons: ["cross"])], owner: 1))
    }

    func testKeyboardMergesAndTakesOverFromSyntheticInput() throws {
        let m = InputMixer(); m.setStreamActive(true)
        try m.run([SyntheticStep(durationMs: 5000, buttons: ["r1"])], owner: 1)
        var keys = ControllerState(); keys.lx = -32767
        m.setKeyboard(keys)
        XCTAssertEqual(m.status.state, keys)
        XCTAssertTrue(m.status.keyboardActive)
        XCTAssertThrowsError(try m.run([SyntheticStep(durationMs: 50, buttons: ["r1"])], owner: 1))
        m.setKeyboard(.neutral)
        XCTAssertEqual(m.status.state, .neutral)
    }

    func testEmergencyStopSilencesKeyboardButNotController() {
        let m = InputMixer(); m.setStreamActive(true)
        var keys = ControllerState(); keys.buttons = PadButton.cross.mask
        var pad = ControllerState(); pad.buttons = PadButton.circle.mask
        m.setKeyboard(keys)
        m.emergencyStop()
        XCTAssertEqual(m.status.state, .neutral)
        m.setPhysical(pad, connected: true)
        wait(0.02)
        XCTAssertEqual(m.status.state, pad)
        m.setPhysical(.neutral, connected: true)
        m.resume()
        wait(0.02)
        XCTAssertEqual(m.status.state, keys)
    }

    func testKeysMapToSticksButtonsAndTriggers() {
        let b: [UInt16: KeyAction] = [1: .leftStick(x: 0, y: -1), 2: .leftStick(x: 1, y: 0), 3: .leftStick(x: -1, y: 0), 4: .rightStick(x: 0, y: 1), 5: .button(.cross), 6: .r2]
        let s = KeyAction.state(for: [1, 2, 4, 5, 6, 99], bindings: b)
        XCTAssertEqual(s.lx, 23169); XCTAssertEqual(s.ly, -23169)
        XCTAssertEqual(s.rx, 0); XCTAssertEqual(s.ry, 32767)
        XCTAssertEqual(s.buttons, PadButton.cross.mask); XCTAssertEqual(s.r2, 255); XCTAssertEqual(s.l2, 0)
        XCTAssertEqual(KeyAction.state(for: [2, 3], bindings: b).lx, 0)
    }

    func testLimitsAndNamesAreChecked() {
        let m = InputMixer(); m.setStreamActive(true)
        XCTAssertThrowsError(try m.run([SyntheticStep(durationMs: InputMixer.maxActionMs + 1, buttons: ["cross"])], owner: 1))
        XCTAssertThrowsError(try m.run([SyntheticStep(durationMs: 50, buttons: ["jump"])], owner: 1))
        XCTAssertThrowsError(try m.run([SyntheticStep(durationMs: 50)], owner: 1))
    }
}

final class PlumbingTests: XCTestCase {
    func testNALSplitting() {
        let bytes: [UInt8] = [0, 0, 0, 1, 0x67, 1, 2, 0, 0, 1, 0x68, 3, 0, 0, 0, 1, 0x65, 9, 9, 9]
        let ranges = bytes.withUnsafeBufferPointer { splitNALUnits($0) }
        XCTAssertEqual(ranges.map { Array(bytes[$0]) }, [[0x67, 1, 2], [0x68, 3], [0x65, 9, 9, 9]])
    }

    func testControlSocketRoundTripAndDisconnect() throws {
        let path = NSTemporaryDirectory() + "fg-test-\(getpid()).sock"
        let gone = expectation(description: "disconnect reported")
        let server = ControlServer(path: path, handler: { req, _ in ["ok": true, "echo": req["cmd"] ?? ""] }, onDisconnect: { _ in gone.fulfill() })
        try server.start()
        do {
            let client = try ControlClient(path: path)
            XCTAssertEqual(try client.send(["cmd": "status"])["echo"] as? String, "status")
        }
        wait(for: [gone], timeout: 2)
        server.stop()
    }

    func testPassThroughShowsNewestFrameAndCountsTheSkippedOne() {
        let p = FramePipeline(enhancement: false)
        let scene = FixtureScene(width: 640, height: 360)
        let now = Clock.now()
        p.ingest(scene.render(tick: 0), context: FrameContext(index: 0, streamFPS: 60, arrival: now, encodedBytes: 0))
        p.ingest(scene.render(tick: 1), context: FrameContext(index: 1, streamFPS: 60, arrival: now + 0.004, encodedBytes: 0))
        let f = p.dequeue(vsync: now + 0.02, refreshInterval: 1.0 / 120)
        XCTAssertNotNil(f)
        XCTAssertEqual(f?.arrival, now + 0.004)
        XCTAssertEqual(p.stats.snapshot().droppedLate, 1)
        XCTAssertNil(p.dequeue(vsync: now + 0.03, refreshInterval: 1.0 / 120))
    }

    /// Replays frame arrival times recorded on a home network with both ends on Wi-Fi.
    private func replay(_ name: String) throws -> (poorShare: Double, health: [LinkHealth], monitor: LinkMonitor) {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name).json")
        let gaps = try JSONDecoder().decode([Double].self, from: Data(contentsOf: url))
        var m = LinkMonitor(), t = 0.0, next = 5.0, seen: [LinkHealth] = []
        // The recordings start mid-stream; a steady lead-in takes the place of the start-up seconds the monitor skips.
        for _ in 0..<360 { m.frame(at: t, interval: 1.0 / 60); t += 1.0 / 60 }
        next = t + 5
        for g in gaps {
            t += g / 1000
            m.frame(at: t, interval: 1.0 / 60)
            if t >= next { seen.append(m.health(at: t)); next += 5 }
        }
        seen.append(m.health(at: t))
        return (Double(seen.filter(\.poor).count) / Double(seen.count), seen, m)
    }

    func testEveningDriveOnCrowdedWiFiIsPoorWithinSeconds() throws {
        let r = try replay("arrivals_evening_drive")
        XCTAssertTrue(r.health.last!.poor)
        XCTAssertGreaterThanOrEqual(r.health.last!.stalls, 15)
    }

    func testDaytimeLinkIsPoorMostOfTheTime() throws {
        let r = try replay("arrivals_day")
        XCTAssertGreaterThan(r.poorShare, 0.7)
    }

    func testNightLinkIsPoorOnlyAroundItsHangs() throws {
        let r = try replay("arrivals_night")
        XCTAssertFalse(r.health[2].poor, "calm before the first hang")
        XCTAssertTrue(r.health.contains { $0.poor && $0.longStalls >= 3 })
        XCTAssertLessThan(r.health.map(\.stalls).max()!, LinkMonitor.poorStalls, "short stalls alone never crossed the limit that night")
    }

    func testSteadyStreamAndPausesAreNotStalls() {
        var m = LinkMonitor()
        var t = 0.0
        for i in 0..<3600 { t += 1.0 / 60 + (i % 7 == 0 ? 0.012 : -0.002); m.frame(at: t, interval: 1.0 / 60) }
        t += 30; m.frame(at: t, interval: 1.0 / 60)
        let h = m.health(at: t)
        XCTAssertEqual(h.stalls, 0); XCTAssertFalse(h.poor)
    }

    /// Four minutes of a 30 FPS game: every other frame is a new picture that takes `split` longer to arrive than its repeat, plus random delay.
    private func thirtyFPSGame(split: Double, jitter: Double, holdEvery: Double? = nil) -> LinkHealth {
        var m = LinkMonitor(), rng: UInt64 = 7, last = 0.0, held = 0.0, next = holdEvery ?? .infinity, seen = LinkHealth()
        for i in 0..<(240 * 60) {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            var t = Double(i) / 60 + (i % 2 == 0 ? split : 0) - jitter * log(1 - Double(rng >> 33) / Double(1 << 31))
            if t > next { held = t + 0.05; next = t + holdEvery! }
            t = max(t, held, last + 0.0003); last = t
            m.frame(at: t, interval: 1.0 / 60)
            let h = m.health(at: t)
            if h.stalls >= seen.stalls { seen = h }
        }
        return seen
    }

    func testUnevenFramesOfAThirtyFPSGameAreNotStalls() {
        let h = thirtyFPSGame(split: 0.012, jitter: 0.004)
        XCTAssertLessThan(h.stalls, LinkMonitor.calmStalls)
        XCTAssertFalse(h.poor)
        XCTAssertNil(h.suggestedBitrate(streamKbps: 35000, defaultKbps: 15000, declinedKbps: 0))
    }

    func testStallsInAThirtyFPSGameStillCount() {
        let h = thirtyFPSGame(split: 0.012, jitter: 0.001, holdEvery: 2)
        XCTAssertGreaterThanOrEqual(h.stalls, 25)
        XCTAssertTrue(h.poor)
    }

    func testLowerBitrateIsSuggestedOnlyOnAPoorLinkAboveTheDefault() {
        var h = LinkHealth()
        XCTAssertNil(h.suggestedBitrate(streamKbps: 35000, defaultKbps: 15000, declinedKbps: 0), "healthy link")
        h.poor = true
        XCTAssertEqual(h.suggestedBitrate(streamKbps: 35000, defaultKbps: 15000, declinedKbps: 0), 15000)
        XCTAssertEqual(h.suggestedBitrate(streamKbps: 25000, defaultKbps: 15000, declinedKbps: 35000), 15000, "turned down for another bitrate")
        XCTAssertNil(h.suggestedBitrate(streamKbps: 35000, defaultKbps: 15000, declinedKbps: 35000), "already turned down")
        XCTAssertNil(h.suggestedBitrate(streamKbps: 15000, defaultKbps: 15000, declinedKbps: 0), "at the default")
        XCTAssertNil(h.suggestedBitrate(streamKbps: 10000, defaultKbps: 15000, declinedKbps: 0), "below the default")
    }

    func testQueueStaysBounded() {
        let p = FramePipeline(enhancement: false)
        let scene = FixtureScene(width: 640, height: 360)
        let now = Clock.now()
        for i in 0..<40 { p.ingest(scene.render(tick: i), context: FrameContext(index: i, streamFPS: 60, arrival: now + Double(i) / 60, encodedBytes: 0)) }
        XCTAssertGreaterThan(p.stats.snapshot().droppedOverflow, 0)
        var served = 0
        while p.dequeue(vsync: now + 10, refreshInterval: 1.0 / 60) != nil { served += 1 }
        XCTAssertLessThanOrEqual(served, 6)
    }

    func testKeysCountOnlyWithFullFocus() {
        let ok = KeyboardFocus(streaming: true, appActive: true, appFrontmost: true, windowIsKey: true)
        var cases: [KeyboardFocus] = []
        var f = ok; f.streaming = false; cases.append(f)
        f = ok; f.appActive = false; cases.append(f)
        f = ok; f.appFrontmost = false; cases.append(f)          // an event posted straight to the process while another app is in front
        f = ok; f.windowIsKey = false; cases.append(f)
        f = ok; f.sheetOpen = true; cases.append(f)
        f = ok; f.typing = true; cases.append(f)
        for focus in cases {
            var g = KeyboardGate()
            let r = g.handle(code: 8, event: .down(isRepeat: false), bound: true, shortcutModifier: false, focus: focus)
            XCTAssertFalse(r.consumed); XCTAssertTrue(g.held.isEmpty)
        }
        var g = KeyboardGate()
        XCTAssertTrue(g.handle(code: 8, event: .down(isRepeat: false), bound: true, shortcutModifier: false, focus: ok).changed)
        XCTAssertEqual(g.held, [8])
    }

    func testHeldKeysReleaseWhenFocusIsLost() {
        let ok = KeyboardFocus(streaming: true, appActive: true, appFrontmost: true, windowIsKey: true)
        var away = ok; away.appFrontmost = false; away.appActive = false; away.windowIsKey = false
        var g = KeyboardGate()
        _ = g.handle(code: 13, event: .down(isRepeat: false), bound: true, shortcutModifier: false, focus: ok)
        _ = g.handle(code: 56, event: .modifier(down: true), bound: true, shortcutModifier: false, focus: ok)
        XCTAssertEqual(g.held, [13, 56])
        XCTAssertFalse(g.check(ok))
        XCTAssertTrue(g.check(away))                                  // the watchdog, with no notification and no key event
        XCTAssertTrue(g.held.isEmpty)
        // The key-up that arrives after focus returns is for a key no longer held: it is not consumed and changes nothing.
        let up = g.handle(code: 13, event: .up, bound: true, shortcutModifier: false, focus: ok)
        XCTAssertFalse(up.consumed); XCTAssertFalse(up.changed)
        // A repeat of a key pressed before focus returned must not start holding it.
        let rep = g.handle(code: 13, event: .down(isRepeat: true), bound: true, shortcutModifier: false, focus: ok)
        XCTAssertFalse(rep.changed); XCTAssertTrue(g.held.isEmpty)
        // Any key event without focus releases everything, and so does a shortcut modifier.
        _ = g.handle(code: 13, event: .down(isRepeat: false), bound: true, shortcutModifier: false, focus: ok)
        XCTAssertTrue(g.handle(code: 0, event: .down(isRepeat: false), bound: true, shortcutModifier: false, focus: away).changed)
        _ = g.handle(code: 13, event: .down(isRepeat: false), bound: true, shortcutModifier: false, focus: ok)
        XCTAssertTrue(g.handle(code: 12, event: .down(isRepeat: false), bound: true, shortcutModifier: true, focus: ok).changed)
        XCTAssertTrue(g.held.isEmpty)
    }

    func testRepeatsWithEncoderNoiseAreSeparatedFromNewPictures() {
        // Scores as measured on an HEVC stream of a 30 FPS game: noisy repeats, new pictures, and a few frames where motion starts.
        var scores: [Float] = [2.21, 4.6, 9.4, 17.08]
        for i in 0..<58 { scores.append(0.24 + Float(i % 9) * 0.11); scores.append(21 + Float(i % 10)) }
        let split = CadenceDetector.twoClusterSplit(scores.map { log($0 + 0.02) }.sorted())
        XCTAssertNotNil(split)
        if let split { XCTAssertGreaterThan(exp(split), 1.2); XCTAssertLessThan(exp(split), 21) }
    }

    func testContinuousMotionIsNotSplitIntoRepeatsAndNewPictures() {
        // True 60 FPS motion at varying speed: one spread-out group.
        let scores = (0..<120).map { Float(4) + Float(($0 * 37) % 100) * 0.26 }
        XCTAssertNil(CadenceDetector.twoClusterSplit(scores.map { log($0 + 0.02) }.sorted()))
    }
}
