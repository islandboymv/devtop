#!/bin/sh
# SwiftPM records the deployment target (14.0) as the SDK version in the binary, so macOS 26+ runs the app
# in its compatibility look without Liquid Glass. This records the real SDK version and re-signs.
# usage: scripts/stamp-sdk.sh <binary>...
set -e
SDK="$(xcrun --show-sdk-version)"
for B in "$@"; do
  if otool -l "$B" | grep -A4 LC_BUILD_VERSION | grep -q "sdk $SDK"; then continue; fi
  xcrun vtool -set-build-version macos 14.0 "$SDK" -replace -output "$B.stamped" "$B" 2>/dev/null
  mv "$B.stamped" "$B"
  # Inside an app bundle that has no Info.plist yet this can fail on newer macOS; bundle.sh signs the whole app after.
  codesign --force --sign - "$B" 2>/dev/null || true
done
