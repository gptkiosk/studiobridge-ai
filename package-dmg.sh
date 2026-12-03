#!/bin/sh
# Packages "build/StudioBridge AI.app" into a compressed drag-to-Applications .dmg:
#   build/StudioBridge-AI-0.1.0.dmg
#
# Usage:
#   ./package-dmg.sh            # packages the existing build/ app (builds first if missing)
#   ./package-dmg.sh --rebuild  # runs ./build.sh first, then packages the .dmg
set -eu

here=$(cd "$(dirname "$0")" && pwd)
version=$(awk -F= '/^version=/{print $2; exit}' "$here/build.sh")
app="$here/build/StudioBridge AI.app"
dmg="$here/build/StudioBridge-AI-$version.dmg"
stage="$here/.build/dmg-stage"

if [ "${1:-}" = "--rebuild" ] || [ ! -d "$app" ]; then
  "$here/build.sh"
fi

rm -rf "$stage" "$dmg"
mkdir -p "$stage"
cp -R "$app" "$stage/StudioBridge AI.app"
ln -s /Applications "$stage/Applications"

hdiutil create \
  -volname "StudioBridge AI" \
  -srcfolder "$stage" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$dmg"

rm -rf "$stage"
hdiutil verify "$dmg" >/dev/null

echo "Packaged $dmg ($(du -h "$dmg" | awk '{print $1}'))"
shasum -a 256 "$dmg"
