import Darwin
import Foundation
import SQLite3

/// Short, independent transactions. A SQLite connection is local to one call.
/// No background service, WAL tail, permanent file descriptor or idle timer.
package struct Journal: Sendable {
    package let root: URL
    package static let limit = 4096
    package static let defaultDays = 7
    // SQLite uses POSIX locks. Avoid opening and closing a second descriptor
    // in this process while another thread owns a transaction on this file.
    private static let transactions = NSLock()
    private static let name = "events.sqlite3"
    private static let maximumBytes = 4 * 1024 * 1024
    private static let dayMS: Int64 = 86_400_000

    package init(root: URL) { self.root = root }

    package static var local: Self {
        Journal(root: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Halcyon", isDirectory: true))
    }

    private func directory(create: Bool) throws -> URL? {
        if create && mkdir(root.path, 0o700) != 0 && errno != EEXIST { throw ActivityFailure.storage }
        var s = stat()
        if lstat(root.path, &s) != 0 {
            if !create && errno == ENOENT { return nil }
            throw ActivityFailure.storage
        }
        guard s.st_uid == getuid(), s.st_mode & S_IFMT == S_IFDIR, s.st_mode & 0o077 == 0 else {
            throw ActivityFailure.storage
        }
        return root.resolvingSymlinksInPath()
    }

    private func openStore(write: Bool) throws -> Connection? {
        guard let base = try directory(create: write) else { return nil }
        let file = base.appendingPathComponent(Self.name)
        let mode = write ? (O_CREAT | O_RDWR) : O_RDONLY
        let fd = Darwin.open(file.path, mode | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            if !write && errno == ENOENT { return nil }
            throw ActivityFailure.storage
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, Self.safe(info), info.st_size <= Self.maximumBytes else { throw ActivityFailure.storage }
        for ext in ["-journal", "-wal", "-shm"] {
            var side = stat()
            if lstat(file.path + ext, &side) == 0 {
                guard Self.safe(side) else { throw ActivityFailure.storage }
            } else if errno != ENOENT { throw ActivityFailure.storage }
        }
        if !write && info.st_size == 0 { return nil }
        // Closing a duplicate POSIX fd after SQLite takes its lock would
        // release that lock. Connection setup does not start a transaction.
        return try Connection(file.path, write: write, identity: Epoch(info))
    }

    private static func safe(_ info: stat) -> Bool {
        info.st_mode & S_IFMT == S_IFREG && info.st_uid == getuid()
            && info.st_mode & 0o077 == 0 && info.st_nlink == 1
    }

    /// Optional local setting. Lowering retention prunes in the same transaction.
    package func append(_ rows: [ActivityRow], now: Int64 = ActivityItem.now, days: Int? = nil) throws {
        Self.transactions.lock()
        defer { Self.transactions.unlock() }
        guard rows.count <= 128, days.map({ (1...30).contains($0) }) ?? true,
              let db = try openStore(write: true) else { throw ActivityFailure.storage }
        try db.configure()
        try db.run("BEGIN IMMEDIATE")
        // Closing on error rolls back this transaction.
        switch try db.integer("PRAGMA user_version") {
        case 0:
            try db.run("""
                CREATE TABLE events (id INTEGER PRIMARY KEY AUTOINCREMENT, time INTEGER NOT NULL,
                                    body BLOB NOT NULL CHECK(length(body) <= 512));
                CREATE INDEX expiry ON events(time);
                CREATE TABLE policy (id INTEGER PRIMARY KEY CHECK(id=1), days INTEGER NOT NULL CHECK(days BETWEEN 1 AND 30));
                INSERT INTO policy VALUES(1,\(Self.defaultDays));
                PRAGMA user_version=1;
                """)
        case 1: break
        default: throw ActivityFailure.version
        }
        if let days { try db.run("UPDATE policy SET days=\(days) WHERE id=1") }
        let cutoff = now - Int64(try db.days()) * Self.dayMS
        let encoder = JSONEncoder()
        try db.statement("INSERT INTO events (time,body) VALUES (?,?)") { statement in
            for row in rows {
                guard ActivityItem.validID(row.build), row.item.valid() else { throw ActivityFailure.integrity }
                let encoded = try encoder.encode(row)
                guard encoded.count <= 512, sqlite3_bind_int64(statement, 1, row.item.timeMS) == SQLITE_OK else {
                    throw ActivityFailure.integrity
                }
                // SQLite borrows the bytes only within this closure.
                try encoded.withUnsafeBytes { view in
                    defer { sqlite3_clear_bindings(statement) }
                    guard sqlite3_bind_blob(statement, 2, view.baseAddress, Int32(view.count), nil) == SQLITE_OK,
                          sqlite3_step(statement) == SQLITE_DONE, sqlite3_reset(statement) == SQLITE_OK
                    else { throw ActivityFailure.storage }
                }
            }
        }
        try db.run("""
            DELETE FROM events WHERE time < \(cutoff);
            DELETE FROM events WHERE id <= (SELECT id FROM events ORDER BY id DESC LIMIT 1 OFFSET \(Self.limit));
            COMMIT;
            """)
    }

    /// Session-local identity of the store. Never serialized or shown to clients.
    package struct Epoch: Equatable, Sendable {
        private let inode: UInt64
        private let born, nanos: Int
        fileprivate init(_ info: stat) {
            inode = info.st_ino
            born = info.st_birthtimespec.tv_sec
            nanos = info.st_birthtimespec.tv_nsec
        }
    }

    package struct Entry: Sendable {
        package let id: Int64
        package let row: ActivityRow
        package init(id: Int64, row: ActivityRow) { self.id = id; self.row = row }
    }

    package struct Snapshot: Sendable {
        package let entries: [Entry]
        package var rows: [ActivityRow] { entries.map(\.row) }
        package let days: Int
        package let invalid: Int
        package let highWater: Int64
        package let epoch: Epoch?
    }

    package func read(now: Int64 = ActivityItem.now, after: Int64 = 0, limit: Int = Self.limit) throws -> Snapshot {
        guard (1...Self.limit).contains(limit), after >= 0 else { throw ActivityFailure.query }
        Self.transactions.lock()
        defer { Self.transactions.unlock() }
        guard let db = try openStore(write: false) else {
            return Snapshot(entries: [], days: Self.defaultDays, invalid: 0, highWater: 0, epoch: nil)
        }
        try db.configure()
        try db.run("BEGIN")
        guard try db.integer("PRAGMA user_version") == 1 else { throw ActivityFailure.version }
        let days = try db.days()
        let cutoff = now - Int64(days) * Self.dayMS
        let decoder = JSONDecoder()
        var entries = [Entry]()
        var invalid = 0
        let latest = try db.statement("SELECT coalesce(max(seq),0) FROM sqlite_sequence WHERE name='events'") { stmt in
            guard sqlite3_step(stmt) == SQLITE_ROW else { throw ActivityFailure.query }
            return sqlite3_column_int64(stmt, 0)
        }
        try db.statement("SELECT id,time,body FROM events WHERE id > ? AND time >= ? ORDER BY id DESC LIMIT \(limit)") {
            statement in
            guard sqlite3_bind_int64(statement, 1, after) == SQLITE_OK, sqlite3_bind_int64(statement, 2, cutoff) == SQLITE_OK
            else { throw ActivityFailure.query }
            while true {
                let code = sqlite3_step(statement)
                if code == SQLITE_DONE { break }
                guard code == SQLITE_ROW else { throw ActivityFailure.query }
                let id = sqlite3_column_int64(statement, 0)
                let size = Int(sqlite3_column_bytes(statement, 2))
                guard (1...512).contains(size), let bytes = sqlite3_column_blob(statement, 2),
                      let row = try? decoder.decode(ActivityRow.self, from: Data(bytes: bytes, count: size)),
                      ActivityItem.validID(row.build), row.item.valid(),
                      row.item.timeMS == sqlite3_column_int64(statement, 1) else { invalid += 1; continue }
                entries.append(Entry(id: id, row: row))
            }
        }
        return Snapshot(entries: entries.reversed(), days: days, invalid: invalid, highWater: latest, epoch: db.identity)
    }
}

private final class Connection {
    private let handle: OpaquePointer
    private let writable: Bool
    let identity: Journal.Epoch

    init(_ path: String, write: Bool, identity: Journal.Epoch) throws {
        self.identity = identity
        let flags = (write ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY) | SQLITE_OPEN_NOFOLLOW
        // Foundation turns /private/var back into /var on macOS. SQLite
        // NOFOLLOW also rejects that system symlink. Resolve only the already
        // validated directory, leaving the database leaf unfollowed.
        let url = URL(fileURLWithPath: path)
        guard let directory = realpath(url.deletingLastPathComponent().path, nil) else { throw ActivityFailure.storage }
        defer { free(directory) }
        let canonical = String(cString: directory) + "/" + url.lastPathComponent
        var db: OpaquePointer?
        guard sqlite3_open_v2(canonical, &db, flags, nil) == SQLITE_OK, let db else {
            sqlite3_close_v2(db)
            throw ActivityFailure.storage
        }
        handle = db
        writable = write
    }

    deinit { sqlite3_close_v2(handle) }

    func configure() throws {
        // Writers run on a background drain and would otherwise drop events
        // whenever several apps log at once under load. Readers stay short.
        sqlite3_busy_timeout(handle, writable ? 2000 : 100)
        sqlite3_limit(handle, SQLITE_LIMIT_LENGTH, 32_768)
        try run("PRAGMA trusted_schema=OFF; PRAGMA cache_size=-128; PRAGMA temp_store=MEMORY;")
        if writable {
            let size = try integer("PRAGMA page_size")
            guard (512...65536).contains(size) else { throw ActivityFailure.integrity }
            try run("PRAGMA max_page_count=\(4_194_304 / size); PRAGMA secure_delete=ON;")
        } else { try run("PRAGMA query_only=ON") }
    }

    func run(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw ActivityFailure.storage }
    }

    func statement<T>(_ sql: String, _ body: (OpaquePointer) throws -> T) throws -> T {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement
        else { throw ActivityFailure.query }
        defer { sqlite3_finalize(statement) }
        return try body(statement)
    }

    func integer(_ sql: String) throws -> Int {
        try statement(sql) { stmt in
            guard sqlite3_step(stmt) == SQLITE_ROW else { throw ActivityFailure.query }
            return Int(sqlite3_column_int(stmt, 0))
        }
    }

    func days() throws -> Int {
        let value = try integer("SELECT days FROM policy WHERE id=1")
        guard (1...30).contains(value) else { throw ActivityFailure.integrity }
        return value
    }
}
