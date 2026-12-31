#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$root"
test "$(uname -s)" = Darwin || { echo "macOS required" >&2; exit 1; }
arch="$(uname -m)"
case "$arch" in x86_64|arm64) ;; *) echo "Unsupported architecture" >&2; exit 1;; esac
sdk="$(xcrun --sdk macosx --show-sdk-path)"
mkdir -p .build
test ! -L .build
output="$root/.build/GolosOpen.app"
test ! -e "$output" && test ! -L "$output" || { echo "Build output already exists; move it aside yourself." >&2; exit 1; }
tmp="$(mktemp -d "$root/.build/build.XXXXXX")"
trap 'rm -rf -- "$tmp"' EXIT
app="$tmp/GolosOpen.app"
mkdir -p "$app/Contents/MacOS" "$tmp/cache"
cp Resources/Info.plist "$app/Contents/Info.plist"
xcrun --sdk macosx swiftc -swift-version 5 -sdk "$sdk" -target "$arch-apple-macosx12.0" \
  -module-cache-path "$tmp/cache" -O \
  Sources/GolosOpen/Core.swift Sources/GolosOpen/HUD.swift Sources/GolosOpen/FocusGuard.swift Sources/GolosOpen/OwnedRecording.swift Sources/GolosOpen/App.swift \
  -framework Cocoa -framework AVFoundation -framework Carbon -o "$app/Contents/MacOS/GolosOpen"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
test ! -e "$output" && test ! -L "$output"
mv -n "$app" "$output"
test -f "$output/Contents/MacOS/GolosOpen" && test ! -e "$app"
printf 'Built %s (no install or launch performed)\n' "$output"

