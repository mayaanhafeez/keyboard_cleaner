import Cocoa
import CoreGraphics

// keyboard_cleaner — temporarily blocks all keyboard input so you can wipe down
// your keys without typing garbage into every open window.
//
// Two front-ends over the same locking engine:
//   • Menu-bar app (default): a status-bar item with Start/End, a −/+ duration
//     stepper, and a live countdown. No Dock icon, no window.
//   • Terminal mode (--cli): the original CLI — locks immediately on launch and
//     redraws a countdown in the terminal.
//
// How the lock works:
//   1. A CGEventTap intercepts keyboard + media-key events system-wide and
//      deletes them (the callback returns nil) before any app receives them.
//   2. A RunLoop timer drives the countdown and the two ways out:
//        - auto-unlock when the duration elapses, or
//        - emergency unlock by holding the Esc key for 3 continuous seconds.
//
// Requires Accessibility permission for the running process (the app, or the
// terminal that launched it); without it the event tap can't be created.

let kVK_Escape: Int64 = 53
let escHoldToUnlock: Double = 3.0
let stepSeconds: Double = 10
let minDuration: Double = 10
let maxDuration: Double = 30 * 60

// ---- tap state shared with the C callback ---------------------------------
// The event-tap callback is a C function pointer and can't capture Swift
// context, so the little bit of state it touches lives at file scope.
var gTap: CFMachPort?
var gTapSource: CFRunLoopSource?
var gEscDownSince: Date?

// NX_SYSDEFINED (raw type 14): hardware media keys — brightness, volume,
// play/pause, etc. These aren't keyDown events, so we mask them explicitly.
let NX_SYSDEFINED: UInt32 = 14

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
            if gEscDownSince == nil { gEscDownSince = Date() }
        } else if type == .keyUp {
            gEscDownSince = nil
        }
    } else if type == .keyDown {
        // Any other key resets the Esc-hold (so Esc must be held alone).
        gEscDownSince = nil
    }

    // Swallow the event: returning nil deletes it before it reaches any app.
    return nil
}

func formatTime(_ seconds: Double) -> String {
    let s = Int(ceil(max(0, seconds)))
    return String(format: "%d:%02d", s / 60, s % 60)
}

// Lazily create the event tap and wire it into the current run loop. Returns
// false if the process lacks Accessibility permission. Callers enable/disable
// the tap around a session and surface their own failure message.
func installTap() -> Bool {
    if gTap != nil { return true }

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
        return false
    }
    gTap = tap
    let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
    gTapSource = source
    return true
}

// Fully remove the tap: disable it, detach its run-loop source, and invalidate
// the mach port. Merely disabling the tap is not always enough to free the
// keyboard; tearing it down completely (the same thing that happens when the
// process quits) reliably restores input. A fresh tap is created on next start.
func teardownTap() {
    guard let tap = gTap else { return }
    CGEvent.tapEnable(tap: tap, enable: false)
    if let source = gTapSource {
        CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes)
        gTapSource = nil
    }
    CFMachPortInvalidate(tap)
    gTap = nil
}

// ---- terminal (CLI) mode --------------------------------------------------
func unlock(_ reason: String) -> Never {
    print("\n\u{1B}[0mKeyboard unlocked (\(reason)). Happy typing!")
    exit(0)
}

func runCLI(duration: Double) -> Never {
    guard installTap() else {
        FileHandle.standardError.write(Data("""
        Could not create the keyboard event tap.

        This means the process lacks Accessibility permission. Grant it once:
          System Settings → Privacy & Security → Accessibility →
          enable the toggle for your terminal app (Terminal, iTerm, etc.)

        Then run this again.

        """.utf8))
        exit(1)
    }
    CGEvent.tapEnable(tap: gTap!, enable: true)

    let startedAt = Date()
    print("\u{1B}[1mKEYBOARD LOCKED — clean away!\u{1B}[0m")
    print("   Auto-unlocks in \(Int(duration))s. Emergency: hold Esc for \(Int(escHoldToUnlock))s.\n")

    let watcher = Timer(timeInterval: 0.25, repeats: true) { _ in
        // Emergency unlock via held Esc.
        if let since = gEscDownSince, Date().timeIntervalSince(since) >= escHoldToUnlock {
            unlock("held Esc")
        }
        // Auto-unlock.
        let remaining = max(0, duration - Date().timeIntervalSince(startedAt))
        if remaining <= 0 { unlock("time's up") }

        // Live countdown, redrawn in place on one line (\r returns to line start).
        var status = ""
        if let since = gEscDownSince {
            let held = Date().timeIntervalSince(since)
            status = String(format: "  (keep holding Esc… %.1fs)", max(0, escHoldToUnlock - held))
        }
        // \u{1B}[K clears any leftover characters from a previously longer line.
        let line = String(format: "\r\u{1B}[2m  unlocking in %4.0fs%@\u{1B}[0m\u{1B}[K", ceil(remaining), status)
        FileHandle.standardOutput.write(Data(line.utf8))
    }
    RunLoop.current.add(watcher, forMode: .common)
    RunLoop.current.run()
    exit(0)   // only reached if the run loop empties unexpectedly
}

// ---- menu-bar app ---------------------------------------------------------
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var duration: Double
    private var running = false
    private var startedAt: Date?
    private var timer: Timer?

    private var startItem: NSMenuItem!
    private var countdownLabel: NSTextField!
    private var minusButton: NSButton!
    private var plusButton: NSButton!

    init(initialDuration: Double) {
        self.duration = min(maxDuration, max(minDuration, initialDuration))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "keyboard",
                                   accessibilityDescription: "Keyboard Cleaner")
            button.image?.isTemplate = true
            button.imagePosition = .imageLeading
        }

        let menu = NSMenu()
        menu.delegate = self

        let controls = NSMenuItem()
        controls.view = buildControlsView()
        menu.addItem(controls)

        menu.addItem(.separator())

        startItem = NSMenuItem(title: "Start",
                               action: #selector(toggleSession),
                               keyEquivalent: "")
        startItem.target = self
        menu.addItem(startItem)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit",
                              action: #selector(quit),
                              keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
        refreshUI()
    }

    // Custom row hosted in the menu: [ − ]  countdown  [ + ] on a single line.
    // An NSVisualEffectView keeps the row's background glass and vibrancy
    // consistent with the surrounding menu material (system theme + Liquid
    // Glass) instead of looking like a flat inserted panel.
    private func buildControlsView() -> NSView {
        let effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 220, height: 52))
        effect.material = .menu
        effect.blendingMode = .behindWindow
        effect.state = .active

        countdownLabel = NSTextField(labelWithString: formatTime(duration))
        countdownLabel.font = .monospacedDigitSystemFont(ofSize: 24, weight: .semibold)
        countdownLabel.alignment = .center
        countdownLabel.textColor = .labelColor
        countdownLabel.translatesAutoresizingMaskIntoConstraints = false

        minusButton = makeStepButton(symbol: "minus", action: #selector(decrement))
        plusButton = makeStepButton(symbol: "plus", action: #selector(increment))

        effect.addSubview(countdownLabel)
        effect.addSubview(minusButton)
        effect.addSubview(plusButton)

        NSLayoutConstraint.activate([
            minusButton.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 16),
            minusButton.centerYAnchor.constraint(equalTo: effect.centerYAnchor),

            countdownLabel.centerXAnchor.constraint(equalTo: effect.centerXAnchor),
            countdownLabel.centerYAnchor.constraint(equalTo: effect.centerYAnchor),

            plusButton.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -16),
            plusButton.centerYAnchor.constraint(equalTo: effect.centerYAnchor),
        ])
        return effect
    }

    private func makeStepButton(symbol: String, action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: symbol)
        let button = NSButton(image: image ?? NSImage(), target: self, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .large
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 56).isActive = true
        return button
    }

    // ---- session control --------------------------------------------------
    @objc private func toggleSession() {
        running ? endSession() : startSession()
    }

    private func startSession() {
        guard installTap() else {
            let alert = NSAlert()
            alert.messageText = "Accessibility permission needed"
            alert.informativeText = """
            Keyboard Cleaner can't intercept the keyboard without Accessibility access.

            Open System Settings → Privacy & Security → Accessibility and enable the \
            toggle for this app (or your terminal, if you launched it from there), then \
            try Start again.
            """
            alert.alertStyle = .warning
            alert.runModal()
            return
        }
        CGEvent.tapEnable(tap: gTap!, enable: true)
        gEscDownSince = nil
        running = true
        startedAt = Date()

        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.current.add(t, forMode: .common)
        timer = t
        refreshUI()
    }

    private func endSession() {
        teardownTap()
        timer?.invalidate()
        timer = nil
        running = false
        startedAt = nil
        gEscDownSince = nil
        refreshUI()
    }

    private func tick() {
        guard running, let start = startedAt else { return }

        if let since = gEscDownSince, Date().timeIntervalSince(since) >= escHoldToUnlock {
            endSession()
            return
        }

        let remaining = duration - Date().timeIntervalSince(start)
        if remaining <= 0 {
            endSession()
            return
        }
        showTime(remaining)
    }

    // ---- steppers ---------------------------------------------------------
    @objc private func decrement() {
        duration = max(minDuration, duration - stepSeconds)
        refreshUI()
    }

    @objc private func increment() {
        duration = min(maxDuration, duration + stepSeconds)
        refreshUI()
    }

    // ---- UI ---------------------------------------------------------------
    private func showTime(_ seconds: Double) {
        let text = formatTime(seconds)
        countdownLabel?.stringValue = text
        statusItem.button?.title = running ? " \(text)" : ""
    }

    // Reflect the current state across the menu-bar title, the countdown label,
    // the Start/End item, and the stepper enablement.
    private func refreshUI() {
        startItem.title = running ? "End" : "Start"
        minusButton?.isEnabled = !running
        plusButton?.isEnabled = !running
        showTime(running ? max(0, duration - Date().timeIntervalSince(startedAt ?? Date())) : duration)
    }

    func menuWillOpen(_ menu: NSMenu) { refreshUI() }

    @objc private func quit() { NSApp.terminate(nil) }
}

// ---- entry point ----------------------------------------------------------
var initial: Double = 60
var cliMode = false
for arg in CommandLine.arguments.dropFirst() {
    switch arg {
    case "--cli", "--terminal", "--now":
        cliMode = true
    default:
        if let d = Double(arg), d > 0 { initial = d }
    }
}

if cliMode {
    runCLI(duration: min(maxDuration, max(minDuration, initial)))
} else {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)   // menu-bar only: no Dock icon, no window.
    let delegate = AppDelegate(initialDuration: initial)
    app.delegate = delegate
    app.run()
}
