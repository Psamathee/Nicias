#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
NAME="Nicias"
VERSION="${1:-$(cat VERSION)}"
if [[ $# -gt 1 || ! "$VERSION" =~ ^[0-9]+([.][0-9]+){1,2}$ ]]; then
    echo "Usage: ./scripts/release.sh [1.2.3]" >&2
    exit 2
fi
# Keep a certificate-signed installation from silently reverting to ad hoc.
IDENTITY="${NICIAS_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
    if [[ -d release/Nicias.app ]] && codesign -dv release/Nicias.app 2>&1 | grep -q '^Authority='; then
        echo "Set NICIAS_SIGN_IDENTITY to the existing code signing identity before updating Nicias." >&2
        exit 1
    fi
    IDENTITY="-"
fi
if [[ "$IDENTITY" = "-" ]]; then
    echo "Using ad hoc signing. macOS may require renewed privacy permissions after an update." >&2
fi
WORK="$(mktemp -d "$PWD/.package.XXXXXX")"
cleanup() {
    if [[ -d "$WORK/previous" && ! -e release ]]; then
        mv "$WORK/previous" release || return 1
    fi
    rm -rf "$WORK"
}
trap cleanup EXIT
OUT="$WORK/new"
mkdir "$OUT"
APP="$OUT/$NAME.app"
PLIST="$APP/Contents/Info.plist"
PACKAGE_OUTPUT_DIR="$OUT" ./scripts/build.sh
plutil -replace CFBundleShortVersionString -string "$VERSION" "$PLIST"
plutil -replace CFBundleVersion -string "$VERSION" "$PLIST"
codesign --force --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict "$APP"
EXE="$(plutil -extract CFBundleExecutable raw "$PLIST")"
echo "==> Running offline tests…"
if ! NICIAS_MEMORY_CONFIG=1 NICIAS_WORKFLOWS_DIR="$WORK/test-workflows" \
    "$APP/Contents/MacOS/$EXE" --self-test > "$WORK/test.log" 2>&1; then
    cat "$WORK/test.log" >&2
    exit 1
fi
tail -n 1 "$WORK/test.log"
ARCH="$(lipo -archs "$APP/Contents/MacOS/$EXE" | tr ' ' '-')"
ZIP="Nicias-$VERSION-macOS-$ARCH.zip"
ditto -c -k --norsrc --noextattr --keepParent "$APP" "$OUT/$ZIP"
ditto -x -k "$OUT/$ZIP" "$WORK/check"
codesign --verify --deep --strict "$WORK/check/$NAME.app"
(cd "$OUT" && shasum -a 256 "$ZIP" > "$ZIP.sha256" && shasum -a 256 -c "$ZIP.sha256")

# Replacing a bundle on disk does not restart an already running copy.
code_hash() {
    codesign -dv --verbose=4 "$1" 2>&1 | sed -n 's/^CDHash=//p'
}
previous_hash=""
if [[ -d release/Nicias.app ]]; then
    previous_hash="$(code_hash release/Nicias.app || true)"
fi
current_hash="$(code_hash "$APP")"

# Publish only after a successful build and round-trip signature check.
if [[ -d release ]]; then mv release "$WORK/previous"; fi
mv "$OUT" release
printf '%s\n' "$VERSION" > VERSION
echo "Ready: release/$ZIP"
if [[ -z "$previous_hash" || "$previous_hash" != "$current_hash" ]]; then
    echo "磁盘上的应用已更新。若 Nicias 正在运行，请从菜单栏退出，再打开 $PWD/release/Nicias.app。"
    if [[ "$IDENTITY" = "-" ]]; then
        echo "当前临时签名 CDHash: $current_hash"
        echo "若截图不可用，请先在 Nicias → 设置 → 权限 核对运行版本和屏幕录制状态。"
    fi
fi
