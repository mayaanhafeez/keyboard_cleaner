import Cocoa
import CoreGraphics

// keyboard_cleaner — temporarily blocks all keyboard input so you can wipe
// down your keys without typing garbage into every open window.
//
// How it works:
//   1. A CGEventTap intercepts keyboard + media-key events system-wide and
//      deletes them (the callback returns nil) before any app receives them.
//   2. A RunLoop timer drives the on-screen countdown and the two ways out:
//        - auto-unlock when the duration (default 60s) elapses, or
//        - emergency unlock by holding the Esc key for 3 continuous seconds.
//
// Requires Accessibility permission for the running terminal; without it the
// event tap can't be created and we exit with instructions.

let kVK_Escape: Int64 = 53
let escHoldToUnlock: Double = 3.0

// ---- parse duration -------------------------------------------------------
var duration: Double = 60
if CommandLine.arguments.count > 1, let d = Double(CommandLine.arguments[1]), d > 0 {
    duration = d
}

// ---- shared state ---------------------------------------------------------
final class State {
    var escDownSince: Date?
    let startedAt = Date()
}
let state = State()

func unlock(_ reason: String) {
    print("\n\u{1B}[0m🔓 Keyboard unlocked (\(reason)). Happy typing!")
    exit(0)
}

// ---- event tap callback ---------------------------------------------------
let callback: CGEventTapCallBack = { _, type, event, _ in
    // Re-enable if the system disabled our tap (timeout / user input overload).
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let tap = gTap { CGEvent.tapEnable(tap: tap, enable: true) }
        return nil
    }

    let keycode = event.getIntegerValueField(.keyboardEventKeycode)

    // Track Esc hold as the emergency unlock.
    if keycode == kVK_Escape {
        if type == .keyDown {
            if state.escDownSince == nil { state.escDownSince = Date() }
        } else if type == .keyUp {
            state.escDownSince = nil
        }
    } else if type == .keyDown {
        // Any other key resets the Esc-hold (so Esc must be held alone).
        state.escDownSince = nil
    }

    // Swallow the event: returning nil deletes it before it reaches any app.
    return nil
}

var gTap: CFMachPort?

// NX_SYSDEFINED (raw type 14): hardware media keys — brightness, volume,
// play/pause, etc. These aren't keyDown events, so we mask them explicitly.
let NX_SYSDEFINED: UInt32 = 14
let mask: CGEventMask =
    (1 << CGEventType.keyDown.rawValue) |
    (1 << CGEventType.keyUp.rawValue) |
    (1 << CGEventType.flagsChanged.rawValue) |
    (1 << NX_SYSDEFINED)

guard let tap = CGEvent.tapCreate(
    tap: .cgSessionEventTap,
    place: .headInsertEventTap,
    options: .defaultTap,
    eventsOfInterest: mask,
    callback: callback,
    userInfo: nil
) else {
    FileHandle.standardError.write(Data("""
    ❌ Could not create the keyboard event tap.

    This means your terminal lacks Accessibility permission. Grant it once:
      System Settings → Privacy & Security → Accessibility →
      enable the toggle for your terminal app (Terminal, iTerm, etc.)

    Then run this again.

    """.utf8))
    exit(1)
}
gTap = tap

let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
CGEvent.tapEnable(tap: tap, enable: true)

// ---- countdown + escape-hatch watcher -------------------------------------
print("\u{1B}[1m🧼 KEYBOARD LOCKED — clean away!\u{1B}[0m")
print("   Auto-unlocks in \(Int(duration))s. Emergency: hold Esc for \(Int(escHoldToUnlock))s.\n")

let watcher = Timer(timeInterval: 0.25, repeats: true) { _ in
    // Emergency unlock via held Esc.
    if let since = state.escDownSince, Date().timeIntervalSince(since) >= escHoldToUnlock {
        unlock("held Esc")
    }
    // Auto-unlock.
    let elapsed = Date().timeIntervalSince(state.startedAt)
    let remaining = max(0, duration - elapsed)
    if remaining <= 0 { unlock("time's up") }

    // Live countdown, redrawn in place on one line (\r returns to line start).
    // While Esc is held, show progress toward the emergency unlock instead.
    var status = ""
    if let since = state.escDownSince {
        let held = Date().timeIntervalSince(since)
        status = String(format: "  (keep holding Esc… %.1fs)", max(0, escHoldToUnlock - held))
    }
    // \u{1B}[K clears any leftover characters from a previously longer line.
    let line = String(format: "\r\u{1B}[2m  unlocking in %4.0fs%@\u{1B}[0m\u{1B}[K", ceil(remaining), status)
    FileHandle.standardOutput.write(Data(line.utf8))
}
RunLoop.current.add(watcher, forMode: .common)

RunLoop.current.run()
