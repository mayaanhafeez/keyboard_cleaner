# 🧼 keyboard_cleaner

**Freeze your Mac's keyboard so you can wipe it down — without typing garbage
into every open window.**

## Why this exists

Cleaning a laptop keyboard is a small nightmare: the moment a cloth touches the
keys, you've launched apps, mashed text into your editor, triggered Spotlight,
spiked your volume, and maybe deleted something. The usual "solutions" are
clumsy — lock the screen (but then you can't see a timer), quit everything
first, or just clean nervously and fast.

`keyboard_cleaner` does the obvious thing instead: it **temporarily disables the
keyboard entirely** for a set number of seconds, shows you a countdown, and
gives you back control automatically. Wipe freely; nothing reaches your apps.

It lives in the **menu bar**: click the keyboard icon to open a small panel where
you set the duration with `−`/`+` (10-second steps), press **Start**, and watch
the countdown. Start becomes **End** while running so you can stop early. No Dock
icon, no window.

It's a single self-contained Swift file with **no dependencies** — no Homebrew
packages, no `pip install`, no app bundle to sign.

## What it blocks

- Every regular key (letters, numbers, modifiers, arrows, function keys).
- Hardware **media keys** — brightness, volume, and play/pause. These are
  delivered as a different kind of event (`NX_SYSDEFINED`) than normal
  keystrokes, so they're handled explicitly.
- Your **mouse and trackpad keep working**, so you can still click if needed.

What it *can't* block: the **Touch ID / power button** and force-restart key
combos. Those are handled by hardware below the software event layer, so no app
can intercept them.

## Requirements

- macOS with the Swift toolchain (`swiftc`). It ships with the Xcode Command
  Line Tools — install them with `xcode-select --install` if needed.
- A one-time **Accessibility** permission for your terminal (see below).

## Installation

**Homebrew:**

```
brew install mayaanhafeez/tap/keyboard-cleaner-cli
```

This compiles the single Swift file locally (no prebuilt binary, no signing
needed) and puts `keyboard_cleaner` on your `PATH`. Run it the same way as
`clean.sh` below, just without the `./`:

```
keyboard_cleaner          # menu-bar app, initial duration 60s
keyboard_cleaner 90 --cli # terminal mode, custom duration
```

**Or run it straight from source** — see [`clean.sh`](clean.sh) below, which
builds it for you and needs nothing installed beyond the Swift toolchain:

```
git clone https://github.com/mayaanhafeez/keyboard_cleaner
cd keyboard_cleaner
./clean.sh
```

## Usage

There are two modes: a **menu-bar app** (default) and the original **terminal
app** (`--cli`).

### Menu-bar app (default)

```bash
./clean.sh          # launch in the menu bar, initial duration 60s
./clean.sh 120      # launch with a custom initial duration
```

`clean.sh` compiles the binary on first run (and whenever the source changes),
then launches it into the menu bar. Click the **keyboard icon** to open the
panel:

```
┌──────────────────────────┐
│   [ − ]   1:00   [ + ]    │   ← duration + countdown, ±10s per tap
├──────────────────────────┤
│  Start                    │   ← becomes "End" while running
├──────────────────────────┤
│  Quit                     │
└──────────────────────────┘
```

Set the duration with `−`/`+`, then press **Start** (the `−`/`+` are disabled
while running). The menu-bar icon shows the remaining time during a session.

![The keyboard_cleaner menu-bar panel](img.jpg)

### Terminal app (`--cli`)

```bash
./clean.sh --cli        # lock immediately, 60s countdown in the terminal
./clean.sh 120 --cli    # lock immediately, custom duration
```

Terminal mode is the original behavior: it locks the keyboard the moment it
starts (after a short grace period) and redraws a countdown in the terminal
until it auto-unlocks. `--terminal` and `--now` work as aliases.

### Three ways to unlock

1. **Wait it out** — the keyboard re-enables automatically when the countdown
   reaches zero.
2. **Press End** — reopen the menu and click **End** to stop early.
3. **Emergency exit** — hold the **`Esc` key for 3 continuous seconds**. A
   single key held that long won't happen by accident while wiping, so this is a
   reliable "let me out now" without needing the mouse.

## One-time setup: Accessibility permission

Intercepting keystrokes is a privileged operation, so macOS requires the
program's host — your **terminal app** — to have Accessibility access. The first
run will print instructions and exit until you grant it:

1. Open **System Settings → Privacy & Security → Accessibility**.
2. Enable the toggle for your terminal (Terminal, iTerm, etc.).
3. **Fully quit and reopen** the terminal (the permission is read at launch),
   then run `./clean.sh` again.

## How it works

It's a single Swift file ([`keyboard_cleaner.swift`](keyboard_cleaner.swift)):

1. **Live in the menu bar** — the app runs as an `.accessory` `NSApplication`
   (no Dock icon, no window) with an `NSStatusItem`. The menu holds the
   Start/End item, a custom `−`/`+` + countdown row, and Quit. That custom row
   sits in an `NSVisualEffectView` so its glass background matches the system
   theme and Liquid Glass material of the rest of the menu.
2. **Intercept** — on Start it installs a
   [`CGEventTap`](https://developer.apple.com/documentation/coregraphics/cgevent/1454426-tapcreate)
   at the session level, listening for key-down/up, modifier changes, and
   system-defined media events. The tap's callback **returns `nil`**, which
   deletes each event before any application can see it — that's what makes the
   keyboard "dead." The tap is disabled again on End.
3. **Watch the way out** — the same callback notes when `Esc` is pressed and
   released so it can measure how long it's been held.
4. **Drive the UI** — a `RunLoop` timer ticks 10×/second to update the countdown
   (in the menu and the menu-bar icon), auto-unlock when the duration elapses,
   and trigger the emergency unlock once `Esc` has been held long enough.
5. **Stay alive** — if macOS ever disables the tap (it does this if a callback
   is too slow, or under heavy input), the callback re-enables it so the lock
   doesn't silently fall off.

`clean.sh` is just a convenience wrapper: it rebuilds the binary only when the
source is newer, then launches it.

## Project layout

| File                     | Purpose                                             |
| ------------------------ | --------------------------------------------------- |
| `keyboard_cleaner.swift` | The program — event tap, unlock logic, countdown.   |
| `clean.sh`               | Build-if-needed and run wrapper. Your entry point.  |
| `.gitignore`             | Ignores the compiled binary and build artifacts.    |

## License

MIT — see [LICENSE](LICENSE).
