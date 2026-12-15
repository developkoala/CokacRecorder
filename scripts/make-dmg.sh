#!/bin/bash
# Builds CokacRecorder.app, packages it as a notarized DMG (PRD 11, stage 4), and puts it
# on the download page: downloads/CokacRecorder.dmg and downloads/release.json.
#
#   scripts/make-dmg.sh
#   SKIP_TESTS=1 scripts/make-dmg.sh           # without running the tests first
#   ALLOW_SAME_VERSION=1 scripts/make-dmg.sh   # republish the version already on the page
#
# Steps:
#   1. checks the version before the long build: Info.plist and project.yml agree, and the
#      version is newer than the one in downloads/release.json;
#   2. runs the tests;
#   3. builds the app (universal), signs, makes the DMG, notarizes and staples it;
#   4. copies the DMG to downloads/CokacRecorder.dmg and writes downloads/release.json.
# The page (index.html) links to the DMG name without a version and reads the version,
# size and SHA-256 from release.json, so a release never changes index.html.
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

PLIST=Sources/QuickRecord/Resources/Info.plist
PAGE_DMG=downloads/CokacRecorder.dmg
PAGE_INFO=downloads/release.json

fail() { echo "error: $*" >&2; exit 1; }

# ---- 1. Version check, before anything slow ----
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$PLIST")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$PLIST")"
YML_VERSION="$(sed -n 's/^ *MARKETING_VERSION: *//p' project.yml)"
YML_BUILD="$(sed -n 's/^ *CURRENT_PROJECT_VERSION: *//p' project.yml)"
[[ "$VERSION" == "$YML_VERSION" && "$BUILD" == "$YML_BUILD" ]] ||
  fail "Info.plist ($VERSION, build $BUILD) and project.yml ($YML_VERSION, build $YML_BUILD) differ; make them the same"

if [[ -f "$PAGE_INFO" ]]; then
  PUBLISHED="$(plutil -extract version raw -o - "$PAGE_INFO" 2>/dev/null || true)"
  PUBLISHED_BUILD="$(plutil -extract build raw -o - "$PAGE_INFO" 2>/dev/null || true)"
  if [[ "${ALLOW_SAME_VERSION:-0}" != "1" ]]; then
    [[ "$VERSION" != "$PUBLISHED" ]] ||
      fail "$VERSION is already on the download page; raise the version in $PLIST and project.yml (or set ALLOW_SAME_VERSION=1)"
    NEWEST="$(printf '%s\n%s\n' "$PUBLISHED" "$VERSION" | sort -V | tail -n 1)"
    [[ "$NEWEST" == "$VERSION" ]] ||
      fail "$VERSION is older than $PUBLISHED on the download page"
    if [[ -n "$PUBLISHED_BUILD" ]] && (( BUILD <= PUBLISHED_BUILD )); then
      fail "build $BUILD is not above build $PUBLISHED_BUILD on the download page; raise CFBundleVersion and CURRENT_PROJECT_VERSION"
    fi
  fi
  echo "Releasing $VERSION (build $BUILD); the download page has ${PUBLISHED:-nothing}"
else
  echo "Releasing $VERSION (build $BUILD); no release on the download page yet"
fi

# ---- 2. Tests ----
if [[ "${SKIP_TESTS:-0}" != "1" ]]; then
  swift test
fi

# ---- 3. Build, DMG, notarization ----
UNIVERSAL="${UNIVERSAL:-1}" SIGN_IDENTITY="$SIGN_IDENTITY" scripts/build-app.sh

BUILT_VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' build/CokacRecorder.app/Contents/Info.plist)"
[[ "$BUILT_VERSION" == "$VERSION" ]] || fail "the built app is $BUILT_VERSION, expected $VERSION"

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

# ---- 4. Put it on the download page ----
# Written beside the target and then renamed, so a failed copy never leaves a broken
# DMG or a release.json that does not match it. Only one DMG is kept in downloads/
# (git keeps the old ones in history).
mkdir -p downloads
BYTES="$(stat -f %z "$DMG")"
SHA256="$(shasum -a 256 "$DMG" | cut -d ' ' -f 1)"
cp "$DMG" "$PAGE_DMG.tmp"
[[ "$(shasum -a 256 "$PAGE_DMG.tmp" | cut -d ' ' -f 1)" == "$SHA256" ]] ||
  { rm -f "$PAGE_DMG.tmp"; fail "the copy in downloads/ does not match $DMG"; }
cat > "$PAGE_INFO.tmp" <<JSON
{
  "version": "$VERSION",
  "build": $BUILD,
  "bytes": $BYTES,
  "sha256": "$SHA256"
}
JSON
mv -f "$PAGE_DMG.tmp" "$PAGE_DMG"
mv -f "$PAGE_INFO.tmp" "$PAGE_INFO"

# Old DMGs with a version in the name, from before the page used one name.
find downloads -maxdepth 1 -name 'CokacRecorder-*.dmg' -print -delete

echo
echo "Download page updated: $PAGE_DMG and $PAGE_INFO ($VERSION, build $BUILD, $BYTES bytes)"
echo "Next:"
echo "  git add $PLIST project.yml downloads"
echo "  git commit -m \"Release $VERSION (build $BUILD)\""
echo "  git push"
