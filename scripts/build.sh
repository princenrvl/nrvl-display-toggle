#!/bin/zsh
# Builds "build/NRVL Display Toggle.app" (universal: Apple silicon + Intel).
#   ./scripts/build.sh            build only
#   ./scripts/build.sh --install  build, copy to ~/Applications and launch
# Signing: set SIGN_IDENTITY="Developer ID Application: …" to sign for distribution; ad-hoc otherwise.
set -euo pipefail
cd "$(dirname "$0")/.."
NAME="NRVL Display Toggle"
APP="build/$NAME.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/AppIcon.iconset

swiftc -O -target arm64-apple-macos14 Sources/*.swift -o build/DisplayToggle-arm64 &
swiftc -O -target x86_64-apple-macos14 Sources/*.swift -o build/DisplayToggle-x86_64
wait $!
lipo -create build/DisplayToggle-arm64 build/DisplayToggle-x86_64 -output "$APP/Contents/MacOS/DisplayToggle"
"$APP/Contents/MacOS/DisplayToggle" --self-test
cp Resources/Info.plist "$APP/Contents/"

swift scripts/art.swift icon build/icon.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon.png --out build/AppIcon.iconset/icon_${s}x${s}.png >/dev/null
  sips -z $((s * 2)) $((s * 2)) build/icon.png --out build/AppIcon.iconset/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

codesign --force --options runtime --timestamp=none --sign "${SIGN_IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x DisplayToggle || true
  while pgrep -x DisplayToggle >/dev/null; do sleep 0.2; done # opening before it exits fails with -600
  rm -rf ~/Applications/"$NAME.app"
  cp -R "$APP" ~/Applications/
  open ~/Applications/"$NAME.app"
  echo "Installed to ~/Applications/$NAME.app"
fi
