#!/bin/sh
# Builds the website into dist/site-preview as the deploy does, then serves it like GitHub Pages: sh scripts/site-preview.sh [port]
set -e
cd "$(dirname "$0")/.."
P=dist/site-preview
rm -rf "$P" && mkdir -p "$P/images"
cp -R site/. "$P/" && cp docs/images/*.png Resources/icon-256.png "$P/images/"
sh scripts/site-release.sh "$P" >/dev/null 2>&1 || echo "site-release.sh failed; serving the pages as they are"
exec python3 scripts/site-serve.py "${1:-4019}" "$P"
