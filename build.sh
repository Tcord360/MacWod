#!/bin/bash
# Builds build/MacWod.app (universal: Apple silicon + Intel) and build/MacWod.zip
set -euo pipefail
cd "$(dirname "$0")"

APP=build/MacWod.app
SDK=$(xcrun --show-sdk-path --sdk macosx)
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

for arch in arm64 x86_64; do
  echo "==> Compiling $arch"
  xcrun swiftc -O -swift-version 5 \
    -target "$arch-apple-macos13.0" -sdk "$SDK" \
    Sources/*.swift -o "build/MacWod-$arch"
done
lipo -create build/MacWod-arm64 build/MacWod-x86_64 -output "$APP/Contents/MacOS/MacWod"
cp Resources/Info.plist "$APP/Contents/Info.plist"
BUILD="${BUILD_NUMBER:-0}"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 1.0.$BUILD" "$APP/Contents/Info.plist"
echo "==> Version 1.0.$BUILD (build $BUILD)"

echo "==> Icon"
xcrun swift Scripts/make_icon.swift build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

echo "==> Signing (ad-hoc)"
codesign --force --sign - "$APP"
codesign --verify --verbose "$APP"

(cd build && ditto -c -k --sequesterRsrc --keepParent MacWod.app MacWod.zip)
echo "==> Done: build/MacWod.zip"
