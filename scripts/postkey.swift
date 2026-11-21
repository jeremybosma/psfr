// Posts one key press to a process the way an automation tool can: straight to the process, not through the keyboard.
// usage: swift scripts/postkey.swift PID KEYCODE HOLD_MS [session]   ("session" posts to the login session instead, like a real key)
import CoreGraphics
import Foundation
let a = CommandLine.arguments
guard a.count >= 4, let pid = Int32(a[1]), let code = UInt16(a[2]), let ms = UInt32(a[3]) else { print("usage: postkey PID KEYCODE HOLD_MS [session]"); exit(2) }
let src = CGEventSource(stateID: .combinedSessionState)
let down = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true)!, up = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false)!
if a.count > 4 { down.post(tap: .cgSessionEventTap) } else { down.postToPid(pid) }
usleep(ms * 1000)
if a.count > 4 { up.post(tap: .cgSessionEventTap) } else { up.postToPid(pid) }
