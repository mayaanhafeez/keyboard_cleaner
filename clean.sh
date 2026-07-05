#!/bin/bash
# clean.sh — build (if needed) and launch the keyboard cleaner.
#
# Usage:
#   ./clean.sh                 menu-bar app, initial duration 60s
#   ./clean.sh 90              menu-bar app, initial duration 90s
#   ./clean.sh --cli           terminal mode: lock immediately, 60s countdown
#   ./clean.sh 90 --cli        terminal mode: lock immediately, 90s countdown
set -e
cd "$(dirname "$0")"

BIN="keyboard_cleaner"
SRC="keyboard_cleaner.swift"

# Rebuild only when the source is newer than the binary.
if [ ! -x "$BIN" ] || [ "$SRC" -nt "$BIN" ]; then
    echo "Building…"
    swiftc -O "$SRC" -o "$BIN"
fi

# Terminal mode locks immediately, so give a grace period to lift your hands.
# Menu-bar mode waits for you to press Start, so no grace period is needed.
mode="menubar"
for a in "$@"; do
    case "$a" in --cli|--terminal|--now) mode="cli" ;; esac
done

if [ "$mode" = "cli" ]; then
    echo "Starting in 3s — hands off the keyboard…"
    sleep 3
else
    echo "Launched in the menu bar. Click the keyboard icon, then Start."
fi
exec ./"$BIN" "$@"
