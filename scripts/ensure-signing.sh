# Sourced by make-dmg.sh after signing.sh: finds and prepares what signing and
# notarization need, so a release needs no manual setup on this Mac.
#
#   SIGN_IDENTITY   kept if it is in the keychain; otherwise the "Developer ID Application"
#                   certificate in the keychain is used.
#   NOTARY_PROFILE  kept if notarytool can use it (default cokacrecorder-notary);
#                   otherwise it is saved once with notarytool store-credentials, which asks
#                   for the Apple ID and an app-specific password (the Team ID comes from
#                   the certificate's name).
# What was found is written to scripts/signing.env (git-ignored), so the next run skips
# the questions.

_signing_fail() { echo "error: $*" >&2; exit 1; }

# ---- Certificate ----
_identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"
_developer_ids="$(printf '%s\n' "$_identities" | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p')"

if [[ -n "${SIGN_IDENTITY-}" ]] && ! grep -qF "\"$SIGN_IDENTITY\"" <<<"$_identities"; then
  echo "SIGN_IDENTITY \"$SIGN_IDENTITY\" is not in the keychain; looking for another." >&2
  unset SIGN_IDENTITY
fi
if [[ -n "${SIGN_IDENTITY-}" && "$SIGN_IDENTITY" != "Developer ID Application: "* ]]; then
  echo "SIGN_IDENTITY \"$SIGN_IDENTITY\" is not a Developer ID Application certificate, which a DMG for other Macs needs; looking for one." >&2
  unset SIGN_IDENTITY
fi
if [[ -z "${SIGN_IDENTITY-}" ]]; then
  [[ -n "$_developer_ids" ]] ||
    _signing_fail "no \"Developer ID Application\" certificate in the keychain (security find-identity -v -p codesigning). Create one as in BUILD_AND_RELEASE.txt, step 0-2."
  SIGN_IDENTITY="$(head -n 1 <<<"$_developer_ids")"
  if (( $(wc -l <<<"$_developer_ids") > 1 )); then
    echo "Several Developer ID Application certificates; using the first. Set SIGN_IDENTITY in scripts/signing.env to choose." >&2
  fi
fi
echo "Signing with: $SIGN_IDENTITY"

# ---- Notary profile ----
NOTARY_PROFILE="${NOTARY_PROFILE:-cokacrecorder-notary}"
if ! _notary_check="$(xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" 2>&1)"; then
  if ! grep -qi "keychain" <<<"$_notary_check"; then
    # Not a missing profile (no network, Apple's service down): say what notarytool said.
    printf '%s\n' "$_notary_check" >&2
    _signing_fail "notarytool could not check the profile \"$NOTARY_PROFILE\" (see above)"
  fi
  [[ -t 0 ]] ||
    _signing_fail "no notary profile \"$NOTARY_PROFILE\"; run scripts/make-dmg.sh in a terminal once to save it"
  _team_id="$(sed -n 's/.*(\([A-Z0-9]\{10\}\))$/\1/p' <<<"$SIGN_IDENTITY")"
  [[ -n "$_team_id" ]] || _signing_fail "no Team ID in the certificate name \"$SIGN_IDENTITY\""
  echo
  echo "The notary profile \"$NOTARY_PROFILE\" is not saved yet; saving it once (Team ID $_team_id)."
  echo "You need an app-specific password: https://account.apple.com > Sign-In and Security > App-Specific Passwords."
  read -r -p "Apple ID email: " _apple_id
  [[ -n "$_apple_id" ]] || _signing_fail "no Apple ID given"
  # notarytool asks for the app-specific password itself.
  xcrun notarytool store-credentials "$NOTARY_PROFILE" --apple-id "$_apple_id" --team-id "$_team_id" ||
    _signing_fail "could not save the notary profile"
  xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null ||
    _signing_fail "the notary profile \"$NOTARY_PROFILE\" was saved but does not work"
fi
echo "Notarizing with profile: $NOTARY_PROFILE"

# ---- Remember them ----
_env_file=scripts/signing.env
_saved_identity="" _saved_profile=""
if [[ -f "$_env_file" ]]; then
  _saved_identity="$(bash -c 'source "$1"; printf %s "${SIGN_IDENTITY-}"' _ "$_env_file")"
  _saved_profile="$(bash -c 'source "$1"; printf %s "${NOTARY_PROFILE-}"' _ "$_env_file")"
fi
if [[ "$_saved_identity" != "$SIGN_IDENTITY" || "$_saved_profile" != "$NOTARY_PROFILE" ]]; then
  cat > "$_env_file" <<ENV
# Signing settings for this Mac, written by scripts/ensure-signing.sh (git-ignored).
# Edit to choose another certificate; scripts/make-dmg.sh checks them on every run.
SIGN_IDENTITY="$SIGN_IDENTITY"
NOTARY_PROFILE="$NOTARY_PROFILE"
ENV
  echo "Saved to $_env_file"
fi

export SIGN_IDENTITY NOTARY_PROFILE
unset _identities _developer_ids _notary_check _team_id _apple_id _env_file _saved_identity _saved_profile
unset -f _signing_fail
