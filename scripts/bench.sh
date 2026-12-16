#!/bin/sh
# Times every screen, project tab, Settings page and the ⌘K palette in an optimised build, and what each costs while open.
#   scripts/bench.sh               sample data
#   scripts/bench.sh --real        your saved projects, from a copy: nothing of yours is started, stopped or written
#   DEVTOP_BENCH_PROJECT=<name>    which project's page to open; DEVTOP_BENCH_SECONDS=10 how long each screen stays open
# Keep the Mac otherwise quiet while it runs (about five minutes).
set -e
cd "$(dirname "$0")/.."
OUT="$PWD/dist/bench"; rm -rf "$OUT"; mkdir -p "$OUT"
swift build -c release --product DevtopApp --scratch-path .build-bench -Xswiftc -DBENCH > "$OUT/build.txt" 2>&1 || { grep error: "$OUT/build.txt"; exit 1; }
BIN="$(swift build -c release --scratch-path .build-bench --show-bin-path)/DevtopApp"
scripts/stamp-sdk.sh "$BIN"
if [ "$1" = "--real" ]; then
  DATA="$(mktemp -d)"; trap 'rm -rf "$DATA"' EXIT
  # Without sleep and wake, so the copy never acts on your projects.
  python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); [x.pop("sleepAfter",None) for x in s if isinstance(x,dict)]; json.dump(s,open(sys.argv[2],"w"))' \
    "$HOME/Library/Application Support/Devtop/stacks.json" "$DATA/stacks.json"
  DEVTOP_BENCH="$OUT/out.txt" DEVTOP_CHECK=1 DEVTOP_HISTORY="$DATA/history.sqlite" "$BIN" -welcomed YES -ApplePersistenceIgnoreState YES > "$OUT/log.txt" 2>&1 || true
else
  DEVTOP_BENCH="$OUT/out.txt" DEVTOP_DEMO=1 "$BIN" -ApplePersistenceIgnoreState YES > "$OUT/log.txt" 2>&1 || true
fi
cat "$OUT/out.txt"
