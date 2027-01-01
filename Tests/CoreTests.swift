import Foundation
import SQLite3

final class MockProtocol: URLProtocol {
    static var code = 200
    static var body: [String: Any] = [:]
    static var lastRequest: URLRequest?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lastRequest = request
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: Self.body))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct CoreTests {
    @MainActor static func main() async throws {
        func check(_ pass: @autoclosure () -> Bool, _ description: String) {
            guard pass() else { fatalError("FAIL: " + description) }; print("PASS: " + description)
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("WisperPaste-tests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("history.sqlite3")
        do {
            let store = HistoryStore(url: url)
            check(store.error == nil, "new history database opens")
            var entry = Dictation(id: "one", created: Date(), source: "नमस्ते English 😊", output: "Namaste English 😊", language: "Roman Hinglish", application: "TextEdit", state: "Recording")
            store.save(entry); entry.source += " पूरा"; entry.output += " poora"; store.save(entry)
            check(store.total == 1 && store.entries[0].source == entry.source, "partial updates upsert one Unicode dictation")
        }
        do {
            let reopened = HistoryStore(url: url)
            check(reopened.total == 1 && reopened.entries[0].output == "Namaste English 😊 poora", "history survives database close and reopen")
            check(reopened.entries[0].state.contains("Interrupted"), "unfinished sessions recover after restart")
            reopened.search = "नमस्ते"; check(reopened.total == 1, "Hindi history search")
            reopened.search = "textedit"; check(reopened.total == 1, "app name search ignores ASCII case")
            reopened.search = "' OR 1=1 --"; check(reopened.total == 0, "search treats SQL-looking input as literal text")
            reopened.search = ""; check(reopened.total == 1, "clearing search restores results")
            for index in 0..<103 { reopened.save(Dictation(id: "entry-\(index)", created: Date(), source: "sample \(index)", output: "", language: "Original", application: "Test", state: "Completed")) }
            check(reopened.total == 104 && reopened.entries.count == 100, "history is retained beyond first page")
            reopened.loadMore(); check(reopened.entries.count == 104, "older history can be loaded")
            let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as! NSNumber
            check(permissions.intValue == 0o600, "history file permissions restrict other users")
        }
        let direct = OutputPipeline()
        var directText = ""; var directDone = false
        direct.onOutput = { directText = $0 }; direct.onComplete = { directDone = $0 == nil }
        direct.push("हिंदी + English"); direct.finish()
        check(directText == "हिंदी + English" && directDone, "mixed language stays live with no conversion request")
        var snapshots: [String] = []; var outputs: [String] = []; var conversionDone = false
        let converted = OutputPipeline(interval: 0.01) { text in
            snapshots.append(text); try await Task.sleep(nanoseconds: 30_000_000); return "converted:" + text
        }
        converted.onOutput = { outputs.append($0) }; converted.onComplete = { conversionDone = $0 == nil }
        converted.push("one")
        try await Task.sleep(nanoseconds: 10_000_000)
        converted.push("one two"); converted.push("one two three"); converted.finish()
        try await Task.sleep(nanoseconds: 110_000_000)
        check(conversionDone && outputs.last == "converted:one two three", "final conversion drains newest transcript")
        check(snapshots == ["one", "one two three"], "rapid interim transcripts are coalesced")
        check(!outputs.contains("converted:one"), "stale interim cannot overwrite final snapshot")
        var cancelledOutput = false
        let cancelled = OutputPipeline(interval: 0) { text in try await Task.sleep(nanoseconds: 30_000_000); return text }
        cancelled.onOutput = { _ in cancelledOutput = true }; cancelled.push("ignore"); cancelled.cancel()
        try await Task.sleep(nanoseconds: 40_000_000)
        check(!cancelledOutput, "cancelled conversion cannot write later")
        var failure: String?
        let failed = OutputPipeline(interval: 0) { _ in throw VoiceError.message("test quota failure") }
        failed.onComplete = { failure = $0 }; failed.push("keep original"); failed.finish()
        try await Task.sleep(nanoseconds: 10_000_000)
        check(failure == "test quota failure" && failed.latest == "keep original", "conversion failure preserves original and finishes")
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [MockProtocol.self]
        let session = URLSession(configuration: configuration)
        MockProtocol.body = ["candidates": [["finishReason": "STOP", "content": ["parts": [["text": "Namaste"]]]]]]
        let text = try await GeminiText.convert("नमस्ते", language: .roman, key: "test-placeholder", model: "test-model", session: session)
        check(text == "Namaste", "conversion response parsed")
        check(MockProtocol.lastRequest?.value(forHTTPHeaderField: "x-goog-api-key") == "test-placeholder", "key uses header rather than URL")
        MockProtocol.code = 429; MockProtocol.body = [:]
        do { _ = try await GeminiText.convert("hello", language: .hindi, key: "test-placeholder", model: "test-model", session: session); fatalError("429 must fail") }
        catch { check(error.localizedDescription.contains("quota"), "quota errors are actionable") }
        MockProtocol.code = 200; MockProtocol.body = ["candidates": [["finishReason": "MAX_TOKENS", "content": ["parts": [["text": "partial"]]]]]]
        do { _ = try await GeminiText.convert("hello", language: .hindi, key: "test-placeholder", model: "test-model", session: session); fatalError("truncated response must fail") }
        catch { check(error.localizedDescription.contains("incomplete"), "truncated conversion is not inserted") }
        session.invalidateAndCancel()
        print("All core checks passed.")
    }
}
