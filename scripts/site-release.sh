#!/bin/sh
# Puts the newest published release into the assembled website: its version, and Download buttons that fetch its disk
# image directly. Run by pages.yml on every deploy, which also happens when a release is published.
#   scripts/site-release.sh <assembled site folder>
# Without a release to read, the pages stay as they are: the buttons open the releases page.
set -eu
SITE="$1" REPO="${GITHUB_REPOSITORY:-islandboymv/devtop}"
LATEST="https://github.com/$REPO/releases/latest"
# The changelog page, listing only versions that are out. Without gh it lists every version written up.
TAGS="$(gh release list -R "$REPO" --limit 500 --json tagName,isDraft --jq '.[] | select(.isDraft | not) | .tagName | ltrimstr("v")' 2>/dev/null || true)"
# shellcheck disable=SC2086 # one argument per version
python3 "$(dirname "$0")/site-changelog.py" "$SITE" "$(dirname "$0")/../CHANGELOG.md" $TAGS
# Install guide, privacy, roadmap, the Chinese page and the licences, as pages; and the home page's bar and footer on every
# reading page.
python3 "$(dirname "$0")/site-docs.py" "$SITE" "$(dirname "$0")/.."
# Visits are counted with Cloudflare Web Analytics: no cookies, nothing that identifies a visitor. Every page, once.
BEACON='<script defer src="https://static.cloudflareinsights.com/beacon.min.js" data-cf-beacon='"'"'{"token": "c781bdaf339b4f31be61b3c1a6b6f306"}'"'"'></script>'
for f in "$SITE"/*.html "$SITE"/guides/*.html; do
  grep -q cloudflareinsights "$f" || { awk -v b="$BEACON" '/<\/body>/ && !d { print b; d = 1 } { print }' "$f" > "$f.new" && mv "$f.new" "$f"; }
done
# Each page names the exact version of every file it uses (site.css?v=1a2b3c4d). Caches between here and the visitor keep
# files for hours but ask for pages anew, so without this a new page could meet an old stylesheet.
python3 - "$SITE" <<'PY'
import hashlib, pathlib, re, sys
site = pathlib.Path(sys.argv[1])
def stamp(m):
    f = site / m[2]
    return f'{m[1]}{m[2]}?v={hashlib.sha256(f.read_bytes()).hexdigest()[:8]}"' if f.is_file() else m[0]
for page in [*site.glob("*.html"), *site.glob("guides/*.html")]:
    t = page.read_text()
    t = re.sub(r'((?:href|src|poster)=")([\w./-]+\.(?:css|js|png|jpg|webp|svg|mp4))"', stamp, t)
    # Share pictures too: apps such as Telegram and WhatsApp keep a picture by its address, so a new one needs a new address.
    page.write_text(re.sub(r'(content="https://devtop\.islandboy\.xyz/)(og[\w./-]*\.png)"', stamp, t))
PY
LINE="$(gh release view -R "$REPO" --json tagName,assets --jq '[.tagName, (.assets[] | select(.name | endswith(".dmg")) | .url)] | join(" ")' || true)"
TAG="${LINE%% *}" URL="${LINE#* }" VERSION="${LINE%% *}"; VERSION="${VERSION#v}"
case "$TAG $URL" in
  v[0-9]*" https://github.com/$REPO/releases/download/"*.dmg) ;;
  *) echo "::warning::No disk image found in the latest release; Download buttons open the releases page."; exit 0 ;;
esac
# Downloads of the app itself (disk images, update archives and the command-line tool; not update checks or checksums) across every release, said only when GitHub answers.
COUNT="$(gh api "repos/$REPO/releases" --paginate --jq '.[].assets[] | select(.name | test("\\.(dmg|zip|tar\\.gz)$")) | .download_count' 2>/dev/null | awk '{ n += $1 } END { print n + 0 }')"
FACTS="<span>Version $VERSION</span>"
# Shown from 1,000 on: a small count says less about the app than no count at all.
[ "${COUNT:-0}" -ge 1000 ] && FACTS="$FACTS<span>$(python3 -c "print(f'{$COUNT:,}')") downloads</span>"
for f in "$SITE"/*.html "$SITE"/guides/*.html; do
  sed -e "s|href=\"$LATEST\"|href=\"$URL\"|g" -e "s|<!--version-->|Version $VERSION. |g" -e "s|<!--facts-->|$FACTS|g" \
      -e "s|\"operatingSystem\"|\"softwareVersion\": \"$VERSION\", \"operatingSystem\"|" "$f" > "$f.new" && mv "$f.new" "$f"
done
echo "The site offers Devtop $VERSION: $URL"
