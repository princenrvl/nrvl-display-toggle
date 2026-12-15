#!/bin/zsh
# Packs build/NRVL Display Toggle.app into a drag-to-install disk image:
#   dist/NRVL-Display-Toggle-<version>.dmg
# Run ./scripts/build.sh first.
set -euo pipefail
cd "$(dirname "$0")/.."
NAME="NRVL Display Toggle"
APP="build/$NAME.app"
[[ -d "$APP" ]] || { echo "Run ./scripts/build.sh first" >&2; exit 1; }
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG="dist/NRVL-Display-Toggle-$VERSION.dmg"
STAGE=build/dmg
RW=build/rw.dmg

rm -rf "$STAGE" "$RW" "$DMG"
mkdir -p "$STAGE/.background" dist
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
swift scripts/art.swift dmg build/bg1x.png 1
swift scripts/art.swift dmg build/bg2x.png 2
tiffutil -cathidpicheck build/bg1x.png build/bg2x.png -out "$STAGE/.background/background.tiff" >/dev/null 2>&1

hdiutil create -quiet -volname "$NAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$RW"
MOUNT=$(hdiutil attach -readwrite -noverify -noautoopen "$RW" | awk -F'\t' '/\/Volumes\//{print $NF}')

# Lay out the window: app on the left, Applications on the right, the arrow artwork between them.
# Needs Finder automation permission once; without it the image still works, just unstyled.
osascript <<EOF || echo "warning: Finder layout skipped (allow Automation for Finder to style the window)" >&2
tell application "Finder"
  tell disk "$NAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 860, 520}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "$NAME.app" of container window to {165, 200}
    set position of item "Applications" of container window to {495, 200}
    update without registering applications
    delay 1
    close
  end tell
end tell
EOF

# Finder notes the build folder, and with it your user name, in the window layout. Blank it at the same length.
perl -0pi -e 's/\Q$ENV{USER}\E/"_" x length $ENV{USER}/ge' "$MOUNT/.DS_Store"

sync
hdiutil detach -quiet "$MOUNT"
hdiutil convert -quiet "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG"
rm -f "$RW"
hdiutil verify -quiet "$DMG"
shasum -a 256 "$DMG" | tee "$DMG.sha256"
echo "Built $DMG"
