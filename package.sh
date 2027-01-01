#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/WisperPaste-package.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
ditto dist/WisperPaste.app "$STAGE/WisperPaste.app"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/Install WisperPaste.txt" <<'TEXT'
WisperPaste · Made by Hemnth · http://hemnity.in/

1. Quit an older WisperPaste if it is running.
2. Drag WisperPaste.app onto Applications.
3. Eject this disk image and open WisperPaste from Applications or Spotlight.
4. Allow Microphone, Accessibility and, if needed, Input Monitoring in System Settings → Privacy & Security. If an old entry is not recognized after an update, remove that entry and add the copy in Applications.
5. Enter your Gemini API key in WisperPaste and save. Choose your typing language.
6. To start automatically, enable Launch WisperPaste at login. Approve it under General → Login Items if macOS asks.

History is stored in ~/Library/Application Support/WisperPaste/history.sqlite3 and survives reinstalling the app. API key storage uses macOS Keychain. Your audio is streamed to Google; no recordings are saved.

This build is for Apple Silicon and macOS 13+. It is locally ad hoc signed, not Apple notarized. If macOS blocks opening, review the app under Privacy & Security before deciding whether to open it. Developer ID signing/notarization is needed for standard public distribution.
TEXT
hdiutil create -volname WisperPaste -srcfolder "$STAGE" -format UDZO -ov dist/WisperPaste-1.3.0-arm64.dmg
hdiutil verify dist/WisperPaste-1.3.0-arm64.dmg
