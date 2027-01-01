import AppKit
import SwiftUI

/// Disposable native input test. Uses no microphone, API or user's documents.
@main struct TypingWindow {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.regular)
        let menu = NSMenu()
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editItem.submenu = edit; menu.addItem(editItem); app.mainMenu = menu
        // Model editors that drop injected Cmd+V but support their Paste action.
        var rejectedPasteKeys = 0
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if CommandLine.arguments.contains("--reject-paste-key"), event.keyCode == 9,
               event.modifierFlags.contains(.command) {
                rejectedPasteKeys += 1; return nil
            }
            return event
        }
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 700, height: 280), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "WisperPaste input validation · microphone off"
        let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 700, height: 280))
        field.isRichText = false; field.font = .systemFont(ofSize: 19)
        field.string = "Existing prefix: "; field.setSelectedRange(NSRange(location: field.string.utf16.count, length: 0))
        window.contentView = field; window.center()
        Task { @MainActor in
            app.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(field)
            try? await Task.sleep(nanoseconds: 500_000_000)
            if CommandLine.arguments.contains("--target-only") {
                try? Data("ready".utf8).write(to: URL(fileURLWithPath: "/tmp/wisper-fixture-ready"))
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 20_000_000_000)
                    let data = try? JSONSerialization.data(withJSONObject: ["actualText": field.string])
                    try? data?.write(to: URL(fileURLWithPath: "/tmp/wisper-fixture-result.json"))
                    app.terminate(nil)
                }
                return
            }
            let state = LiveOverlayState(); state.phase = "Input test · microphone off"; state.target = "Disposable test field"; state.language = "Hindi + English"
            let panel = PreviewPanel(contentRect: NSRect(x: window.frame.midX - 260, y: window.frame.minY - 170, width: 520, height: 154), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .floating; panel.isOpaque = false; panel.backgroundColor = .clear; panel.ignoresMouseEvents = true
            panel.contentView = NSHostingView(rootView: LiveOverlay(state: state)); panel.orderFrontRegardless()
            let noFocusTheft = !panel.canBecomeKey && !panel.canBecomeMain && window.isKeyWindow
            let writer = LiveWriter(allowOwnProcessForTests: true, target: .current)
            let samples = ["Hello", "Hello world", "Hello there", "Hello", "हिंदी में typing", "हिंदी में 😊", "हिंदी में 😊 complete"]
            var checks: [[String: Any]] = []
            for text in samples {
                state.source = text; state.output = text
                writer.update(text); await writer.finish()
                let pass = !writer.stopped && field.string == "Existing prefix: " + text
                checks.append(["pass": pass, "characters": text.count])
                if !pass { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            panel.orderOut(nil)
            let result: [String: Any] = ["nonActivatingOverlay": noFocusTheft, "checks": checks, "reason": writer.reason, "accessibility": AXIsProcessTrusted(), "actualText": field.string, "rejectedPasteKeys": rejectedPasteKeys, "passed": noFocusTheft && checks.count == samples.count && checks.allSatisfy { $0["pass"] as? Bool == true }]
            if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: "/tmp/wisperpaste-input-validation.json"))
                print(String(data: data, encoding: .utf8)!)
            }
            app.terminate(nil)
        }
        withExtendedLifetime((window, field)) { app.run() }
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
}
