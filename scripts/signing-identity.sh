#!/bin/bash
# The one place that names the code-signing identity. Source it, do not run it:
#   . "$(dirname "$0")/signing-identity.sh"
#
# NEXTTYPED_SIGN_IDENTITY   the identity to sign with; default "NextTyped Dev". Every check accepts a bundle
#                           signed with it, and nothing else: ad-hoc and unsigned bundles are refused.
#
# resolve_sign_identity     prints NEXTTYPED_SIGN_IDENTITY for xcodebuild; when the keychain lacks it, a
#                           notice on stderr says how to create it (the build then fails the authority check).
# is_accepted_identity <authority>   exit 0 when <authority> is NEXTTYPED_SIGN_IDENTITY.
# scripts/make-signing-identity.sh creates "NextTyped Dev" in the login keychain.

NEXTTYPED_SIGN_IDENTITY="${NEXTTYPED_SIGN_IDENTITY:-NextTyped Dev}"

# `find-identity` without -v: a self-signed certificate is CSSMERR_TP_NOT_TRUSTED, which -v hides, yet
# codesign signs with it fine.
identity_in_keychain() {
  security find-identity -p codesigning 2>/dev/null | grep -qF "\"$1\""
}

resolve_sign_identity() {
  if ! identity_in_keychain "$NEXTTYPED_SIGN_IDENTITY"; then
    echo "signing: \"$NEXTTYPED_SIGN_IDENTITY\" is not in the keychain. Create it with scripts/make-signing-identity.sh." >&2
  fi
  printf '%s\n' "$NEXTTYPED_SIGN_IDENTITY"
}

is_accepted_identity() {
  [ -n "${1:-}" ] && [ "$1" = "$NEXTTYPED_SIGN_IDENTITY" ]
}
