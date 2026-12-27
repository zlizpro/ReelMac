import Foundation

/// core.update.status / check / channel / rollback 的返回快照。
public struct CoreUpdateStatus: Codable, Sendable {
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
