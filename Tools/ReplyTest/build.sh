#!/bin/zsh
# Builds build/Allie Reply Test.app (see main.swift).
set -e
cd "$(dirname "$0")/../.."
APP="build/Allie Reply Test.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
swiftc -O Tools/ReplyTest/main.swift -o "$APP/Contents/MacOS/AllieReplyTest"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>AllieReplyTest</string>
    <key>CFBundleIdentifier</key><string>com.allie.app.replytest</string>
    <key>CFBundleName</key><string>Allie Reply Test</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
# Signed like Allie (see ../../build.sh).
WANTED="Allie Development"
[ -f .signing-identity ] && WANTED="$(cat .signing-identity)"
IDENTITY=-
if security find-identity -p codesigning 2>/dev/null | grep -qF "\"$WANTED\""; then IDENTITY="$WANTED"; fi
codesign --force --sign "$IDENTITY" "$APP"
echo "Built $APP"
