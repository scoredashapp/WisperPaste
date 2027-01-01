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
    private let persistsCredentials: Bool
    @Published var key: String
    @Published var model = UserDefaults.standard.string(forKey: "model") ?? "gemini-transcribe-live-1"
    @Published var outputLanguage = OutputLanguage(rawValue: UserDefaults.standard.string(forKey: "outputLanguage") ?? "mixed") ?? .mixed {
        didSet { UserDefaults.standard.set(outputLanguage.rawValue, forKey: "outputLanguage") }
    }
    @Published var conversionModel = UserDefaults.standard.string(forKey: "conversionModel") ?? "gemini-flash-lite-latest"
    @Published var sourceText = "" { didSet { overlayState.source = sourceText } }
    let history: HistoryStore
    var pipeline: OutputPipeline?
    var entry: Dictation?
    var liveError: String?
    var sessionID = UUID()
    @Published var status = "Add your Gemini API key to get started"
    @Published var transcript = "" { didSet { overlayState.output = transcript } }
    @Published var recording = false
    @Published var busy = false
    @Published var accessibility = AXIsProcessTrusted()
    @Published var microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    var live: LiveSession?
    var writer: LiveWriter?
    var interactionMonitor: Any?
    var held = false
    var globalMonitor: Any?
    var localMonitor: Any?
    var safetyTimer: Timer?
    var permissionTimer: Timer?
    let overlayState = LiveOverlayState()
    var overlay: PreviewPanel?
    var changed: (() -> Void)?

    init(history: HistoryStore? = nil, apiKey: String? = nil, listenForHotkey: Bool = true) {
        self.persistsCredentials = apiKey == nil
        self.history = history ?? HistoryStore()
        self.key = apiKey ?? Vault.read()
        super.init()
        if !model.contains("live") { model = "gemini-transcribe-live-1" }
        status = key.isEmpty ? "Add your Gemini API key to get started" : "Ready · hold Fn to speak"
        guard listenForHotkey else { return }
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
            if persistsCredentials { try Vault.save(clean) }; key = clean
            model = model.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "models/", with: "")
            UserDefaults.standard.set(model, forKey: "model")
            conversionModel = conversionModel.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "models/", with: "")
            UserDefaults.standard.set(conversionModel, forKey: "conversionModel")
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
        guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != LiveWriter.eventTag else { return }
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
        transcript = ""; sourceText = ""; writer = LiveWriter(); liveError = nil
        overlayState.language = outputLanguage.title
        overlayState.converting = outputLanguage.converts
        overlayState.target = writer?.targetName ?? ""
        overlayState.notice = writer?.stopped == true ? writer!.reason : ""
        writer?.onPause = { [weak self] message in
            self?.status = message; self?.overlayState.notice = message
        }
        sessionID = UUID(); let token = sessionID
        let language = outputLanguage; let apiKey = key; let textModel = conversionModel
        entry = Dictation(id: token.uuidString, created: Date(), source: "", output: "", language: language.title,
                          application: NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown app", state: "Recording")
        let output = OutputPipeline(converter: language.converts ? { text in
            try await GeminiText.convert(text, language: language, key: apiKey, model: textModel)
        } : nil)
        pipeline = output
        output.onOutput = { [weak self] text in
            guard let self, self.sessionID == token else { return }
            self.transcript = text; self.writer?.update(text)
            if let writer = self.writer, writer.stopped { self.status = writer.reason }
            self.persist()
        }
        output.onError = { [weak self] error in
            guard let self, self.sessionID == token else { return }
            self.status = error; self.persist(state: "Conversion failed — original kept")
        }
        output.onComplete = { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self, self.sessionID == token else { return }
                await self.writer?.finish()
                guard self.sessionID == token else { return }
                self.busy = false
                self.status = error ?? self.liveError ?? (self.writer?.stopped == true ? self.writer!.reason : "Done · hold Fn for more")
                self.persist(state: error != nil || self.liveError != nil ? "Partial — " + self.status : (self.writer?.stopped == true ? "Insertion paused" : "Completed"))
                self.pipeline = nil; self.hideOverlay(); self.changed?()
            }
        }
        let stream = LiveSession(); live = stream
        stream.onReady = { [weak self] in
            guard let self, self.sessionID == token else { return }
            self.status = self.recording ? "Live · speak while holding Fn" : "Finishing live text…"
            self.showOverlay(self.recording ? "Live · listening" : "Finishing…")
        }
        stream.onText = { [weak self] text in
            guard let self, self.sessionID == token else { return }
            self.sourceText = text; self.pipeline?.push(text); self.persist()
        }
        stream.onDone = { [weak self] error in
            guard let self, self.sessionID == token else { return }
            self.recording = false; self.busy = true; self.liveError = error
            self.cleanup(); self.changed?(); self.persist(state: "Finishing")
            self.pipeline?.finish()
        }
        do {
            recording = true; status = "Connecting live audio…"; showOverlay("Connecting…"); changed?()
            try stream.start(key: key, model: model)
            safetyTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.finish() } }
        } catch { stream.cancel(); pipeline?.cancel(); pipeline = nil; recording = false; busy = false; cleanup(); hideOverlay(); changed?(); status = error.localizedDescription; persist(state: "Failed — " + status) }
    }
    func cancel() {
        guard recording || busy else { return }
        live?.cancel(); pipeline?.cancel(); writer?.cancel(); pipeline = nil
        persist(state: "Stopped — partial transcript kept"); sessionID = UUID()
        recording = false; busy = true; held = false; cleanup(); hideOverlay(); changed?(); status = "Stopped · text saved in History"
        let token = sessionID
        let pendingWriter = writer
        Task { @MainActor [weak self] in
            await pendingWriter?.finish()
            guard let self, self.sessionID == token else { return }
            self.busy = false; self.changed?()
        }
    }
    func persist(state: String? = nil) {
        guard var entry else { return }
        entry.source = sourceText; entry.output = transcript
        if let state { entry.state = state }
        self.entry = entry; history.save(entry)
    }
    func cleanup() { safetyTimer?.invalidate(); safetyTimer = nil; live = nil }
    func finish() {
        guard recording else { return }; recording = false; busy = true; safetyTimer?.invalidate()
        status = "Finishing live text…"; showOverlay("Finishing…"); changed?(); live?.finish()
    }
    func showOverlay(_ text: String) {
        if overlay == nil {
            let panel = PreviewPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 154), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .floating; panel.isOpaque = false; panel.backgroundColor = .clear; panel.ignoresMouseEvents = true; panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; overlay = panel
        }
        overlayState.phase = text
        overlay?.contentView = NSHostingView(rootView: LiveOverlay(state: overlayState))
        if let screen = NSWorkspace.shared.frontmostApplication != nil ? NSScreen.main : NSScreen.screens.first {
            overlay?.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - 260, y: screen.visibleFrame.minY + 48))
        }
        overlay?.orderFrontRegardless()
    }
    func hideOverlay() { overlay?.orderOut(nil) }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let voice = Voice()
    var window: NSWindow!
    var item: NSStatusItem!
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        installEditMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1020, height: 820), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "WisperPaste"; window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden; window.isReleasedWhenClosed = false; window.minSize = NSSize(width: 850, height: 700)
        window.contentView = NSHostingView(rootView: SettingsView(voice: voice)); window.center()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "WisperPaste")
        image?.size = NSSize(width: 16, height: 16); image?.isTemplate = true
        item.button?.image = image; item.button?.imagePosition = .imageOnly
        updateIcon()
        let menu = NSMenu()
        menu.addItem(withTitle: "WisperPaste Settings…", action: #selector(show), keyEquivalent: ",").target = self
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Quit WisperPaste", action: #selector(quit), keyEquivalent: "q").target = self
        item.menu = menu
        voice.changed = { [weak self] in self?.updateIcon() }
        show()
    }
    private func installEditMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); let appMenu = NSMenu(title: "WisperPaste")
        let quitItem = NSMenuItem(title: "Quit WisperPaste", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self; appMenu.addItem(quitItem); appItem.submenu = appMenu; main.addItem(appItem)
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: NSSelectorFromString("undo:"), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: NSSelectorFromString("redo:"), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit; main.addItem(editItem); NSApp.mainMenu = main
    }
    func updateIcon() {
        item?.button?.toolTip = voice.status
    }
    @objc func show() { NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { show(); return true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        voice.cancel()
        Task { @MainActor in
            await voice.writer?.finish()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
    func applicationWillTerminate(_ notification: Notification) { voice.cancel() }
    @objc func quit() { voice.cancel(); NSApp.terminate(nil) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
#if !TESTING
@main struct WisperPasteMain {
    @MainActor static func main() {
    let app = NSApplication.shared
    let existing = NSRunningApplication.runningApplications(withBundleIdentifier: "local.WisperPaste").first { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    if let existing { existing.activate(options: [.activateIgnoringOtherApps]); return }
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
    }
}

#endif
