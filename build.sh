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

# Shortcuts actions: the compiler records the actions' titles and options ("const values"), and
# Apple's appintentsmetadataprocessor turns them into Metadata.appintents inside the app, which
# is how Shortcuts, Siri and Spotlight find them. Xcode does this by itself; SwiftPM doesn't.
INTENTS="build/intents"
mkdir -p "$INTENTS"
printf '%s' '["AnyResolverProviding","AppEntity","AppEnum","AppExtension","AppIntent","AppIntentsPackage","AppShortcutProviding","AppShortcutsProvider","DynamicOptionsProvider","EntityQuery","ExtensionPointDefining","IntentValueQuery","Resolver","TransientEntity"]' > "$INTENTS/protocols.json"
CONST_FLAGS=(-Xswiftc -emit-const-values
             -Xswiftc -Xfrontend -Xswiftc -const-gather-protocols-file -Xswiftc -Xfrontend -Xswiftc "$PWD/$INTENTS/protocols.json")

echo "› Compiling Twinkle $VERSION (release)…"
swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} "${CONST_FLAGS[@]}"
BIN_DIR="$(swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} "${CONST_FLAGS[@]}" --show-bin-path)"

APP="build/Twinkle.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Twinkle" "$APP/Contents/MacOS/Twinkle"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
[ -f WHATSNEW.md ] && cp WHATSNEW.md "$APP/Contents/Resources/WhatsNew.md"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $VERSION" "$APP/Contents/Info.plist"

echo "› Indexing Shortcuts actions…"
if xcrun --find appintentsmetadataprocessor >/dev/null 2>&1; then
  find "$PWD/.build" -name "*.swiftconstvalues" > "$INTENTS/constvalues.txt"
  find "$PWD/Sources" -name "*.swift" > "$INTENTS/sources.txt"
  : > "$INTENTS/dependencies.txt"
  TOOLCHAIN="$(dirname "$(dirname "$(dirname "$(xcrun --find swiftc)")")")"
  XCODE_BUILD="$(xcodebuild -version 2>/dev/null | awk '/Build version/ {print $3}')"
  xcrun appintentsmetadataprocessor --output "$APP/Contents/Resources" --toolchain-dir "$TOOLCHAIN" \
    --module-name Twinkle --sdk-root "$(xcrun --show-sdk-path)" --xcode-version "${XCODE_BUILD:-unknown}" \
    --platform-family macOS --deployment-target 14.0 --target-triple arm64-apple-macos14.0 \
    --source-file-list "$INTENTS/sources.txt" --metadata-file-list "$INTENTS/dependencies.txt" \
    --static-metadata-file-list "$INTENTS/dependencies.txt" --swift-const-vals-list "$INTENTS/constvalues.txt" \
    --dependency-file "$INTENTS/dependencies.dat" --stringsdata-file "$INTENTS/shortcuts.stringsdata" \
    --deployment-aware-processing --no-app-shortcuts-localization --force \
    || echo "warning: couldn't index the Shortcuts actions"
else
  echo "warning: appintentsmetadataprocessor not found (needs Xcode), so Shortcuts won't list Twinkle's actions"
fi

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
