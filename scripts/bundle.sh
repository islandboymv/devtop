#!/bin/sh
# Builds dist/Devtop.app, ad-hoc signed for this Mac.
#   scripts/bundle.sh              this Mac's architecture
#   scripts/bundle.sh --universal  Apple silicon and Intel (for releases)
set -e
cd "$(dirname "$0")/.."
ARCH=""
[ "$1" = "--universal" ] && ARCH="--arch arm64 --arch x86_64"
VERSION="$(cat VERSION)"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
swift build -c release $ARCH --product DevtopApp
swift build -c release $ARCH --product devtop
BIN="$(swift build -c release $ARCH --show-bin-path)"
APP="dist/Devtop.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp Resources/App.icns "$APP/Contents/Resources/"
cp "$BIN/devtop" "$APP/Contents/Helpers/devtop"
cp "$BIN/DevtopApp" "$APP/Contents/MacOS/Devtop"
# Sparkle (software updates). Keeps its own signature from the Sparkle project.
ditto "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Devtop" 2>/dev/null || true
scripts/stamp-sdk.sh "$APP/Contents/MacOS/Devtop" "$APP/Contents/Helpers/devtop"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Devtop</string>
<key>CFBundleIdentifier</key><string>io.github.islandboymv.devtop</string>
<key>CFBundleIconFile</key><string>App</string>
<key>CFBundleName</key><string>Devtop</string>
<key>CFBundleDisplayName</key><string>Devtop</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
<key>NSHumanReadableCopyright</key><string>MIT licence · github.com/islandboymv/devtop</string>
<key>NSHighResolutionCapable</key><true/>
<key>SUFeedURL</key><string>https://islandboymv.github.io/devtop/appcast.xml</string>
<key>SUPublicEDKey</key><string>haJsNSr/l56kBkrz5VCmTShejQqOMWwOFLWryqmurZw=</string>
<key>SUEnableAutomaticChecks</key><true/>
<key>SUScheduledCheckInterval</key><integer>86400</integer>
</dict></plist>
P
codesign --force --sign - "$APP/Contents/Helpers/devtop"
codesign --force --sign - "$APP"
echo "Built $APP $VERSION ($BUILD)"
