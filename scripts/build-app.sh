#!/bin/bash
# Builds CokacRecorder.app with SwiftPM (no Xcode project needed). macOS 15+, Xcode 16+.
#
#   scripts/build-app.sh                      # signed with SIGN_IDENTITY from scripts/signing.env, else ad-hoc
#   SIGN_IDENTITY="Apple Development: ..." scripts/build-app.sh
#   SIGN_IDENTITY="Developer ID Application: ..." scripts/build-app.sh   # for notarization
#   UNIVERSAL=1 scripts/build-app.sh          # arm64 + x86_64
#
# Screen Recording permission is tied to the code signature. An ad-hoc signature
# changes with every build, so macOS asks again after each rebuild; sign with a
# stable identity while developing.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/signing.sh

CONFIG="${CONFIG:-release}"
IDENTITY="${SIGN_IDENTITY:--}"
APP="build/CokacRecorder.app"

ARCH_FLAGS=()
if [[ "${UNIVERSAL:-0}" == "1" ]]; then
  ARCH_FLAGS=(--arch arm64 --arch x86_64)
fi

swift build -c "$CONFIG" --product CokacRecorder ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"})"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/CokacRecorder" "$APP/Contents/MacOS/CokacRecorder"
cp Sources/QuickRecord/Resources/Info.plist "$APP/Contents/Info.plist"

# Localized text macOS shows for permissions (Info.plist strings).
cp -R Sources/QuickRecord/Resources/Localized/*.lproj "$APP/Contents/Resources/"

# App icon: AppIcon.icns from the 1024 px master (sips and iconutil come with macOS).
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
MASTER=Sources/QuickRecord/Resources/AppIcon/AppIcon-1024.png
for size in 16 32 128 256 512; do
  sips -z $size $size "$MASTER" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z $double $double "$MASTER" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET")"
# SwiftPM resource bundles, if any target ever adds resources.
find "$BIN_DIR" -maxdepth 1 -name '*.bundle' -exec cp -R {} "$APP/Contents/Resources/" \;

if [[ "$IDENTITY" == "-" ]]; then
  codesign --force --sign - "$APP"
else
  codesign --force --timestamp --options runtime \
    --entitlements Sources/QuickRecord/Resources/QuickRecord.entitlements \
    --sign "$IDENTITY" "$APP"
fi
codesign --verify --verbose=2 "$APP"
echo "Built $APP"
