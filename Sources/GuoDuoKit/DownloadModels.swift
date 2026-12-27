import Foundation

// MARK: - 离线下载（lvguo-core download.*）

public struct DownloadTaskItem: Codable, Identifiable, Sendable, Equatable {
    public var id: String
    public var seriesId: String?
    public var seriesTitle: String?
    public var cover: String?
    public var vid: String?
    public var episodeIndex: Int?
    public var definition: String?
    public var totalBytes: Int64?
    public var downloadedBytes: Int64?
    public var speedBytesPerSec: Int64?
    public var chunkCount: Int?
    public var status: String?
    public var savePath: String?
    public var error: String?

    public var progress: Double {
        let total = Double(totalBytes ?? 0)
        let done = Double(downloadedBytes ?? 0)
        guard total > 0 else { return status == "completed" ? 1 : 0 }
        return max(0, min(1, done / total))
    }

    public var statusLabel: String {
        switch status ?? "" {
        case "queued": return "排队中"
        case "downloading": return "下载中"
        case "paused": return "已暂停"
        case "completed": return "已完成"
        case "failed": return "失败"
        case "canceled": return "已取消"
        default: return status ?? ""
        }
    }
}

public struct DownloadSettings: Codable, Sendable {
    public var downloadDir: String = ""
    public var maxConcurrent: Int = 2
    public var threadsPerTask: Int = 4
    public var speedLimitKbps: Int = 0
    public var preferredQuality: String = "1080p"
    public var autoRetryCount: Int = 3
    public var createSeriesSubdir: Bool = true
    public var notifyOnComplete: Bool = true
    public var autoResumeOnStart: Bool = true

    public init() {}
}

private struct DownloadListResponse: Codable {
    var items: [DownloadTaskItem]
}

public extension CatalogService {
    func downloadList() throws -> [DownloadTaskItem] {
        let obj = try raw("download.list")
        let data = try JSONSerialization.data(withJSONObject: obj)
        return (try? JSONDecoder().decode(DownloadListResponse.self, from: data))?.items ?? []
    }

    func downloadSettings() throws -> DownloadSettings {
        let obj = try raw("download.settings.get")
        let data = try JSONSerialization.data(withJSONObject: obj)
        return (try? JSONDecoder().decode(DownloadSettings.self, from: data)) ?? DownloadSettings()
    }

    @discardableResult
    func downloadSetSettings(_ settings: DownloadSettings) throws -> DownloadSettings {
        let data = try JSONEncoder().encode(settings)
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        _ = try raw("download.settings.set", params: obj)
        return try downloadSettings()
    }

    func downloadAddBatch(items: [[String: Any]]) throws -> Int {
        let obj = try raw("download.add_batch", params: ["items": items])
        return (obj["count"] as? Int) ?? (obj["count"] as? NSNumber)?.intValue ?? 0
    }

    func downloadAction(id: String, action: String, removeFile: Bool = false) throws {
        _ = try raw("download.action", params: ["id": id, "action": action, "removeFile": removeFile])
    }

    func downloadDeleteBatch(ids: [String], removeFile: Bool = false) throws {
        _ = try raw("download.delete_batch", params: ["ids": ids, "removeFile": removeFile])
    }

    func downloadOpen(id: String) throws {
        _ = try raw("download.open", params: ["id": id])
    }

    /// 把同一剧集已完成的分集无损拼接为单个 +faststart MP4（core 原生重封装/ffmpeg）。
    func downloadMerge(seriesId: String, outputName: String? = nil,
                       engine: String? = nil, progressToken: String? = nil) throws -> [String: Any] {
        var params: [String: Any] = ["seriesId": seriesId]
        if let outputName, !outputName.isEmpty { params["outputName"] = outputName }
        if let engine, !engine.isEmpty { params["engine"] = engine }
        if let progressToken, !progressToken.isEmpty { params["progressToken"] = progressToken }
        return try raw("download.merge", params: params)
    }

    func downloadMergeStatus(progressToken: String) throws -> [String: Any] {
        try raw("download.merge.status", params: ["progressToken": progressToken])
    }
}
