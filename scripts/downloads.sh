#!/bin/sh
# How many times each release was downloaded, from GitHub's own counts, and the last 14 days of repo traffic.
# The website, `brew install` and in-app updates all download from GitHub, so all of them are counted.
# Counts are downloads, not people: a second download or an update counts again.
#
#   sh scripts/downloads.sh [owner/repo]
#
# Needs the GitHub CLI (gh), signed in. Traffic is shown only to people who can push to the repo.
set -eu
REPO="${1:-islandboymv/devtop}"

gh api "repos/$REPO/releases" --paginate -q '.[] | [.tag_name,
    ([.assets[] | select(.name | endswith(".dmg")) | .download_count] | add // 0),
    ([.assets[] | select(.name | endswith(".zip")) | .download_count] | add // 0),
    ([.assets[] | select(.name | endswith(".tar.gz")) | .download_count] | add // 0)] | @tsv' |
awk -F '\t' '
    BEGIN { printf "%-10s %8s %6s %6s %7s\n", "Release", "Disk img", "Zip", "CLI", "Total" }
    { t = $2 + $3 + $4; d += $2; z += $3; c += $4
      printf "%-10s %8d %6d %6d %7d\n", $1, $2, $3, $4, t }
    END { printf "%-10s %8d %6d %6d %7d\n", "All", d, z, c, d + z + c }'

echo
gh api "repos/$REPO/traffic/views" -q '"Repo views, last 14 days: \(.count) (\(.uniques) people)"' 2>/dev/null || true
gh api "repos/$REPO/traffic/clones" -q '"Clones, last 14 days: \(.count) (\(.uniques) unique)"' 2>/dev/null || true
