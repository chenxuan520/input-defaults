#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
APP="build/Input Defaults.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
xcrun swift scripts/GenerateIcon.swift build/AppIcon.iconset
iconutil --convert icns build/AppIcon.iconset --output "$APP/Contents/Resources/AppIcon.icns"
xcrun swift scripts/GenerateMenuIcon.swift "$APP/Contents/Resources"
xcrun swiftc -swift-version 5 -target arm64-apple-macos13.0 -O -framework AppKit -framework Carbon -framework SwiftUI \
  Sources/*.swift -o "$APP/Contents/MacOS/Input Defaults"
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "$PWD/$APP"
