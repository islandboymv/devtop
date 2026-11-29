#!/bin/sh
# Sends a signed app (zipped first) or disk image to Apple's notary service, waits, and staples the ticket.
#   scripts/notarize.sh dist/Devtop.app
#   scripts/notarize.sh dist/Devtop-<version>.dmg
# Uses an App Store Connect API key: NOTARY_KEY_PATH (the .p8 file), NOTARY_KEY_ID and NOTARY_ISSUER.
set -e
cd "$(dirname "$0")/.."
TARGET="$1"
: "${NOTARY_KEY_PATH:?}" "${NOTARY_KEY_ID:?}" "${NOTARY_ISSUER:?}"
SUBMIT="$TARGET"
if [ -d "$TARGET" ]; then
  SUBMIT="$(mktemp -d)/$(basename "$TARGET").zip"
  ditto -c -k --keepParent "$TARGET" "$SUBMIT"
fi
xcrun notarytool submit "$SUBMIT" --key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER" --wait --timeout 30m
xcrun stapler staple "$TARGET"
xcrun stapler validate "$TARGET"
