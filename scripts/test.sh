#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$root"
arch="$(uname -m)"
case "$arch" in x86_64|arm64) ;; *) echo "Unsupported architecture" >&2; exit 1;; esac
sdk="$(xcrun --sdk macosx --show-sdk-path)"
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/cache"
xcrun --sdk macosx swiftc -swift-version 5 -sdk "$sdk" -target "$arch-apple-macosx12.0" \
  -module-cache-path "$tmp/cache" Sources/GolosOpen/Core.swift Sources/GolosOpen/OwnedRecording.swift Tests/CoreTests.swift -o "$tmp/core-tests"
"$tmp/core-tests"

