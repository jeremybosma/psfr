import FGCore
import Foundation
import GameController

/// Forwards the physical controller to the input mixer.
final class Gamepad {
    private let mixer: InputMixer
    private let rumble: RumbleDriver
    private var current: GCController?
    /// True while a game is streaming: the PS and Create buttons then belong to the game instead of to macOS.
    var isPlaying = false { didSet { if isPlaying != oldValue { claimSystemButtons() } } }
    /// Off leaves the motors alone whatever the game asks for.
    var vibrates: Bool { didSet { if vibrates != oldValue { connectMotors() } } }
    private let queue = DispatchQueue(label: "input.gamepad", qos: .userInteractive)
    /// Called with the milliseconds between the controller's event and this app handling it.
    var onLag: ((Double) -> Void)?

    init(mixer: InputMixer, rumble: RumbleDriver, vibrates: Bool) {
        self.mixer = mixer; self.rumble = rumble; self.vibrates = vibrates
        // Keep the controller working while another window, such as a terminal running fgctl, has focus.
        GCController.shouldMonitorBackgroundEvents = true
        NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in self?.attach() }
        NotificationCenter.default.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in self?.attach() }
        attach()
    }

    private func attach() {
        let pad = GCController.controllers().first { $0.extendedGamepad != nil }
        let changed = pad !== current
        if changed { current?.extendedGamepad?.valueChangedHandler = nil }
        current = pad
        if changed { connectMotors() }
        claimSystemButtons()
        guard let pad, let g = pad.extendedGamepad else {
            mixer.setPhysical(.neutral, connected: false)
            return
        }
        let name = pad.vendorName ?? "Controller"
        // Controller events are delivered on their own queue. On the main queue they waited behind every interface redraw,
        // which was measured at tens of milliseconds several times a second while streaming.
        pad.handlerQueue = queue
        let read: (GCExtendedGamepad) -> Void = { [mixer, unowned self] g in
            var s = ControllerState()
            func set(_ pressed: Bool, _ b: PadButton) { if pressed { s.buttons |= b.mask } }
            set(g.buttonA.isPressed, .cross); set(g.buttonB.isPressed, .circle)
            set(g.buttonX.isPressed, .square); set(g.buttonY.isPressed, .triangle)
            set(g.dpad.left.isPressed, .dpadLeft); set(g.dpad.right.isPressed, .dpadRight)
            set(g.dpad.up.isPressed, .dpadUp); set(g.dpad.down.isPressed, .dpadDown)
            set(g.leftShoulder.isPressed, .l1); set(g.rightShoulder.isPressed, .r1)
            set(g.leftThumbstickButton?.isPressed ?? false, .l3); set(g.rightThumbstickButton?.isPressed ?? false, .r3)
            set(g.buttonMenu.isPressed, .options); set(g.buttonOptions?.isPressed ?? false, .create)
            set(g.buttonHome?.isPressed ?? false, .ps)
            if let ds = g as? GCDualSenseGamepad { set(ds.touchpadButton.isPressed, .touchpad) }
            if let ds = g as? GCDualShockGamepad { set(ds.touchpadButton.isPressed, .touchpad) }
            s.l2 = UInt8(g.leftTrigger.value * 255); s.r2 = UInt8(g.rightTrigger.value * 255)
            func axis(_ v: Float) -> Int16 { Int16(max(-1, min(1, v)) * 32767) }
            s.lx = axis(g.leftThumbstick.xAxis.value); s.ly = axis(-g.leftThumbstick.yAxis.value)
            s.rx = axis(g.rightThumbstick.xAxis.value); s.ry = axis(-g.rightThumbstick.yAxis.value)
            mixer.setPhysical(s, connected: true, name: name)
            let lag = (ProcessInfo.processInfo.systemUptime - g.lastEventTimestamp) * 1000
            if lag >= 0, lag < 2000 { self.onLag?(lag) }
        }
        g.valueChangedHandler = { g, _ in read(g) }
        read(g)
    }

    private func connectMotors() { rumble.setMotors(vibrates ? current.flatMap(HapticMotors.init) : nil) }

    /// By default macOS acts on these two itself, holds back a short press until it knows it is not a long one, and never passes a long one on.
    private func claimSystemButtons() {
        guard let g = current?.extendedGamepad else { return }
        for button in [g.buttonHome, g.buttonOptions] { button?.preferredSystemGestureState = isPlaying ? .disabled : .enabled }
    }

    /// Whether macOS has its own use for the PS and Create buttons, and what this app asked for. For `fgctl status`.
    var systemButtons: [String: Any] {
        guard let g = current?.extendedGamepad else { return [:] }
        func describe(_ b: GCControllerButtonInput?) -> Any { b.map { ["macos_uses_it": $0.isBoundToSystemGesture, "left_to_game": $0.preferredSystemGestureState == .disabled] } ?? [:] as [String: Bool] }
        return ["ps": describe(g.buttonHome), "create": describe(g.buttonOptions)]
    }
}
