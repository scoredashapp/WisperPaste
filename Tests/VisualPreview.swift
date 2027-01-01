import AppKit
import SwiftUI

/// Isolated native preview. No microphone, real history or Keychain key is used.
@main struct VisualPreview {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("WisperPaste-visual-preview/history.sqlite3")
        let history = HistoryStore(url: root)
        history.save(Dictation(id: "preview-1", created: Date(timeIntervalSince1970: 1798765200), source: "आज का काम पूरा करके मैं आपको अपडेट भेज दूँगा।", output: "Aaj ka kaam poora karke main aapko update bhej doonga.", language: "Roman Hinglish · Latin letters", application: "Notes", state: "Completed"))
        history.save(Dictation(id: "preview-2", created: Date(timeIntervalSince1970: 1798761600), source: "Let's make a little more room for the work that matters.", output: "Let's make a little more room for the work that matters.", language: "Original", application: "TextEdit", state: "Completed"))
        let voice = Voice(history: history, apiKey: "preview-placeholder-not-a-real-key", listenForHotkey: false)
        voice.sourceText = "मुझे कल की meeting के लिए कुछ notes तैयार करने हैं।"
        voice.transcript = voice.sourceText
        voice.status = "Preview · sample text only"
        let window = NSWindow(contentRect: NSRect(x: 100, y: 80, width: 1020, height: 820), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "WisperPaste Preview"
        window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
        window.contentView = NSHostingView(rootView: SettingsView(voice: voice))
        window.center(); window.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true)
        withExtendedLifetime((voice, window)) { app.run() }
    }
}
