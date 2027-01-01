import Foundation
import Combine
import SQLite3

struct Dictation: Identifiable, Equatable {
    var id: String
    var created: Date
    var source: String
    var output: String
    var language: String
    var application: String
    var state: String
}

@MainActor final class HistoryStore: ObservableObject {
    @Published private(set) var entries: [Dictation] = []
    @Published private(set) var total = 0
    @Published private(set) var error: String?
    @Published var search = "" { didSet { limit = 100; reload() } }
    private var db: OpaquePointer?
    private var limit = 100
    let url: URL
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(url: URL? = nil) {
        self.url = url ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WisperPaste/history.sqlite3")
        do {
            try FileManager.default.createDirectory(at: self.url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard sqlite3_open_v2(self.url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else { throw databaseError() }
            sqlite3_busy_timeout(db, 3000)
            try execute("PRAGMA journal_mode=WAL;")
            try execute("CREATE TABLE IF NOT EXISTS dictations (id TEXT PRIMARY KEY, created REAL NOT NULL, source TEXT NOT NULL, output TEXT NOT NULL, language TEXT NOT NULL, application TEXT NOT NULL, state TEXT NOT NULL);")
            try execute("CREATE INDEX IF NOT EXISTS dictation_date ON dictations(created DESC);")
            try execute("UPDATE dictations SET state='Interrupted — transcript recovered' WHERE state='Recording' OR state='Finishing';")
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: self.url.path)
            reload()
        } catch { self.error = "History unavailable: " + error.localizedDescription }
    }
    deinit { sqlite3_close(db) }
    private func databaseError() -> VoiceError { .message(db.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not open history database") }
    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw databaseError() }
    }
    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw databaseError() }
        return statement
    }
    private func bind(_ text: String, at index: Int32, to statement: OpaquePointer) {
        _ = text.withCString { sqlite3_bind_text(statement, index, $0, -1, transient) }
    }
    func save(_ entry: Dictation) {
        guard !entry.source.isEmpty || !entry.output.isEmpty else { return }
        do {
            let statement = try prepare("INSERT INTO dictations VALUES (?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET source=excluded.source, output=excluded.output, state=excluded.state;")
            defer { sqlite3_finalize(statement) }
            bind(entry.id, at: 1, to: statement); sqlite3_bind_double(statement, 2, entry.created.timeIntervalSince1970)
            for (offset, value) in [entry.source, entry.output, entry.language, entry.application, entry.state].enumerated() { bind(value, at: Int32(offset + 3), to: statement) }
            guard sqlite3_step(statement) == SQLITE_DONE else { throw databaseError() }
            error = nil; reload()
        } catch { self.error = "History could not be saved: " + error.localizedDescription }
    }
    func loadMore() { limit += 100; reload() }
    func reload() {
        guard db != nil else { return }
        do {
            let clause = search.isEmpty ? "" : " WHERE instr(lower(source),lower(?1))>0 OR instr(lower(output),lower(?1))>0 OR instr(lower(application),lower(?1))>0"
            let count = try prepare("SELECT count(*) FROM dictations" + clause)
            defer { sqlite3_finalize(count) }
            if !search.isEmpty { bind(search, at: 1, to: count) }
            guard sqlite3_step(count) == SQLITE_ROW else { throw databaseError() }; total = Int(sqlite3_column_int(count, 0))
            let statement = try prepare("SELECT id,created,source,output,language,application,state FROM dictations" + clause + " ORDER BY created DESC LIMIT \(limit)")
            defer { sqlite3_finalize(statement) }
            if !search.isEmpty { bind(search, at: 1, to: statement) }
            var found: [Dictation] = []
            var code = sqlite3_step(statement)
            func text(_ column: Int32) -> String { sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "" }
            while code == SQLITE_ROW {
                found.append(Dictation(id: text(0), created: Date(timeIntervalSince1970: sqlite3_column_double(statement, 1)), source: text(2), output: text(3), language: text(4), application: text(5), state: text(6)))
                code = sqlite3_step(statement)
            }
            guard code == SQLITE_DONE else { throw databaseError() }; entries = found
        } catch { self.error = "History could not be loaded: " + error.localizedDescription }
    }
}
