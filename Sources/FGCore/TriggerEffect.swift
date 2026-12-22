// SPDX-License-Identifier: AGPL-3.0-only
//
// Adapted from DualStream, App/Input/DualSenseTriggerEffect.swift, by Nadhir-BM and contributors:
// https://github.com/Nadhir-BM/DualStream at commit 5ffd8caf2afbb35680d71cf94f0379c4baf212ca, AGPL-3.0.
// Changed for PSFR in December 2026: separated from GameController so it can be tested, console strength setting added,
// trigger positions limited in one place, damaged input tolerated, comments rewritten.
import Foundation

/// An adaptive trigger effect as the console sends it: one mode byte and ten bytes of parameters, in the form of the
/// DualSense's own report. PS5 games mostly use the effects from 0x21 on, which divide the trigger's travel into ten zones.
public enum TriggerEffect: Equatable {
    case off
    /// Constant resistance from `start` (0...1 of the travel) to the end.
    case feedback(start: Float, strength: Float)
    /// Resistance between `start` and `end` that gives way past `end`, as a gun's trigger does.
    case weapon(start: Float, end: Float, strength: Float)
    case vibration(start: Float, amplitude: Float, frequency: Float)
    /// Resistance for each of the ten zones, 0...1.
    case zonedFeedback([Float])
    case zonedVibration([Float], frequency: Float)

    public static let zones = 10

    /// `power` is the trigger strength chosen on the console, 0...1. The DualSense applies it itself, so the console leaves that to us.
    public init(mode: UInt8, data: [UInt8], power: Float = 1) {
        self = power > 0 && data.count >= 10 ? Self.parse(mode, data).scaled(by: min(1, power)) : .off
    }

    private static func parse(_ mode: UInt8, _ data: [UInt8]) -> TriggerEffect {
        func unit(_ b: UInt8) -> Float { Float(b) / 255 }
        func ten(_ b: UInt8) -> Float { min(Float(b) / 10, 1) }
        func hertz(_ b: UInt8) -> Float { max(Float(b) / 255, 0.02) }
        let active = UInt16(data[0]) | UInt16(data[1]) << 8
        /// A strength of three bits for each active zone, stored one lower than it is.
        func perZone() -> [Float] {
            let levels = (2...5).reduce(UInt32(0)) { $0 | UInt32(data[$1]) << (8 * UInt32($1 - 2)) }
            return (0..<zones).map { active & (1 << $0) == 0 ? 0 : Float((levels >> (3 * UInt32($0))) & 7 + 1) / 8 }
        }
        /// The first and last zone, for effects that only mark where they start and end.
        let marked = (0..<zones).filter { active & (1 << $0) != 0 }
        let range = marked.count > 1 ? marked.first!...marked.last! : nil
        func position(_ zone: Int) -> Float { Float(zone) / Float(zones - 1) }

        switch mode {
        case 0x01: return data[1] == 0 ? .off : .feedback(start: min(unit(data[0]), 0.95), strength: unit(data[1]))
        case 0x11: return data[1] == 0 ? .off : .feedback(start: min(unit(data[0]), 0.95), strength: ten(data[1]))
        case 0x02: return data[2] == 0 ? .off : weapon(unit(data[0]), unit(data[1]), unit(data[2]))
        case 0x12: return data[2] == 0 ? .off : weapon(unit(data[0]), unit(data[1]), ten(data[2]))
        case 0x06: return data[0] == 0 || data[1] == 0 ? .off : .vibration(start: min(unit(data[2]), 0.95), amplitude: unit(data[1]), frequency: hertz(data[0]))
        case 0x21:
            let strengths = perZone()
            return strengths.contains { $0 > 0 } ? .zonedFeedback(strengths) : .off
        case 0x22, 0x25: // bow and weapon
            guard let range else { return .off }
            return weapon(position(range.lowerBound), position(range.upperBound), Float(data[2] & 7 + 1) / 8)
        case 0x26:
            let strengths = perZone()
            return data[8] > 0 && strengths.contains { $0 > 0 } ? .zonedVibration(strengths, frequency: hertz(data[8])) : .off
        case 0x23, 0x27: // galloping and machine: a rhythm between two zones, played as an even vibration
            guard let range, data[3] > 0 else { return .off }
            let strength = mode == 0x27 ? Float(max(data[2] & 7, data[2] >> 3 & 7)) / 7 : 0.6
            return strength > 0 ? .zonedVibration((0..<zones).map { range.contains($0) ? strength : 0 }, frequency: hertz(data[3])) : .off
        default: return .off // 0x00 and 0x05 mean off; anything else is unknown
        }
    }

    /// The system wants the end clearly past the start.
    private static func weapon(_ start: Float, _ end: Float, _ strength: Float) -> TriggerEffect {
        let start = min(start, 0.85)
        return .weapon(start: start, end: end > start + 0.02 ? min(end, 1) : start + 0.15, strength: strength)
    }

    private func scaled(by p: Float) -> TriggerEffect {
        switch self {
        case .off: return .off
        case .feedback(let start, let s): return .feedback(start: start, strength: s * p)
        case .weapon(let start, let end, let s): return .weapon(start: start, end: end, strength: s * p)
        case .vibration(let start, let a, let f): return .vibration(start: start, amplitude: a * p, frequency: f)
        case .zonedFeedback(let s): return .zonedFeedback(s.map { $0 * p })
        case .zonedVibration(let a, let f): return .zonedVibration(a.map { $0 * p }, frequency: f)
        }
    }
}

/// The two effects a game has set, with the console's strength setting applied.
public struct TriggerEffects: Equatable {
    public struct Raw: Equatable {
        public var mode: UInt8, data: [UInt8]
        public init(mode: UInt8 = 0, data: [UInt8] = [UInt8](repeating: 0, count: 10)) { self.mode = mode; self.data = data }
    }
    public var left = Raw(), right = Raw()
    public var power: Float = 1
    public init() {}
    public var effects: (left: TriggerEffect, right: TriggerEffect) {
        (TriggerEffect(mode: left.mode, data: left.data, power: power), TriggerEffect(mode: right.mode, data: right.data, power: power))
    }
}
