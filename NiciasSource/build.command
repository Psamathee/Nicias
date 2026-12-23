#!/bin/zsh
set -eu
cd "$(dirname "$0")"

APP="../Nicias.app"
MOD="${TMPDIR:-/tmp}/nicias-mod"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> Compiling Nicias…"
swiftc -swift-version 5 -O -target arm64-apple-macos13.0 \
  -module-cache-path "$MOD" \
  Sources/*.swift \
  -o "$APP/Contents/MacOS/Nicias" \
  -framework AppKit -framework Carbon -framework Security -framework Vision \
  -framework WebKit -framework SwiftUI -framework Combine -framework CoreImage \
  -framework UniformTypeIdentifiers -framework CryptoKit -framework ApplicationServices -framework AVFoundation -framework QuartzCore

cp Info.plist "$APP/Contents/Info.plist"

echo "==> Generating app icon…"
ICONROOT="$(mktemp -d "${TMPDIR:-/tmp}/nicias-icon.XXXXXX")"
ICONSET="$ICONROOT/AppIcon.iconset"
mkdir -p "$ICONSET"
swift Tools/make_icon.swift "$ICONSET" >/dev/null
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
WORKFLOW_ICONSET="$ICONROOT/NiciasWorkflow.iconset"
mkdir -p "$WORKFLOW_ICONSET"
swift Tools/make_workflow_icon.swift "$WORKFLOW_ICONSET" >/dev/null
iconutil -c icns "$WORKFLOW_ICONSET" -o "$APP/Contents/Resources/NiciasWorkflow.icns"
rm -rf "$ICONROOT"

echo "==> Signing (ad-hoc)…"
codesign --force --sign - "$APP" >/dev/null

echo "==> Built $APP"
