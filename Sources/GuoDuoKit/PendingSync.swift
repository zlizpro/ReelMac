import Foundation

/// 离线/未登录时的收藏、历史删除待同步操作。
public struct PendingSyncOp: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var kind: String       // favorite | historyDelete
    public var seriesId: String
    public var add: Bool?
    public var timestamp: Double

    public init(id: String = UUID().uuidString, kind: String, seriesId: String,
                add: Bool? = nil, timestamp: Double = Date().timeIntervalSince1970) {
        self.id = id
        self.kind = kind
        self.seriesId = seriesId
        self.add = add
        self.timestamp = timestamp
    }
}

/// 待同步队列持久化（App Support/ReelMac/pending-sync.json），
/// 同一 kind+seriesId 只保留最后一次意图，联网并登录后按队列清除。
public final class PendingSyncStore {
    public static let shared = PendingSyncStore()

    private let lock = NSLock()
    private let fileURL: URL
    private let backupURL: URL
    private var ops: [PendingSyncOp] = []

    private init() {
        let base = AppPaths.supportDirectory()
        fileURL = base.appendingPathComponent("pending-sync.json")
        backupURL = base.appendingPathComponent("pending-sync.json.bak")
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

    public func enqueue(_ op: PendingSyncOp) {
        lock.lock(); defer { lock.unlock() }
        ops.removeAll { $0.kind == op.kind && $0.seriesId == op.seriesId }
        ops.append(op)
        if ops.count > 500 { ops.removeFirst(ops.count - 500) }
        persistLocked()
    }

    public func enqueue(kind: String, seriesId: String, add: Bool? = nil) {
        enqueue(PendingSyncOp(kind: kind, seriesId: seriesId, add: add))
    }

    public func remove(kind: String, seriesId: String) {
        lock.lock(); defer { lock.unlock() }
        let before = ops.count
        ops.removeAll { $0.kind == kind && $0.seriesId == seriesId }
        if ops.count != before { persistLocked() }
    }

    public func replace(_ items: [PendingSyncOp]) {
        lock.lock(); defer { lock.unlock() }
        ops = items
        persistLocked()
    }

    public func clear() {
        lock.lock(); defer { lock.unlock() }
        ops = []
        persistLocked()
    }

    private func load() {
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? decoder.decode([PendingSyncOp].self, from: data) {
            ops = decoded
            return
        }
        if let data = try? Data(contentsOf: backupURL),
           let decoded = try? decoder.decode([PendingSyncOp].self, from: data) {
            ops = decoded
            try? data.write(to: fileURL, options: .atomic)
            return
        }
        ops = []
    }

    private func persistLocked() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(ops) else { return }
        let fm = FileManager.default
        if let old = try? Data(contentsOf: fileURL) {
            try? old.write(to: backupURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupURL.path)
        }
        try? data.write(to: fileURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
