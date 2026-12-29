import Foundation
import GuoDuoKit

/// 通用页面磁盘缓存：榜单/分类/首页横排等，避免切换版块或重启时出现空白加载态。
struct CachedItemPage: Codable {
    var items: [Series]
    var next: Int?
    var more: Bool?
    var session: String?
    var savedAt: TimeInterval
}

struct CachedHomeBoards: Codable {
    var hot: [Series]
    var fresh: [Series]
    var upcoming: [Series]
    var xifan: [Series]
    var hema: [Series]
    var savedAt: TimeInterval
}

struct CachedCategoryOptions: Codable {
    var boardID: String
    var groups: [CategoryGroupModel]
    var savedAt: TimeInterval
}

struct CachedReservations: Codable {
    var online: [ReservationItem]
    var upcoming: [ReservationItem]
    var savedAt: TimeInterval
}

/// 首页首帧快照：hero 单独缓存 + 为你推荐多行 + 各横排，启动同步读取即可完整出首屏。
struct CachedHomeDeck: Codable {
    var hero: [Series]
    var shown: [Series]
    var hot: [Series]
    var fresh: [Series]
    var upcoming: [Series]
    var xifan: [Series]
    var hema: [Series]
    var savedAt: TimeInterval
    var boardsUpdatedAt: TimeInterval?
}

struct CachedMe: Codable {
    var me: MeInfo
    var savedAt: TimeInterval
}

struct CachedRecentSearches: Codable {
    var items: [String]
    var savedAt: TimeInterval
}

struct CachedHotKeywords: Codable {
    var items: [String]
    var savedAt: TimeInterval
}

enum PageCache {
    private static let lock = NSLock()
    private static var directory: URL {
        AppPaths.supportDirectory().appendingPathComponent("page_cache", isDirectory: true)
    }

    static func read<T: Decodable>(_ type: T.Type, key: String) -> T? {
        lock.lock()
        let url = fileURL(key)
        let data = try? Data(contentsOf: url)
        lock.unlock()
        guard let data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func write<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        let url = fileURL(key)
        let dir = directory
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    static func remove(key: String) {
        let url = fileURL(key)
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: url)
    }

    /// 清理过期缓存并按总量上限淘汰最旧文件，避免 page_cache 无限增长。
    static func cleanup(maxAge: TimeInterval = 14 * 86400, maxBytes: Int = 50 * 1024 * 1024) {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        let dir = directory
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let urls = (try? fm.contentsOfDirectory(at: dir,
                                               includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        let cutoff = Date().addingTimeInterval(-maxAge)
        struct Entry { let url: URL; let date: Date; let size: Int }
        var entries: [Entry] = []
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let date = values.contentModificationDate else { continue }
            let size = values.fileSize ?? 0
            if date < cutoff {
                try? fm.removeItem(at: url)
            } else {
                entries.append(Entry(url: url, date: date, size: size))
            }
        }
        var total = entries.reduce(0) { $0 + $1.size }
        if total > maxBytes {
            for e in entries.sorted(by: { $0.date < $1.date }) {
                if total <= maxBytes { break }
                try? fm.removeItem(at: e.url)
                total -= e.size
            }
        }
    }

    static func clearAll() {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: directory,
                                               includingPropertiesForKeys: nil)) ?? []
        for url in urls { try? fm.removeItem(at: url) }
    }

    static func isFresh(_ savedAt: TimeInterval, maxAge: TimeInterval) -> Bool {
        Date().timeIntervalSince1970 - savedAt <= maxAge
    }

    private static func fileURL(_ key: String) -> URL {
        let safe = key
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "|", with: "_")
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "&", with: "_")
            .replacingOccurrences(of: "=", with: "-")
            .replacingOccurrences(of: " ", with: "_")
        return directory.appendingPathComponent(safe + ".json")
    }
}
