#!/bin/sh
# Packages dist/Devtop.app (from scripts/bundle.sh) as a drag-to-install disk image and a zip, with checksums.
#   scripts/package.sh            → dist/Devtop-<version>.dmg, .zip, devtop-cli-<version>.tar.gz and .sha256 files
set -e
cd "$(dirname "$0")/.."
VERSION="$(cat VERSION)"
APP="dist/Devtop.app"
[ -d "$APP" ] || { echo "Run scripts/bundle.sh first."; exit 1; }
DMG="dist/Devtop-$VERSION.dmg" ZIP="dist/Devtop-$VERSION.zip" CLI="dist/devtop-cli-$VERSION.tar.gz"
rm -f "$DMG" "$ZIP" "$CLI"

# Disk image: the app next to a link to Applications, so people drag one onto the other.
# With dmgbuild (pip install dmgbuild) it gets the designed window: background, arrow and icon layout.
DMGBUILD="${DMGBUILD:-$(command -v dmgbuild || true)}"
if [ -n "$DMGBUILD" ]; then
  "$DMGBUILD" -s scripts/dmg-settings.py -D app="$APP" "Devtop $VERSION" "$DMG"
else
  echo "dmgbuild not found: making a plain disk image."
  STAGE="$(mktemp -d)"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -quiet -volname "Devtop $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 "$DMG"
  rm -rf "$STAGE"
fi
codesign --force --sign "${SIGN_IDENTITY:--}" "$DMG"
[ -n "$NOTARY_KEY_ID" ] && scripts/notarize.sh "$DMG"

ditto -c -k --keepParent "$APP" "$ZIP"
# The command-line tool on its own, for brew install islandboymv/tap/devtop-cli.
tar -czf "$CLI" -C "$APP/Contents/Helpers" devtop devtopd devtop-helper
(cd dist && shasum -a 256 "$(basename "$DMG")" "$(basename "$ZIP")" "$(basename "$CLI")" > "Devtop-$VERSION.sha256")
ls -lh "$DMG" "$ZIP" "$CLI"
