#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
APP="build/artifacts.noindex/InputFlow.app"
BUILD_CONFIGURATION=${BUILD_CONFIGURATION:-release}
case "$BUILD_CONFIGURATION" in
  release) SWIFT_FLAGS=(-O) ;;
  debug) SWIFT_FLAGS=(-Onone -g -D INPUTFLOW_DEBUG) ;;
  *) echo "BUILD_CONFIGURATION must be release or debug" >&2; exit 1 ;;
esac
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
xcrun swift scripts/GenerateIcon.swift build/AppIcon.iconset
iconutil --convert icns build/AppIcon.iconset --output "$APP/Contents/Resources/AppIcon.icns"
xcrun swift scripts/GenerateMenuIcon.swift "$APP/Contents/Resources"
xcrun swiftc -swift-version 5 -target arm64-apple-macos13.0 "${SWIFT_FLAGS[@]}" -framework AppKit -framework Carbon -framework SwiftUI -framework AVFoundation \
  Sources/*.swift -o "$APP/Contents/MacOS/InputFlow"
cp Info.plist "$APP/Contents/Info.plist"
plutil -replace InputFlowBuildFlavor -string "$BUILD_CONFIGURATION" "$APP/Contents/Info.plist"
if [[ "$BUILD_CONFIGURATION" == debug ]]; then
  plutil -replace CFBundleDisplayName -string 'InputFlow Debug' "$APP/Contents/Info.plist"
fi
if [[ -z "${SIGNING_IDENTITY:-}" ]]; then
  if security find-certificate -c "InputFlow Local" >/dev/null 2>&1; then
    SIGNING_IDENTITY="InputFlow Local"
  else
    SIGNING_IDENTITY="-"
    echo "Warning: ad-hoc signing changes the permission identity on rebuild; set SIGNING_IDENTITY for stable upgrades." >&2
  fi
fi
codesign --force --sign "$SIGNING_IDENTITY" --timestamp=none "$APP"
echo "$PWD/$APP"
