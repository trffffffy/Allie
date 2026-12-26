#!/bin/bash
# Builds Allie release app at build/Allie.app for x86_64 (Intel), arm64 (Apple Silicon),
# or universal (default: x86_64 + arm64).
#
# Usage:
#   ./build.sh                  # Universal (x86_64 + arm64)
#   ./build.sh --arch x86_64    # Intel only
#   ./build.sh --arch arm64     # Apple Silicon only
set -euo pipefail
cd "$(dirname "$0")"

ARCH_MODE="universal"
while [ $# -gt 0 ]; do
    case "$1" in
        --arch)
            ARCH_MODE="${2:-}"
            shift 2
            ;;
        --arch=*)
            ARCH_MODE="${1#--arch=}"
            shift
            ;;
        -h|--help)
            sed -n '2,9p' "$0"
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

case "$ARCH_MODE" in
    x86_64|intel)
        ARCH_MODE="x86_64"
        ARCHS=("x86_64")
        ARCH_LABEL="Intel"
        ARCHIVE="build/Allie-Intel.zip"
        ;;
    arm64|silicon|apple-silicon)
        ARCH_MODE="arm64"
        ARCHS=("arm64")
        ARCH_LABEL="AppleSilicon"
        ARCHIVE="build/Allie-AppleSilicon.zip"
        ;;
    universal)
        ARCH_MODE="universal"
        ARCHS=("x86_64" "arm64")
        ARCH_LABEL="universal x86_64 + arm64"
        ARCHIVE="build/Allie.zip"
        ;;
    *)
        echo "Unsupported --arch value: $ARCH_MODE (use x86_64, arm64, or universal)" >&2
        exit 1
        ;;
esac

APP=build/Allie.app
STAGING=build/.Allie.app-staging
mkdir -p build

rm -rf "$STAGING"
mkdir -p "$STAGING/Contents/MacOS" "$STAGING/Contents/Resources" "$STAGING/Contents/Frameworks"
mkdir -p "$STAGING/Contents/Resources/FeatureIcons"
mkdir -p "$STAGING/Contents/Resources/SettingsIcons"
mkdir -p "$STAGING/Contents/Resources/Wallpapers"
mkdir -p "$STAGING/Contents/Resources/Onboarding"
mkdir -p "$STAGING/Contents/Resources/PinnedAssets"

# Build the shared SDK framework for the requested architecture(s).
bash scripts/build-sdk-framework.sh --arch "$ARCH_MODE"
KIT_FW="build/SDK/AllieKit.framework"
cp -a "$KIT_FW" "$STAGING/Contents/Frameworks/"
mkdir -p "$STAGING/Contents/Frameworks/AllieKit.framework/Versions/A/Resources"
ln -sfn Versions/Current/Resources "$STAGING/Contents/Frameworks/AllieKit.framework/Resources"
cat > "$STAGING/Contents/Frameworks/AllieKit.framework/Versions/A/Resources/Info.plist" <<FWPLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>com.allie.AllieKit</string>
    <key>CFBundleName</key><string>AllieKit</string>
    <key>CFBundleExecutable</key><string>AllieKit</string>
    <key>CFBundlePackageType</key><string>FMWK</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
</dict>
</plist>
FWPLIST

build_arch() {
    local arch="$1" triple="$2" scratch="build/.swift-$1"
    swift build -c release --product Allie --triple "$triple" --scratch-path "$scratch" \
        -Xswiftc -enable-library-evolution >&2 || return $?
    local bin_dir
    bin_dir="$(swift build -c release --show-bin-path --triple "$triple" --scratch-path "$scratch")"
    local out_bin="build/Allie-$arch"
    local link_list="$bin_dir/Allie.product/Objects.LinkFileList"
    local objs=()
    if [ -f "$link_list" ]; then
        # Use SwiftPM's exact LinkFileList (excluding AllieKit.build, which is linked via -framework AllieKit)
        # so renamed/deleted source files never leave stale .o files in the final link.
        while IFS= read -r obj; do
            case "$obj" in
                */AllieKit.build/*|"") ;;
                *) objs+=("$obj") ;;
            esac
        done < "$link_list"
    else
        while IFS= read -r obj; do objs+=("$obj"); done < <(find "$bin_dir/Allie.build" -type f -name '*.o' | sort)
        if [ -d "$bin_dir/AllieKit.build" ]; then
            while IFS= read -r obj; do objs+=("$obj"); done < <(find "$bin_dir/AllieKit.build" -type f -name '*.o' | sort)
        fi
    fi
    xcrun -sdk macosx swiftc \
        -target "$triple" \
        -F "$STAGING/Contents/Frameworks" \
        -framework AllieKit \
        -Xlinker -alias -Xlinker _Allie_main -Xlinker _main \
        -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
        -o "$out_bin" \
        "${objs[@]}" >&2 || return $?
    echo "$out_bin"
}

BINS=()
CLANG_ARCH_FLAGS=()
for arch in "${ARCHS[@]}"; do
    BINS+=("$(build_arch "$arch" "$arch-apple-macosx15.0")")
    CLANG_ARCH_FLAGS+=(-arch "$arch")
done
lipo -create "${BINS[@]}" -output "$STAGING/Contents/MacOS/Allie"
rm -f "${BINS[@]}"
cp Resources/AppIcon.icns "$STAGING/Contents/Resources/AppIcon.icns"
mkdir -p "$STAGING/Contents/Resources/Sounds"
cp Resources/Sounds/*.caf "$STAGING/Contents/Resources/Sounds/" 2>/dev/null || true
cp Resources/MenuBarIcon/*.png "$STAGING/Contents/Resources/"
find Resources/FeatureIcons -maxdepth 1 -type f \( -name "*.png" -o -name "*.webp" -o -name "*.icns" \) -exec cp {} "$STAGING/Contents/Resources/FeatureIcons/" \;
find Resources/SettingsIcons -maxdepth 1 -type f \( -name "*.png" -o -name "*.webp" -o -name "*.icns" \) -exec cp {} "$STAGING/Contents/Resources/SettingsIcons/" \;
find Resources/BentoKit/Wallpapers -maxdepth 1 -type f \( -name "*.jpg" -o -name "*.png" \) -exec cp {} "$STAGING/Contents/Resources/Wallpapers/" \;
find Resources/Onboarding -maxdepth 1 -type f \( -name "*.mp4" -o -name "*.jpg" \) -exec cp {} "$STAGING/Contents/Resources/Onboarding/" \;
find Resources/PinnedAssets -maxdepth 1 -type f -name "*.svg" -exec cp {} "$STAGING/Contents/Resources/PinnedAssets/" \;
# Optional local artwork; the public build does not require the community store.
if [ -d "Extentiones/Extentiones-main/Extentiones-files/devly/Devly.icon" ]; then
    cp -a "Extentiones/Extentiones-main/Extentiones-files/devly/Devly.icon" "$STAGING/Contents/Resources/FeatureIcons/"
fi
clang -dynamiclib "${CLANG_ARCH_FLAGS[@]}" -mmacosx-version-min=15.0 -fobjc-arc -O2 \
    -framework Foundation Helper/AllieMedia.m \
    -o "$STAGING/Contents/Resources/liballiemedia.dylib"

VERSION="$(cat VERSION)"
cat > "$STAGING/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>com.allie.app</string>
    <key>CFBundleName</key><string>Allie</string>
    <key>CFBundleDisplayName</key><string>Allie</string>
    <key>CFBundleExecutable</key><string>Allie</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key><string>com.allie.droplet</string>
            <key>CFBundleURLSchemes</key>
            <array><string>droppy</string></array>
        </dict>
    </array>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>NSAppleEventsUsageDescription</key><string>Allie lets Echo and installed extensions control Apple Music, Spotify, and the specific apps they need to work with.</string>
    <key>NSAppleMusicUsageDescription</key><string>Allie uses Apple Music to read the currently playing track and fetch synchronized lyrics for Echo and Stage.</string>
    <key>NSAudioCaptureUsageDescription</key><string>Allie captures playback audio to render the live music waveform equalizer.</string>
    <key>NSCameraUsageDescription</key><string>An installed extension can use the camera only for the feature you choose.</string>
    <key>LSUIElement</key><true/>
    <key>NSCalendarsFullAccessUsageDescription</key><string>Allie shows your next event in the notch a few minutes before it starts.</string>
    <key>NSCalendarsUsageDescription</key><string>Allie shows your next event in the notch a few minutes before it starts.</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSLocationUsageDescription</key><string>Allie shows the weather where you are on the Weather page.</string>
    <key>NSLocationWhenInUseUsageDescription</key><string>Allie shows the weather where you are on the Weather page.</string>
    <key>NSMicrophoneUsageDescription</key><string>Allie uses the microphone to record voice memos that stay on this Mac.</string>
    <key>NSContactsUsageDescription</key><string>An installed extension can access your contacts only for a feature that needs them.</string>
    <key>NSRemindersFullAccessUsageDescription</key><string>Allie shows today's reminders on the Reminders page, and lets you tick them off and add new ones.</string>
    <key>NSRemindersUsageDescription</key><string>Allie shows today's reminders on the Reminders page, and lets you tick them off and add new ones.</string>
    <key>NSSpeechRecognitionUsageDescription</key><string>An installed extension can transcribe speech on your Mac only while you use its voice feature.</string>
</dict>
</plist>
PLIST

# Sign with a local development certificate when one is configured; otherwise use ad hoc signing.
WANTED="Allie Development"
[ -f .signing-identity ] && WANTED="$(cat .signing-identity)"
IDENTITY=-
if security find-identity -p codesigning 2>/dev/null | grep -qF "\"$WANTED\""; then
    IDENTITY="$WANTED"
fi
xattr -cr "$STAGING"
if [ -d "$STAGING/Contents/Frameworks/AllieKit.framework" ]; then
    codesign --force --sign "$IDENTITY" "$STAGING/Contents/Frameworks/AllieKit.framework"
fi
codesign --force --sign "$IDENTITY" "$STAGING/Contents/Resources/liballiemedia.dylib"
codesign --force --sign "$IDENTITY" "$STAGING"
codesign --verify --deep --strict "$STAGING"

# Swap only after the build and signing succeed, so a failed build leaves the previous app intact.
rm -rf "$APP"
mv "$STAGING" "$APP"
rm -f "$ARCHIVE" build/Shima-Intel.zip
ditto -c -k --keepParent "$APP" "$ARCHIVE"
echo "Built $APP ($ARCH_LABEL, signed: $IDENTITY)"
