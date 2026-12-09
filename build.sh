#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

echo "Compiling Q3 Code..."
swiftc -O -swift-version 5 -parse-as-library Sources/*.swift -o Q3Code

APP="$HOME/Applications/Q3 Code.app"
pkill -f "Q3 Code.app/Contents/MacOS/Q3Code" 2>/dev/null || true
sleep 0.3

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
cp Q3Code "$APP/Contents/MacOS/Q3Code"
cp icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp icon/q3-mark.png "$APP/Contents/Resources/q3-mark.png"
cp icon/qwen.png "$APP/Contents/Resources/qwen.png"

codesign -s - --force --deep "$APP"
rm -f Q3Code
echo "Installed $APP"
open "$APP"
