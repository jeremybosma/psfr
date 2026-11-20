import Foundation

public enum PadButton: String, CaseIterable, Codable {
    case cross, circle, square, triangle
    case dpadLeft = "dpad_left", dpadRight = "dpad_right", dpadUp = "dpad_up", dpadDown = "dpad_down"
    case l1, r1, l3, r3, options, create, touchpad, ps

    /// Bit positions match ChiakiControllerButton in chiaki/controller.h.
    public var mask: UInt32 {
        switch self {
        case .cross: return 1 << 0
        case .circle: return 1 << 1
        case .square: return 1 << 2
        case .triangle: return 1 << 3
        case .dpadLeft: return 1 << 4
        case .dpadRight: return 1 << 5
        case .dpadUp: return 1 << 6
        case .dpadDown: return 1 << 7
        case .l1: return 1 << 8
        case .r1: return 1 << 9
        case .l3: return 1 << 10
        case .r3: return 1 << 11
        case .options: return 1 << 12
        case .create: return 1 << 13
        case .touchpad: return 1 << 14
        case .ps: return 1 << 15
        }
    }

    public static func names(in mask: UInt32) -> [String] { allCases.filter { mask & $0.mask != 0 }.map { $0.rawValue } }
}

public struct ControllerState: Equatable, Codable {
    public var buttons: UInt32 = 0
    public var l2: UInt8 = 0, r2: UInt8 = 0
    /// Stick axes, -32767...32767; positive y is down, as libchiaki expects.
    public var lx: Int16 = 0, ly: Int16 = 0, rx: Int16 = 0, ry: Int16 = 0
    public init() {}
    public static let neutral = ControllerState()

    /// True when nothing is pressed and the sticks rest inside the deadzone.
    public func isIdle(deadzone: Int16 = 5000) -> Bool {
        buttons == 0 && l2 < 12 && r2 < 12 && abs(Int(lx)) < Int(deadzone) && abs(Int(ly)) < Int(deadzone) && abs(Int(rx)) < Int(deadzone) && abs(Int(ry)) < Int(deadzone)
    }

    func combined(with o: ControllerState) -> ControllerState {
        func pick(_ a: Int16, _ b: Int16) -> Int16 { abs(Int(a)) >= abs(Int(b)) ? a : b }
        var s = ControllerState()
        s.buttons = buttons | o.buttons
        s.l2 = max(l2, o.l2); s.r2 = max(r2, o.r2)
        s.lx = pick(lx, o.lx); s.ly = pick(ly, o.ly); s.rx = pick(rx, o.rx); s.ry = pick(ry, o.ry)
        return s
    }
}

public struct SyntheticStep: Codable {
    /// Start, in milliseconds after the sequence begins.
    public var atMs: Int
    public var durationMs: Int
    public var buttons: [String]?
    public var stick: String?
    public var x: Double?, y: Double?
    public var trigger: String?
    public var value: Double?
    enum CodingKeys: String, CodingKey { case atMs = "at_ms", durationMs = "ms", buttons, stick, x, y, trigger, value }
    public init(atMs: Int = 0, durationMs: Int, buttons: [String]? = nil, stick: String? = nil, x: Double? = nil, y: Double? = nil, trigger: String? = nil, value: Double? = nil) {
        self.atMs = atMs; self.durationMs = durationMs; self.buttons = buttons; self.stick = stick; self.x = x; self.y = y; self.trigger = trigger; self.value = value
    }
}

public struct InputStatus: Codable {
    public var physicalConnected = false
    public var physicalName = ""
    public var physicalHasControl = false
    public var syntheticActive = false
    public var syntheticActions = 0
    public var emergencyStop = false
    public var streamActive = false
    public var buttons: [String] = []
    public var state = ControllerState()
    public init() {}
}

public enum InputError: Error, CustomStringConvertible {
    case emergencyStop, physicalControl, noStream, invalid(String)
    public var description: String {
        switch self {
        case .emergencyStop: return "emergency stop is latched; send resume first"
        case .physicalControl: return "the physical controller has control; synthetic input resumes 1.5 s after it goes idle"
        case .noStream: return "no active stream"
        case .invalid(let m): return m
        }
    }
}

/// Merges the physical controller with timed synthetic input and guarantees synthetic input always ends:
/// every action carries a deadline, and stop, client disconnect, stream loss, and physical takeover all clear it at once.
public final class InputMixer {
    public var onState: ((ControllerState) -> Void)?
    public static let maxActionMs = 10_000
    public static let maxSequenceMs = 30_000
    public static let takeoverHold = 1.5

    private struct Action { var owner: Int; var start: Double; var end: Double; var apply: (inout ControllerState) -> Void }
    private let lock = NSLock()
    private var actions: [Action] = []
    private var physical = ControllerState()
    private var physicalConnected = false
    private var physicalName = ""
    private var physicalActiveUntil = 0.0
    private var estop = false
    private var streamActive = false
    private var lastSent: ControllerState?
    private var timer: DispatchSourceTimer?

    public init() {
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "input.mixer", qos: .userInteractive))
        t.schedule(deadline: .now(), repeating: .milliseconds(4), leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    deinit { timer?.cancel() }

    private func tick() {
        lock.lock()
        let now = Clock.now()
        actions.removeAll { $0.end <= now }
        var synthetic = ControllerState()
        for a in actions where a.start <= now { a.apply(&synthetic) }
        let takeover = now < physicalActiveUntil
        let merged = takeover || estop || !streamActive ? physical : physical.combined(with: synthetic)
        let changed = merged != lastSent
        lastSent = merged
        let callback = onState
        lock.unlock()
        if changed { callback?(merged) }
    }

    public func setPhysical(_ state: ControllerState, connected: Bool, name: String = "") {
        lock.lock()
        physical = connected ? state : .neutral
        physicalConnected = connected; physicalName = name
        if connected, !state.isIdle() {
            // The person at the controller always wins: synthetic input is dropped, not paused.
            physicalActiveUntil = Clock.now() + Self.takeoverHold
            actions.removeAll()
        }
        lock.unlock()
    }

    public func setStreamActive(_ active: Bool) {
        lock.lock(); streamActive = active; if !active { actions.removeAll() }; lock.unlock()
    }

    public func emergencyStop() { lock.lock(); estop = true; actions.removeAll(); lock.unlock(); tick() }
    public func resume() { lock.lock(); estop = false; lock.unlock() }
    public func releaseAll() { lock.lock(); actions.removeAll(); lock.unlock(); tick() }
    public func ownerDisconnected(_ owner: Int) { lock.lock(); actions.removeAll { $0.owner == owner }; lock.unlock(); tick() }

    /// Schedules steps atomically. Returns the total duration in milliseconds.
    @discardableResult
    public func run(_ steps: [SyntheticStep], owner: Int) throws -> Int {
        var built: [Action] = []
        var total = 0
        let now = Clock.now()
        for s in steps {
            guard s.durationMs > 0, s.durationMs <= Self.maxActionMs else { throw InputError.invalid("each step needs ms between 1 and \(Self.maxActionMs)") }
            guard s.atMs >= 0 else { throw InputError.invalid("at_ms must not be negative") }
            total = max(total, s.atMs + s.durationMs)
            var mask: UInt32 = 0
            for name in s.buttons ?? [] {
                guard let b = PadButton(rawValue: name.lowercased()) else { throw InputError.invalid("unknown button \(name); known: \(PadButton.allCases.map { $0.rawValue }.joined(separator: ", "))") }
                mask |= b.mask
            }
            func axis(_ v: Double?) -> Int16 { Int16(max(-1, min(1, v ?? 0)) * 32767) }
            let stick = s.stick?.lowercased(), trigger = s.trigger?.lowercased()
            if let stick, stick != "left", stick != "right" { throw InputError.invalid("stick must be left or right") }
            if let trigger, trigger != "l2", trigger != "r2" { throw InputError.invalid("trigger must be l2 or r2") }
            guard mask != 0 || stick != nil || trigger != nil else { throw InputError.invalid("a step needs buttons, a stick, or a trigger") }
            let x = axis(s.x), y = axis(s.y), tv = UInt8(max(0, min(1, s.value ?? 1)) * 255)
            built.append(Action(owner: owner, start: now + Double(s.atMs) / 1000, end: now + Double(s.atMs + s.durationMs) / 1000) { st in
                st.buttons |= mask
                if stick == "left" { st.lx = x; st.ly = y }
                if stick == "right" { st.rx = x; st.ry = y }
                if trigger == "l2" { st.l2 = tv }
                if trigger == "r2" { st.r2 = tv }
            })
        }
        guard total <= Self.maxSequenceMs else { throw InputError.invalid("a sequence may last at most \(Self.maxSequenceMs) ms") }
        lock.lock(); defer { lock.unlock() }
        if estop { throw InputError.emergencyStop }
        if !streamActive { throw InputError.noStream }
        if now < physicalActiveUntil { throw InputError.physicalControl }
        actions.append(contentsOf: built)
        return total
    }

    public var status: InputStatus {
        lock.lock(); defer { lock.unlock() }
        var s = InputStatus()
        let now = Clock.now()
        s.physicalConnected = physicalConnected; s.physicalName = physicalName
        s.physicalHasControl = now < physicalActiveUntil
        s.syntheticActions = actions.filter { $0.end > now }.count
        s.syntheticActive = s.syntheticActions > 0
        s.emergencyStop = estop; s.streamActive = streamActive
        s.state = lastSent ?? .neutral
        s.buttons = PadButton.names(in: s.state.buttons)
        return s
    }
}
