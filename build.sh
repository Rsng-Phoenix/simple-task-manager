#!/bin/bash
# Builds "Simple Task Manager.app" into ./build. Add --install to copy it to /Applications.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Simple Task Manager.app"
ICON="build/AppIcon.icns"

if [ ! -f "$ICON" ]; then
    mkdir -p build/AppIcon.iconset
    swift tools/MakeIcon.swift build/icon-1024.png
    for px in 16 32 128 256 512; do
        sips -z $px $px build/icon-1024.png --out "build/AppIcon.iconset/icon_${px}x${px}.png" >/dev/null
        sips -z $((px * 2)) $((px * 2)) build/icon-1024.png \
            --out "build/AppIcon.iconset/icon_${px}x${px}@2x.png" >/dev/null
    done
    iconutil -c icns build/AppIcon.iconset -o "$ICON"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
    -framework IOKit -framework AppKit -framework SwiftUI \
    Sources/*.swift -o "$APP/Contents/MacOS/SimpleTaskManager"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/labels.json "$APP/Contents/Resources/labels.json"
# Your own rules (optional, git-ignored) are checked before the shared ones.
if [ -f Resources/labels.local.json ]; then
    cp Resources/labels.local.json "$APP/Contents/Resources/labels.local.json"
fi
cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"
echo "Built: $APP"

if [ "${1:-}" = "--install" ]; then
    rm -rf "/Applications/Simple Task Manager.app"
    cp -R "$APP" /Applications/
    echo "Installed: /Applications/Simple Task Manager.app"
fi
