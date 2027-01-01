import AppKit
import SwiftUI
import AVFoundation
import Security

struct Vault {
    static let service = "local.WisperPaste.gemini"
    static func read() -> String {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "api", kSecReturnData as String: true]
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
    static func save(_ key: String) throws {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "api"]
        let data = Data(key.utf8)
        let status = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = q; add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { throw VoiceError.message("Could not save key in Keychain.") }; return
        }
        guard status == errSecSuccess else { throw VoiceError.message("Keychain access failed (\(status)).") }
    }
}
enum VoiceError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let s) = self { return s }; return nil }
}

@MainActor final class Voice: NSObject, ObservableObject {
    @Published var key = Vault.read()
    @Published var model = UserDefaults.standard.string(forKey: "model") ?? "gemini-transcribe-live-1"
    @Published var language = UserDefaults.standard.string(forKey: "language") ?? "Hindi + English (keep original script)"
    @Published var status = "Add your Gemini API key to get started"
    @Published var transcript = ""
    @Published var recording = false
    @Published var busy = false
    @Published var accessibility = AXIsProcessTrusted()
    @Published var microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    var live: LiveSession?
    var writer: LiveWriter?
    var interactionMonitor: Any?
    var target: NSRunningApplication?
    var held = false
    var globalMonitor: Any?
    var localMonitor: Any?
    var safetyTimer: Timer?
    var permissionTimer: Timer?
    var started: Date?
    var overlay: NSPanel?
    var changed: (() -> Void)?

    override init() {
        super.init()
        if !model.contains("live") { model = "gemini-transcribe-live-1" }
        status = key.isEmpty ? "Add your Gemini API key to get started" : "Ready · hold Fn to speak"
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated { self?.flags(event) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated { self?.flags(event) }; return event
        }
        interactionMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == 0x5750 { return }
            MainActor.assumeIsolated {
                if self?.recording == true || self?.busy == true { self?.writer?.pause("Keyboard or mouse used") }
            }
        }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.accessibility = AXIsProcessTrusted()
                self?.microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        }
    }
    func save() {
        do {
            let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { throw VoiceError.message("Enter an API key first.") }
            try Vault.save(clean); key = clean
            model = model.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "models/", with: "")
            UserDefaults.standard.set(model, forKey: "model"); UserDefaults.standard.set(language, forKey: "language")
            status = "Saved · hold Fn to speak"
        } catch { status = error.localizedDescription }
    }
    func requestMic() {
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            Task { @MainActor in self.microphone = granted; self.status = granted ? "Microphone enabled" : "Enable Microphone in System Settings" }
        }
    }
    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        accessibility = AXIsProcessTrustedWithOptions(options)
    }
    func settings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
    }
    func flags(_ event: NSEvent) {
        let down = event.modifierFlags.contains(.function)
        guard down != held else { return }; held = down
        if down { begin() } else if recording { finish() }
    }
    func begin() {
        guard !busy, !recording else { return }
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { status = "Save your Gemini API key first"; return }
        guard microphone else { status = "Enable Microphone first"; return }
        guard AXIsProcessTrusted() else { status = "Enable Accessibility for live typing"; return }
        guard model.contains("transcribe"), model.contains("live") else { status = "Use gemini-transcribe-live-1 for live typing"; return }
        transcript = ""; writer = LiveWriter()
        let stream = LiveSession(); live = stream
        stream.onReady = { [weak self] in
            guard let self else { return }
            self.status = self.recording ? "Live · speak while holding Fn" : "Finishing live text…"
            self.showOverlay(self.recording ? "Live · listening" : "Finishing…")
        }
        stream.onText = { [weak self] text in
            guard let self else { return }
            self.transcript = text; self.writer?.update(text)
            if let writer = self.writer, writer.stopped { self.status = writer.reason }
        }
        stream.onDone = { [weak self] error in
            guard let self else { return }
            self.recording = false; self.busy = false; self.cleanup(); self.hideOverlay(); self.changed?()
            self.status = error.map { "Live API: " + $0 } ?? (self.writer?.stopped == true ? self.writer!.reason : "Done · hold Fn for more")
        }
        do {
            recording = true; status = "Connecting live audio…"; showOverlay("Connecting…"); changed?()
            try stream.start(key: key, model: model)
            safetyTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.finish() } }
        } catch { stream.cancel(); recording = false; cleanup(); hideOverlay(); changed?(); status = error.localizedDescription }
    }
    func cancel() {
        live?.cancel(); recording = false; busy = false; cleanup(); hideOverlay(); changed?(); status = "Stopped · live text kept"
    }
    func cleanup() { safetyTimer?.invalidate(); safetyTimer = nil; live = nil }
    func finish() {
        guard recording else { return }; recording = false; busy = true; safetyTimer?.invalidate()
        status = "Finishing live text…"; showOverlay("Finishing…"); changed?(); live?.finish()
    }
    func showOverlay(_ text: String) {
        if overlay == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 54), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .floating; panel.isOpaque = false; panel.backgroundColor = .clear; panel.ignoresMouseEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; overlay = panel
        }
        overlay?.contentView = NSHostingView(rootView: Text("🎙  \(text)").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).frame(width: 300, height: 54).background(Color(red: 0.07, green: 0.10, blue: 0.2)).clipShape(Capsule()))
        if let screen = NSWorkspace.shared.frontmostApplication != nil ? NSScreen.main : NSScreen.screens.first {
            overlay?.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - 150, y: screen.visibleFrame.minY + 48))
        }
        overlay?.orderFrontRegardless()
    }
    func hideOverlay() { overlay?.orderOut(nil) }
}

struct SettingsView: View {
    @ObservedObject var voice: Voice
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSImage(named: "AppIcon") ?? NSImage(systemSymbolName: "waveform.circle.fill", accessibilityDescription: nil)!).resizable().frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text("WisperPaste").font(.system(size: 28, weight: .bold))
                    Text("Hold Fn. Speak. Watch your words appear live.").foregroundStyle(.secondary)
                }
                Spacer()
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Gemini API key").fontWeight(.semibold)
                    SecureField("Paste your API key", text: $voice.key).textFieldStyle(.roundedBorder)
                    HStack {
                        Text("Stored in your Mac’s Keychain.").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Link("Get API key ↗", destination: URL(string: "https://aistudio.google.com/apikey")!)
                    }
                    TextField("Gemini model ID", text: $voice.model).textFieldStyle(.roundedBorder)
                    Text("Live streaming model: gemini-transcribe-live-1. Audio streams while Fn is held; latency depends on your network.").font(.caption).foregroundStyle(.secondary)
                    Text("Detects Hindi, English and mixed speech automatically. Live mode keeps the spoken language.").font(.caption).foregroundStyle(.secondary)
                    Button("Save settings") { voice.save() }.buttonStyle(.borderedProminent)
                }.padding(8)
            }
            GroupBox("Mac permissions") {
                VStack(spacing: 10) {
                    HStack {
                        Label("Microphone", systemImage: voice.microphone ? "checkmark.circle.fill" : "mic")
                        Spacer()
                        Button(voice.microphone ? "Settings" : "Enable") {
                            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { voice.requestMic() }
                            else { voice.settings("Privacy_Microphone") }
                        }
                    }
                    HStack {
                        Label("Accessibility · Fn and paste", systemImage: voice.accessibility ? "checkmark.circle.fill" : "keyboard")
                        Spacer()
                        Button(voice.accessibility ? "Settings" : "Enable") { voice.requestAccessibility(); voice.settings("Privacy_Accessibility") }
                    }
                    Text("If Fn does not respond, enable WisperPaste under Input Monitoring and reopen the app. Set Keyboard → “Press 🌐 key to” → “Do Nothing”.").font(.caption).foregroundStyle(.secondary)
                    Button("Open Input Monitoring") { voice.settings("Privacy_ListenEvent") }
                }.padding(8)
            }
            HStack {
                Circle().fill(voice.recording ? .red : voice.busy ? .orange : .blue).frame(width: 8, height: 8)
                Text(voice.status).font(.callout).textSelection(.enabled)
                Spacer()
                if voice.recording { Button("Cancel") { voice.cancel() } }
            }
            if !voice.transcript.isEmpty {
                GroupBox("Last dictation") {
                    ScrollView { Text(voice.transcript).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 80)
                    HStack { Spacer(); Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(voice.transcript, forType: .string) } }
                }
            }
            Text("Audio streams directly to Google while Fn is held. No audio files are saved. Typing or clicking pauses insertion; your transcript stays here. Limit: 2 minutes.").font(.caption).foregroundStyle(.secondary)
            Text("Made by Hemnth").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }.padding(26).frame(width: 550)
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let voice = Voice()
    var window: NSWindow!
    var item: NSStatusItem!
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 602, height: 720), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "WisperPaste"; window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SettingsView(voice: voice)); window.center()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateIcon()
        let menu = NSMenu()
        menu.addItem(withTitle: "WisperPaste Settings…", action: #selector(show), keyEquivalent: ",").target = self
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Quit WisperPaste", action: #selector(quit), keyEquivalent: "q").target = self
        item.menu = menu
        voice.changed = { [weak self] in self?.updateIcon() }
        show()
    }
    func updateIcon() {
        item?.button?.image = NSImage(systemSymbolName: voice.recording ? "mic.fill" : voice.busy ? "ellipsis.circle" : "waveform", accessibilityDescription: "WisperPaste")
        item?.button?.toolTip = voice.status
    }
    @objc func show() { NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil) }
    @objc func quit() { voice.cancel(); NSApp.terminate(nil) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
#if !TESTING
@main struct WisperPasteMain {
    @MainActor static func main() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
    }
}

#endif
