#!/bin/sh
# Puts the newest published release into the assembled website: its version, and Download buttons that fetch its disk
# image directly. Run by pages.yml on every deploy, which also happens when a release is published.
#   scripts/site-release.sh <assembled site folder>
# Without a release to read, the pages stay as they are: the buttons open the releases page.
set -eu
SITE="$1" REPO="${GITHUB_REPOSITORY:-islandboymv/devtop}"
LATEST="https://github.com/$REPO/releases/latest"
LINE="$(gh release view -R "$REPO" --json tagName,assets --jq '[.tagName, (.assets[] | select(.name | endswith(".dmg")) | .url)] | join(" ")' || true)"
TAG="${LINE%% *}" URL="${LINE#* }" VERSION="${LINE%% *}"; VERSION="${VERSION#v}"
case "$TAG $URL" in
  v[0-9]*" https://github.com/$REPO/releases/download/"*.dmg) ;;
  *) echo "::warning::No disk image found in the latest release; Download buttons open the releases page."; exit 0 ;;
esac
for f in "$SITE"/*.html; do
  sed -e "s|href=\"$LATEST\"|href=\"$URL\"|g" -e "s|<!--version-->|Version $VERSION. |g" \
      -e "s|\"operatingSystem\"|\"softwareVersion\": \"$VERSION\", \"operatingSystem\"|" "$f" > "$f.new" && mv "$f.new" "$f"
done
echo "The site offers Devtop $VERSION: $URL"
