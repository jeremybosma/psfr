import XCTest
@testable import FGCore

final class TriggerEffectTests: XCTestCase {
    private func effect(_ mode: UInt8, _ bytes: [UInt8], power: Float = 1) -> TriggerEffect {
        TriggerEffect(mode: mode, data: bytes + [UInt8](repeating: 0, count: 10 - bytes.count), power: power)
    }

    func testZonedEffects() {
        // Resistance in zones 2 and 9 at 8/8 and 1/8: two bytes of active zones, then three bits per zone, one lower than the strength.
        let levels = UInt32(7) << 6 | UInt32(0) << 27
        let bytes: [UInt8] = [0x04, 0x02] + (0..<4).map { UInt8(truncatingIfNeeded: levels >> (8 * UInt32($0))) }
        XCTAssertEqual(effect(0x21, bytes), .zonedFeedback([0, 0, 1, 0, 0, 0, 0, 0, 0, 0.125]))
        XCTAssertEqual(effect(0x26, bytes + [0, 0, 51]), .zonedVibration([0, 0, 1, 0, 0, 0, 0, 0, 0, 0.125], frequency: 0.2))
        XCTAssertEqual(effect(0x26, bytes), .off, "a vibration without a frequency")
        XCTAssertEqual(effect(0x27, [0x06, 0, 0x3a, 51]), .zonedVibration([0, 1, 1, 0, 0, 0, 0, 0, 0, 0], frequency: 0.2))
    }

    func testAGunTriggerGivesWay() {
        XCTAssertEqual(effect(0x25, [0x24, 0, 7]), .weapon(start: 2.0 / 9, end: 5.0 / 9, strength: 1))
        XCTAssertEqual(effect(0x22, [0x24, 0, 3]), .weapon(start: 2.0 / 9, end: 5.0 / 9, strength: 0.5))
        XCTAssertEqual(effect(0x25, [0x04, 0, 7]), .off, "an end is missing")
        guard case .weapon(let start, let end, _) = effect(0x02, [250, 10, 200]) else { return XCTFail() }
        XCTAssertGreaterThan(end, start + 0.02, "the system needs the end past the start")
        XCTAssertLessThanOrEqual(end, 1)
    }

    func testSimpleEffectsAndOff() {
        XCTAssertEqual(effect(0x01, [51, 255]), .feedback(start: 0.2, strength: 1))
        XCTAssertEqual(effect(0x11, [51, 5]), .feedback(start: 0.2, strength: 0.5))
        XCTAssertEqual(effect(0x06, [51, 255, 102]), .vibration(start: 0.4, amplitude: 1, frequency: 0.2))
        for mode in [0x00, 0x05, 0x99] as [UInt8] { XCTAssertEqual(effect(mode, [255, 255, 255, 255]), .off) }
        XCTAssertEqual(TriggerEffect(mode: 0x21, data: [1, 2]), .off, "too short")
    }

    func testTheConsolesStrengthSettingApplies() {
        XCTAssertEqual(effect(0x01, [51, 255], power: 0.5), .feedback(start: 0.2, strength: 0.5))
        XCTAssertEqual(effect(0x01, [51, 255], power: 0), .off)
    }

    /// GameController rejects values outside 0...1, so whatever arrives has to end up inside.
    func testEveryInputStaysInRange() {
        var rng = SystemRandomNumberGenerator()
        for mode in UInt8.min...UInt8.max {
            for _ in 0..<200 {
                let values: [Float]
                switch TriggerEffect(mode: mode, data: (0..<10).map { _ in UInt8.random(in: 0...255, using: &rng) }, power: 1.5) {
                case .off: values = []
                case .feedback(let a, let b): values = [a, b]
                case .weapon(let a, let b, let c): values = [a, b, c]; XCTAssertGreaterThan(b, a)
                case .vibration(let a, let b, let c): values = [a, b, c]
                case .zonedFeedback(let v): values = v; XCTAssertEqual(v.count, 10)
                case .zonedVibration(let v, let f): values = v + [f]; XCTAssertEqual(v.count, 10)
                }
                XCTAssertTrue(values.allSatisfy { (0...1).contains($0) }, "mode \(mode): \(values)")
            }
        }
    }
}

final class VibrationSoundTests: XCTestCase {
    private func pcm(_ left: Int16, _ right: Int16) -> [Int16] { (0..<30).flatMap { i in i % 7 == 3 ? [left, right] : [0, 0] } }

    func testLoudnessIsThePeakOfEachSide() {
        func loudness(_ s: [Int16]) -> [UInt8] { s.withUnsafeBytes { let l = RumbleDriver.loudness($0); return [l.0, l.1] } }
        XCTAssertEqual(loudness(pcm(.min, 0)), [255, 0])
        XCTAssertEqual(loudness(pcm(0, 12800)), [0, 100])
        XCTAssertEqual(loudness([]), [0, 0])
    }

    private final class Motors: RumbleMotors {
        private(set) var level: (Float, Float)?
        func play(heavy: Float, light: Float) { level = (heavy, light) }
        func stop() { level = nil }
    }

    func testSoundEndsByItselfAndDoesNotCutAMotorLevel() {
        let d = RumbleDriver(longestHold: 5, soundHold: 0.05, spacing: 0), m = Motors()
        d.setMotors(m); d.setPlaying(true)
        pcm(.min, 0).withUnsafeBytes { d.sound($0) }
        _ = d.status
        XCTAssertEqual(m.level?.0, 1)
        usleep(150_000); _ = d.status
        XCTAssertNil(m.level, "the console sends nothing when it is quiet")

        d.message(heavy: 0, light: 255)
        pcm(0, 0).withUnsafeBytes { d.sound($0) }
        _ = d.status
        XCTAssertEqual(m.level?.1, 1, "silent sound does not end a motor level")
        d.message(heavy: 0, light: 0); _ = d.status
        XCTAssertNil(m.level)
        XCTAssertEqual(d.status.sounds, 2)
    }

    func testAShortSoundEndsOnTimeDuringALongMotorLevel() {
        let d = RumbleDriver(longestHold: 5, soundHold: 0.05, spacing: 0), m = Motors()
        d.setMotors(m); d.setPlaying(true)
        d.message(heavy: 51, light: 0)
        pcm(.min, 0).withUnsafeBytes { d.sound($0) }
        _ = d.status
        XCTAssertEqual(m.level?.0, 1)
        usleep(150_000); _ = d.status
        XCTAssertEqual(m.level?.0, 0.2, "back to the motor level")
    }
}
