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
    @Published var outputLanguage = OutputLanguage(rawValue: UserDefaults.standard.string(forKey: "outputLanguage") ?? "mixed") ?? .mixed {
        didSet { UserDefaults.standard.set(outputLanguage.rawValue, forKey: "outputLanguage") }
    }
    @Published var conversionModel = UserDefaults.standard.string(forKey: "conversionModel") ?? "gemini-flash-lite-latest"
    @Published var sourceText = ""
    let history = HistoryStore()
    var pipeline: OutputPipeline?
    var entry: Dictation?
    var liveError: String?
    var sessionID = UUID()
    @Published var status = "Add your Gemini API key to get started"
    @Published var transcript = ""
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
            guard let self, self.sessionID == token else { return }
            self.busy = false
            self.status = error ?? self.liveError ?? (self.writer?.stopped == true ? self.writer!.reason : "Done · hold Fn for more")
            self.persist(state: error != nil || self.liveError != nil ? "Partial — " + self.status : (self.writer?.stopped == true ? "Insertion paused" : "Completed"))
            self.pipeline = nil; self.hideOverlay(); self.changed?()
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
        live?.cancel(); pipeline?.cancel(); pipeline = nil
        persist(state: "Stopped — partial transcript kept"); sessionID = UUID()
        recording = false; busy = false; held = false; cleanup(); hideOverlay(); changed?(); status = "Stopped · text saved in History"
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

@MainActor final class ViewState: ObservableObject {
    @Published var showKey = false
    @Published var selected: String?
}

struct SettingsView: View {
    @ObservedObject var voice: Voice
    @StateObject private var login = LoginLaunch()
    @StateObject private var ui = ViewState()
    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                Image(nsImage: NSImage(named: "AppIcon") ?? NSImage(systemSymbolName: "waveform.circle.fill", accessibilityDescription: nil)!)
                    .resizable().frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text("WisperPaste").font(.system(size: 28, weight: .bold))
                    Text("Hold Fn. Speak. Watch your words appear live.").foregroundStyle(.secondary)
                }
                Spacer()
            }
            TabView {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        GroupBox("Gemini connection") {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Group {
                                        if ui.showKey { TextField("Gemini API key", text: $voice.key) }
                                        else { SecureField("Gemini API key", text: $voice.key) }
                                    }.textFieldStyle(.roundedBorder)
                                    Button(ui.showKey ? "Hide" : "Show") { ui.showKey.toggle() }
                                        .accessibilityLabel(ui.showKey ? "Hide API key" : "Show API key")
                                }
                                HStack {
                                    Text("Stored in your Mac’s Keychain.").font(.caption).foregroundStyle(.secondary)
                                    Spacer(); Link("Get API key ↗", destination: URL(string: "https://aistudio.google.com/apikey")!)
                                }
                                TextField("Live model ID", text: $voice.model).textFieldStyle(.roundedBorder)
                                TextField("Language conversion model ID", text: $voice.conversionModel).textFieldStyle(.roundedBorder)
                                Button("Save settings") { voice.save() }.buttonStyle(.borderedProminent)
                            }.padding(8)
                        }
                        GroupBox("Typing language") {
                            VStack(alignment: .leading, spacing: 10) {
                                Picker("Write my speech in", selection: $voice.outputLanguage) {
                                    ForEach(OutputLanguage.allCases) { language in Text(language.title).tag(language) }
                                }
                                .disabled(voice.recording || voice.busy)
                                Text(voice.outputLanguage.note).font(.caption).foregroundStyle(.secondary)
                            }.padding(8)
                        }
                        GroupBox("Startup") {
                            VStack(alignment: .leading, spacing: 8) {
                                Toggle("Launch WisperPaste at login", isOn: Binding(get: { login.enabled }, set: { login.setEnabled($0) }))
                                    .disabled(!login.installed)
                                Text(login.message).font(.caption).foregroundStyle(.secondary)
                                Button("Open Login Items settings") { login.openSettings() }
                            }.padding(8)
                        }
                        GroupBox("Mac permissions") {
                            VStack(spacing: 10) {
                                HStack {
                                    Label("Microphone", systemImage: voice.microphone ? "checkmark.circle.fill" : "mic")
                                    Spacer(); Button(voice.microphone ? "Settings" : "Enable") {
                                        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { voice.requestMic() }
                                        else { voice.settings("Privacy_Microphone") }
                                    }
                                }
                                HStack {
                                    Label("Accessibility · Fn and typing", systemImage: voice.accessibility ? "checkmark.circle.fill" : "keyboard")
                                    Spacer(); Button(voice.accessibility ? "Settings" : "Enable") { voice.requestAccessibility(); voice.settings("Privacy_Accessibility") }
                                }
                                Text("If Fn does not respond, enable Input Monitoring and reopen WisperPaste. Set Keyboard → “Press 🌐 key to” → “Do Nothing”. Moving or rebuilding the app may require permissions again.").font(.caption).foregroundStyle(.secondary)
                                Button("Open Input Monitoring") { voice.settings("Privacy_ListenEvent") }
                            }.padding(8)
                        }
                        if !voice.sourceText.isEmpty {
                            GroupBox("Current dictation") {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(voice.transcript.isEmpty ? voice.sourceText : voice.transcript).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                    if voice.outputLanguage.converts { Text("Original: " + voice.sourceText).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                                }.padding(8)
                            }
                        }
                        Text("Audio streams directly to Google while Fn is held. No audio files are saved. Dictation text is saved locally in History. Limit: 2 minutes per hold.")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(14)
                }.tabItem { Label("Settings", systemImage: "gearshape") }
                HistoryView(store: voice.history).tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
            }
            HStack {
                Circle().fill(voice.recording ? .red : voice.busy ? .orange : .blue).frame(width: 8, height: 8)
                Text(voice.status).font(.callout).textSelection(.enabled).lineLimit(3)
                Spacer()
                if voice.recording || voice.busy { Button("Stop") { voice.cancel() } }
            }
            HStack {
                Text("Made by Hemnth").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer(); Link("Hemnity ↗", destination: URL(string: "http://hemnity.in/")!)
            }
        }.padding(22).frame(minWidth: 580, minHeight: 640)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in login.refresh() }
    }
}

struct HistoryView: View {
    @ObservedObject var store: HistoryStore
    @StateObject private var ui = ViewState()
    var current: Dictation? { store.entries.first { $0.id == ui.selected } }
    var body: some View {
        VStack(spacing: 10) {
            TextField("Search dictations or app names", text: $store.search).textFieldStyle(.roundedBorder)
            if let error = store.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack { Text("\(store.total) dictations").font(.caption).foregroundStyle(.secondary); Spacer() }
            HSplitView {
                VStack {
                    List(selection: $ui.selected) {
                        ForEach(store.entries) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.output.isEmpty ? entry.source : entry.output).lineLimit(2)
                                Text(entry.created.formatted(date: .abbreviated, time: .shortened) + " · " + entry.application)
                                    .font(.caption).foregroundStyle(.secondary)
                            }.padding(.vertical, 4).tag(entry.id)
                        }
                    }
                    if store.entries.count < store.total { Button("Load older dictations") { store.loadMore() } }
                }.frame(minWidth: 200, idealWidth: 240)
                ScrollView {
                    if let entry = current {
                        VStack(alignment: .leading, spacing: 14) {
                            Text(entry.created.formatted(date: .long, time: .standard)).font(.headline)
                            Text(entry.language + " · " + entry.application).foregroundStyle(.secondary)
                            Text(entry.state).font(.caption).foregroundStyle(.secondary)
                            Text("Output text").fontWeight(.semibold)
                            Text(entry.output.isEmpty ? "No converted output available" : entry.output).textSelection(.enabled)
                            Button("Copy output") { copy(entry.output) }.disabled(entry.output.isEmpty)
                            Divider(); Text("Original speech").fontWeight(.semibold)
                            Text(entry.source).textSelection(.enabled)
                            Button("Copy original") { copy(entry.source) }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
                    } else { Text(store.total == 0 ? "Your dictations will appear here automatically." : "Select a dictation to read and copy it.").foregroundStyle(.secondary).padding(20) }
                }.frame(minWidth: 240)
            }
        }.padding(14)
    }
    func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let voice = Voice()
    var window: NSWindow!
    var item: NSStatusItem!
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 780), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "WisperPaste"; window.isReleasedWhenClosed = false; window.minSize = NSSize(width: 650, height: 700)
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
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { show(); return true }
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
