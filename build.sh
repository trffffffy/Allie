#!/bin/bash
# Builds a universal, Intel and Apple silicon, release app at build/Allie.app.
set -euo pipefail
cd "$(dirname "$0")"

APP=build/Allie.app
STAGING=build/.Allie.app-staging
ARCHIVE=build/Allie.zip
mkdir -p build

rm -rf "$STAGING"
mkdir -p "$STAGING/Contents/MacOS" "$STAGING/Contents/Resources" "$STAGING/Contents/Frameworks"
mkdir -p "$STAGING/Contents/Resources/FeatureIcons"
mkdir -p "$STAGING/Contents/Resources/SettingsIcons"
mkdir -p "$STAGING/Contents/Resources/Wallpapers"
mkdir -p "$STAGING/Contents/Resources/Onboarding"
mkdir -p "$STAGING/Contents/Resources/PinnedAssets"

# Stage resilient DroppyKit.framework so Allie and all .droplet bundles share one DroppyKit.
KIT_FW="/tmp/allie-ext-build/ai-receipt/.build/droplet/Frameworks/DroppyKit.framework"
# A cached framework directory can exist with a missing binary.
if ! lipo "$KIT_FW/DroppyKit" -verify_arch x86_64 arm64 2>/dev/null &&
   lipo "$APP/Contents/Frameworks/DroppyKit.framework/DroppyKit" -verify_arch x86_64 arm64 2>/dev/null; then
    KIT_FW="$APP/Contents/Frameworks/DroppyKit.framework"
fi
if ! lipo "$KIT_FW/DroppyKit" -verify_arch x86_64 arm64 2>/dev/null; then
    echo "Building resilient DroppyKit.framework..."
    (cd Extentiones/Extentiones-main/Extentiones-files/ai-receipt && \
        bash "$PWD/../../../Alliekit-main/Scripts/build-droplet.sh" --arch universal) || true
fi
lipo "$KIT_FW/DroppyKit" -verify_arch x86_64 arm64
cp -a "$KIT_FW" "$STAGING/Contents/Frameworks/"
mkdir -p "$STAGING/Contents/Frameworks/DroppyKit.framework/Versions/A/Resources"
ln -sfn Versions/Current/Resources "$STAGING/Contents/Frameworks/DroppyKit.framework/Resources"
cat > "$STAGING/Contents/Frameworks/DroppyKit.framework/Versions/A/Resources/Info.plist" <<FWPLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>com.allie.DroppyKit</string>
    <key>CFBundleName</key><string>DroppyKit</string>
    <key>CFBundleExecutable</key><string>DroppyKit</string>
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
    xcrun -sdk macosx swiftc \
        -target "$triple" \
        -F "$STAGING/Contents/Frameworks" \
        -framework DroppyKit \
        -Xlinker -alias -Xlinker _Allie_main -Xlinker _main \
        -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
        -o "$out_bin" \
        "$bin_dir/Allie.build"/*.o >&2 || return $?
    echo "$out_bin"
}

X86_BIN="$(build_arch x86_64 x86_64-apple-macosx15.0)"
ARM_BIN="$(build_arch arm64 arm64-apple-macosx15.0)"
lipo -create "$X86_BIN" "$ARM_BIN" -output "$STAGING/Contents/MacOS/Allie"
rm -f "$X86_BIN" "$ARM_BIN"
cp Resources/AppIcon.icns "$STAGING/Contents/Resources/AppIcon.icns"
cp Resources/MenuBarIcon/*.png "$STAGING/Contents/Resources/"
find Resources/FeatureIcons -maxdepth 1 -type f \( -name "*.png" -o -name "*.webp" -o -name "*.icns" \) -exec cp {} "$STAGING/Contents/Resources/FeatureIcons/" \;
find Resources/SettingsIcons -maxdepth 1 -type f \( -name "*.png" -o -name "*.webp" -o -name "*.icns" \) -exec cp {} "$STAGING/Contents/Resources/SettingsIcons/" \;
find Resources/BentoKit/Wallpapers -maxdepth 1 -type f \( -name "*.jpg" -o -name "*.png" \) -exec cp {} "$STAGING/Contents/Resources/Wallpapers/" \;
find Resources/Onboarding -maxdepth 1 -type f \( -name "*.mp4" -o -name "*.jpg" \) -exec cp {} "$STAGING/Contents/Resources/Onboarding/" \;
find Resources/PinnedAssets -maxdepth 1 -type f -name "*.svg" -exec cp {} "$STAGING/Contents/Resources/PinnedAssets/" \;
cp -a "Extentiones/Extentiones-main/Extentiones-files/devly/Devly.icon" "$STAGING/Contents/Resources/FeatureIcons/"
clang -dynamiclib -arch x86_64 -arch arm64 -mmacosx-version-min=15.0 -fobjc-arc -O2 \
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
    <key>NSAppleEventsUsageDescription</key><string>Allie lets an installed extension control the specific apps it needs to work with.</string>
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
if [ -d "$STAGING/Contents/Frameworks/DroppyKit.framework" ]; then
    codesign --force --sign "$IDENTITY" "$STAGING/Contents/Frameworks/DroppyKit.framework"
fi
codesign --force --sign "$IDENTITY" "$STAGING/Contents/Resources/liballiemedia.dylib"
codesign --force --sign "$IDENTITY" "$STAGING"
codesign --verify --deep --strict "$STAGING"

# Swap only after both builds and signing succeed, so a failed build leaves the previous app intact.
rm -rf "$APP"
mv "$STAGING" "$APP"
rm -f "$ARCHIVE" build/Shima-Intel.zip
ditto -c -k --keepParent "$APP" "$ARCHIVE"
echo "Built $APP (universal x86_64 + arm64, signed: $IDENTITY)"
