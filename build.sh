#!/bin/bash
# Build a universal (Apple Silicon + Intel) app and zip it into dist/.
set -euo pipefail
cd "$(dirname "$0")"

APP="dist/Claude Switchboard.app"
rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
for arch in arm64 x86_64; do
    swiftc -O -target "$arch-apple-macos13.0" main.swift -o "dist/claude-switchboard-$arch"
done
lipo -create dist/claude-switchboard-arm64 dist/claude-switchboard-x86_64 -output "$APP/Contents/MacOS/claude-switchboard"
rm dist/claude-switchboard-arm64 dist/claude-switchboard-x86_64
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
ditto -c -k --keepParent "$APP" dist/ClaudeSwitchboard.zip
# A second copy of the app would show up next to the installed one.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$PWD/$APP" 2>/dev/null || true
rm -rf "$APP"
echo "Built dist/ClaudeSwitchboard.zip"
