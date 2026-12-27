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
