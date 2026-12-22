import CoreHaptics
import FGCore
import GameController

/// A controller's vibration motors through Core Haptics, which is how macOS reaches them over USB and Bluetooth.
final class HapticMotors: RumbleMotors {
    /// One motor: a continuous vibration whose strength is changed while it runs.
    private final class Motor {
        private let engine: CHHapticEngine
        private let sharpness: Float
        private var player: CHHapticAdvancedPatternPlayer?
        private var running = false

        init?(_ haptics: GCDeviceHaptics, _ place: GCHapticsLocality, sharpness: Float, queue: DispatchQueue) {
            guard let e = haptics.createEngine(withLocality: place) else { return nil }
            engine = e; self.sharpness = sharpness
            e.playsHapticsOnly = true
            e.isAutoShutdownEnabled = true
            // The system stops the engine when it needs to, for example when the controller sleeps; the next vibration builds it again.
            e.stoppedHandler = { [weak self] _ in queue.async { self?.player = nil; self?.running = false } }
            e.resetHandler = { [weak self] in queue.async { self?.player = nil; self?.running = false } }
        }

        func set(_ strength: Float) throws {
            guard strength > 0 else { stop(); return }
            let level = CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: min(1, strength), relativeTime: 0)
            if !running {
                try engine.start()
                if player == nil {
                    let event = CHHapticEvent(eventType: .hapticContinuous, parameters: [.init(parameterID: .hapticIntensity, value: 1), .init(parameterID: .hapticSharpness, value: sharpness)], relativeTime: 0, duration: 30)
                    player = try engine.makeAdvancedPlayer(with: CHHapticPattern(events: [event], parameters: []))
                    player?.loopEnabled = true
                }
                try player?.sendParameters([level], atTime: CHHapticTimeImmediate)
                try player?.start(atTime: CHHapticTimeImmediate)
                running = true
            }
            try player?.sendParameters([level], atTime: CHHapticTimeImmediate)
        }

        func stop() {
            guard running else { return }
            running = false
            do { try player?.stop(atTime: CHHapticTimeImmediate) } catch { player = nil; engine.stop() }
        }
    }

    private let heavy: Motor
    /// Missing on a controller that offers only one place to vibrate; both strengths then share `heavy`.
    private let light: Motor?

    init?(_ controller: GCController) {
        guard let haptics = controller.haptics else { return nil }
        let queue = DispatchQueue(label: "controller.haptics")
        self.queue = queue
        let places = haptics.supportedLocalities
        if places.contains(.leftHandle), places.contains(.rightHandle),
           let l = Motor(haptics, .leftHandle, sharpness: 0.2, queue: queue), let r = Motor(haptics, .rightHandle, sharpness: 0.8, queue: queue) {
            heavy = l; light = r
        } else {
            guard let both = Motor(haptics, .default, sharpness: 0.4, queue: queue) else { return nil }
            heavy = both; light = nil
        }
    }

    private let queue: DispatchQueue

    func play(heavy h: Float, light l: Float) {
        queue.sync {
            if let light { try? heavy.set(h); try? light.set(l) } else { try? heavy.set(max(h, l)) }
        }
    }

    func stop() { queue.sync { heavy.stop(); light?.stop() } }
}
