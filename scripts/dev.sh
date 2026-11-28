#!/bin/sh
# Live loop: rebuilds the app when a source file changes and reopens it if the build succeeds.
cd "$(dirname "$0")/.."
APP="$PWD/dist/Devtop.app"
last=""
while :; do
  now=$(find Sources Package.swift -type f -exec stat -f '%m %N' {} + | sort | shasum)
  if [ "$now" != "$last" ]; then
    last=$now
    if scripts/bundle.sh > .build/dev.log 2>&1; then
      pkill -f "$APP/Contents/MacOS/Devtop" 2>/dev/null
      sleep 0.5
      open "$APP" && echo "$(date +%T) reopened"
    else
      echo "$(date +%T) build failed, keeping the running version (see .build/dev.log)"
    fi
  fi
  sleep 1
done
