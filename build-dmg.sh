#!/bin/bash
# Creates a compact, styled release DMG at build/Allie-<version>.dmg using create-dmg.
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

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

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

if ! command -v create-dmg >/dev/null 2>&1; then
    echo "create-dmg not found. Install it with: brew install create-dmg" >&2
    exit 1
fi

if [ "$DO_BUILD" -eq 1 ]; then
    ./build.sh
fi

APP="build/Allie.app"
BG_SRC="Resources/DMG/background.jpg"
VOL_ICON="Resources/AppIcon.icns"
VERSION="$(cat VERSION 2>/dev/null || echo "1.0")"
VOL_NAME="Allie"
STAGE="build/.dmg-stage"
BG_PNG="build/dmg-background.png"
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

# Detach any previously mounted Allie volume so create-dmg can mount cleanly.
if [ -d "/Volumes/${VOL_NAME}" ]; then
    echo "==> Detaching existing /Volumes/${VOL_NAME}..."
    hdiutil detach "/Volumes/${VOL_NAME}" -force >/dev/null 2>&1 || true
    sleep 1
fi

# Prepare clean staging directory (never mutates build/Allie.app).
rm -rf "$STAGE" "$BG_PNG" "$OUT_DMG" build/rw.*.dmg
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Allie.app"

# Render background PNG at exact 460x640 Finder window size (keeps 736:1024 aspect ratio).
sips -z 640 460 -s format png "$BG_SRC" --out "$BG_PNG" >/dev/null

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

# Build the DMG with create-dmg.
echo "==> Building $OUT_DMG with create-dmg..."
EXTRA_ARGS=()
if [ -f "$VOL_ICON" ]; then
    EXTRA_ARGS+=(--volicon "$VOL_ICON")
fi

create-dmg \
    --volname "$VOL_NAME" \
    "${EXTRA_ARGS[@]}" \
    --background "$BG_PNG" \
    --window-pos 240 120 \
    --window-size 460 640 \
    --icon-size 128 \
    --text-size 13 \
    --icon "Allie.app" 230 232 \
    --app-drop-link 230 477 \
    --hide-extension "Allie.app" \
    --no-internet-enable \
    --format ULMO \
    --hdiutil-retries 5 \
    "$OUT_DMG" \
    "$STAGE"

rm -rf "$STAGE" "$BG_PNG"

echo "==> Done: $OUT_DMG ($(du -sh "$OUT_DMG" | awk '{print $1}'))"
