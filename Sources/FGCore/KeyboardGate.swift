import Foundation

/// Everything that must be true for a key press to count as controller input.
public struct KeyboardFocus: Equatable, Codable {
    public var streaming: Bool
    /// AppKit considers this app active.
    public var appActive: Bool
    /// The window server's frontmost application is this one. Checked separately because an event can be posted
    /// straight to a process that is not in front.
    public var appFrontmost: Bool
    /// The event's window is the player window and it is the key window.
    public var windowIsKey: Bool
    public var sheetOpen: Bool
    public var typing: Bool

    public init(streaming: Bool, appActive: Bool, appFrontmost: Bool, windowIsKey: Bool, sheetOpen: Bool = false, typing: Bool = false) {
        self.streaming = streaming; self.appActive = appActive; self.appFrontmost = appFrontmost
        self.windowIsKey = windowIsKey; self.sheetOpen = sheetOpen; self.typing = typing
    }

    public var allowsInput: Bool { streaming && appActive && appFrontmost && windowIsKey && !sheetOpen && !typing }
}

/// Decides which key events become controller input and which keys are currently held.
/// A key can only become held while the player has focus, and nothing stays held once focus is gone.
public struct KeyboardGate {
    public enum Event: Equatable { case down(isRepeat: Bool), up, modifier(down: Bool) }
    public private(set) var held = Set<UInt16>()

    public init() {}

    /// Returns whether the event was used as controller input (and so must not reach menus), and whether the held set changed.
    public mutating func handle(code: UInt16, event: Event, bound: Bool, shortcutModifier: Bool, focus: KeyboardFocus) -> (consumed: Bool, changed: Bool) {
        // Shortcuts keep working, and macOS sends no key-up while Command is held, so nothing may stay pressed.
        if shortcutModifier || !focus.allowsInput { return (false, releaseAll()) }
        guard bound else { return (false, false) }
        switch event {
        case .down(let isRepeat):
            if isRepeat { return (true, false) }
            return (true, held.insert(code).inserted)
        case .up:
            guard held.remove(code) != nil else { return (false, false) }
            return (true, true)
        case .modifier(let down):
            return (true, down ? held.insert(code).inserted : held.remove(code) != nil)
        }
    }

    /// Call whenever focus may have changed, and regularly while keys are held. Returns whether keys were released.
    public mutating func check(_ focus: KeyboardFocus) -> Bool { focus.allowsInput ? false : releaseAll() }

    @discardableResult
    public mutating func releaseAll() -> Bool {
        guard !held.isEmpty else { return false }
        held.removeAll()
        return true
    }
}
