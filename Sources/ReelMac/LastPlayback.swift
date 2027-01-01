import Foundation
import GuoDuoKit

/// 上次播放位置，用于重新打开幕客时提示继续观看。
public struct LastPlayback: Codable, Equatable, Identifiable, Sendable {
    public var seriesId: String
    public var title: String
    public var cover: String
    public var episodeIndex: Int
    public var episodeNumber: Int
    public var positionMs: Int64
    public var updatedAt: Double

    public var id: String { seriesId }

    public init(seriesId: String, title: String, cover: String,
                episodeIndex: Int, episodeNumber: Int, positionMs: Int64, updatedAt: Double) {
        self.seriesId = seriesId
        self.title = title
        self.cover = cover
        self.episodeIndex = episodeIndex
        self.episodeNumber = episodeNumber
        self.positionMs = positionMs
        self.updatedAt = updatedAt
    }
}

public enum LastPlaybackStore {
    static var fileURL: URL {
        AppPaths.supportDirectory().appendingPathComponent("last-playback.json")
    }

    public static func load() -> LastPlayback? {
        guard let data = try? Data(contentsOf: fileURL),
              let item = try? JSONDecoder().decode(LastPlayback.self, from: data) else { return nil }
        // 超过 7 天的旧记录不再提示
        guard Date().timeIntervalSince1970 - item.updatedAt <= 7 * 86400 else {
            try? FileManager.default.removeItem(at: fileURL)
            return nil
        }
        guard !item.seriesId.isEmpty, !item.title.isEmpty, item.positionMs >= 0 else { return nil }
        return item
    }

    public static func save(_ item: LastPlayback) {
        guard let data = try? JSONEncoder().encode(item) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    public static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
