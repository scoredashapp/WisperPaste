# WisperPaste

<img src="Assets/WisperPaste-logo.png" width="128" alt="WisperPaste icon">

**Made by Hemnth · [Hemnity](http://hemnity.in/)**

Native Apple Silicon macOS app. Hold **Fn**, speak, and watch your words appear in the focused text field. Release Fn to stop the microphone and finish the last words.

## Install

[Download the Mac installer from GitHub Releases](https://github.com/scoredashapp/WisperPaste/releases/latest).

Open `dist/WisperPaste-1.3.2-arm64.dmg`, quit an older copy, and drag **WisperPaste.app → Applications**. Eject the installer, then open the copy in Applications, Spotlight or Launchpad. It has a normal app icon and Dock presence, plus a menu bar control. Closing its window leaves dictation running; clicking the Dock icon reopens settings.

Enter your Gemini API key and save. The key uses macOS Keychain; **Show / Hide** controls only its visibility in the settings field.

Grant **Microphone** and **Accessibility** in System Settings → Privacy & Security. If Fn is not detected, enable **Input Monitoring** and reopen WisperPaste. Set Keyboard → **Press 🌐 key to → Do Nothing** to avoid opening the emoji picker. Moving the app or rebuilding its ad hoc signature can require removing an old permission entry and granting permission to the Applications copy again.

This Apple Silicon build requires macOS 13+. It is locally ad hoc signed, not notarized for public distribution. Developer ID signing and Apple notarization are needed for the usual verified publisher experience on other Macs.

## Interface

The native interface uses warm grey surfaces, soft raised/inset cards and coral accents inspired by the reference at https://whisper.remskill.com/. Dictate, History and Settings have separate pages. A top-right moon/sun control switches light and dark appearance; that preference survives restart. The small menu-bar symbol is fixed and independent of app theme. A simple nonactivating bottom panel shows live source/output text without taking the target field’s focus. The existing WisperPaste app icon and branding are retained.

Connection, startup and Mac permissions are under Settings. Output language is a labeled native picker on both Dictate and Settings. Dictation, conversion, history storage, Keychain and login behavior remain the same. [Feature comparison with Remskill](docs/COMPARISON.md).

## Dictation history

Every nonempty dictation saves automatically, including partial text as it arrives. **History** shows date, application, output language, original speech, converted output and completion state. Search the text or app name, select an entry, and copy its original or output text. Older entries remain in the database and can be loaded in batches.

Storage: `~/Library/Application Support/WisperPaste/history.sqlite3`. History survives quitting, restarting and reinstalling the app. Interrupted recordings recover with an interrupted label. Data is local text, not audio; it is not uploaded to GitHub. Existing dictations made before this history feature cannot be recovered from the old app's memory after it quits.

## Launch at login

Open the copy in Applications, then toggle **Launch WisperPaste at login** under Startup. It uses macOS ServiceManagement (`SMAppService.mainApp`). If macOS asks for approval, use General → Login Items. Turning the toggle off unregisters the login item. The UI reflects the actual service status and reports registration errors. Enabling it is optional; installing does not turn it on automatically.

## Output languages

- **Original / Hindi + English mixed:** direct live recognition; Hindi uses Devanagari and spoken English uses English.
- **Hindi:** natural Hindi meaning in Devanagari.
- **Roman Hinglish:** Hindi in Latin letters, retaining English words.
- **English, Marathi, Bengali, Gujarati, Tamil, Telugu, Kannada, Malayalam, Punjabi, Urdu, Spanish, French, German, Arabic and Japanese:** language conversion using Gemini text generation.

Recognition uses **gemini-transcribe-live-1** with automatic spoken-language detection. Language hints in the Live API are not output translation. Converted modes therefore coalesce interim text and make separate, serialized Gemini text requests, at most one new request about every 2 seconds during speech. Model/network time adds to that interval. Final conversion may finish after release. Direct modes keep the existing live path.

Default conversion model: **gemini-flash-lite-latest**. Both model IDs are editable. Your API project needs access and available quota. Converted modes use additional requests/tokens and can reach free-tier limits; free/unlimited use is not guaranteed. On conversion failure, original speech remains visible and saved; the app does not silently substitute a different output language. Model translation/transcription can make mistakes.

## Typing behavior

A hold is limited to 2 minutes. Audio is buffered briefly while the WebSocket connects, then streams as 16 kHz mono PCM. Text is inserted using the target app’s native Paste menu action when available, with Cmd+V as a fallback, normal editor selection keys, focus checks and clipboard restoration. The standard Paste shortcut identifies the menu action across interface languages. Chromium/Electron accessibility is requested when the focused web field is initially unavailable. Browser nonbreaking spaces are normalized only for verification. Some terminals, secure fields and custom editors may need manual copy from History.

If live preview updates but a box stays empty, check the insertion notice: the target may reject simulated shortcuts, expose no editable field, or have changed focus. Version 1.3.2 adds native menu paste for editors that drop injected Cmd+V. After installing an updated local build, check Accessibility again; if macOS no longer recognizes the app, remove its old entry and add the Applications copy. Focus the intended text box before holding Fn.

Typing, clicking, changing app or field, or a detected cursor move pauses automatic insertion. The transcript continues to be saved for copying. Words already inserted remain when a session is stopped. Avoid editing text during a hold or while final language conversion is finishing.

## Privacy

Audio streams directly to Google over TLS while Fn is held. No recordings are saved. In converted modes, dictated text is also sent to Google's text generation API. Google's API data handling terms apply. History text is stored locally with user-only database permissions; key storage remains in Keychain. No analytics, separate application backend or notifications.

## Build, test and package

Requires Xcode Command Line Tools. No third-party app dependencies; SQLite and ServiceManagement are macOS frameworks/libraries.

```sh
./build.sh       # dist/WisperPaste.app
./test.sh        # local core tests with temporary databases and mocked HTTP
./package.sh     # rebuild and produce the drag-and-drop DMG
```

[Validation](docs/VALIDATION.md) records what has and has not been checked. Native streaming integration is in `Tests/LiveIntegration.swift`; live translation API checks are in `Tests/LanguageAPI.swift`. API tests require a private key file and must be run deliberately; no credential is bundled.

Compile either integration test with `-D TESTING -parse-as-library Sources/*.swift` and the selected test file, linking AppKit, SwiftUI, AVFoundation, Security, ServiceManagement and `-lsqlite3`. Run the streaming harness in a disposable text window; it takes KEY_FILE, PCM_FILE and RESULT_JSON paths. The language test takes KEY_FILE and optionally a language identifier. Never commit the key file or real dictation history.
