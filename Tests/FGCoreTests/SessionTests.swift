import IOKit.pwr_mgt
import XCTest
@testable import FGCore

final class DisplayHoldTests: XCTestCase {
    /// What macOS lists for this process.
    private var holds: Int {
        var all: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&all) == kIOReturnSuccess, let d = all?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return -1 }
        return (d[NSNumber(value: getpid())] ?? []).filter { $0["AssertType"] as? String == "PreventUserIdleDisplaySleep" && $0["AssertName"] as? String == "PSFR is streaming" }.count
    }

    func testTheDisplayIsHeldOnceAndLetGo() {
        var hold: DisplayHold? = DisplayHold()
        XCTAssertEqual(holds, 0)
        hold?.set(true); hold?.set(true)
        XCTAssertEqual(holds, 1)
        hold?.set(false); hold?.set(false)
        XCTAssertEqual(holds, 0)
        hold?.set(true)
        hold = nil
        XCTAssertEqual(holds, 0)
    }
}

final class PasscodePromptTests: XCTestCase {
    func testOnlyACompleteCodeIsSentAndOnlyOnce() {
        var p = PasscodePrompt(incorrect: false)
        XCTAssertEqual(p.state, .asking)
        for bad in ["", "123", "12345", "12a4", "١٢٣٤"] { XCTAssertNil(p.submit(bad)) }
        XCTAssertEqual(p.submit("0420"), "0420")
        XCTAssertEqual(p.state, .checking)
        XCTAssertNil(p.submit("0420"))
        XCTAssertEqual(PasscodePrompt(incorrect: true).state, .wrong)
    }

    func testTheFieldKeepsFourDigits() {
        XCTAssertEqual(PasscodePrompt.digits(in: " 1a2-34 56"), "1234")
        XCTAssertEqual(PasscodePrompt.digits(in: "٣x"), "")
    }

    func testThePromptNeverHoldsTheCode() {
        var p = PasscodePrompt(incorrect: false)
        _ = p.submit("4831")
        XCTAssertFalse("\(p)".contains("4831"))
    }
}

private final class FakeMotors: RumbleMotors {
    private let lock = NSLock()
    private var log: [String] = []
    var calls: [String] { lock.lock(); defer { lock.unlock() }; return log }
    var running: Bool { calls.last.map { $0 != "stop" } ?? false }
    func play(heavy: Float, light: Float) { lock.lock(); log.append(String(format: "%.1f %.1f", heavy, light)); lock.unlock() }
    func stop() { lock.lock(); log.append("stop"); lock.unlock() }
}

final class RumbleTests: XCTestCase {
    private func driver(hold: Double = 5, spacing: Double = 0) -> (RumbleDriver, FakeMotors) {
        let d = RumbleDriver(longestHold: hold, spacing: spacing), m = FakeMotors()
        d.setMotors(m); d.setPlaying(true)
        return (d, m)
    }

    func testLevelsReachTheRightMotorAndEnd() {
        let (d, m) = driver()
        d.message(heavy: 255, light: 0); d.message(heavy: 0, light: 51); d.message(heavy: 0, light: 0)
        XCTAssertEqual(d.status.messages, 3)
        XCTAssertEqual(m.calls, ["1.0 0.0", "0.0 0.2", "stop"])
    }

    func testMotorsStopWhenTheSessionEndsAndStayOff() {
        let (d, m) = driver()
        d.message(heavy: 200, light: 200); d.setPlaying(false); d.message(heavy: 200, light: 200)
        _ = d.status
        XCTAssertFalse(m.running)
        XCTAssertEqual(m.calls.count, 2)
    }

    func testMotorsHaveStoppedWhenQuittingReturns() {
        let (d, m) = driver()
        d.message(heavy: 200, light: 0); d.stopNow()
        XCTAssertEqual(m.calls.last, "stop")
    }

    func testAStalledStreamStopsTheMotorsUntilTheNextMessage() {
        let (d, m) = driver()
        d.message(heavy: 200, light: 0); d.silence(); _ = d.status
        XCTAssertFalse(m.running)
        d.message(heavy: 200, light: 0); _ = d.status
        XCTAssertTrue(m.running)
    }

    func testTheConsolesVibrationStrengthApplies() {
        let (d, m) = driver()
        d.setStrength(0.5); d.message(heavy: 255, light: 0); d.setStrength(0); d.message(heavy: 255, light: 255)
        _ = d.status
        XCTAssertEqual(m.calls, ["0.5 0.0", "stop"])
    }

    func testAnotherControllerTakesOver() {
        let (d, m) = driver()
        d.message(heavy: 255, light: 255)
        let next = FakeMotors()
        d.setMotors(next); _ = d.status
        XCTAssertFalse(m.running)
        XCTAssertEqual(next.calls, ["1.0 1.0"])
        d.setMotors(nil); _ = d.status
        XCTAssertFalse(next.running)
    }

    func testAForgottenVibrationEnds() {
        let (d, m) = driver(hold: 0.4)
        d.message(heavy: 255, light: 0)
        for _ in 0..<5 { usleep(100_000); d.message(heavy: 255, light: 0) }
        _ = d.status
        XCTAssertTrue(m.running, "a repeated level goes on")
        usleep(700_000); _ = d.status
        XCTAssertEqual(m.calls, ["1.0 0.0", "stop"])
    }

    func testFastChangesAreThinnedOutButTheLastOneCounts() {
        let (d, m) = driver(spacing: 0.05)
        for level in 1...100 { d.message(heavy: UInt8(level), light: 0) }
        usleep(200_000); _ = d.status
        XCTAssertLessThan(m.calls.count, 5)
        XCTAssertEqual(m.calls.last, String(format: "%.1f 0.0", 100.0 / 255))
    }
}
