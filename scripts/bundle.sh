#!/bin/sh
# Builds dist/Devtop.app, ad-hoc signed for this Mac.
#   scripts/bundle.sh              this Mac's architecture
#   scripts/bundle.sh --universal  Apple silicon and Intel (for releases)
# With SIGN_IDENTITY set to a "Developer ID Application: …" certificate in the keychain, the app is signed
# with it instead, with the hardened runtime, ready for scripts/notarize.sh.
set -e
cd "$(dirname "$0")/.."
ARCH=""
[ "$1" = "--universal" ] && ARCH="--arch arm64 --arch x86_64"
VERSION="$(cat VERSION)"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
swift build -c release $ARCH --product DevtopApp
swift build -c release $ARCH --product devtop
swift build -c release $ARCH --product DevtopWidgets
swift build -c release $ARCH --product devtopd
swift build -c release $ARCH --product devtop-helper
BIN="$(swift build -c release $ARCH --show-bin-path)"
APP="dist/Devtop.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp Resources/App.icns Resources/Assets.car "$APP/Contents/Resources/"
cp LICENSE THIRD_PARTY_NOTICES.md Resources/Credits.html "$APP/Contents/Resources/"
cp "$BIN/devtop" "$APP/Contents/Helpers/devtop"
# Local domains: devtopd (a LaunchAgent, runs as the user) and the small root helper the app installs when asked.
cp "$BIN/devtopd" "$BIN/devtop-helper" "$APP/Contents/Helpers/"
cp "$BIN/DevtopApp" "$APP/Contents/MacOS/Devtop"
# Sparkle (software updates). Keeps its own signature from the Sparkle project.
ditto "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Devtop" 2>/dev/null || true
# The widget extension (Devtop, Servers, Projects): sandboxed, reading only the summary the app writes for it.
X="$APP/Contents/PlugIns/DevtopWidgets.appex"
mkdir -p "$X/Contents/MacOS"
cp "$BIN/DevtopWidgets" "$X/Contents/MacOS/DevtopWidgets"
cat > "$X/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>DevtopWidgets</string>
<key>CFBundleIdentifier</key><string>io.github.islandboymv.devtop.widgets</string>
<key>CFBundleName</key><string>DevtopWidgets</string>
<key>CFBundleDisplayName</key><string>Devtop</string>
<key>CFBundlePackageType</key><string>XPC!</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSExtension</key><dict><key>NSExtensionPointIdentifier</key><string>com.apple.widgetkit-extension</string></dict>
</dict></plist>
P
scripts/stamp-sdk.sh "$APP/Contents/MacOS/Devtop" "$APP/Contents/Helpers/devtop" "$APP/Contents/Helpers/devtopd" "$APP/Contents/Helpers/devtop-helper" "$X/Contents/MacOS/DevtopWidgets"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Devtop</string>
<key>CFBundleIdentifier</key><string>io.github.islandboymv.devtop</string>
<key>CFBundleIconFile</key><string>App</string>
<key>CFBundleIconName</key><string>Devtop</string>
<key>CFBundleName</key><string>Devtop</string>
<key>CFBundleDisplayName</key><string>Devtop</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>Devtop</string><key>CFBundleURLSchemes</key><array><string>devtop</string></array></dict></array>
<key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
<key>NSHumanReadableCopyright</key><string>© 2026 Mifzaal Abdul Bari (islandboymv) · MIT licence</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoadsInWebContent</key><true/></dict>
<key>SUFeedURL</key><string>https://devtop.islandboy.xyz/appcast.xml</string>
<key>SUPublicEDKey</key><string>haJsNSr/l56kBkrz5VCmTShejQqOMWwOFLWryqmurZw=</string>
<key>SUEnableAutomaticChecks</key><true/>
<key>SUScheduledCheckInterval</key><integer>86400</integer>
</dict></plist>
P
ID="${SIGN_IDENTITY:--}"
if [ "$ID" = "-" ]; then
  for h in devtop devtopd devtop-helper; do codesign --force --sign - --identifier "io.github.islandboymv.$h" "$APP/Contents/Helpers/$h"; done
  codesign --force --sign - --entitlements Resources/Widgets.entitlements "$X"
  codesign --force --sign - "$APP"
else
  # Sparkle's helpers are signed inside out with the same identity, as Sparkle's documentation describes.
  SP="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
  SIGN="codesign --force --timestamp --options runtime --sign"
  $SIGN "$ID" "$SP/XPCServices/Installer.xpc"
  $SIGN "$ID" --preserve-metadata=entitlements "$SP/XPCServices/Downloader.xpc"
  $SIGN "$ID" "$SP/Autoupdate"
  $SIGN "$ID" "$SP/Updater.app"
  $SIGN "$ID" "$APP/Contents/Frameworks/Sparkle.framework"
  for h in devtop devtopd devtop-helper; do $SIGN "$ID" --identifier "io.github.islandboymv.$h" "$APP/Contents/Helpers/$h"; done
  $SIGN "$ID" --entitlements Resources/Widgets.entitlements "$X"
  $SIGN "$ID" "$APP"
  codesign --verify --deep --strict "$APP"
fi
echo "Built $APP $VERSION ($BUILD)"
