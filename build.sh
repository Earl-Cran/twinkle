#!/usr/bin/env bash
# Builds Twinkle.app into ./build
#   ./build.sh                       build only
#   ./build.sh --install             build, copy to ~/Applications and launch
#   ./build.sh --release             also make build/Twinkle-<version>.zip to publish as an update
#   ./build.sh --universal           build for both Apple silicon and Intel (needs full Xcode)
#
# The version comes from the VERSION file. Bump it before a release so other Macs update.
# Needs macOS 14+ and Xcode or the Command Line Tools (xcode-select --install).
# Set CODESIGN_ID to a signing identity to sign with it; otherwise the app is signed ad hoc.
# Set INSTALL_DIR=/Applications to install for all users instead.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
exec > >(tee build/build.log) 2>&1

INSTALL=0
RELEASE=0
ARCH_FLAGS=()
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    --release) RELEASE=1 ;;
    --universal) ARCH_FLAGS=(--arch arm64 --arch x86_64) ;;
  esac
done
VERSION="$(tr -d '[:space:]' < VERSION 2>/dev/null || echo 1.0)"

echo "› Compiling Twinkle $VERSION (release)…"
swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN_DIR="$(swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)"

APP="build/Twinkle.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Twinkle" "$APP/Contents/MacOS/Twinkle"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
[ -f WHATSNEW.md ] && cp WHATSNEW.md "$APP/Contents/Resources/WhatsNew.md"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $VERSION" "$APP/Contents/Info.plist"

echo "› Signing…"
codesign --force --sign "${CODESIGN_ID:--}" --timestamp=none "$APP"

echo "✓ Built $APP ($VERSION)"

if [[ $RELEASE == 1 ]]; then
  ZIP="build/Twinkle-$VERSION.zip"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  echo "✓ Release zip: $ZIP"
fi

if [[ $INSTALL == 1 ]]; then
  DEST="${INSTALL_DIR:-$HOME/Applications}"
  mkdir -p "$DEST"
  pkill -x Twinkle 2>/dev/null || true
  sleep 0.5
  rm -rf "$DEST/Twinkle.app"
  cp -R "$APP" "$DEST/"
  open "$DEST/Twinkle.app"
  echo "✓ Installed in $DEST and launched"
fi
