import Foundation

/// The two vibration motors of a controller. Called on one queue only.
public protocol RumbleMotors: AnyObject {
    /// Strength of the heavy, slow motor on the left and the light, fast one on the right, 0...1. Holds until the next call.
    func play(heavy: Float, light: Float)
    func stop()
}

public struct RumbleStatus: Codable, Equatable {
    /// Rumble messages and pieces of vibration sound received this session, and the last level asked for, 0...255.
    public var messages = 0, sounds = 0
    public var heavy = 0, light = 0
    public init() {}
}

/// Passes the console's vibration on to the controller and makes sure it always ends: the motors only run while a game is
/// streaming, and a level nobody repeats or changes is switched off after its longest hold.
///
/// A console that believes a DualShock 4 is connected sends motor levels. With a DualSense it sends the vibration as sound
/// instead, 100 pieces a second and nothing while it is quiet, and may still send motor levels. The stronger one counts.
public final class RumbleDriver {
    private struct Level: Equatable { var heavy: UInt8 = 0, light: UInt8 = 0 }
    private enum Source: CaseIterable { case message, sound }
    private let queue = DispatchQueue(label: "controller.rumble", qos: .userInitiated)
    private let longestHold: Double, soundHold: Double, spacing: Double
    private var motors: RumbleMotors?
    private var playing = false
    private var asked: [Source: (level: Level, until: Double)] = [:]
    private var applied = Level()
    private var lastApplied = 0.0
    private var applyScheduled = false
    /// Counts the looks planned by `watch`; only the latest one counts.
    private var watches = 0
    private var strength = 1.0
    private var counted = RumbleStatus()

    /// `spacing` is the shortest time between two changes; the motors cannot follow faster ones.
    public init(longestHold: Double = 5, soundHold: Double = 0.06, spacing: Double = 0.015) {
        self.longestHold = longestHold; self.soundHold = soundHold; self.spacing = spacing
    }

    /// The controller to vibrate, or nil when none is connected. The previous one is stopped.
    public func setMotors(_ m: RumbleMotors?) {
        queue.async {
            self.motors?.stop()
            self.motors = m
            self.applied = Level()
            self.apply()
        }
    }

    public func setPlaying(_ on: Bool) {
        queue.async {
            guard on != self.playing else { return }
            self.playing = on
            // The strength can arrive before play begins, so it is put back at the end instead.
            if on { self.counted = RumbleStatus() } else { self.strength = 1 }
            self.asked = [:]
            self.apply()
        }
    }

    /// The vibration strength chosen on the console, 0...1. A DualSense scales vibration itself, so the console leaves that to us.
    public func setStrength(_ s: Double) { queue.async { self.strength = s; self.apply() } }

    public func message(heavy: UInt8, light: UInt8) {
        queue.async {
            guard self.playing else { return }
            self.counted.messages += 1
            self.ask(.message, Level(heavy: heavy, light: light), hold: self.longestHold)
        }
    }

    /// One piece of vibration sound: 16-bit stereo at 3 kHz, the left channel for the left side of the controller.
    /// Only its loudness is passed on, as macOS offers no way to play the sound itself on the controller.
    public func sound(_ pcm: UnsafeRawBufferPointer) {
        let (left, right) = Self.loudness(pcm)
        queue.async {
            guard self.playing else { return }
            self.counted.sounds += 1
            self.ask(.sound, Level(heavy: left, light: right), hold: self.soundHold)
        }
    }

    /// The highest swing on each side, 0...255, so a short tap counts as much as a long buzz.
    static func loudness(_ pcm: UnsafeRawBufferPointer) -> (UInt8, UInt8) {
        var peak = [0, 0]
        for i in 0..<(pcm.count / 4) * 2 {
            let v = abs(Int(Int16(littleEndian: pcm.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))))
            peak[i % 2] = max(peak[i % 2], v)
        }
        return (UInt8(min(255, peak[0] / 128)), UInt8(min(255, peak[1] / 128)))
    }

    /// Stops the motors until the console sends another message, for example because the stream has stalled.
    public func silence() { queue.async { self.asked = [:]; self.apply() } }

    /// Returns once the motors have been told to stop. For quitting.
    public func stopNow() { queue.sync { self.playing = false; self.asked = [:]; self.apply() } }

    public var status: RumbleStatus { queue.sync { counted } }

    private func ask(_ source: Source, _ level: Level, hold: Double) {
        asked[source] = (level, Clock.now() + hold)
        counted.heavy = Int(level.heavy); counted.light = Int(level.light)
        applySoon()
    }

    private var wanted: Level {
        let now = Clock.now()
        let live = asked.values.filter { $0.until > now }.map(\.level)
        func scaled(_ v: UInt8?) -> UInt8 { UInt8(Double(v ?? 0) * strength) }
        return Level(heavy: scaled(live.map(\.heavy).max()), light: scaled(live.map(\.light).max()))
    }

    private func applySoon() {
        guard !applyScheduled else { return }
        let wait = lastApplied + spacing - Clock.now()
        // Stopping never waits.
        if wait <= 0 || wanted == Level() { apply(); return }
        applyScheduled = true
        queue.asyncAfter(deadline: .now() + wait) { self.applyScheduled = false; self.apply() }
    }

    private func apply() {
        let level = wanted
        if level != Level() { watch() }
        guard level != applied, let motors else { return }
        applied = level
        lastApplied = Clock.now()
        if level == Level() { motors.stop(); return }
        motors.play(heavy: Float(level.heavy) / 255, light: Float(level.light) / 255)
    }

    /// Looks again when the first of the current levels runs out.
    private func watch() {
        guard let next = asked.values.map(\.until).filter({ $0 > Clock.now() }).min() else { return }
        watches += 1
        queue.asyncAfter(deadline: .now() + max(0.005, next - Clock.now() + 0.001)) { [watches] in
            if watches == self.watches { self.apply() }
        }
    }
}
