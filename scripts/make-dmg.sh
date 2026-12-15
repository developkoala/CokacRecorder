#!/bin/bash
# Packages build/CokacRecorder.app as a notarized DMG (PRD 11, stage 4).
#
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" \
#   NOTARY_PROFILE=cokacrecorder-notary scripts/make-dmg.sh
#
# Create the notary profile once with:
#   xcrun notarytool store-credentials cokacrecorder-notary --apple-id ... --team-id ...
set -euo pipefail
cd "$(dirname "$0")/.."

: "${SIGN_IDENTITY:?Set SIGN_IDENTITY to a Developer ID Application identity}"
: "${NOTARY_PROFILE:?Set NOTARY_PROFILE to a notarytool keychain profile}"

UNIVERSAL="${UNIVERSAL:-1}" SIGN_IDENTITY="$SIGN_IDENTITY" scripts/build-app.sh

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' build/CokacRecorder.app/Contents/Info.plist)"
DMG="build/CokacRecorder-$VERSION.dmg"
STAGE="$(mktemp -d)"
cp -R build/CokacRecorder.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "CokacRecorder" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"

codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature --verbose "$DMG"
echo "Built $DMG"
