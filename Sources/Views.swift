import AppKit
import SwiftUI
import AVFoundation

enum AppSection: String, CaseIterable {
    case dictate = "Dictate", history = "History", settings = "Settings"
    var symbol: String {
        switch self { case .dictate: return "waveform"; case .history: return "clock.arrow.circlepath"; case .settings: return "slider.horizontal.3" }
    }
}

@MainActor final class ViewState: ObservableObject {
    @Published var showKey = false
    @Published var selected: String?
    @Published var section: AppSection = .dictate { didSet { showKey = false } }
}

struct SettingsView: View {
    @ObservedObject var voice: Voice
    @StateObject private var appearance = AppearanceStore()
    @StateObject private var login = LoginLaunch()
    @StateObject private var ui = ViewState()
    var p: PastePalette { appearance.palette }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "waveform").font(.system(size: 25, weight: .bold)).foregroundStyle(p.accent)
                Text("WisperPaste").font(.system(size: 25, weight: .bold, design: .rounded)).tracking(-0.7)
                Spacer()
                HStack(spacing: 7) {
                    Circle().fill(voice.key.isEmpty ? p.secondary : p.success).frame(width: 6, height: 6)
                    Text("Gemini Live").font(.system(size: 11, weight: .medium))
                }.foregroundStyle(p.secondary).padding(.horizontal, 13).padding(.vertical, 9)
                    .background(SoftSurface(palette: p, radius: 20, inset: true))
                Button { appearance.dark.toggle() } label: {
                    Image(systemName: appearance.dark ? "sun.max" : "moon").frame(width: 14, height: 14)
                }.buttonStyle(SoftButton(palette: p))
                    .accessibilityLabel(appearance.dark ? "Switch to light appearance" : "Switch to dark appearance")
            }.padding(.horizontal, 32).padding(.top, 16).padding(.bottom, 25)
            HStack(spacing: 6) {
                ForEach(AppSection.allCases, id: \.self) { section in
                    Button { ui.section = section } label: {
                        Label(section.rawValue, systemImage: section.symbol)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(ui.section == section ? p.text : p.secondary)
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background { if ui.section == section { SoftSurface(palette: p, radius: 25) } }
                            .contentShape(Capsule())
                    }.buttonStyle(.plain).accessibilityLabel(section.rawValue)
                        .accessibilityAddTraits(ui.section == section ? .isSelected : [])
                }
            }.padding(7).background(SoftSurface(palette: p, radius: 32, inset: true))
                .frame(maxWidth: 540).padding(.horizontal, 32).padding(.bottom, 10)
            Group {
                switch ui.section {
                case .dictate: dictatePage
                case .history: HistoryView(store: voice.history, palette: p)
                case .settings: preferencesPage
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            footer
        }.foregroundStyle(p.text).background(p.background)
            .frame(minWidth: 800, minHeight: 650).tint(p.accent)
            .preferredColorScheme(appearance.dark ? .dark : .light)
            .onAppear { appearance.apply() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in login.refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in ui.showKey = false }
    }
    var dictatePage: some View {
        ScrollView {
            VStack(spacing: 24) {
                HStack(spacing: 32) {
                    VStack(alignment: .leading, spacing: 15) {
                        Text("VOICE, MEET WORDS").font(.system(size: 10, weight: .bold)).tracking(2).foregroundStyle(p.secondary)
                        Text("Make room\nfor your voice.").font(.system(size: 42, weight: .bold, design: .rounded)).tracking(-1.5).lineSpacing(-2)
                        Text("Hold Fn in any text field. Your words appear as you speak.")
                            .font(.system(size: 14)).foregroundStyle(p.secondary).fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    ZStack {
                        Circle().fill(p.background.shadow(.inner(color: p.shadow, radius: 14, x: 9, y: 9)).shadow(.inner(color: p.highlight, radius: 14, x: -9, y: -9)))
                            .frame(width: 166, height: 166)
                        Circle().fill(p.background).frame(width: 112, height: 112)
                            .shadow(color: p.shadow, radius: 10, x: 7, y: 7)
                            .shadow(color: p.highlight, radius: 10, x: -7, y: -7)
                        Image(systemName: voice.recording ? "waveform" : "mic.fill").font(.system(size: 35, weight: .medium)).foregroundStyle(p.accent)
                    }.padding(.trailing, 25).accessibilityHidden(true)
                }.padding(.vertical, 12)
                SoftCard(palette: p, title: "Your dictation", subtitle: "A thought, a message, a little less typing.") {
                    HStack {
                        Text("Write my speech in").font(.system(size: 12, weight: .medium)).foregroundStyle(p.secondary)
                        Spacer(); languageMenu
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Circle().fill(voice.recording ? p.coral : p.secondary.opacity(0.5)).frame(width: 6, height: 6)
                            Text(voice.recording ? "LISTENING" : voice.busy ? "FINISHING" : "LIVE PREVIEW")
                                .font(.system(size: 9, weight: .bold)).tracking(1.6).foregroundStyle(p.secondary)
                            Spacer()
                        }
                        Text(voice.sourceText.isEmpty ? "Your next thought starts here…" : (voice.transcript.isEmpty ? voice.sourceText : voice.transcript))
                            .font(.system(size: 18, weight: .medium, design: .rounded))
                            .foregroundStyle(voice.sourceText.isEmpty ? p.secondary : p.text)
                            .textSelection(.enabled).frame(maxWidth: .infinity, minHeight: 75, alignment: .topLeading)
                        if voice.outputLanguage.converts && !voice.sourceText.isEmpty {
                            Text("Original · " + voice.sourceText).font(.system(size: 12)).foregroundStyle(p.secondary).textSelection(.enabled)
                        }
                    }.padding(20).background(SoftSurface(palette: p, radius: 20, inset: true))
                    HStack(spacing: 14) {
                        KeyCap(palette: p)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Hold to talk").font(.system(size: 13, weight: .semibold))
                            Text("Release when done · up to 2 min.").font(.system(size: 11)).foregroundStyle(p.secondary)
                        }
                        Spacer()
                        Button { ui.section = .history } label: { Label("Open history", systemImage: "arrow.up.right") }
                            .buttonStyle(SoftButton(palette: p))
                    }
                    Text(voice.outputLanguage.note).font(.system(size: 11)).foregroundStyle(p.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    Image(systemName: "lock.shield").foregroundStyle(p.accent)
                    Text("History stays on this Mac. Audio streams to Gemini only while Fn is held.")
                        .font(.system(size: 11)).foregroundStyle(p.secondary)
                    Spacer()
                    Button("Setup & permissions") { ui.section = .settings }.buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(p.accent)
                }.padding(.horizontal, 5)
            }.padding(.horizontal, 34).padding(.vertical, 24)
        }
    }
    var languageMenu: some View {
        Menu {
            ForEach(OutputLanguage.allCases) { language in
                Button { voice.outputLanguage = language } label: {
                    if voice.outputLanguage == language { Label(language.title, systemImage: "checkmark") }
                    else { Text(language.title) }
                }
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "globe").foregroundStyle(p.accent)
                Text(voice.outputLanguage.title).font(.system(size: 12, weight: .semibold))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(p.secondary)
            }.padding(.horizontal, 14).padding(.vertical, 12)
                .background(SoftSurface(palette: p, radius: 18, inset: true))
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .disabled(voice.recording || voice.busy).accessibilityLabel("Output language")
    }
    var preferencesPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("A little more you.").font(.system(size: 30, weight: .bold, design: .rounded)).tracking(-0.8)
                    Text("Your connection, startup and permissions.").font(.system(size: 13)).foregroundStyle(p.secondary)
                }.padding(.bottom, 3)
                SoftCard(palette: p, title: "Your Gemini connection", subtitle: "Bring your own key. Keep it in your Mac’s Keychain.") {
                    VStack(alignment: .leading, spacing: 9) {
                        fieldLabel("API KEY")
                        HStack(spacing: 12) {
                            Group {
                                if ui.showKey { TextField("Gemini API key", text: $voice.key) }
                                else { SecureField("Gemini API key", text: $voice.key) }
                            }.textFieldStyle(.plain).font(.system(size: 13)).padding(14)
                                .background(SoftSurface(palette: p, radius: 16, inset: true))
                            Button { ui.showKey.toggle() } label: {
                                Image(systemName: ui.showKey ? "eye.slash" : "eye").frame(width: 18, height: 18)
                            }.buttonStyle(SoftButton(palette: p)).accessibilityLabel(ui.showKey ? "Hide API key" : "Show API key")
                        }
                    }
                    HStack(alignment: .top, spacing: 18) {
                        modelField("LIVE MODEL", placeholder: "Live model ID", text: $voice.model)
                        modelField("CONVERSION MODEL", placeholder: "Language conversion model ID", text: $voice.conversionModel)
                    }
                    HStack {
                        Button { voice.save() } label: { Label("Save connection", systemImage: "checkmark") }.buttonStyle(SoftButton(palette: p, prominent: true))
                        Spacer(); Link("Get a Gemini API key ↗", destination: URL(string: "https://aistudio.google.com/apikey")!).font(.system(size: 12)).foregroundStyle(p.accent)
                    }
                }
                SoftCard(palette: p, title: "Ready when you are", subtitle: "Let WisperPaste join you when you log in.") {
                    Toggle("Launch WisperPaste at login", isOn: Binding(get: { login.enabled }, set: { login.setEnabled($0) }))
                        .toggleStyle(.switch).disabled(!login.installed).font(.system(size: 13, weight: .medium))
                    Text(login.message).font(.system(size: 12)).foregroundStyle(p.secondary)
                    Button("Open Login Items") { login.openSettings() }.buttonStyle(SoftButton(palette: p))
                }
                SoftCard(palette: p, title: "A few Mac permissions", subtitle: "These let Fn hear your voice and put words at your cursor.") {
                    permissionRow("Microphone", subtitle: voice.microphone ? "Allowed · ready to listen" : "Allow access to record while Fn is held", symbol: "mic", allowed: voice.microphone) {
                        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { voice.requestMic() }
                        else { voice.settings("Privacy_Microphone") }
                    }
                    permissionRow("Accessibility", subtitle: voice.accessibility ? "Allowed · ready to type" : "Allow Fn detection and text insertion", symbol: "keyboard", allowed: voice.accessibility) {
                        voice.requestAccessibility(); voice.settings("Privacy_Accessibility")
                    }
                    Text("If Fn does not respond, allow Input Monitoring and reopen the app. In Keyboard settings, set “Press 🌐 key to” to “Do Nothing”. Moving or updating this local build may require permissions again.")
                        .font(.system(size: 11)).foregroundStyle(p.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Open Input Monitoring") { voice.settings("Privacy_ListenEvent") }.buttonStyle(SoftButton(palette: p))
                }
                HStack(spacing: 10) {
                    Image(systemName: "hand.raised").foregroundStyle(p.accent)
                    Text("No saved audio. Dictation text is kept in History. Gemini’s API data policies and quotas apply.").font(.system(size: 11)).foregroundStyle(p.secondary)
                }.padding(.horizontal, 5)
            }.padding(34)
        }
    }
    func fieldLabel(_ text: String) -> some View {
        Text(text).font(.system(size: 9, weight: .bold)).tracking(1.4).foregroundStyle(p.secondary)
    }
    func modelField(_ title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            fieldLabel(title)
            TextField(placeholder, text: text).textFieldStyle(.plain).font(.system(size: 12, design: .monospaced)).padding(14)
                .background(SoftSurface(palette: p, radius: 16, inset: true))
        }.frame(maxWidth: .infinity)
    }
    func permissionRow(_ title: String, subtitle: String, symbol: String, allowed: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 15) {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(p.accent).frame(width: 43, height: 43)
                .background(SoftSurface(palette: p, radius: 14, inset: true))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(subtitle).font(.system(size: 11)).foregroundStyle(p.secondary)
            }
            Spacer()
            Button(allowed ? "Settings" : "Enable", action: action).buttonStyle(SoftButton(palette: p))
                .accessibilityLabel((allowed ? "Settings for " : "Enable ") + title)
        }
    }
    var footer: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Circle().fill(voice.recording ? p.coral : voice.busy ? p.accent : p.success).frame(width: 7, height: 7)
                Text(voice.status).font(.system(size: 11, weight: .medium)).foregroundStyle(p.secondary).textSelection(.enabled).lineLimit(2)
                Spacer()
                if voice.recording || voice.busy { Button("Stop") { voice.cancel() }.buttonStyle(SoftButton(palette: p)) }
            }.padding(15).background(SoftSurface(palette: p, radius: 18, inset: true))
            HStack {
                Text("Made by Hemnth").font(.system(size: 10, weight: .medium)).foregroundStyle(p.secondary)
                Spacer()
                Text("v" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.3.0")).font(.system(size: 10)).foregroundStyle(p.secondary)
                Text("·").foregroundStyle(p.secondary)
                Link("Hemnity ↗", destination: URL(string: "http://hemnity.in/")!).font(.system(size: 10, weight: .semibold)).foregroundStyle(p.accent)
            }
        }.padding(.horizontal, 32).padding(.top, 8).padding(.bottom, 18)
    }
}

struct HistoryView: View {
    @ObservedObject var store: HistoryStore
    let palette: PastePalette
    @StateObject private var ui = ViewState()
    var current: Dictation? { store.entries.first { $0.id == ui.selected } }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Every thought, kept.").font(.system(size: 30, weight: .bold, design: .rounded)).tracking(-0.8)
                    Text("Find a dictation. Pick up where you left off.").font(.system(size: 13)).foregroundStyle(palette.secondary)
                }
                Spacer()
                Text(store.total == 1 ? "1 dictation" : "\(store.total) dictations").font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.secondary)
            }
            HStack(spacing: 11) {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.secondary)
                TextField("Search dictations or app names", text: $store.search).textFieldStyle(.plain).font(.system(size: 13))
                if !store.search.isEmpty { Button { store.search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(palette.secondary).accessibilityLabel("Clear history search") }
            }.padding(15).background(SoftSurface(palette: palette, radius: 18, inset: true))
            if let error = store.error { Text(error).font(.system(size: 12)).foregroundStyle(palette.accent).textSelection(.enabled) }
            if store.entries.isEmpty {
                VStack(spacing: 20) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 31, weight: .light)).foregroundStyle(palette.accent)
                        .frame(width: 86, height: 86).background(SoftSurface(palette: palette, radius: 30))
                    Text(store.search.isEmpty ? "No dictations yet." : "No matching dictations.").font(.system(size: 21, weight: .bold, design: .rounded))
                    Text(store.search.isEmpty ? "Hold Fn in another app and speak. Your words will be saved here automatically." : "Try another word or app name.")
                        .font(.system(size: 13)).foregroundStyle(palette.secondary).multilineTextAlignment(.center).frame(maxWidth: 330)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(35).background(SoftSurface(palette: palette, radius: 26, inset: true))
            } else {
                HStack(alignment: .top, spacing: 20) {
                    ScrollView {
                        LazyVStack(spacing: 14) {
                            ForEach(store.entries) { entry in
                                Button { ui.selected = entry.id } label: {
                                    VStack(alignment: .leading, spacing: 9) {
                                        Text(entry.output.isEmpty ? entry.source : entry.output).font(.system(size: 13, weight: .medium)).foregroundStyle(palette.text).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
                                        Text(entry.created.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 10)).foregroundStyle(palette.secondary)
                                        Label(entry.application, systemImage: "app").font(.system(size: 10)).foregroundStyle(palette.secondary)
                                    }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                                        .background(SoftSurface(palette: palette, radius: 18, inset: ui.selected == entry.id))
                                        .overlay(RoundedRectangle(cornerRadius: 18).stroke(ui.selected == entry.id ? palette.accent.opacity(0.5) : .clear, lineWidth: 1))
                                }.buttonStyle(.plain)
                            }
                            if store.entries.count < store.total { Button("Load older dictations") { store.loadMore() }.buttonStyle(SoftButton(palette: palette)) }
                        }.padding(10)
                    }.frame(width: 260)
                    ScrollView {
                        if let entry = current {
                            VStack(alignment: .leading, spacing: 18) {
                                Text(entry.created.formatted(date: .long, time: .shortened)).font(.system(size: 15, weight: .bold, design: .rounded))
                                Text(entry.language + " · " + entry.application).font(.system(size: 11)).foregroundStyle(palette.secondary)
                                Text(entry.state).font(.system(size: 10, weight: .medium)).foregroundStyle(palette.accent)
                                textBlock("OUTPUT TEXT", text: entry.output.isEmpty ? "No converted output available." : entry.output)
                                Button("Copy output") { copy(entry.output) }.buttonStyle(SoftButton(palette: palette, prominent: true)).disabled(entry.output.isEmpty)
                                textBlock("ORIGINAL SPEECH", text: entry.source)
                                Button("Copy original") { copy(entry.source) }.buttonStyle(SoftButton(palette: palette))
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
                        } else {
                            VStack(spacing: 15) {
                                Image(systemName: "text.alignleft").font(.system(size: 26)).foregroundStyle(palette.accent)
                                Text("A word worth returning to.").font(.system(size: 19, weight: .semibold, design: .rounded))
                                Text("Choose a dictation to read and copy it.").font(.system(size: 12)).foregroundStyle(palette.secondary)
                            }.frame(maxWidth: .infinity).padding(.vertical, 65).padding(.horizontal, 15)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(SoftSurface(palette: palette, radius: 24, inset: true))
                }.frame(maxHeight: .infinity)
            }
        }.padding(34)
    }
    func textBlock(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(title).font(.system(size: 9, weight: .bold)).tracking(1.2).foregroundStyle(palette.secondary)
            Text(text).font(.system(size: 14)).foregroundStyle(palette.text).textSelection(.enabled)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
}
