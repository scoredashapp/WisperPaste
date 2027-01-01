import Foundation
import Combine
import ServiceManagement

@MainActor final class LoginLaunch: ObservableObject {
    @Published private(set) var enabled = false
    @Published private(set) var message = ""
    init() { refresh() }
    var installed: Bool { Bundle.main.bundleURL.path.hasPrefix("/Applications/") || Bundle.main.bundleURL.path.hasPrefix(NSHomeDirectory() + "/Applications/") }
    func refresh() {
        let status = SMAppService.mainApp.status
        enabled = status == .enabled || status == .requiresApproval
        switch status {
        case .enabled: message = "WisperPaste starts when you log in to this Mac."
        case .requiresApproval: message = "Approve WisperPaste in System Settings → General → Login Items."
        case .notRegistered: message = installed ? "Launch at login is off." : "Move WisperPaste to Applications, open that copy, then enable this option."
        case .notFound: message = installed ? "Enable the switch to register this app with macOS Login Items." : "Install the app in Applications before enabling launch at login."
        @unknown default: message = "Check Login Items in System Settings."
        }
    }
    func setEnabled(_ value: Bool) {
        guard installed else { refresh(); return }
        do {
            if value { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            refresh()
        } catch { refresh(); message = "Could not change launch at login: " + error.localizedDescription }
    }
    func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}
