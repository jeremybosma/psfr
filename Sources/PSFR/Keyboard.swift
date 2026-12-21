import AppKit
import FGCore

struct KeyBinding: Identifiable {
    let id: UInt16
    /// The key as printed on the keyboard.
    let key: String
    let action: KeyAction
    let label: String
}

/// Lets the keyboard stand in for a controller. Keys count only while the player window is the key window and a
/// session is streaming; everything is released when the window or the app loses focus.
@MainActor
final class KeyboardPad {
    static let leftShift: UInt16 = 56

    /// Default bindings, by hardware key position (ANSI key codes), so they stay in place on other layouts.
    static let bindings: [KeyBinding] = [
        .init(id: 13, key: "W", action: .leftStick(x: 0, y: -1), label: "Left stick up"),
        .init(id: 0, key: "A", action: .leftStick(x: -1, y: 0), label: "Left stick left"),
        .init(id: 1, key: "S", action: .leftStick(x: 0, y: 1), label: "Left stick down"),
        .init(id: 2, key: "D", action: .leftStick(x: 1, y: 0), label: "Left stick right"),
        .init(id: 126, key: "↑", action: .rightStick(x: 0, y: -1), label: "Right stick up"),
        .init(id: 123, key: "←", action: .rightStick(x: -1, y: 0), label: "Right stick left"),
        .init(id: 125, key: "↓", action: .rightStick(x: 0, y: 1), label: "Right stick down"),
        .init(id: 124, key: "→", action: .rightStick(x: 1, y: 0), label: "Right stick right"),
        .init(id: 40, key: "K", action: .button(.cross), label: "Cross"),
        .init(id: 36, key: "Return", action: .button(.cross), label: "Cross"),
        .init(id: 37, key: "L", action: .button(.circle), label: "Circle"),
        .init(id: 51, key: "Delete", action: .button(.circle), label: "Circle"),
        .init(id: 38, key: "J", action: .button(.square), label: "Square"),
        .init(id: 34, key: "I", action: .button(.triangle), label: "Triangle"),
        .init(id: 12, key: "Q", action: .button(.l1), label: "L1"),
        .init(id: 14, key: "E", action: .button(.r1), label: "R1"),
        .init(id: leftShift, key: "Left Shift", action: .l2, label: "L2"),
        .init(id: 49, key: "Space", action: .r2, label: "R2"),
        .init(id: 8, key: "C", action: .button(.l3), label: "L3 (press left stick)"),
        .init(id: 9, key: "V", action: .button(.r3), label: "R3 (press right stick)"),
        .init(id: 17, key: "T", action: .button(.dpadUp), label: "D-pad up"),
        .init(id: 3, key: "F", action: .button(.dpadLeft), label: "D-pad left"),
        .init(id: 5, key: "G", action: .button(.dpadDown), label: "D-pad down"),
        .init(id: 4, key: "H", action: .button(.dpadRight), label: "D-pad right"),
        .init(id: 53, key: "Esc", action: .button(.options), label: "Options"),
        .init(id: 11, key: "B", action: .button(.create), label: "Create"),
        .init(id: 48, key: "Tab", action: .button(.touchpad), label: "Touchpad click"),
        .init(id: 35, key: "P", action: .button(.ps), label: "PS button"),
    ]
    private static let byCode = Dictionary(uniqueKeysWithValues: bindings.map { ($0.id, $0.action) })

    private let mixer: InputMixer
    private let isStreaming: () -> Bool
    private var gate = KeyboardGate()
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var watchdog: Timer?
    private weak var window: NSWindow?
    /// The last key events and why each was or was not used, for `fgctl raw '{"cmd":"key_log"}'`.
    private(set) var log: [[String: Any]] = []

    init(mixer: InputMixer, isStreaming: @escaping () -> Bool) {
        self.mixer = mixer
        self.isStreaming = isStreaming
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) ?? event }
        }
        let center = NotificationCenter.default
        for name in [NSWindow.didResignKeyNotification, NSApplication.didResignActiveNotification, NSApplication.didHideNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.releaseAll() }
            })
        }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.verifyFocus() }
        })
        // Notifications can be missed (a posted event, a space change, a system dialog), so held keys are re-checked against real focus.
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.verifyFocus() } }
        RunLoop.main.add(t, forMode: .common)
        watchdog = t
    }

    func releaseAll() {
        if gate.releaseAll() { mixer.setKeyboard(.neutral) }
    }

    private func focus(for window: NSWindow?) -> KeyboardFocus {
        KeyboardFocus(streaming: isStreaming(), appActive: NSApp.isActive,
                      appFrontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
                      windowIsKey: window != nil && window === NSApp.keyWindow && window?.isKeyWindow == true && window?.sheetParent == nil,
                      sheetOpen: window?.attachedSheet != nil, typing: window?.firstResponder is NSText)
    }

    private func verifyFocus() {
        guard !gate.held.isEmpty else { return }
        if gate.check(focus(for: window)) { mixer.setKeyboard(.neutral) }
    }

    /// Returns nil when the key was used as controller input, so it does not also reach menus or beep.
    private func handle(_ event: NSEvent) -> NSEvent? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let code = event.keyCode
        let kind: KeyboardGate.Event
        switch event.type {
        case .flagsChanged:
            guard code == Self.leftShift else { return event }
            kind = .modifier(down: flags.contains(.shift))
        case .keyDown: kind = .down(isRepeat: event.isARepeat)
        case .keyUp: kind = .up
        default: return event
        }
        let state = focus(for: event.window)
        if event.window != nil { window = event.window }
        let result = gate.handle(code: code, event: kind, bound: Self.byCode[code] != nil,
                                 shortcutModifier: !flags.intersection([.command, .control, .option]).isEmpty, focus: state)
        // Codes and passwords typed into a field stay out of the log.
        if !state.typing { log.append(["key": Int(code), "type": event.type == .keyDown ? "down" : (event.type == .keyUp ? "up" : "modifier"), "used": result.consumed,
                    "streaming": state.streaming, "app_active": state.appActive, "app_frontmost": state.appFrontmost, "window_is_key": state.windowIsKey,
                    "source_pid": Int(event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) ?? 0)]) }
        if log.count > 50 { log.removeFirst() }
        if result.changed { mixer.setKeyboard(KeyAction.state(for: gate.held, bindings: Self.byCode)) }
        return result.consumed ? nil : event
    }
}
