#!/bin/sh
# Full end-to-end run against the real window, with a stand-in Docker engine and a throwaway history file.
cd "$(dirname "$0")/.."
# Not under .build-debug: Devtop takes nothing in a hidden folder for a project.
OUT="$PWD/dist/e2e"; SOCK=/tmp/amp-fake-docker.sock
rm -rf "$OUT"; mkdir -p "$OUT"
swift build --scratch-path .build-debug > "$OUT/build.txt" 2>&1 || { grep error: "$OUT/build.txt"; exit 1; }
scripts/stamp-sdk.sh "$(swift build --scratch-path .build-debug --show-bin-path)/DevtopApp"
python3 scripts/fake-docker.py $SOCK & F=$!
python3 scripts/fake-ollama.py 8198 & O=$!
# Its own port list, so the conflict checks don't depend on this Mac's PORTS.md.
printf '# Ports\n\n| Port | Project | Service |\n|---|---|---|\n| 8195 | `orchard` | web |\n' > "$OUT/PORTS.md"
DEVTOP_E2E="$OUT" DEVTOP_HISTORY="$OUT/h.sqlite" DEVTOP_DOCKER=$SOCK "$(swift build --scratch-path .build-debug --show-bin-path)/DevtopApp" -portsRegistry "$OUT/PORTS.md" > "$OUT/out.txt" 2>&1
echo "exit $?" >> "$OUT/out.txt"
kill $F $O; rm -f $SOCK
grep -E "FAIL|INFO|RESULT|exit" "$OUT/out.txt"
