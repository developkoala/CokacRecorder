#!/bin/bash
# Packages build/CokacRecorder.app as a notarized DMG (PRD 11, stage 4).
#
#   scripts/make-dmg.sh
#
# SIGN_IDENTITY (a Developer ID Application certificate) and NOTARY_PROFILE come from
# scripts/signing.env (git-ignored; copy scripts/signing.env.example) or the command line.
# Create the notary profile once with:
#   xcrun notarytool store-credentials cokacrecorder-notary --apple-id <Apple ID> --team-id <TEAMID>
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/signing.sh

: "${SIGN_IDENTITY:?Set SIGN_IDENTITY in scripts/signing.env (see scripts/signing.env.example)}"
: "${NOTARY_PROFILE:?Set NOTARY_PROFILE in scripts/signing.env (see scripts/signing.env.example)}"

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
