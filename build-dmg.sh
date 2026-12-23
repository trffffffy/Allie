#!/bin/bash
# Creates a compact, styled release DMG at build/Allie-<version>.dmg.
# Layout matches Resources/DMG/background.jpg (736x1024 -> 460x640 Finder window):
#   - Upper cream shelf (center y ~ 312): Allie.app icon on top, label centered inside shelf.
#   - Lower cream shelf (center y ~ 557): Applications folder on top, label centered inside shelf.
#
# Usage:
#   ./build-dmg.sh                     # Package existing build/Allie.app
#   ./build-dmg.sh --build             # Run ./build.sh first, then package
#   ./build-dmg.sh --shrink-wallpapers # Also compress bundled wallpapers inside the DMG copy
set -euo pipefail
cd "$(dirname "$0")"

DO_BUILD=0
SHRINK_WALLPAPERS=0
for arg in "$@"; do
    case "$arg" in
        --build) DO_BUILD=1 ;;
        --shrink-wallpapers) SHRINK_WALLPAPERS=1 ;;
        -h|--help)
            sed -n '2,10p' "$0"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 1
            ;;
    esac
done

if [ "$DO_BUILD" -eq 1 ]; then
    ./build.sh
fi

APP="build/Allie.app"
BG_SRC="Resources/DMG/background.jpg"
VERSION="$(cat VERSION 2>/dev/null || echo "1.0")"
VOL_NAME="Allie"
STAGE="build/.dmg-stage"
RW_DMG="build/.Allie-rw.dmg"
OUT_DMG="build/Allie-${VERSION}.dmg"

if [ ! -d "$APP" ]; then
    echo "Missing $APP. Run ./build-dmg.sh --build first." >&2
    exit 1
fi
if [ ! -f "$BG_SRC" ]; then
    echo "Missing $BG_SRC." >&2
    exit 1
fi

echo "==> Original app size: $(du -sh "$APP" | awk '{print $1}')"

# Prepare clean staging directory (never mutates build/Allie.app).
rm -rf "$STAGE" "$RW_DMG" "$OUT_DMG"
mkdir -p "$STAGE/.background"
ditto "$APP" "$STAGE/Allie.app"
ln -s /Applications "$STAGE/Applications"

# Scale background to exact Finder window size (keeps 736:1024 aspect ratio).
cp "$BG_SRC" "$STAGE/.background/background.jpg"
sips -z 640 460 "$STAGE/.background/background.jpg" >/dev/null

# Strip debug & non-global symbols safely (keeps exported DroppyKit/ObjC symbols intact).
echo "==> Stripping debug symbols..."
strip -S -x "$STAGE/Allie.app/Contents/MacOS/Allie" 2>/dev/null || true
if [ -f "$STAGE/Allie.app/Contents/Frameworks/DroppyKit.framework/DroppyKit" ]; then
    strip -S -x "$STAGE/Allie.app/Contents/Frameworks/DroppyKit.framework/DroppyKit" 2>/dev/null || true
fi
if [ -f "$STAGE/Allie.app/Contents/Resources/liballiemedia.dylib" ]; then
    strip -S -x "$STAGE/Allie.app/Contents/Resources/liballiemedia.dylib" 2>/dev/null || true
fi

# Optional: aggressively recompress bundled wallpapers inside the DMG copy only.
if [ "$SHRINK_WALLPAPERS" -eq 1 ] && [ -d "$STAGE/Allie.app/Contents/Resources/Wallpapers" ]; then
    echo "==> Shrinking bundled wallpapers..."
    find "$STAGE/Allie.app/Contents/Resources/Wallpapers" -type f \( -name "*.jpg" -o -name "*.jpeg" \) -print0 | \
        while IFS= read -r -d '' img; do
            sips -Z 2048 -s format jpeg -s formatOptions 68 "$img" --out "$img" >/dev/null 2>&1 || true
        done
fi

# Remove junk metadata and re-sign after stripping.
find "$STAGE/Allie.app" -name ".DS_Store" -delete
xattr -cr "$STAGE/Allie.app"

WANTED="Allie Development"
[ -f .signing-identity ] && WANTED="$(cat .signing-identity)"
IDENTITY=-
if security find-identity -p codesigning 2>/dev/null | grep -qF "\"$WANTED\""; then
    IDENTITY="$WANTED"
fi

if [ -d "$STAGE/Allie.app/Contents/Frameworks/DroppyKit.framework" ]; then
    codesign --force --sign "$IDENTITY" "$STAGE/Allie.app/Contents/Frameworks/DroppyKit.framework"
fi
if [ -f "$STAGE/Allie.app/Contents/Resources/liballiemedia.dylib" ]; then
    codesign --force --sign "$IDENTITY" "$STAGE/Allie.app/Contents/Resources/liballiemedia.dylib"
fi
codesign --force --sign "$IDENTITY" "$STAGE/Allie.app"
codesign --verify --deep --strict "$STAGE/Allie.app"

echo "==> Stripped app size: $(du -sh "$STAGE/Allie.app" | awk '{print $1}')"

# Calculate writable DMG size with a small safety buffer.
STAGE_KB="$(du -sk "$STAGE" | awk '{print $1}')"
DMG_MB="$(( (STAGE_KB / 1024) + 32 ))"

echo "==> Creating temporary read-write DMG (${DMG_MB} MB)..."
hdiutil create -srcfolder "$STAGE" -volname "$VOL_NAME" -fs HFS+ \
    -fsargs "-c c=64,a=16,e=16" -format UDRW -size "${DMG_MB}m" "$RW_DMG" >/dev/null

# Attach without opening automatically so AppleScript can lay it out cleanly.
MOUNT_POINT="/Volumes/${VOL_NAME}"
if [ -d "$MOUNT_POINT" ]; then
    hdiutil detach "$MOUNT_POINT" -force >/dev/null 2>&1 || true
fi
DEVICE="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG" | awk '/\/Volumes\// {print $1; exit}')"
sleep 1

echo "==> Styling Finder window..."
osascript <<APPLESCRIPT
tell application "Finder"
    tell disk "${VOL_NAME}"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        -- Window size 460x640 matches Resources/DMG/background.jpg aspect ratio (736x1024).
        set the bounds of container window to {240, 120, 700, 760}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 128
        set text size of viewOptions to 13
        set background picture of viewOptions to file ".background:background.jpg"
        -- Shelf 1 center y=312 -> icon at y=232 puts "Allie" centered on the upper cream shelf.
        set position of item "Allie.app" of container window to {230, 232}
        -- Shelf 2 center y=557 -> icon at y=477 puts "Applications" centered on the lower cream shelf.
        set position of item "Applications" of container window to {230, 477}
        close
        open
        update without registering applications
        delay 2
    end tell
end tell
APPLESCRIPT

sync
chmod -Rf go-w "$MOUNT_POINT" >/dev/null 2>&1 || true
hdiutil detach "$DEVICE" >/dev/null

# Final maximum-compression DMG (ULMO = LZMA, smallest native macOS DMG).
echo "==> Compressing final DMG with LZMA (ULMO)..."
hdiutil convert "$RW_DMG" -format ULMO -o "$OUT_DMG" >/dev/null
rm -rf "$STAGE" "$RW_DMG"

echo "==> Done: $OUT_DMG ($(du -sh "$OUT_DMG" | awk '{print $1}'))"
