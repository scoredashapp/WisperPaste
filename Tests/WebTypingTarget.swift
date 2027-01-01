import AppKit
import WebKit

@MainActor final class FixtureDelegate: NSObject, WKNavigationDelegate {
    let app: NSApplication
    let window: NSWindow
    var checks: [Bool] = []
    var reason = ""
    init(app: NSApplication, window: NSWindow) { self.app = app; self.window = window }
    func record(_ webView: WKWebView) {
        webView.evaluateJavaScript("JSON.stringify({text:document.getElementById('target').value??document.getElementById('target').innerText,events:window.inputEvents,edits:window.edits})") { result, _ in
            if let json = result as? String {
                try? Data(json.utf8).write(to: URL(fileURLWithPath: "/tmp/wisper-web-fixture-result.json"))
                print(json)
            }
            print("Checks:", self.checks, "Reason:", self.reason)
            self.app.terminate(nil)
        }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        app.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(webView)
        Task { @MainActor in
            // Activation completes asynchronously; do not mark ready at navigation.
            try? await Task.sleep(nanoseconds: 500_000_000)
            webView.evaluateJavaScript("const t=document.getElementById('target');t.focus();if(t.setSelectionRange){t.setSelectionRange(t.value.length,t.value.length)}else{const r=document.createRange();r.selectNodeContents(t);r.collapse(false);const s=window.getSelection();s.removeAllRanges();s.addRange(r)}") { _, _ in
                try? Data("ready".utf8).write(to: URL(fileURLWithPath: "/tmp/wisper-web-fixture-ready"))
                #if TESTING
                if CommandLine.arguments.contains("--self-test") {
                    Task { @MainActor in
                        let writer = LiveWriter(allowOwnProcessForTests: true, target: .current)
                        for text in ["WisperPaste", "WisperPaste browser test", "WisperPaste browser test हिंदी", "WisperPaste browser test हिंदी corrected", "WisperPaste browser test हिंदी verified", "WisperPaste browser test हिंदी", "WisperPaste browser test हिंदी 😊"] {
                            writer.update(text); await writer.finish()
                            self.checks.append(!writer.stopped && writer.written == text)
                            if writer.stopped { break }
                        }
                        self.reason = writer.reason
                        self.record(webView)
                    }
                }
                #endif
            }
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            self.record(webView)
        }
    }
}

@main struct WebTypingTarget {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.regular)
        let menu = NSMenu(); let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        let edit = NSMenu(title: "Edit"); edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editItem.submenu = edit; menu.addItem(editItem); app.mainMenu = menu
        let window = NSWindow(contentRect: NSRect(x: 50, y: 100, width: 740, height: 350), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "WisperPaste local web-input validation · microphone off"
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 740, height: 350))
        let mode = CommandLine.arguments.contains("--input") ? "input" : "contenteditable"
        let field = mode == "input" ? "<input id='target' value='Existing prefix: '>" : "<div id='target' contenteditable='true' role='textbox'>Existing prefix: </div>"
        let html = """
        <!doctype html><meta charset='utf-8'><style>body{font:18px system-ui;padding:28px;background:#eee}#target{display:block;width:95%;min-height:80px;font:20px system-ui;background:white;border:1px solid #888;padding:12px}</style>
        <h3>Local \(mode) fixture · no message is sent</h3>\(field)<p>Test text only. No network or microphone.</p>
        <script>window.inputEvents=0;window.edits=[];document.getElementById('target').addEventListener('input',e=>{window.inputEvents++;window.edits.push({type:e.inputType,text:e.target.value??e.target.innerText})});</script>
        """
        let delegate = FixtureDelegate(app: app, window: window)
        web.navigationDelegate = delegate; window.contentView = web; web.loadHTMLString(html, baseURL: nil)
        withExtendedLifetime((window, web, delegate)) { app.run() }
    }
}
