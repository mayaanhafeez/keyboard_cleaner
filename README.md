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

## Usage

```bash
./clean.sh          # lock the keyboard for 60 seconds
./clean.sh 120      # lock for a custom number of seconds
```

`clean.sh` compiles the binary on first run (and whenever the source changes),
then gives you a 3-second grace period to lift your hands before the lock
engages.

### Two ways to unlock

1. **Wait it out** — the keyboard re-enables automatically when the countdown
   reaches zero.
2. **Emergency exit** — hold the **`Esc` key for 3 continuous seconds**. A
   single key held that long won't happen by accident while wiping, so this is a
   reliable "let me out now" without being trigger-happy. The countdown shows
   your hold progress while you press it.

## One-time setup: Accessibility permission

Intercepting keystrokes is a privileged operation, so macOS requires the
program's host — your **terminal app** — to have Accessibility access. The first
run will print instructions and exit until you grant it:

1. Open **System Settings → Privacy & Security → Accessibility**.
2. Enable the toggle for your terminal (Terminal, iTerm, etc.).
3. **Fully quit and reopen** the terminal (the permission is read at launch),
   then run `./clean.sh` again.

## How it works

The whole thing is about 80 lines of Swift ([`keyboard_cleaner.swift`](keyboard_cleaner.swift)):

1. **Intercept** — it installs a
   [`CGEventTap`](https://developer.apple.com/documentation/coregraphics/cgevent/1454426-tapcreate)
   at the session level, listening for key-down/up, modifier changes, and
   system-defined media events. The tap's callback **returns `nil`**, which
   deletes each event before any application can see it — that's what makes the
   keyboard "dead."
2. **Watch the way out** — the same callback notes when `Esc` is pressed and
   released so it can measure how long it's been held.
3. **Drive the UI** — a `RunLoop` timer ticks 4×/second to redraw the countdown,
   auto-unlock when the duration elapses, and trigger the emergency unlock once
   `Esc` has been held long enough.
4. **Stay alive** — if macOS ever disables the tap (it does this if a callback
   is too slow, or under heavy input), the callback re-enables it so the lock
   doesn't silently fall off.

`clean.sh` is just a convenience wrapper: it rebuilds the binary only when the
source is newer, adds the grace period, and launches it.

## Project layout

| File                     | Purpose                                             |
| ------------------------ | --------------------------------------------------- |
| `keyboard_cleaner.swift` | The program — event tap, unlock logic, countdown.   |
| `clean.sh`               | Build-if-needed and run wrapper. Your entry point.  |
| `.gitignore`             | Ignores the compiled binary and build artifacts.    |

## License

MIT — see [LICENSE](LICENSE).
