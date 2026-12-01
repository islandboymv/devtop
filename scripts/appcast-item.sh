#!/bin/sh
# Writes dist/appcast-item.xml: the Sparkle feed entry for this release, signed with the project's EdDSA key.
# The private key comes from the SPARKLE_ED_PRIVATE_KEY environment variable (a GitHub Actions secret).
#   scripts/appcast-item.sh
set -e
cd "$(dirname "$0")/.."
VERSION="$(cat VERSION)"
DMG="dist/Devtop-$VERSION.dmg"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' dist/Devtop.app/Contents/Info.plist)"
REPO="${GITHUB_REPOSITORY:-islandboymv/devtop}"
[ -n "$SPARKLE_ED_PRIVATE_KEY" ] || { echo "SPARKLE_ED_PRIVATE_KEY is not set"; exit 1; }
SIGN="$(find .build/artifacts -path '*Sparkle/bin/sign_update' | head -1)"
ATTRS="$(printf '%s' "$SPARKLE_ED_PRIVATE_KEY" | "$SIGN" --ed-key-file - "$DMG")"   # sparkle:edSignature="…" length="…"

# Release notes: this version's section of CHANGELOG.md as simple HTML, found by number so an Unreleased section above it is skipped.
NOTES="$(awk -v v="[$VERSION]" 'index($0, "## " v) == 1 {f=1; next} /^## \[/ {f=0} f' CHANGELOG.md | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' \
  -e 's|^### \(.*\)|<h3>\1</h3>|' -e 's|^- \(.*\)|<li>\1</li>|' -e 's|`\([^`]*\)`|<code>\1</code>|g' \
  -e 's|\*\*\([^*]*\)\*\*|<b>\1</b>|g' | sed '/^$/d')"
[ -n "$NOTES" ] || { echo "CHANGELOG.md has no notes under ## [$VERSION]"; exit 1; }

cat > dist/appcast-item.xml <<XML
    <item>
      <title>Devtop $VERSION</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <link>https://github.com/$REPO/releases/tag/v$VERSION</link>
      <description><![CDATA[$NOTES]]></description>
      <enclosure url="https://github.com/$REPO/releases/download/v$VERSION/Devtop-$VERSION.dmg" type="application/octet-stream" $ATTRS/>
    </item>
XML
echo "Wrote dist/appcast-item.xml for $VERSION ($BUILD)"
