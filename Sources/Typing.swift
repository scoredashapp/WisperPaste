import AppKit

enum TypingText {
    static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00a0}", with: " ").replacingOccurrences(of: "\u{202f}", with: " ").precomposedStringWithCanonicalMapping
    }
}

struct InsertionPlan: Equatable {
    let keep: Int
    let selectCharacters: Int
    let replacement: String
    init(old: String, new: String) {
        let before = Array(old), after = Array(new)
        keep = zip(before, after).prefix(while: { $0 == $1 }).count
        selectCharacters = before.count - keep
        replacement = String(after.dropFirst(keep))
    }
}

/// Restores every readable pasteboard flavor only while we still own it.
@MainActor final class ClipboardLease {
    let board: NSPasteboard
    let snapshot: [[NSPasteboard.PasteboardType: Data]]
    let complete: Bool
    private var ownedCount: Int?
    init(board: NSPasteboard = .general) {
        self.board = board
        var allReadable = true
        let items = board.pasteboardItems ?? []
        if items.isEmpty && !(board.types ?? []).isEmpty { allReadable = false }
        snapshot = items.map { item in
            var data: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let value = item.data(forType: type) { data[type] = value }
                else { allReadable = false }
            }
            return data
        }
        complete = allReadable
    }
    func put(_ text: String) -> Bool {
        guard complete else { return false }
        board.clearContents()
        let item = NSPasteboardItem(); item.setString(text, forType: .string)
        let wrote = board.writeObjects([item])
        ownedCount = board.changeCount
        guard wrote else { restore(); return false }
        return true
    }
    func restore() {
        guard let ownedCount, board.changeCount == ownedCount else { return }
        board.clearContents()
        if !snapshot.isEmpty {
            let items = snapshot.map { values -> NSPasteboardItem in
                let item = NSPasteboardItem()
                for (type, value) in values { item.setData(value, forType: type) }
                return item
            }
            board.writeObjects(items)
        }
        self.ownedCount = nil
    }
}

@MainActor final class LiveWriter {
    static let eventTag: Int64 = 0x5750
    let app: pid_t
    let targetName: String
    var field: AXUIElement?
    var start: CFRange?
    private(set) var written = ""
    private(set) var stopped = false
    private(set) var reason = ""
    var lastRange: CFRange?
    var onPause: ((String) -> Void)?
    private var valueAnchor: Int?
    private var desired = ""
    private var worker: Task<Void, Never>?
    private var cancelled = false
    private var lease: ClipboardLease?
    private var pasteMenuItem: AXUIElement?

    init(allowOwnProcessForTests: Bool = false, target: NSRunningApplication? = nil) {
        let target = target ?? NSWorkspace.shared.frontmostApplication
        app = target?.processIdentifier ?? 0
        targetName = target?.localizedName ?? "target app"
        if app <= 0 || (!allowOwnProcessForTests && app == ProcessInfo.processInfo.processIdentifier) {
            stopped = true; reason = "Click a text field in another app, then hold Fn. Live preview is kept here."
            return
        }
        guard AXIsProcessTrusted() else {
            stopped = true; reason = "Enable Accessibility for WisperPaste in System Settings, then reopen the app. Text stays in preview."
            return
        }
        field = focusedField()
        if field == nil {
            // Chromium/Electron can expose only the browser window until an
            // assistive client requests its web accessibility tree.
            let axApp = AXUIElementCreateApplication(app)
            AXUIElementSetMessagingTimeout(axApp, 0.3)
            AXUIElementSetAttributeValue(axApp, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(axApp, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
        if let field {
            if string(field, kAXSubroleAttribute) == "AXSecureTextField" {
                stopped = true; reason = "Secure fields are not supported. Dictation stays in preview."; return
            }
            start = range(field); lastRange = start
        }
    }
    func update(_ text: String) {
        guard !stopped, !cancelled else { return }
        desired = text
        guard worker == nil else { return }
        worker = Task { [weak self] in
            guard let self else { return }
            while !self.stopped && !self.cancelled && self.desired != self.written {
                let next = self.desired
                await self.insert(next)
            }
            self.worker = nil
        }
    }
    func finish() async {
        while let active = worker { await active.value }
    }
    func cancel() {
        // Let an already-posted paste consume its clipboard before restoring.
        cancelled = true
    }
    func pause(_ message: String) {
        guard !stopped else { return }
        stopped = true; reason = message + " · insertion paused; text is saved in History"
        onPause?(reason)
    }
    private func insert(_ next: String) async {
        guard validateFocus() else { return }
        // Refresh at delivery time: web fields often appear in AX after first focus.
        if field == nil {
            for _ in 0..<10 {
                field = focusedField()
                if field != nil { break }
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard !cancelled, !stopped, isFrontmost else { return }
            }
            guard field != nil else { pause("Click an editable text field in " + targetName); return }
        }
        if start == nil, let field, let caret = range(field) {
            if written.isEmpty { start = caret; lastRange = caret }
            else if caret.length == 0, caret.location >= written.utf16.count,
                    let value = string(field, kAXValueAttribute),
                    (value as NSString).length >= caret.location,
                    TypingText.normalized((value as NSString).substring(with: NSRange(location: caret.location - written.utf16.count, length: written.utf16.count))) == TypingText.normalized(written) {
                start = CFRange(location: caret.location - written.utf16.count, length: 0)
                lastRange = caret
            } else { pause("Could not confirm the initial paste"); return }
        }
        let current = field
        if let current, string(current, kAXSubroleAttribute) == "AXSecureTextField" { pause("Secure fields are not supported"); return }
        let beforeValue = current.flatMap { string($0, kAXValueAttribute) }
        let beforeRange = current.flatMap { range($0) }
        if valueAnchor == nil, let anchor = start, let value = beforeValue {
            valueAnchor = min(anchor.location, (value as NSString).length)
        }
        let plan = InsertionPlan(old: written, new: next)
        let clipboard = ClipboardLease(); lease = clipboard
        // Replacing even an empty suffix uses paste, never Return/Send.
        guard clipboard.put(plan.replacement.isEmpty ? "" : plan.replacement) else {
            pause("Could not preserve clipboard"); return
        }
        defer { clipboard.restore(); lease = nil }
        // Browser contenteditable offsets may include virtual characters or lag
        // behind DOM edits. Never reposition their cursor using AX ranges.
        // Select only the previously inserted suffix using normal editor keys.
        if plan.selectCharacters > 0 {
            for _ in 0..<plan.selectCharacters {
                guard !cancelled, !stopped, isFrontmost else { return }
                key(123, flags: .maskShift)
            }
            // Key events are queued, while AXPress can run immediately. Let the
            // editor consume suffix selection before invoking its Paste action.
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        guard !cancelled, validateFocus(checkField: false) else { return }
        if plan.replacement.isEmpty {
            key(51, flags: [])
        } else if !pasteFromMenu() {
            guard validateFocus(checkField: false) else { return }
            key(9, flags: .maskCommand)
        }
        // Native paste must be consumed before the clipboard is restored or a new
        // correction is sent. Do not assume posting a CGEvent means it was typed.
        var afterValue: String?
        var afterRange: CFRange?
        for attempt in 0..<6 {
            try? await Task.sleep(nanoseconds: attempt == 0 ? 180_000_000 : 100_000_000)
            guard !cancelled, !stopped, validateFocus(checkField: false) else { return }
            let observed = focusedField() ?? current
            afterValue = observed.flatMap { string($0, kAXValueAttribute) }
            afterRange = observed.flatMap { range($0) }
            if let offset = valueAnchor, let value = afterValue {
                let ns = value as NSString; let count = next.utf16.count
                if offset + count <= ns.length,
                   TypingText.normalized(ns.substring(with: NSRange(location: offset, length: count))) == TypingText.normalized(next) {
                    written = next; lastRange = afterRange; return
                }
            } else if attempt >= 1 { break }
        }
        if valueAnchor != nil, afterValue != nil {
            pause(afterValue == beforeValue ? "This field did not accept paste" : "Could not confirm text insertion in " + targetName); return
        }
        if let beforeValue, let afterValue, beforeValue == afterValue && next != written {
            pause("This field did not accept paste"); return
        }
        if let beforeRange, let afterRange, beforeRange.location == afterRange.location && beforeRange.length == afterRange.length && !plan.replacement.isEmpty {
            pause("This field did not accept paste"); return
        }
        written = next; lastRange = afterRange
    }
    var diagnosticSummary: String {
        "anchor=\(String(describing: start)) valueAnchor=\(String(describing: valueAnchor)) range=\(String(describing: field.flatMap { range($0) })) valueUTF16=\(field.flatMap { string($0, kAXValueAttribute) }?.utf16.count ?? -1)"
    }
    private var isFrontmost: Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == app }
    private func validateFocus(checkField: Bool = true) -> Bool {
        guard !cancelled, !stopped else { return false }
        guard isFrontmost else { pause("App changed"); return false }
        if checkField, let field {
            guard let now = focusedField(), CFEqual(field, now) else { pause("Text field changed"); return false }
        }
        return true
    }
    private func focusedField() -> AXUIElement? {
        let axApp = AXUIElementCreateApplication(app)
        AXUIElementSetMessagingTimeout(axApp, 0.3)
        for root in [axApp, AXUIElementCreateSystemWide()] {
            AXUIElementSetMessagingTimeout(root, 0.3)
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &result) == .success,
                  let result, CFGetTypeID(result) == AXUIElementGetTypeID() else { continue }
            var element = result as! AXUIElement
            var pid: pid_t = 0; AXUIElementGetPid(element, &pid)
            guard pid == app else { continue }
            for _ in 0..<6 {
                AXUIElementSetMessagingTimeout(element, 0.3)
                let role = string(element, kAXRoleAttribute) ?? ""
                if [kAXTextFieldRole as String, kAXTextAreaRole as String, kAXComboBoxRole as String].contains(role) { return element }
                var parent: CFTypeRef?
                guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &parent) == .success,
                      let parent, CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
                element = parent as! AXUIElement
            }
        }
        return nil
    }
    func range(_ element: AXUIElement) -> CFRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }; return range
    }
    private func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }
    private func pasteFromMenu() -> Bool {
        if let item = pasteMenuItem {
            guard validateFocus(checkField: false) else { return false }
            let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
            if result == .success || result == .cannotComplete { return true }
            pasteMenuItem = nil
        }
        let axApp = AXUIElementCreateApplication(app)
        AXUIElementSetMessagingTimeout(axApp, 0.3)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXMenuBarAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return false }
        // Match the standard shortcut, not an English title: Paste may be
        // localized. AX menu modifier 0 means Command, unlike CGEvent flags.
        func findPaste(_ element: AXUIElement, depth: Int) -> AXUIElement? {
            AXUIElementSetMessagingTimeout(element, 0.3)
            if string(element, kAXMenuItemCmdCharAttribute)?.lowercased() == "v" {
                var modifiers: CFTypeRef?; var enabled: CFTypeRef?
                AXUIElementCopyAttributeValue(element, kAXMenuItemCmdModifiersAttribute as CFString, &modifiers)
                AXUIElementCopyAttributeValue(element, kAXEnabledAttribute as CFString, &enabled)
                if (modifiers as? NSNumber)?.intValue == 0, (enabled as? NSNumber)?.boolValue == true { return element }
            }
            guard depth > 0 else { return nil }
            var children: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
                  let children = children as? [AXUIElement] else { return nil }
            for child in children {
                if let match = findPaste(child, depth: depth - 1) { return match }
            }
            return nil
        }
        guard let item = findPaste(value as! AXUIElement, depth: 3), validateFocus(checkField: false) else { return false }
        pasteMenuItem = item
        let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
        // A timed-out action may still execute. Never retry it and duplicate text.
        return result == .success || result == .cannotComplete
    }
    private func key(_ code: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.flags = flags; event?.setIntegerValueField(.eventSourceUserData, value: Self.eventTag)
            event?.postToPid(app)
        }
    }
}
