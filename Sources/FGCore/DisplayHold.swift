import Foundation
import IOKit.pwr_mgt

/// Keeps the display from sleeping while a stream plays: a controller does not count as someone using the Mac.
/// macOS drops the hold itself if the app ends without releasing it.
public final class DisplayHold {
    private var assertion: IOPMAssertionID?

    public init() {}
    deinit { set(false) }

    public var isHeld: Bool { assertion != nil }

    public func set(_ on: Bool) {
        if on, assertion == nil {
            var id = IOPMAssertionID(0)
            let made = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "PSFR is streaming" as CFString, &id)
            if made == kIOReturnSuccess { assertion = id }
        } else if !on, let id = assertion {
            IOPMAssertionRelease(id)
            assertion = nil
        }
    }
}
