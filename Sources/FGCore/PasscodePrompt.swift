import Foundation

/// The console's request for the login passcode of the PlayStation user. The code goes straight to the session and is never kept here.
public struct PasscodePrompt: Equatable {
    public enum State: Equatable { case asking, wrong, checking }
    public private(set) var state: State
    public static let length = 4

    public init(incorrect: Bool) { state = incorrect ? .wrong : .asking }

    /// What the entry field keeps of typed or pasted text.
    public static func digits(in text: String) -> String { String(text.filter { ("0"..."9").contains($0) }.prefix(length)) }

    /// Returns the code to send, or nil when it is incomplete or an earlier one is still being checked.
    public mutating func submit(_ text: String) -> String? {
        guard state != .checking, text.count == Self.length, Self.digits(in: text) == text else { return nil }
        state = .checking
        return text
    }
}
