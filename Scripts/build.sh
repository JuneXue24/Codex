#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${IDEABOX_BUILD_DIR:-$PWD/build}"
mkdir -p "$OUT/ModuleCache"
APP="$OUT/IdeaBox.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
for arch in arm64 x86_64; do
    xcrun swiftc -swift-version 5 -O -application-extension -parse-as-library -target "$arch-apple-macos14.0" -module-cache-path "$OUT/ModuleCache/$arch" Share/Controller.swift -Xlinker -e -Xlinker _NSExtensionMain -o "$OUT/IdeaBoxShare-$arch"
    xcrun clang -target "$arch-apple-macos14.0" -O2 -c Sources/Bridge.c -o "$OUT/bridge-$arch.o"
    xcrun swiftc -swift-version 5 -whole-module-optimization -O -parse-as-library \
      -module-cache-path "$OUT/ModuleCache/$arch" -target "$arch-apple-macos14.0" \
      -import-objc-header Sources/Bridge.h Sources/*.swift "$OUT/bridge-$arch.o" \
      -lcmark-gfm -larchive -o "$OUT/IdeaBox-$arch"
done
xcrun lipo -create "$OUT/IdeaBox-arm64" "$OUT/IdeaBox-x86_64" -output "$APP/Contents/MacOS/IdeaBox"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/IdeaBox.icns "$APP/Contents/Resources/IdeaBox.icns"
EXT="$APP/Contents/PlugIns/IdeaBoxShare.appex"
mkdir -p "$EXT/Contents/MacOS"
xcrun lipo -create "$OUT/IdeaBoxShare-arm64" "$OUT/IdeaBoxShare-x86_64" -output "$EXT/Contents/MacOS/IdeaBoxShare"
cp Share/Info.plist "$EXT/Contents/Info.plist"
codesign --force --sign - --entitlements Share/Share.entitlements --timestamp=none "$EXT"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --deep --strict "$APP"
echo "$APP"

