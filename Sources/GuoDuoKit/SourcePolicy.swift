import CryptoKit
import Foundation

/// 结构化片源策略（西饭 / 河马），只包含请求入口与请求头，不执行任何远程脚本。
public struct SourcePolicyPayload: Codable, Equatable, Sendable {
    public var schema: Int
    public var version: Int
    public var issuedAt: String?
    public var expiresAt: String?
    public var xifan: XifanPolicy
    public var hema: HemaPolicy
    public var xifanTitleConflicts: [String: [String]]?

    public init(schema: Int = 1, version: Int, issuedAt: String? = nil, expiresAt: String? = nil,
                xifan: XifanPolicy = XifanPolicy(), hema: HemaPolicy = HemaPolicy(),
                xifanTitleConflicts: [String: [String]]? = nil) {
        self.schema = schema
        self.version = version
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
        self.xifan = xifan
        self.hema = hema
        self.xifanTitleConflicts = xifanTitleConflicts
    }

    enum CodingKeys: String, CodingKey {
        case schema, version, issuedAt, expiresAt, xifan, hema, xifanTitleConflicts
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = (try? c.decodeIfPresent(Int.self, forKey: .schema)) ?? 1
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        issuedAt = try? c.decodeIfPresent(String.self, forKey: .issuedAt)
        expiresAt = try? c.decodeIfPresent(String.self, forKey: .expiresAt)
        xifan = (try? c.decodeIfPresent(XifanPolicy.self, forKey: .xifan)) ?? XifanPolicy()
        hema = (try? c.decodeIfPresent(HemaPolicy.self, forKey: .hema)) ?? HemaPolicy()
        xifanTitleConflicts = try? c.decodeIfPresent([String: [String]].self, forKey: .xifanTitleConflicts)
    }
}

public struct XifanPolicy: Codable, Equatable, Sendable {
    public var baseURL: String
    public var portalPath: String
    public var searchPath: String
    public var detailPath: String
    public var versionParam: String
    public var androidVersionCode: String
    public var userAgent: String
    public var accept: String
    public var mediaUserAgent: String
    public var mediaReferer: String

    public init(baseURL: String = "https://xifan-api-cn.youlishipin.com",
                portalPath: String = "/xifan/drama/portalPage",
                searchPath: String = "/xifan/search/getSearchList",
                detailPath: String = "/xifan/drama/getDuanjuInfo",
                versionParam: String = "2001001",
                androidVersionCode: String = "28",
                userAgent: String = "Mozilla/5.0",
                accept: String = "application/json",
                mediaUserAgent: String = "Mozilla/5.0",
                mediaReferer: String = "") {
        self.baseURL = baseURL; self.portalPath = portalPath; self.searchPath = searchPath
        self.detailPath = detailPath; self.versionParam = versionParam
        self.androidVersionCode = androidVersionCode; self.userAgent = userAgent; self.accept = accept
        self.mediaUserAgent = mediaUserAgent; self.mediaReferer = mediaReferer
    }

    enum CodingKeys: String, CodingKey {
        case baseURL, portalPath, searchPath, detailPath, versionParam, androidVersionCode, userAgent, accept
        case mediaUserAgent, mediaReferer
    }

    public init(from decoder: Decoder) throws {
        let d = XifanPolicy()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        baseURL = (try? c.decodeIfPresent(String.self, forKey: .baseURL)) ?? d.baseURL
        portalPath = (try? c.decodeIfPresent(String.self, forKey: .portalPath)) ?? d.portalPath
        searchPath = (try? c.decodeIfPresent(String.self, forKey: .searchPath)) ?? d.searchPath
        detailPath = (try? c.decodeIfPresent(String.self, forKey: .detailPath)) ?? d.detailPath
        versionParam = (try? c.decodeIfPresent(String.self, forKey: .versionParam)) ?? d.versionParam
        androidVersionCode = (try? c.decodeIfPresent(String.self, forKey: .androidVersionCode)) ?? d.androidVersionCode
        userAgent = (try? c.decodeIfPresent(String.self, forKey: .userAgent)) ?? d.userAgent
        accept = (try? c.decodeIfPresent(String.self, forKey: .accept)) ?? d.accept
        mediaUserAgent = (try? c.decodeIfPresent(String.self, forKey: .mediaUserAgent)) ?? d.mediaUserAgent
        mediaReferer = (try? c.decodeIfPresent(String.self, forKey: .mediaReferer)) ?? d.mediaReferer
    }
}

public struct HemaPolicy: Codable, Equatable, Sendable {
    public var baseURL: String
    public var browsePath: String
    public var dramaPathPrefix: String
    public var searchPath: String
    public var pname: String
    public var userAgent: String
    public var searchUserAgent: String
    public var accept: String
    public var mediaUserAgent: String
    public var mediaReferer: String

    public init(baseURL: String = "https://www.kuaikaw.cn",
                browsePath: String = "/browse",
                dramaPathPrefix: String = "/drama/",
                searchPath: String = "/seo/video/6007",
                pname: String = "www.kuaikaw.cn",
                userAgent: String = "Mozilla/5.0 (Linux; Android 10; TV) AppleWebKit/537.36 Chrome/120 Safari/537.36",
                searchUserAgent: String = "Mozilla/5.0",
                accept: String = "text/html",
                mediaUserAgent: String = "Mozilla/5.0",
                mediaReferer: String = "") {
        self.baseURL = baseURL; self.browsePath = browsePath; self.dramaPathPrefix = dramaPathPrefix
        self.searchPath = searchPath; self.pname = pname; self.userAgent = userAgent
        self.searchUserAgent = searchUserAgent; self.accept = accept
        self.mediaUserAgent = mediaUserAgent; self.mediaReferer = mediaReferer
    }

    enum CodingKeys: String, CodingKey {
        case baseURL, browsePath, dramaPathPrefix, searchPath, pname, userAgent, searchUserAgent, accept
        case mediaUserAgent, mediaReferer
    }

    public init(from decoder: Decoder) throws {
        let d = HemaPolicy()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        baseURL = (try? c.decodeIfPresent(String.self, forKey: .baseURL)) ?? d.baseURL
        browsePath = (try? c.decodeIfPresent(String.self, forKey: .browsePath)) ?? d.browsePath
        dramaPathPrefix = (try? c.decodeIfPresent(String.self, forKey: .dramaPathPrefix)) ?? d.dramaPathPrefix
        searchPath = (try? c.decodeIfPresent(String.self, forKey: .searchPath)) ?? d.searchPath
        pname = (try? c.decodeIfPresent(String.self, forKey: .pname)) ?? d.pname
        userAgent = (try? c.decodeIfPresent(String.self, forKey: .userAgent)) ?? d.userAgent
        searchUserAgent = (try? c.decodeIfPresent(String.self, forKey: .searchUserAgent)) ?? d.searchUserAgent
        accept = (try? c.decodeIfPresent(String.self, forKey: .accept)) ?? d.accept
        mediaUserAgent = (try? c.decodeIfPresent(String.self, forKey: .mediaUserAgent)) ?? d.mediaUserAgent
        mediaReferer = (try? c.decodeIfPresent(String.self, forKey: .mediaReferer)) ?? d.mediaReferer
    }
}

public struct SignedSourcePolicyEnvelope: Codable, Sendable {
    public var schema: Int
    public var payload: String
    public var sig: String
}

public struct SourcePolicyStatus: Sendable, Equatable {
    public var version: Int
    public var source: String
    public var issuedAt: String?
    public var expiresAt: String?
    public var lastError: String?
    public var canRollback: Bool
    public var xifanBase: String
    public var hemaBase: String
}

public enum SourcePolicyError: LocalizedError {
    case invalidFormat
    case unsupportedSchema
    case badSignature
    case badPayload
    case expired
    case invalidURL(String)
    case versionTooLow(current: Int, incoming: Int)
    case noBackup
    case noExportData

    public var errorDescription: String? {
        switch self {
        case .invalidFormat: return "策略包格式无效"
        case .unsupportedSchema: return "策略包 schema 不受支持"
        case .badSignature: return "策略包签名校验失败"
        case .badPayload: return "策略包内容无法解析"
        case .expired: return "策略包已过期"
        case .invalidURL(let u): return "策略包含有非法地址：\(u)"
        case .versionTooLow(let c, let i): return "策略包版本 \(i) 低于当前版本 \(c)"
        case .noBackup: return "没有可回滚的策略备份"
        case .noExportData: return "没有可导出的签名策略包"
        }
    }
}

/// 签名片源策略仓库：只接受 Ed25519 签名的结构化 JSON；
/// 加载顺序 内置签名 → 本地 current → 本地 backup；远程更新失败保留旧策略。
public final class SourcePolicyStore {
    public static let shared = SourcePolicyStore()

    public static let publicKeyBase64 = "rOH8D4Ek1HgEr1QUy925sLBuPZ6wMvY5+bWGzAIv5yw="
    private static let maxEnvelopeBytes = 256 * 1024

    public static let builtinPayload = SourcePolicyPayload(
        schema: 1, version: 1, issuedAt: "2026-12-28T00:00:00Z", expiresAt: nil
    )

    private let lock = NSLock()
    private let fileURL: URL
    private let backupURL: URL
    private var currentPayload = SourcePolicyStore.builtinPayload
    private var previousPayload: SourcePolicyPayload?
    private var sourceLabel = "内置默认"
    private var lastErrorText: String?
    private var expiredFallback = false

    private init() {
        let base = AppPaths.supportDirectory()
        fileURL = base.appendingPathComponent("source-policy.json")
        backupURL = base.appendingPathComponent("source-policy.json.bak")
        loadInitial()
    }

    // MARK: - 读取

    private func expireIfNeededLocked(now: Date = Date()) {
        guard Self.isExpired(currentPayload, now: now) else { return }
        currentPayload = Self.builtinPayload
        sourceLabel = "内置默认（策略过期回退）"
        previousPayload = nil
        expiredFallback = true
        lastErrorText = "策略包已过期，已回退内置策略"
    }

    public func snapshot() -> SourcePolicyPayload {
        lock.lock(); defer { lock.unlock() }
        expireIfNeededLocked()
        return currentPayload
    }

    public func status() -> SourcePolicyStatus {
        lock.lock(); defer { lock.unlock() }
        expireIfNeededLocked()
        let canRoll = !expiredFallback &&
            (previousPayload != nil || FileManager.default.fileExists(atPath: backupURL.path))
        return SourcePolicyStatus(
            version: currentPayload.version, source: sourceLabel,
            issuedAt: currentPayload.issuedAt, expiresAt: currentPayload.expiresAt,
            lastError: lastErrorText, canRollback: canRoll,
            xifanBase: currentPayload.xifan.baseURL, hemaBase: currentPayload.hema.baseURL
        )
    }

    public var currentVersion: Int {
        lock.lock(); defer { lock.unlock() }
        expireIfNeededLocked()
        return currentPayload.version
    }

    // MARK: - 安装 / 更新 / 回滚

    public func install(signedData: Data, source: String) throws -> SourcePolicyPayload {
        let incoming = try Self.verify(signedData)
        lock.lock(); defer { lock.unlock() }
        if incoming.version < currentPayload.version {
            throw SourcePolicyError.versionTooLow(current: currentPayload.version, incoming: incoming.version)
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: fileURL.path) {
            let oldData = try? Data(contentsOf: fileURL)
            if let oldData, (try? Self.verify(oldData)) != nil {
                try? fm.removeItem(at: backupURL)
                try? oldData.write(to: backupURL, options: .atomic)
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupURL.path)
            }
        }
        do {
            try signedData.write(to: fileURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            lastErrorText = "保存策略失败：\(error.localizedDescription)"
            throw error
        }
        if incoming.version != currentPayload.version || sourceLabel != source {
            previousPayload = currentPayload
        }
        currentPayload = incoming
        sourceLabel = source
        lastErrorText = nil
        expiredFallback = false
        return incoming
    }

    public func installFromFile(_ url: URL) throws -> SourcePolicyPayload {
        let data = try Data(contentsOf: url)
        return try install(signedData: data, source: url.lastPathComponent)
    }

    /// 远程拉取签名策略包（6 小时检查由宿主调用）；失败只记录错误并保留旧策略。
    public func refresh(urlString: String) async throws -> SourcePolicyPayload {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme == "https",
              let host = url.host, SSRFGuard.isPublicURL(url),
              await SSRFGuard.resolveAllPublic(host) else {
            throw SourcePolicyError.invalidURL(trimmed)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("ReelMac-SourcePolicy", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw OtherSourceError.upstream("策略包 HTTP 获取失败")
        }
        guard data.count <= Self.maxEnvelopeBytes else {
            throw SourcePolicyError.invalidFormat
        }
        let incoming = try Self.verify(data)
        let current = lock.withLock { currentPayload.version }
        if incoming.version <= current {
            lock.withLock { lastErrorText = nil }
            return snapshot()
        }
        return try install(signedData: data, source: "远程签名策略")
    }

    /// 导出当前生效的签名策略包（用于备份或分享给同一签名的客户端）。
    public func exportSignedData() throws -> Data {
        lock.lock(); defer { lock.unlock() }
        expireIfNeededLocked()
        if let data = try? Data(contentsOf: fileURL),
           let payload = try? Self.verify(data), payload.version == currentPayload.version {
            return data
        }
        if let url = Self.bundledEnvelopeURL(), let data = try? Data(contentsOf: url),
           let payload = try? Self.verify(data), payload.version == currentPayload.version {
            return data
        }
        throw SourcePolicyError.noExportData
    }

    public func rollback() throws -> SourcePolicyPayload {
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        // 优先用内存里的上一版；若备份文件缺失则删除当前文件，回到内置/上一版。
        if let prev = previousPayload {
            if let data = try? Data(contentsOf: backupURL) {
                try? data.write(to: fileURL, options: .atomic)
            } else {
                try? fm.removeItem(at: fileURL)
            }
            currentPayload = prev
            sourceLabel = "回滚策略"
            previousPayload = nil
            expiredFallback = false
            lastErrorText = nil
            return prev
        }
        guard let data = try? Data(contentsOf: backupURL), let prev = try? Self.verify(data) else {
            throw SourcePolicyError.noBackup
        }
        try data.write(to: fileURL, options: .atomic)
        currentPayload = prev
        sourceLabel = "回滚策略"
        expiredFallback = false
        lastErrorText = nil
        return prev
    }

    // MARK: - 加载

    private func loadInitial() {
        let fm = FileManager.default
        var best = Self.builtinPayload
        var bestSource = "内置默认"
        var prev: SourcePolicyPayload?

        // 1. 内置签名策略（应用 Resources/source-policy.json）
        if let bundled = Self.bundledEnvelopeURL(),
           let data = try? Data(contentsOf: bundled),
           let payload = try? Self.verify(data), payload.version >= best.version {
            best = payload
            bestSource = "内置签名策略"
        }
        // 2. 本地 current（校验失败则尝试 backup 回退）
        if let data = try? Data(contentsOf: fileURL) {
            do {
                let payload = try Self.verify(data)
                if payload.version >= best.version {
                    prev = best
                    best = payload
                    bestSource = "本地策略"
                }
            } catch {
                lastErrorText = error.localizedDescription
                if let backup = try? Data(contentsOf: backupURL),
                   let payload = try? Self.verify(backup), payload.version >= best.version {
                    prev = best
                    best = payload
                    bestSource = "备份回滚"
                    try? backup.write(to: fileURL, options: .atomic)
                    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
                }
            }
        }
        currentPayload = best
        sourceLabel = bestSource
        previousPayload = prev
    }

    private static func bundledEnvelopeURL() -> URL? {
        if let u = Bundle.module.url(forResource: "source-policy", withExtension: "json",
                                     subdirectory: "Resources") {
            return u
        }
        if let u = Bundle.main.url(forResource: "source-policy", withExtension: "json") {
            return u
        }
        return Bundle.module.url(forResource: "source-policy", withExtension: "json")
    }

    // MARK: - 校验

    public static func verify(_ signedData: Data) throws -> SourcePolicyPayload {
        guard signedData.count <= maxEnvelopeBytes else { throw SourcePolicyError.invalidFormat }
        let decoder = JSONDecoder()
        guard let env = try? decoder.decode(SignedSourcePolicyEnvelope.self, from: signedData) else {
            throw SourcePolicyError.invalidFormat
        }
        guard env.schema == 1 else { throw SourcePolicyError.unsupportedSchema }
        guard let payloadData = Data(base64Encoded: env.payload),
              let sigData = Data(base64Encoded: env.sig),
              let pubData = Data(base64Encoded: publicKeyBase64),
              let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: pubData) else {
            throw SourcePolicyError.invalidFormat
        }
        guard pub.isValidSignature(sigData, for: payloadData) else {
            throw SourcePolicyError.badSignature
        }
        guard let payload = try? decoder.decode(SourcePolicyPayload.self, from: payloadData) else {
            throw SourcePolicyError.badPayload
        }
        guard payload.schema == 1 else { throw SourcePolicyError.unsupportedSchema }
        guard payload.version >= 1 else { throw SourcePolicyError.badPayload }
        try validate(payload)
        return payload
    }

    private static func validate(_ p: SourcePolicyPayload) throws {
        try validateBase(p.xifan.baseURL)
        try validateBase(p.hema.baseURL)
        for path in [p.xifan.portalPath, p.xifan.searchPath, p.xifan.detailPath] {
            guard path.hasPrefix("/"), !path.contains("://") else {
                throw SourcePolicyError.invalidURL(path)
            }
        }
        for path in [p.hema.browsePath, p.hema.dramaPathPrefix, p.hema.searchPath] {
            guard path.hasPrefix("/"), !path.contains("://") else {
                throw SourcePolicyError.invalidURL(path)
            }
        }
        if let exp = p.expiresAt, !exp.isEmpty {
            guard let date = expiryDate(exp) else { throw SourcePolicyError.badPayload }
            guard date > Date() else { throw SourcePolicyError.expired }
        }
    }

    static func expiryDate(_ raw: String?) -> Date? {
        guard let exp = raw, !exp.isEmpty else { return nil }
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        day.timeZone = TimeZone(secondsFromGMT: 0)
        return isoFrac.date(from: exp) ?? isoPlain.date(from: exp) ?? day.date(from: exp)
    }

    static func isExpired(_ payload: SourcePolicyPayload, now: Date = Date()) -> Bool {
        guard let date = expiryDate(payload.expiresAt) else { return false }
        return date <= now
    }

    private static func validateBase(_ raw: String) throws {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: s), url.scheme == "https", SSRFGuard.isPublicURL(url) else {
            throw SourcePolicyError.invalidURL(raw)
        }
        // 禁止 base URL 携带 path/query/userinfo，只允许 origin。
        guard url.user == nil, url.password == nil, url.path.isEmpty || url.path == "/",
              url.query == nil, url.fragment == nil else {
            throw SourcePolicyError.invalidURL(raw)
        }
    }
}
