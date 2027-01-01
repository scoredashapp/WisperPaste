import AppKit

/// Runs the production insertion engine against the already-focused test field.
/// Never activates an app, opens a window or sends Return.
@main struct ExternalTyping {
    @MainActor static func main() async {
        let expected = CommandLine.arguments.contains("--web") ? "local.WisperPaste.web-validation" : (CommandLine.arguments.contains("--fixture") ? "local.WisperPaste.input-validation" : "com.google.Chrome")
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == expected else {
            print("Skipped: focus the intended Chrome test field first."); return
        }
        let writer = LiveWriter()
        print("Target:", writer.targetName, "Accessibility:", AXIsProcessTrusted(), "Editable AX anchor:", writer.field != nil)
        for text in ["WisperPaste", "WisperPaste browser test", "WisperPaste browser test हिंदी", "WisperPaste browser test हिंदी corrected", "WisperPaste browser test हिंदी verified", "WisperPaste browser test हिंदी", "WisperPaste browser test हिंदी 😊"] {
            writer.update(text); await writer.finish()
            print("acceptedCharacters:", writer.written.count, "stopped:", writer.stopped, writer.diagnosticSummary)
            if writer.stopped { break }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        if writer.stopped { print("Reason:", writer.reason) }
        print("No Return or Send was generated.")
    }
}
