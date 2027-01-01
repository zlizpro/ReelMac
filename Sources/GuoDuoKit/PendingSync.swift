import Foundation

/// 离线/未登录时的收藏、历史删除待同步操作。
public struct PendingSyncOp: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var kind: String       // favorite | historyDelete | progress
    public var seriesId: String
    public var add: Bool?
    public var timestamp: Double
    public var accountId: String?   // 所属红果账号；nil 表示未登录/旧版遗留（首次登录后归属当前账号）
    // 仅 progress 使用
    public var vid: String?
    public var episodeIndex: Int?
    public var positionMs: Int?
    public var title: String?
    public var cover: String?
    public var episodeCount: Int?
    public var attempts: Int?
    public var lastError: String?
    public var lastTriedAt: Double?

    public init(id: String = UUID().uuidString, kind: String, seriesId: String,
                add: Bool? = nil, timestamp: Double = Date().timeIntervalSince1970,
                accountId: String? = nil,
                vid: String? = nil, episodeIndex: Int? = nil, positionMs: Int? = nil,
                title: String? = nil, cover: String? = nil, episodeCount: Int? = nil,
                attempts: Int? = nil, lastError: String? = nil, lastTriedAt: Double? = nil) {
        self.id = id
        self.kind = kind
        self.seriesId = seriesId
        self.add = add
        self.timestamp = timestamp
        self.accountId = accountId
        self.vid = vid
        self.episodeIndex = episodeIndex
        self.positionMs = positionMs
        self.title = title
        self.cover = cover
        self.episodeCount = episodeCount
        self.attempts = attempts
        self.lastError = lastError
        self.lastTriedAt = lastTriedAt
    }
}

/// 待同步队列持久化（App Support/ReelMac/pending-sync.json），
/// 同一 kind+seriesId 只保留最后一次意图，联网并登录后按队列清除。
public final class PendingSyncStore {
    public static let shared = PendingSyncStore()

    private let lock = NSLock()
    private let fileURL: URL
    private let backupURL: URL
    private let db: LocalDatabase
    private var ops: [PendingSyncOp] = []

    private convenience init() {
        self.init(directory: AppPaths.supportDirectory())
    }

    init(directory: URL) {
        fileURL = directory.appendingPathComponent("pending-sync.json")
        backupURL = directory.appendingPathComponent("pending-sync.json.bak")
        db = LocalDatabase(directory: directory)
        load()
    }

    public var count: Int {
        lock.lock(); defer { lock.unlock() }
        return ops.count
    }

    public func all() -> [PendingSyncOp] {
        lock.lock(); defer { lock.unlock() }
        return ops
    }

    public func all(for accountId: String) -> [PendingSyncOp] {
        lock.lock(); defer { lock.unlock() }
        return ops.filter { $0.accountId == accountId || $0.accountId == nil }
    }

    public func count(for accountId: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return ops.filter { $0.accountId == accountId || $0.accountId == nil }.count
    }

    public func hasOtherAccounts(than accountId: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return ops.contains { ($0.accountId ?? "") != accountId }
    }

    public func enqueue(_ op: PendingSyncOp) {
        lock.lock(); defer { lock.unlock() }
        let aid = op.accountId ?? ""
        ops.removeAll { $0.kind == op.kind && $0.seriesId == op.seriesId && ($0.accountId ?? "") == aid }
        ops.append(op)
        if ops.count > 500 { ops.removeFirst(ops.count - 500) }
        persistLocked()
    }

    public func enqueue(kind: String, seriesId: String, add: Bool? = nil, accountId: String? = nil) {
        enqueue(PendingSyncOp(kind: kind, seriesId: seriesId, add: add, accountId: accountId))
    }

    public func remove(kind: String, seriesId: String, accountId: String? = nil) {
        lock.lock(); defer { lock.unlock() }
        let before = ops.count
        if let accountId {
            ops.removeAll {
                $0.kind == kind && $0.seriesId == seriesId &&
                ($0.accountId == accountId || $0.accountId == nil)
            }
        } else {
            ops.removeAll { $0.kind == kind && $0.seriesId == seriesId }
        }
        if ops.count != before { persistLocked() }
    }

    public func replace(_ items: [PendingSyncOp]) {
        lock.lock(); defer { lock.unlock() }
        ops = items
        persistLocked()
    }

    /// 只替换指定账号的队列（含旧版 nil 遗留项），保留其他账号的待同步操作。
    public func replace(for accountId: String, with items: [PendingSyncOp]) {
        lock.lock(); defer { lock.unlock() }
        let others = ops.filter { $0.accountId != nil && $0.accountId != accountId }
        ops = others + items
        persistLocked()
    }

    public func clear(for accountId: String) {
        lock.lock(); defer { lock.unlock() }
        let before = ops.count
        ops.removeAll { $0.accountId == accountId || $0.accountId == nil }
        if ops.count != before { persistLocked() }
    }

    public func clear() {
        lock.lock(); defer { lock.unlock() }
        ops = []
        persistLocked()
    }

    private func load() {
        let decoder = JSONDecoder()
        // SQLite WAL 为主存储
        if let data = db.read("pending_sync"),
           let decoded = try? decoder.decode([PendingSyncOp].self, from: data) {
            ops = decoded
            return
        }
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? decoder.decode([PendingSyncOp].self, from: data) {
            ops = decoded
            _ = db.write("pending_sync", data)
            return
        }
        if let data = try? Data(contentsOf: backupURL),
           let decoded = try? decoder.decode([PendingSyncOp].self, from: data) {
            ops = decoded
            _ = db.write("pending_sync", data)
            try? data.write(to: fileURL, options: .atomic)
            return
        }
        ops = []
    }

    private func persistLocked() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(ops) else { return }
        _ = db.write("pending_sync", data)
        let fm = FileManager.default
        if let old = try? Data(contentsOf: fileURL) {
            try? old.write(to: backupURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupURL.path)
        }
        try? data.write(to: fileURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
