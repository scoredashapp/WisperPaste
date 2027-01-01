# Validation — 2027-01-01

- A user-authorized temporary Gemini key successfully listed models (HTTP 200).
- Gemini Transcribe Live 1 and native-audio Live sessions accepted a WebSocket setup. Production live dictation uses Transcribe Live 1, not the conversational audio model.
- A synthetic spoken English fixture was streamed in 100 ms PCM chunks at its real playback pace. First interim transcript arrived at 0.69 seconds after audio streaming began; later words arrived continuously before end-of-audio. This is an observation from one connection, not a latency guarantee.
- Native Swift integration used the production LiveSession and LiveWriter, with a disposable NSTextView. It received 21 transcript updates, 20 before releasing the stream. Actual inserted text matched the writer's tracked text. Switching foreground app paused insertion and preserved the transcript as designed.
- Test exposed that the API ends this stream with generationComplete rather than turnComplete. Both are now recognized, avoiding a needless final timeout.
- Test API errors were empty. Proper names were imperfect in the English synthetic sample (Hemnth was not recognized exactly); transcription accuracy is not guaranteed.
- Keychain save/read round trip succeeded. Credentials are excluded from source, assets and test reports.
- Hindi synthetic speech also streamed successfully: first interim at 0.95 seconds, final transcript at 5.45 seconds; final Hindi text matched the spoken sentence.
- Physical Fn + actual microphone + insertion into every external app is not fully covered by the synthetic test. User microphone, input permissions and a real hold-to-talk check remain necessary after a changed local signature.

The test harness is provided under Tests for reproducibility. The API key and audio fixture are not committed.

## Version 1.2.0

- 21 local core checks passed. Coverage includes Unicode history upserts, database close/reopen, interrupted-session recovery, Hindi and app search, literal SQL-looking search, pagination without discarding old rows, user-only file permissions, direct mixed-language output, serialized/coalesced conversion, final-snapshot handling, cancellation, error preservation, HTTP response parsing, header-only API authentication, quota errors and truncated responses.
- Live Gemini text conversion with the user-authorized testing key succeeded for Roman Hinglish (1.55 s), English (0.81 s), and Hindi (2.97 s after refining the instructions). These are individual request observations, not latency guarantees. A Hindi smoke test initially returned transliterated English; the instructions and assertion were strengthened, and the repeated Hindi test returned a natural Hindi translation.
- The actual app was copied to `/Applications/WisperPaste.app`, signature-verified, registered with LaunchServices, and opened successfully as a regular Mac app. New icon, website link, History tab and all 19 output choices were observed in the native UI.
- API Show/Hide was exercised with an unsaved, harmless placeholder, leaving the saved Keychain key intact. Restart restores the saved key.
- Launch at login was enabled and disabled through the installed app's actual UI; macOS service status changed to enabled and then off successfully. It was left off. A reboot/login was not performed.
- A drag-and-drop DMG is built with an Applications link; image checksum and the mounted bundle are checked. Package contains app and installation text, not credentials or dictation history.
- Real microphone + physical Fn + every third-party editor is not fully automated. The installed copy currently needs Microphone/Accessibility grants; a move or changed local ad hoc signature can require re-granting permissions. App is not Apple notarized.
- Conversion modes make extra Gemini requests during speech and can exhaust free quotas. Original/mixed modes use the existing Live-only path. The UI explains this before selecting a converted language.

## Version 1.3.0

- All 21 existing core checks passed after the UI source split and test-preview injection.
- Native isolated preview reviewed in both light and dark: Dictate, filled History detail and Settings. Synthetic Hindi and Roman Hinglish text remained readable; history entry selection/search, API Show/Hide and navigation were exercised.
- Preview uses a temporary sample history database, a dummy key and no global hotkey listeners; it does not capture microphone audio or use real history/credentials.
- Production recording/conversion code and history/login services are retained. Only the listening overlay's presentation changes; actual microphone and per-app input still require macOS user grants.
- Reference comparison is based on Remskill's published pages, not a competitive speed/accuracy test. Detailed distinctions are recorded in COMPARISON.md.
- A separate 1.3.0 DMG/release is produced. The existing 1.2.0 GitHub release is preserved.

## Version 1.3.1

- Replaced unverified Unicode-event insertion and direct AX cursor repositioning with serialized native paste and keyboard suffix selection. Normal sessions refuse insertion into WisperPaste itself, noneditable focus and secure fields. App/field changes pause insertion; completion waits for pending paste and clipboard restore.
- YouTube search was exercised with Hindi text. An intermediate contenteditable test exposed virtual AX offsets and nonbreaking spaces; direct AX selection was removed and comparison now normalizes NBSP without changing output text.
- Native disposable target validated all seven append/correction/shortening/Hindi/emoji updates while preserving existing prefix text. Named-pasteboard tests cover all stored flavors and preserving a newer copy. WebKit contenteditable fixture checks DOM input events. Full live-microphone retesting in the user's actual WhatsApp/YouTube editors still depends on their macOS grants and foreground focus; do not treat fixture coverage as an all-app compatibility guarantee.
- All 33 core checks passed. The final WebKit contenteditable test accepted all seven updates, including shortening, correction, Hindi and emoji; DOM input events were recorded.
- Fixed 16-point menu-bar waveform, simple theme-independent nonactivating live preview and labeled language pickers on both Dictate/Settings. Existing releases are preserved.

## Version 1.3.2

- Installed 1.3.1 reported Microphone and Accessibility as allowed. The exact user editor was not specified; its particular failure has not been reproduced with a real Fn/microphone session.
- Reproduced a concrete failure mode in the native fixture by dropping injected Cmd+V: 1.3.1 left the target unchanged and paused on its first update. Native Paste menu dispatch now handles that case without sending Cmd+V. The standard unmodified Command+V menu shortcut identifies Paste across UI languages; unavailable menu actions retain the keyboard route. A timed-out menu action is not resent because it may still execute.
- Requested browser accessibility when no editable AX field is exposed, and allowed up to 1.2 seconds for the tree to appear. Missing Accessibility now has an explicit writer diagnostic. Synthetic editor keys use a private event source. Clipboard preservation and secure-field protection remain in place.
- Correction tests exposed an ordering issue between queued Shift+Left and immediate AX menu dispatch. Added a short selection delivery interval before Paste. Menu items are cached for each dictation, avoiding repeated menu scans. Temporary AX focus changes during suffix selection are handled like the existing keyboard path, while app changes and user input still pause insertion.
- All 33 core checks passed. Native blocked-shortcut fixture and WebKit input/contenteditable fixtures each accepted all seven append/correction/shortening/Hindi/emoji snapshots, preserving existing prefix text. WebKit recorded seven DOM input events per fixture. Its in-process production-writer mode (`--self-test`, compiled with `-D TESTING`, all Sources and WebKit) avoids external-harness activation races. Several external WebKit attempts paused on foreground/focus changes; they are not counted as successful compatibility checks.
- Build/package produces version 1.3.2, bundle build 6. Actual microphone/Fn behavior in the user's intended external editor remains a manual check; fixture coverage does not guarantee every third-party editor.
- DMG checksum and installed bundle signature verified. Installed executable matches the packaged build by SHA-256. Updated `/Applications/WisperPaste.app` reopened and displayed v1.3.2. Existing saved key/language/login setting loaded. A rollback archive of 1.3.1 is at `/tmp/WisperPaste-1.3.1-before-paste-fix.zip`.
- The changed ad hoc signature reset the installed app's effective Microphone and Accessibility grants. Settings now shows Enable Microphone and Enable Accessibility. No privacy grants were changed automatically; the app is left on Settings for the user to approve them before testing Fn in their target editor.
