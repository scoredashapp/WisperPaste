# WisperPaste

<img src="Assets/WisperPaste-logo.png" width="128" alt="WisperPaste icon">

**Made by Hemnth**

Native Apple Silicon Mac menu bar app. Hold **Fn**, speak, and watch your words appear in the focused text field while you are still talking. Release Fn to stop the microphone and finish the last words.

## Setup

1. Run `./build.sh`, then open `dist/WisperPaste.app`. Put the app in its final location before granting permissions.
2. Enter your Gemini API key from [Google AI Studio](https://aistudio.google.com/apikey), and save. Keys use macOS Keychain.
3. Use model **gemini-transcribe-live-1**. Your API project must have access and available quota. Free usage depends on Google's current model quotas; the app cannot guarantee free or unlimited usage.
4. Grant **Microphone** and **Accessibility** to WisperPaste in System Settings → Privacy & Security. If Fn is not detected, enable **Input Monitoring**, then reopen the app.
5. Set System Settings → Keyboard → **Press 🌐 key to → Do Nothing**, to avoid triggering emoji/dictation.
6. Focus an editable field, hold Fn, and speak. Avoid moving the cursor or typing during a hold. Release Fn when finished.

Close the settings window to leave WisperPaste in the menu bar. Reopen settings or quit using its menu bar icon.

## Live behavior

Audio streams continuously as 16 kHz mono PCM over a Gemini Live WebSocket, including audio buffered briefly during connection setup. The app inserts interim words while speech is in progress and corrects that session's text as the transcript changes. Original Hindi, English and mixed speech are detected automatically. Live mode does not translate or rewrite speech.

This is network transcription: first words and corrections have network/model latency, rather than zero delay. The app connects only for a hold, stops the microphone on release, and waits briefly for a final response. A hold is limited to 2 minutes.

Accessibility text insertion is used where supported. Unicode keyboard events are the compatibility fallback. Secure fields, some terminals, custom editors, or apps that reject simulated input may need manual copying from **Last dictation**. Automated coverage does not imply every third-party application is compatible.

Typing, clicking, switching app/field or a detected cursor move pauses automatic insertion. The transcript stays in the app for manual copying. Previously inserted words remain when recording is cancelled. Do not edit text during live dictation; caret changes from apps themselves may also pause insertion. The clipboard changes only when **Copy** is clicked.

## Privacy

- Microphone is captured while Fn is held and sent directly to Google over TLS. No recordings are saved to disk.
- Google's API data handling terms apply, including free-tier processing policies.
- The key is stored in Keychain. Preferences hold the model ID; transcript is retained only in memory until quit or a new dictation.
- No analytics, application backend, bundled API credentials, or notifications.

## Build

macOS 13+, Apple Silicon and Xcode Command Line Tools. No third-party app dependencies.

```sh
./build.sh
open dist/WisperPaste.app
```

The build is ad hoc signed for local use. Rebuilding may require re-enabling macOS permissions. Public distribution requires Developer ID signing and notarization. `Assets/AppIcon.icns` is bundled as the application icon.

## Testing

See [validation notes](docs/VALIDATION.md). `Tests/LiveIntegration.swift` is a native integration harness for the actual LiveSession and LiveWriter classes. It opens a disposable text window, streams a test PCM file in real time, and records update counts and actual inserted text. It requires a test API key file, a mono 16 kHz signed 16-bit little-endian PCM file, and an output JSON path. Do not use a real document as the target.

```sh
xcrun swiftc -swift-version 5 -D TESTING -parse-as-library Sources/*.swift Tests/LiveIntegration.swift \
  -o /tmp/WisperPasteTest -framework AppKit -framework SwiftUI -framework AVFoundation -framework Security
/tmp/WisperPasteTest /path/to/private-key-file /path/to/speech.pcm /tmp/result.json
```

For realistic foreground-window behavior, package the test executable in a local `.app` with its own Info.plist and launch via `open --args KEY_FILE PCM_FILE RESULT_JSON`. Stay in the test window until completion. A command line executable may not receive keyboard input as a normal foreground app. The harness does not record your microphone or test a physical Fn key.
