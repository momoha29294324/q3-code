#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

echo "Compiling Q3 Code..."
swiftc -O -swift-version 5 -parse-as-library Sources/*.swift -o Q3Code

APP="$HOME/Applications/Q3 Code.app"
# Quitter proprement d'abord (arrêt de Pi et de la VM si l'appli l'a allumée), pkill seulement en dernier recours
osascript -e 'tell application "Q3 Code" to quit' >/dev/null 2>&1 || true
for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -f "Q3 Code.app/Contents/MacOS/Q3Code" >/dev/null || break; sleep 0.3; done
pkill -f "Q3 Code.app/Contents/MacOS/Q3Code" 2>/dev/null || true
sleep 0.3

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
cp Q3Code "$APP/Contents/MacOS/Q3Code"
cp icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp icon/q3-mark.png "$APP/Contents/Resources/q3-mark.png"

codesign -s - --force --deep "$APP"
rm -f Q3Code
echo "Installed $APP"
open "$APP"
