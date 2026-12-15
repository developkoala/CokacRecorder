# Sourced by the build scripts: loads scripts/signing.env (git-ignored) if present.
# Values already set in the environment (e.g. on the command line) are kept.
if [[ -f scripts/signing.env ]]; then
  _cli_identity="${SIGN_IDENTITY-}"
  _cli_profile="${NOTARY_PROFILE-}"
  # shellcheck disable=SC1091
  source scripts/signing.env
  [[ -n "$_cli_identity" ]] && SIGN_IDENTITY="$_cli_identity"
  [[ -n "$_cli_profile" ]] && NOTARY_PROFILE="$_cli_profile"
  unset _cli_identity _cli_profile
fi
export SIGN_IDENTITY="${SIGN_IDENTITY-}" NOTARY_PROFILE="${NOTARY_PROFILE-}"
[[ -z "$SIGN_IDENTITY" ]] && unset SIGN_IDENTITY
[[ -z "$NOTARY_PROFILE" ]] && unset NOTARY_PROFILE
true
