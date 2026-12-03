#!/bin/bash
# Why this exists: `xcodebuild` from a non-interactive shell silently falls back to ad-hoc signing when
# the login keychain is not unlocked, even though project.yml sets CODE_SIGN_STYLE/CODE_SIGN_IDENTITY on
# both targets. It exits 0 with no warning. macOS keys TCC grants and Keychain ACLs to the code
# identity, so an ad-hoc bundle is a DIFFERENT app: the Accessibility and Screen-Recording grants stop
# applying and the encrypted style profile stops decrypting. Both were observed on this machine and both
# looked like product defects.
#
# So: pass the identity explicitly, then verify what actually got signed and fail loudly if it is wrong.
#
# Usage:  ./scripts/build-app.sh [scheme]     # scheme defaults to NextTyped; `actest` also valid
#
# Two env knobs exist for `make-dmg.sh`, which must not fork this file (the whole point is that there is
# ONE place that re-reads the signing authority). Both are absent on the normal dev path, so the default
# invocation is byte-identical to what it was before they existed:
#   AC_CONFIGURATION=Release        build that configuration instead of Debug
#   AC_PRODUCT_PATH_FILE=<path>     write the verified product's path there (no output parsing)
# Two more for `build-slot.sh` (parallel worktrees), also absent on the normal dev path:
#   AC_DERIVED_DATA=<dir>           build into this DerivedData folder (xcodebuild -derivedDataPath)
#   AC_BUILD_JOBS=<n>               pass -jobs <n> to xcodebuild
#   AC_XCODEBUILD_SETTINGS="A=1 B=2" extra build settings (Sparkle local test only)
#   AC_XCCONFIG=<file>              pass -xcconfig <file>, for settings whose values hold spaces
set -euo pipefail

SCHEME=${1:-NextTyped}
CONFIGURATION=${AC_CONFIGURATION:-Debug}
cd "$(dirname "$0")/.."
# The identity comes from scripts/signing-identity.sh: NEXTTYPED_SIGN_IDENTITY (default "NextTyped Dev").
. scripts/signing-identity.sh
IDENTITY=$(resolve_sign_identity)

# Regenerate every time: the project is gitignored, so a checkout that pulled new source files
# otherwise builds a stale project and fails with "cannot find X in scope" (2026-10-29).
xcodegen generate >/dev/null || { echo "xcodegen generate failed" >&2; exit 1; }
# The generated project is untracked, so a fresh one has no Package.resolved and SwiftPM floats to the
# newest packages (mlx-swift-lm 3.32 breaks MLXPredictionEngine). Place the tracked pins where SwiftPM
# looks, as build-slot.sh does.
RESOLVED=NextTyped.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
mkdir -p "$(dirname "$RESOLVED")" && cp pins/Package.resolved "$RESOLVED"

export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
ARGS=(-project NextTyped.xcodeproj -scheme "$SCHEME"
      -configuration "$CONFIGURATION" -destination 'platform=macOS' -skipMacroValidation
      CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY")
[ -z "${AC_DERIVED_DATA:-}" ] || ARGS+=(-derivedDataPath "$AC_DERIVED_DATA")
[ -z "${AC_BUILD_JOBS:-}" ] || ARGS+=(-jobs "$AC_BUILD_JOBS")
[ -z "${AC_XCCONFIG:-}" ] || ARGS+=(-xcconfig "$AC_XCCONFIG")
# Extra build settings, space-separated NAME=value words (scripts/test-sparkle-local.sh passes
# SPARKLE_PUBLIC_ED_KEY and the version numbers). Absent on the normal dev path.
# shellcheck disable=SC2206
[ -z "${AC_XCODEBUILD_SETTINGS:-}" ] || ARGS+=($AC_XCODEBUILD_SETTINGS)

# Ask the build where its product lands instead of re-scanning DerivedData for the newest bundle
# afterwards.
SETTINGS=$(xcodebuild "${ARGS[@]}" -showBuildSettings 2>/dev/null)
# Here-strings, not printf | awk: awk exits on the first match, and with pipefail a settings
# dump over the 64 KB pipe buffer killed printf with SIGPIPE (exit 141).
PRODUCTS_DIR=$(awk -F' = ' '/^ *BUILT_PRODUCTS_DIR = /{print $2; exit}' <<<"$SETTINGS")
PRODUCT_NAME=$(awk -F' = ' '/^ *FULL_PRODUCT_NAME = /{print $2; exit}' <<<"$SETTINGS")
BUILT="$PRODUCTS_DIR/$PRODUCT_NAME"

xcodebuild "${ARGS[@]}" build

if [ -z "$PRODUCTS_DIR" ] || [ -z "$PRODUCT_NAME" ] || [ ! -e "$BUILT" ]; then
  echo "Build reported success but the product is not where xcodebuild said it would be: ${BUILT:-<unknown>}" >&2
  exit 1
fi

AUTHORITY=$(codesign -dvvv "$BUILT" 2>&1 | grep -m1 '^Authority=' | sed 's/^Authority=//' || true)
if [ "$AUTHORITY" != "$IDENTITY" ] || ! is_accepted_identity "$AUTHORITY"; then
  cat >&2 <<MSG

✗ Signed "${AUTHORITY:-ad-hoc/unsigned}", expected "$IDENTITY".
  $BUILT

  The login keychain is most likely locked for this shell, so the identity was unreachable and Xcode
  degraded instead of failing. Unlock it and re-run:
      security unlock-keychain ~/Library/Keychains/login.keychain-db
  Do NOT run the app from this bundle: every TCC grant and the style-profile Keychain item are keyed to
  the code identity, so it would cost the Accessibility grant in both directions.
MSG
  exit 1
fi

if [ -n "${AC_PRODUCT_PATH_FILE:-}" ]; then
  printf '%s' "$BUILT" > "$AC_PRODUCT_PATH_FILE"
fi

echo
echo "✓ $BUILT"
echo "  Configuration=$CONFIGURATION"
echo "  Authority=$AUTHORITY"
