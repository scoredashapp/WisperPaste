import AppKit
import WebKit

@MainActor final class FixtureDelegate: NSObject, WKNavigationDelegate {
    let app: NSApplication
    let window: NSWindow
    init(app: NSApplication, window: NSWindow) { self.app = app; self.window = window }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        app.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(webView)
        webView.evaluateJavaScript("const t=document.getElementById('target');t.focus();if(t.setSelectionRange){t.setSelectionRange(t.value.length,t.value.length)}else{const r=document.createRange();r.selectNodeContents(t);r.collapse(false);const s=window.getSelection();s.removeAllRanges();s.addRange(r)}") { _, _ in
            try? Data("ready".utf8).write(to: URL(fileURLWithPath: "/tmp/wisper-web-fixture-ready"))
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            webView.evaluateJavaScript("JSON.stringify({text:document.getElementById('target').value??document.getElementById('target').innerText,events:window.inputEvents})") { result, _ in
                if let json = result as? String { try? Data(json.utf8).write(to: URL(fileURLWithPath: "/tmp/wisper-web-fixture-result.json")) }
                self.app.terminate(nil)
            }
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
        <script>window.inputEvents=0;document.getElementById('target').addEventListener('input',()=>window.inputEvents++);</script>
        """
        let delegate = FixtureDelegate(app: app, window: window)
        web.navigationDelegate = delegate; window.contentView = web; web.loadHTMLString(html, baseURL: nil)
        withExtendedLifetime((window, web, delegate)) { app.run() }
    }
}
