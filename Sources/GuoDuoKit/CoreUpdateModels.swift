import Foundation

/// core.update.status / check / channel / rollback 的返回快照。
public struct CoreUpdateStatus: Codable, Sendable, Equatable {
    public var mode: String?
    public var customUrl: String?
    public var defaultUrl: String?
    public var effectiveUrl: String?
    public var currentVersion: String?
    public var abiVersion: Int?
    public var target: String?
    public var filename: String?
    public var hotPath: String?
    public var stagedExists: Bool?
    public var stagedVersion: String?
    public var latestVersion: String?
    public var latestNotes: String?
    public var updateAvailable: Bool?
    public var restartRequired: Bool?
    public var lastCheckAt: Int64?
    public var lastError: String?

    public var modeLabel: String {
        switch (mode ?? "").lowercased() {
        case "custom": return "自建渠道"
        case "disabled": return "关闭更新"
        default: return "官方签名源"
        }
    }

    /// 热更已下载、但当前进程仍在使用旧库，需要重启才生效。
    public var isRestartReady: Bool {
        let staged = (stagedVersion ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !staged.isEmpty else { return false }
        if restartRequired == true { return true }
        return staged != (currentVersion ?? "")
    }

    public var readyVersion: String {
        let staged = (stagedVersion ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !staged.isEmpty { return staged }
        return (latestVersion ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum CoreUpdateCadence {
    public static let interval: TimeInterval = 6 * 60 * 60

    public static func shouldCheck(lastCheckAt: Int64?, now: Date = Date()) -> Bool {
        guard let last = lastCheckAt, last > 0 else { return true }
        let nowSec = Int64(now.timeIntervalSince1970)
        guard nowSec >= last else { return false }
        return nowSec - last >= Int64(interval)
    }
}

public extension CatalogService {
    func coreUpdateStatus() throws -> CoreUpdateStatus {
        try call("core.update.status", as: CoreUpdateStatus.self)
    }

    func coreUpdateCheck(autoDownload: Bool = true) throws -> CoreUpdateStatus {
        try call("core.update.check", params: ["autoDownload": autoDownload], as: CoreUpdateStatus.self)
    }

    func coreUpdateChannel(mode: String, customUrl: String? = nil) throws -> CoreUpdateStatus {
        var params: [String: Any] = ["mode": mode]
        if let customUrl { params["customUrl"] = customUrl }
        return try call("core.update.channel", params: params, as: CoreUpdateStatus.self)
    }

    func coreUpdateRollback() throws -> CoreUpdateStatus {
        try call("core.update.rollback", as: CoreUpdateStatus.self)
    }
}
