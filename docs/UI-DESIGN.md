# WisperPaste 1.3.0 visual update

Reference reviewed: https://whisper.remskill.com/ in both light and dark appearance. Observed elements: warm neutral backgrounds, soft outside and inside shadows, rounded controls, coral primary actions, bold simple headings and segmented navigation.

Native implementation:

- `Theme.swift`: reusable palettes, light/dark preference, raised/inset surfaces, button style, Fn keycap and listening overlay.
- `Views.swift`: Dictate, History and Settings. Readable foregrounds remain distinct from soft decorative surfaces. SF Symbols replace decorative bitmap assets.
- Native text selection, editable model IDs, secure key field and Show/Hide, output language menu, searchable history, local copy buttons, login switch, permission actions and website link remain available.
- Appearance is saved locally. Key visibility automatically hides when switching pages or leaving the app.
- Voice recording overlay uses the same surfaces and coral waveform.

The app's name, icon, original product copy and implementation are retained or authored here. Remskill's brand marks and website illustrations are not bundled.

Visual review uses `Tests/VisualPreview.swift`: synthetic Hindi/English examples in a temporary history database and a placeholder key, with microphone hotkey listeners disabled. It does not access the user's Keychain or real dictation history. The normal production initializer keeps the existing hotkey behavior.
