#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${PACKAGE_OUTPUT_DIR:-}" ]]; then exec ./scripts/release.sh "$@"; fi
mkdir -p "$PACKAGE_OUTPUT_DIR"
OUT="$(cd "$PACKAGE_OUTPUT_DIR" && pwd)"
APP="$OUT/Nicias.app"
MOD="$OUT/../module-cache"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$MOD"

cd NiciasSource
FLAGS=(-swift-version 6 -strict-concurrency=complete -warnings-as-errors -module-cache-path "$MOD")
echo "==> Compiling Nicias (Swift 6)…"
swiftc "${FLAGS[@]}" -O -target arm64-apple-macos13.0 \
  Sources/*.swift \
  -o "$APP/Contents/MacOS/Nicias" \
  -framework AppKit -framework Carbon -framework Security -framework Vision \
  -framework WebKit -framework SwiftUI -framework Combine -framework CoreImage \
  -framework UniformTypeIdentifiers -framework CryptoKit -framework ApplicationServices -framework AVFoundation -framework QuartzCore

cp Info.plist "$APP/Contents/Info.plist"

# Run the renderer on the build host, even when cross-compiling the application.
echo "==> Generating app, document and menu icons…"
swiftc "${FLAGS[@]}" Tools/*.swift -o "$MOD/IconBuilder"
"$MOD/IconBuilder" "$APP/Contents/Resources"
