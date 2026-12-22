import Foundation

/// The two vibration motors of a controller. Called on one queue only.
public protocol RumbleMotors: AnyObject {
    /// Strength of the heavy, slow motor on the left and the light, fast one on the right, 0...1. Holds until the next call.
    func play(heavy: Float, light: Float)
    func stop()
}

public struct RumbleStatus: Codable, Equatable {
    /// Messages received this session and the last level asked for, 0...255.
    public var messages = 0
    public var heavy = 0, light = 0
    public init() {}
}

/// Passes the console's vibration on to the controller and makes sure it always ends: the motors only run while a game is
/// streaming, and a level nobody repeats or changes is switched off after `longestHold`.
public final class RumbleDriver {
    private struct Level: Equatable { var heavy: UInt8 = 0, light: UInt8 = 0 }
    private let queue = DispatchQueue(label: "controller.rumble", qos: .userInitiated)
    private let longestHold: Double, spacing: Double
    private var motors: RumbleMotors?
    private var playing = false
    private var wanted = Level(), applied = Level()
    private var lastApplied = 0.0, lastMessage = 0.0
    private var applyScheduled = false, watching = false
    private var strength = 1.0
    private var counted = RumbleStatus()

    /// `spacing` is the shortest time between two changes; the motors cannot follow faster ones.
    public init(longestHold: Double = 5, spacing: Double = 0.015) { self.longestHold = longestHold; self.spacing = spacing }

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
            self.wanted = Level()
            self.apply()
        }
    }

    /// The vibration strength chosen on the console, 0...1, for the messages that follow.
    public func setStrength(_ s: Double) { queue.async { self.strength = s } }

    public func message(heavy: UInt8, light: UInt8) {
        queue.async {
            guard self.playing else { return }
            self.counted.messages += 1; self.counted.heavy = Int(heavy); self.counted.light = Int(light)
            self.lastMessage = Clock.now()
            self.wanted = Level(heavy: UInt8(Double(heavy) * self.strength), light: UInt8(Double(light) * self.strength))
            self.applySoon()
        }
    }

    /// Stops the motors until the console sends another message, for example because the stream has stalled.
    public func silence() { queue.async { self.wanted = Level(); self.apply() } }

    /// Returns once the motors have been told to stop. For quitting.
    public func stopNow() { queue.sync { self.playing = false; self.wanted = Level(); self.apply() } }

    public var status: RumbleStatus { queue.sync { counted } }

    private func applySoon() {
        guard !applyScheduled else { return }
        let wait = lastApplied + spacing - Clock.now()
        // Stopping never waits.
        if wait <= 0 || wanted == Level() { apply(); return }
        applyScheduled = true
        queue.asyncAfter(deadline: .now() + wait) { self.applyScheduled = false; self.apply() }
    }

    private func apply() {
        guard wanted != applied, let motors else { return }
        applied = wanted
        lastApplied = Clock.now()
        if wanted == Level() { motors.stop(); return }
        motors.play(heavy: Float(wanted.heavy) / 255, light: Float(wanted.light) / 255)
        watch()
    }

    private func watch() {
        guard !watching else { return }
        watching = true
        queue.asyncAfter(deadline: .now() + max(0.01, lastMessage + longestHold - Clock.now())) {
            self.watching = false
            guard self.applied != Level() else { return }
            if Clock.now() >= self.lastMessage + self.longestHold { self.wanted = Level(); self.apply() } else { self.watch() }
        }
    }
}
