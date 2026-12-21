import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CLinux
#endif

package enum Value: Equatable, Sendable {
    case null, int(Int64), real(Double), text(String)

    package var text: String? { if case .text(let v) = self { v } else { nil } }
    package var int: Int64? {
        switch self {
        case .int(let v): v
        case .real(let v): Int64(v)
        default: nil
        }
    }
    package var real: Double? {
        switch self {
        case .real(let v): v
        case .int(let v): Double(v)
        default: nil
        }
    }
    /// JSON-compatible form for replies and records.
    package var json: Any {
        switch self {
        case .null: NSNull()
        case .int(let v): v
        case .real(let v): v
        case .text(let v): v
        }
    }
}

package typealias Row = [String: Value]

package struct LedgerError: Error, CustomStringConvertible {
    package let description: String
}

/// One Context's records on one machine. Written only by that machine's halcyond (HAL-01).
package final class Ledger {
    private let db: OpaquePointer
    package let path: URL

    package init(path: URL) throws {
        self.path = path
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var handle: OpaquePointer?
        guard sqlite3_open_v2(path.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
            == SQLITE_OK, let handle else { throw LedgerError(description: "cannot open \(path.path)") }
        db = handle
        sqlite3_busy_timeout(db, 5_000)
        try exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; PRAGMA foreign_keys=ON;")
        try exec(Self.schema)
        if try row("SELECT 1 AS n FROM pragma_table_info('sessions') WHERE name='host'") == nil { try exec("ALTER TABLE sessions ADD COLUMN host TEXT") }
    }

    deinit { sqlite3_close_v2(db) }

    static let schema = """
        CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS journal(seq INTEGER PRIMARY KEY AUTOINCREMENT, at REAL NOT NULL, kind TEXT NOT NULL,
            principal TEXT NOT NULL, subject TEXT NOT NULL, data TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS jobs(id TEXT PRIMARY KEY, scope TEXT NOT NULL, executor TEXT NOT NULL,
            agents TEXT NOT NULL, model TEXT, environment TEXT NOT NULL, instruction TEXT NOT NULL, claims TEXT NOT NULL DEFAULT '', state TEXT NOT NULL,
            created_at REAL NOT NULL, principal TEXT NOT NULL, via TEXT NOT NULL, reason TEXT NOT NULL, origin TEXT NOT NULL,
            revision INTEGER NOT NULL DEFAULT 1, overrides TEXT NOT NULL DEFAULT '{}', on_uncertain TEXT NOT NULL,
            work_retries INTEGER NOT NULL DEFAULT 0, infra_retries INTEGER NOT NULL DEFAULT 0, not_before REAL,
            deadline REAL, account TEXT, outcome TEXT, ended_at REAL, idempotency TEXT UNIQUE);
        CREATE TABLE IF NOT EXISTS attempts(id TEXT PRIMARY KEY, job TEXT NOT NULL REFERENCES jobs(id), number INTEGER NOT NULL,
            account TEXT NOT NULL, vendor TEXT NOT NULL, generation INTEGER NOT NULL, environment_path TEXT NOT NULL, base_commit TEXT,
            nonce TEXT NOT NULL, state TEXT NOT NULL, pid INTEGER, pid_start REAL, session TEXT, continues TEXT,
            outcome TEXT, effects TEXT, admitted_at REAL NOT NULL, started_at REAL, ended_at REAL,
            spool_offset INTEGER NOT NULL DEFAULT 0, policy_revision INTEGER NOT NULL, harness_mode TEXT NOT NULL,
            reported_account TEXT, harness_version TEXT, error TEXT, evidence TEXT, survivor INTEGER, basis TEXT);
        CREATE TABLE IF NOT EXISTS sessions(id TEXT PRIMARY KEY, scope TEXT NOT NULL, account TEXT, agent TEXT NOT NULL,
            tmux TEXT NOT NULL, agent_session TEXT, transcript TEXT, state TEXT NOT NULL, started_at REAL NOT NULL,
            ended_at REAL, principal TEXT NOT NULL, evidence TEXT, attached INTEGER NOT NULL DEFAULT 0, host TEXT);
        CREATE TABLE IF NOT EXISTS escalations(id TEXT PRIMARY KEY, job TEXT, attempt TEXT, session TEXT, kind TEXT NOT NULL,
            detail TEXT NOT NULL, route TEXT NOT NULL, state TEXT NOT NULL, answer TEXT, answered_by TEXT,
            created_at REAL NOT NULL, expires_at REAL, on_expiry TEXT NOT NULL DEFAULT 'decline');
        CREATE TABLE IF NOT EXISTS responsibilities(id TEXT PRIMARY KEY, scope TEXT NOT NULL, trigger TEXT NOT NULL,
            zone TEXT NOT NULL, instruction TEXT NOT NULL, agents TEXT NOT NULL, environment TEXT NOT NULL,
            overlap TEXT NOT NULL, catchup REAL NOT NULL, jitter REAL NOT NULL DEFAULT 0, overrides TEXT NOT NULL DEFAULT '{}',
            claims TEXT NOT NULL DEFAULT '', paused INTEGER NOT NULL DEFAULT 0, principal TEXT NOT NULL,
            delegation TEXT, created_at REAL NOT NULL, last_nominal REAL, removed INTEGER NOT NULL DEFAULT 0);
        CREATE TABLE IF NOT EXISTS fires(responsibility TEXT NOT NULL, nominal REAL NOT NULL, job TEXT, outcome TEXT NOT NULL,
            PRIMARY KEY(responsibility, nominal));
        CREATE TABLE IF NOT EXISTS capacity(account TEXT NOT NULL, window TEXT NOT NULL, used REAL, resets_at REAL,
            observed_at REAL NOT NULL, source TEXT NOT NULL, state TEXT NOT NULL, PRIMARY KEY(account, window));
        CREATE TABLE IF NOT EXISTS delegations(id TEXT PRIMARY KEY, holder TEXT NOT NULL, ops TEXT NOT NULL, scopes TEXT NOT NULL,
            expires REAL, revision INTEGER NOT NULL DEFAULT 1, revoked INTEGER NOT NULL DEFAULT 0, issued_at REAL NOT NULL,
            key_hash TEXT);
        CREATE TABLE IF NOT EXISTS receipts(key TEXT PRIMARY KEY, reply TEXT NOT NULL, at REAL NOT NULL);
        CREATE TABLE IF NOT EXISTS policies(scope TEXT PRIMARY KEY, revision INTEGER NOT NULL, document TEXT NOT NULL);
        """

    package func exec(_ sql: String) throws {
        var message: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &message) == SQLITE_OK else {
            let text = message.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(message)
            throw LedgerError(description: text)
        }
    }

    @discardableResult
    package func run(_ sql: String, _ args: [Value] = []) throws -> Int {
        try statement(sql, args) { step in
            while try step() != nil {}
        }
        return Int(sqlite3_changes(db))
    }

    package func rows(_ sql: String, _ args: [Value] = []) throws -> [Row] {
        var result: [Row] = []
        try statement(sql, args) { step in
            while let row = try step() { result.append(row) }
        }
        return result
    }

    package func row(_ sql: String, _ args: [Value] = []) throws -> Row? { try rows(sql, args).first }

    package func transaction<T>(_ body: () throws -> T) throws -> T {
        try exec("BEGIN IMMEDIATE")
        do {
            let value = try body()
            try exec("COMMIT")
            return value
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    package func meta(_ key: String) throws -> String? { try row("SELECT value FROM meta WHERE key=?", [.text(key)])?["value"]?.text }
    package func setMeta(_ key: String, _ value: String) throws {
        try run("INSERT INTO meta(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [.text(key), .text(value)])
    }

    /// Appends one journal record. Returns its sequence number.
    @discardableResult
    package func journal(_ kind: String, principal: String, subject: String, _ data: [String: Any] = [:], at: Double) throws -> Int64 {
        let text = jsonText(data)
        try run("INSERT INTO journal(at,kind,principal,subject,data) VALUES(?,?,?,?,?)",
                [.real(at), .text(kind), .text(principal), .text(subject), .text(text)])
        return sqlite3_last_insert_rowid(db)
    }

    /// A consistent copy, through SQLite's online backup.
    package func backup(to destination: URL) throws {
        var target: OpaquePointer?
        guard sqlite3_open(destination.path, &target) == SQLITE_OK, let target else {
            throw LedgerError(description: "cannot create \(destination.path)")
        }
        defer { sqlite3_close(target) }
        guard let backup = sqlite3_backup_init(target, "main", db, "main") else {
            throw LedgerError(description: String(cString: sqlite3_errmsg(target)))
        }
        let status = sqlite3_backup_step(backup, -1)
        sqlite3_backup_finish(backup)
        guard status == SQLITE_DONE else { throw LedgerError(description: "backup failed with \(status)") }
    }

    private func statement(_ sql: String, _ args: [Value], _ body: (() throws -> Row?) throws -> Void) throws {
        var handle: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &handle, nil) == SQLITE_OK, let handle else {
            throw LedgerError(description: "\(String(cString: sqlite3_errmsg(db))) in \(sql.prefix(80))")
        }
        defer { sqlite3_finalize(handle) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, arg) in args.enumerated() {
            let position = Int32(index + 1)
            switch arg {
            case .null: sqlite3_bind_null(handle, position)
            case .int(let v): sqlite3_bind_int64(handle, position, v)
            case .real(let v): sqlite3_bind_double(handle, position, v)
            case .text(let v): sqlite3_bind_text(handle, position, v, -1, transient)
            }
        }
        try body {
            switch sqlite3_step(handle) {
            case SQLITE_ROW:
                var row: Row = [:]
                for column in 0..<sqlite3_column_count(handle) {
                    let name = String(cString: sqlite3_column_name(handle, column))
                    switch sqlite3_column_type(handle, column) {
                    case SQLITE_INTEGER: row[name] = .int(sqlite3_column_int64(handle, column))
                    case SQLITE_FLOAT: row[name] = .real(sqlite3_column_double(handle, column))
                    case SQLITE_TEXT: row[name] = .text(String(cString: sqlite3_column_text(handle, column)))
                    default: row[name] = .null
                    }
                }
                return row
            case SQLITE_DONE: return nil
            default: throw LedgerError(description: "\(String(cString: sqlite3_errmsg(self.db))) in \(sql.prefix(80))")
            }
        }
    }
}
