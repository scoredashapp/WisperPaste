import AppKit
import Foundation

@main struct IntegrationTest {
    @MainActor static func main() {
        guard CommandLine.arguments.count == 4 else {
            print("Usage: WisperPasteTest KEY_FILE PCM_FILE RESULT_JSON"); return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 650, height: 240), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "WisperPaste live insertion test"
        let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 650, height: 240))
        field.isRichText = false; field.font = .systemFont(ofSize: 20)
        window.contentView = field; window.makeKeyAndOrderFront(nil); window.makeFirstResponder(field)
        app.activate(ignoringOtherApps: true)
        Task { @MainActor in
            do {
                let key = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)

                print("ACCESSIBILITY=\(AXIsProcessTrusted())")
                try await Task.sleep(nanoseconds: 500_000_000)
                app.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil); window.makeFirstResponder(field)
                try await Task.sleep(nanoseconds: 500_000_000)
                let writer = LiveWriter(allowOwnProcessForTests: true)
                print("WRITER_FIELD=\(writer.field != nil) RANGE=\(String(describing:writer.start)) KEY=\(window.isKeyWindow) RESPONDER=\(String(describing:window.firstResponder))")
                let live = LiveSession()
                var updates = 0; var beforeRelease = 0; var released = false
                let start = Date()
                live.onText = { text in
                    updates += 1; if !released { beforeRelease += 1 }
                    writer.update(text)
                    print("LIVE_UPDATE t=\(String(format: "%.2f", Date().timeIntervalSince(start))) chars=\(text.count) stopped=\(writer.stopped)")
                }
                live.onReady = {
                    Task { @MainActor in
                        do {
                        let audio = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
                        for offset in stride(from: 0, to: audio.count, by: 3200) {
                            live.push(audio.subdata(in: offset..<min(offset+3200, audio.count)))
                            try await Task.sleep(nanoseconds: 100_000_000)
                        }
                        released = true; live.finish()
                        } catch { live.complete("Test fixture could not be read") }
                    }
                }
                live.onDone = { error in
                    Task { @MainActor in
                        await writer.finish()
                        let result: [String: Any] = ["updates": updates, "updatesBeforeRelease": beforeRelease, "error": error ?? "", "insertedText": field.string, "expectedText": writer.written, "insertionMatches": field.string == writer.written && !field.string.isEmpty, "writerStopped": writer.stopped, "reason": writer.reason]
                        let data = try! JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
                        try! data.write(to: URL(fileURLWithPath: CommandLine.arguments[3]))
                        print(String(data: data, encoding: .utf8)!)
                        app.terminate(nil)
                    }
                }
                try live.start(key: key, model: "gemini-transcribe-live-1", captureMicrophone: false)
            } catch { print("TEST_ERROR \(error.localizedDescription)"); app.terminate(nil) }
        }
        app.run()
    }
}
