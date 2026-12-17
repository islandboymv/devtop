#!/bin/sh
# The quick design loop: an incremental debug build (only changed files recompile), wrapped as "dist/Devtop Dev.app"
# so it behaves like the packaged app, then (re)opened on demo data. Seconds instead of a release build's minute.
#   scripts/demo.sh            build and open on the external display if there is one
#   SCREEN=0 scripts/demo.sh   open on the built-in display
set -e
cd "$(dirname "$0")/.."
swift build --product DevtopApp
BIN="$(swift build --show-bin-path)"
APP="dist/Devtop Dev.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources"
cp Resources/App.icns Resources/Assets.car "$APP/Contents/Resources/"
cp "$BIN/DevtopApp" "$APP/Contents/MacOS/Devtop"
scripts/stamp-sdk.sh "$APP/Contents/MacOS/Devtop" # without it macOS shows its pre-Liquid Glass compatibility look
[ -d "$APP/Contents/Frameworks/Sparkle.framework" ] || ditto "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Devtop" 2>/dev/null || true
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Devtop</string>
<key>CFBundleIdentifier</key><string>io.github.islandboymv.devtop</string>
<key>CFBundleIconFile</key><string>App</string>
<key>CFBundleIconName</key><string>Devtop</string>
<key>CFBundleName</key><string>Devtop</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$(cat VERSION)</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>Devtop</string><key>CFBundleURLSchemes</key><array><string>devtop</string></array></dict></array>
<key>NSHighResolutionCapable</key><true/>
<key>DevtopTestBuild</key><true/>
</dict></plist>
P
# The widget extension, signed inside out: the extension with its sandbox entitlements first, then the app.
swift build --product DevtopWidgets
X="$APP/Contents/PlugIns/DevtopWidgets.appex"
mkdir -p "$X/Contents/MacOS"
cp "$BIN/DevtopWidgets" "$X/Contents/MacOS/DevtopWidgets"
scripts/stamp-sdk.sh "$X/Contents/MacOS/DevtopWidgets"
cat > "$X/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>DevtopWidgets</string>
<key>CFBundleIdentifier</key><string>io.github.islandboymv.devtop.widgets</string>
<key>CFBundleName</key><string>DevtopWidgets</string>
<key>CFBundleDisplayName</key><string>Devtop</string>
<key>CFBundlePackageType</key><string>XPC!</string>
<key>CFBundleShortVersionString</key><string>$(cat VERSION)</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSExtension</key><dict><key>NSExtensionPointIdentifier</key><string>com.apple.widgetkit-extension</string></dict>
</dict></plist>
P
codesign --force --sign - --entitlements Resources/Widgets.entitlements "$X" 2>/dev/null
codesign --force --sign - "$APP" 2>/dev/null
pkill -f "Devtop Dev.app/Contents/MacOS/Devtop" 2>/dev/null || true
sleep 0.5
DEVTOP_DEMO=1 DEVTOP_TOUR=show DEVTOP_TOUR_SCREEN="${SCREEN:-1}" nohup "$APP/Contents/MacOS/Devtop" -ApplePersistenceIgnoreState YES >/dev/null 2>&1 &
echo "Opened $APP"
