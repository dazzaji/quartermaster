#!/bin/sh
# Builds "Quartermaster.app" into the folder given (default: ./build). Needs only Apple's command line tools.
set -e
cd "$(dirname "$0")"; OUT="${1:-../build}"; mkdir -p "$OUT"; APP="$OUT/Quartermaster.app"
ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" Info.plist)
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"; cp icon.icns "$APP/Contents/Resources/icon.icns"
swiftc -O -swift-version 5 -o "$APP/Contents/MacOS/Quartermaster.new" *.swift
mv -f "$APP/Contents/MacOS/Quartermaster.new" "$APP/Contents/MacOS/Quartermaster"
# Signed for this Mac only, with a fixed identity so macOS keeps the alert permission after a rebuild.
codesign --force --sign - -r="designated => identifier \"$ID\"" "$APP" 2>/dev/null
echo "Built $APP"
