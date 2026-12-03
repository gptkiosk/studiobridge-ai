#!/bin/sh
# Builds "StudioBridge AI.app" into build/.
#
# The app is ad-hoc signed, not signed with a Developer ID and not notarized. On the Mac that
# built it, it opens normally. Copied to another Mac, the first launch needs right-click > Open.
#
#   ./build.sh                 # universal (Intel + Apple silicon), macOS 11 or later
#   NATIVE_ONLY=1 ./build.sh   # only this Mac's architecture (faster)
set -eu

here=$(cd "$(dirname "$0")" && pwd)
app="$here/build/StudioBridge AI.app"
bundle_id=${STUDIOBRIDGE_BUNDLE_ID:-com.bamcio.studiobridge}
version=0.1.0

# The compiler is called directly instead of through "swift build": the build system in recent
# Xcode versions refuses deployment targets below macOS 12 (or silently raises them), while the
# compiler itself still targets macOS 11. "swift build" and "swift test" remain fine for development.
min_os=11.0
work="$here/.build/app"
rm -rf "$work"

compile() {  # $1 = architecture
  out="$work/$1"
  mkdir -p "$out"
  target="$1-apple-macos$min_os"
  xcrun swiftc -O -wmo -swift-version 5 -target "$target" -parse-as-library \
    -module-name StudioBridgeCore -emit-module -emit-module-path "$out/StudioBridgeCore.swiftmodule" \
    -emit-object -o "$out/StudioBridgeCore.o" "$here"/Sources/StudioBridgeCore/*.swift
  xcrun swiftc -O -wmo -swift-version 5 -target "$target" -I "$out" \
    -module-name StudioBridgeAI "$here"/Sources/StudioBridgeAI/*.swift "$out/StudioBridgeCore.o" \
    -o "$out/StudioBridgeAI"
}

binary="$work/StudioBridgeAI"
if [ "${NATIVE_ONLY:-0}" = 1 ]; then
  arch=$(uname -m)
  compile "$arch"
  cp "$work/$arch/StudioBridgeAI" "$binary"
else
  compile x86_64
  compile arm64
  lipo -create "$work/x86_64/StudioBridgeAI" "$work/arm64/StudioBridgeAI" -output "$binary"
fi

rm -rf "$here/build"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/StudioBridgeAI"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>StudioBridge AI</string>
  <key>CFBundleDisplayName</key><string>StudioBridge AI</string>
  <key>CFBundleExecutable</key><string>StudioBridgeAI</string>
  <key>CFBundleIdentifier</key><string>$bundle_id</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>$min_os</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
  <key>NSMicrophoneUsageDescription</key><string>StudioBridge AI shows input levels for the microphones on your mixer.</string>
</dict>
</plist>
PLIST
plutil -lint "$app/Contents/Info.plist" >/dev/null

codesign --force --sign - "$app"

echo "Built $app"
echo "Architectures: $(lipo -archs "$app/Contents/MacOS/StudioBridgeAI"), minimum macOS $min_os"
