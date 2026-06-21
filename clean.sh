#!/bin/bash
# clean.sh — build (if needed) and launch the keyboard cleaner.
# Usage: ./clean.sh [seconds]    e.g.  ./clean.sh 90
set -e
cd "$(dirname "$0")"

BIN="keyboard_cleaner"
SRC="keyboard_cleaner.swift"

# Rebuild only when the source is newer than the binary.
if [ ! -x "$BIN" ] || [ "$SRC" -nt "$BIN" ]; then
    echo "🔨 Building…"
    swiftc -O "$SRC" -o "$BIN"
fi

# Small grace period so you can move your hands off the keys.
echo "Starting in 3s — hands off the keyboard…"
sleep 3
exec ./"$BIN" "${1:-60}"
