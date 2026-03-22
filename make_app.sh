#!/usr/bin/env bash
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

APP_NAME="RadioRecorder"
BUILD_DIR=".build/release"

echo "==> Building $APP_NAME..."
swift build -c release

EXEC="$BUILD_DIR/$APP_NAME"
if [ ! -f "$EXEC" ]; then
    echo "ERROR: executable not found at $EXEC"
    exit 1
fi

APP_BUNDLE="$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

echo "==> Creating .app bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS" "$RESOURCES"

cp "$EXEC" "$MACOS/$APP_NAME"

if [ -f "$SCRIPT_DIR/AppIcon.icns" ]; then
    cp "$SCRIPT_DIR/AppIcon.icns" "$RESOURCES/AppIcon.icns"
fi

cat > "$CONTENTS/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>RadioRecorder</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.RadioRecorder</string>
    <key>CFBundleName</key>
    <string>RadioRecorder</string>
    <key>CFBundleDisplayName</key>
    <string>Radio Recorder</string>
    <key>CFBundleVersion</key>
    <string>1.0</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>NSHumanReadableCopyright</key>
    <string>Radio Recorder</string>
</dict>
</plist>
PLIST

cat > "$CONTENTS/PkgInfo" << 'PKGINFO'
APPL????
PKGINFO

echo "==> Done: $APP_BUNDLE"
echo "    Run: open $APP_BUNDLE"
