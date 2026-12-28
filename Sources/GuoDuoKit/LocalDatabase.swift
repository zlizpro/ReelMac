import Foundation
import SQLite3

/// 本地 SQLite（WAL）键值存储：承载幕客应用状态与离线同步队列。
/// JSON 文件继续作为可读镜像/备份；启动时优先读取 SQLite，损坏时自动回退 JSON 并修复数据库。
public final class LocalDatabase {
    private let lock = NSLock()
    private var db: OpaquePointer?
    private let url: URL

    public init(directory: URL, filename: String = "reelmac.sqlite3") {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent(filename)
        open()
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    private func open() {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            db = nil
            return
        }
        db = handle
        _ = exec("PRAGMA journal_mode=WAL;")
        _ = exec("PRAGMA synchronous=NORMAL;")
        _ = exec("PRAGMA busy_timeout=3000;")
        _ = exec("CREATE TABLE IF NOT EXISTS kv (key TEXT PRIMARY KEY, value BLOB NOT NULL, updated_at REAL NOT NULL);")
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    @discardableResult
    private func exec(_ sql: String) -> Bool {
        guard let db else { return false }
        return sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    public func read(_ key: String) -> Data? {
        lock.lock(); defer { lock.unlock() }
        guard let db else { return nil }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT value FROM kv WHERE key = ? LIMIT 1;", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(stmt, 1, key, -1, transient) == SQLITE_OK else { return nil }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        let count = Int(sqlite3_column_bytes(stmt, 0))
        guard count > 0, let blob = sqlite3_column_blob(stmt, 0) else { return Data() }
        return Data(bytes: blob, count: count)
    }

    @discardableResult
    public func write(_ key: String, _ data: Data) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db else { return false }
        guard exec("BEGIN IMMEDIATE;") else { return false }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO kv(key, value, updated_at) VALUES(?, ?, ?);", -1, &stmt, nil) == SQLITE_OK,
              let stmt else {
            _ = exec("ROLLBACK;")
            return false
        }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var ok = sqlite3_bind_text(stmt, 1, key, -1, transient) == SQLITE_OK
        if ok {
            ok = data.withUnsafeBytes { bytes in
                sqlite3_bind_blob(stmt, 2, bytes.baseAddress, Int32(bytes.count), transient) == SQLITE_OK
            }
        }
        if ok { ok = sqlite3_bind_double(stmt, 3, Date().timeIntervalSince1970) == SQLITE_OK }
        if ok { ok = sqlite3_step(stmt) == SQLITE_DONE }
        if ok { ok = exec("COMMIT;") } else { _ = exec("ROLLBACK;") }
        return ok
    }

    /// 当前数据库日志模式（测试/诊断用）。
    public func journalMode() -> String {
        lock.lock(); defer { lock.unlock() }
        guard let db else { return "unavailable" }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA journal_mode;", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return "unavailable" }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW,
              let c = sqlite3_column_text(stmt, 0) else { return "unavailable" }
        return String(cString: c).lowercased()
    }

    public func delete(_ key: String) {
        lock.lock(); defer { lock.unlock() }
        guard let db else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM kv WHERE key = ?;", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(stmt, 1, key, -1, transient) == SQLITE_OK else { return }
        _ = sqlite3_step(stmt)
    }
}
