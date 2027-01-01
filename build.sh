#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
APP="$PWD/dist/WisperPaste.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
xcrun swiftc -parse-as-library -swift-version 5 -O -target arm64-apple-macosx13.0 Sources/*.swift -o "$APP/Contents/MacOS/WisperPaste" -framework AppKit -framework SwiftUI -framework AVFoundation -framework Security -framework ServiceManagement -lsqlite3
cp Assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>WisperPaste</string>
<key>CFBundleIdentifier</key><string>local.WisperPaste</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleName</key><string>WisperPaste</string>
<key>CFBundleDisplayName</key><string>WisperPaste</string>
<key>CFBundleVersion</key><string>6</string>
<key>CFBundleShortVersionString</key><string>1.3.2</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSMicrophoneUsageDescription</key><string>WisperPaste streams your microphone to Gemini Live while you hold Fn to type your speech in real time.</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
printf 'Built: %s\n' "$APP"
