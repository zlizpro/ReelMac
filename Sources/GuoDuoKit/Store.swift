import Foundation

/// 收藏 / 观看历史的本地镜像，字段与核心 `history.list` / `favorites.list` 的 Entry 对应。
/// 本地先落地零网络等待，登录后由核心云端同步；未登录时核心的 `progress.report` 会记本地历史。
public struct LibraryEntry: Codable, Identifiable, Sendable {
    public var seriesId: String = ""
    public var title: String = ""
    public var cover: String = ""
    public var vid: String = ""
    public var desc: String = ""
    public var publishText: String = ""
    public var episodeIndex: Int = 0
    public var episodeCount: Int = 0
    public var positionMs: Int = 0
    public var durationMs: Int = 0
    public var time: Int64 = 0
    public var watchedMs: Int64 = 0
    public var progressTime: Int64 = 0

    public var id: String { seriesId }

    enum CodingKeys: String, CodingKey {
        case seriesId, title, cover, vid, desc, publishText
        case episodeIndex, episodeCount, positionMs, durationMs
        case time, watchedMs, progressTime
    }

    public init(seriesId: String = "", title: String = "", cover: String = "", vid: String = "",
                episodeIndex: Int = 0, episodeCount: Int = 0, positionMs: Int = 0,
                durationMs: Int = 0, time: Int64 = 0) {
        self.seriesId = seriesId
        self.title = title
        self.cover = cover
        self.vid = vid
        self.episodeIndex = episodeIndex
        self.episodeCount = episodeCount
        self.positionMs = positionMs
        self.durationMs = durationMs
        self.time = time
    }

    /// 从核心 action 返回的 JSON 字典构造，容错各种数字类型（NSNumber / Int / Double / String）。
    public init?(dict: [String: Any]) {
        seriesId = (dict["seriesId"] as? String) ?? (dict["id"] as? String) ?? ""
        if seriesId.isEmpty { return nil }
        title = (dict["title"] as? String) ?? ""
        cover = (dict["cover"] as? String) ?? ""
        vid = (dict["vid"] as? String) ?? ""
        desc = (dict["desc"] as? String) ?? ""
        publishText = (dict["publishText"] as? String) ?? ""
        episodeIndex = Self.int(dict["episodeIndex"]) ?? Self.int(dict["index"]) ?? 0
        episodeCount = Self.int(dict["episodeCount"]) ?? Self.int(dict["total"]) ?? 0
        positionMs = Self.int(dict["positionMs"]) ?? 0
        durationMs = Self.int(dict["durationMs"]) ?? 0
        time = Self.int64(dict["time"]) ?? 0
        watchedMs = Self.int64(dict["watchedMs"]) ?? 0
        progressTime = Self.int64(dict["progressTime"]) ?? time
    }

    private static func int(_ value: Any?) -> Int? {
        if let v = value as? Int { return v }
        if let v = value as? NSNumber { return v.intValue }
        if let v = value as? String { return Int(v) }
        return nil
    }

    private static func int64(_ value: Any?) -> Int64? {
        if let v = value as? Int64 { return v }
        if let v = value as? NSNumber { return v.int64Value }
        if let v = value as? Int { return Int64(v) }
        if let v = value as? String { return Int64(v) }
        return nil
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seriesId = (try? c.decode(String.self, forKey: .seriesId)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        cover = (try? c.decode(String.self, forKey: .cover)) ?? ""
        vid = (try? c.decode(String.self, forKey: .vid)) ?? ""
        desc = (try? c.decode(String.self, forKey: .desc)) ?? ""
        publishText = (try? c.decode(String.self, forKey: .publishText)) ?? ""
        episodeIndex = (try? c.decode(Int.self, forKey: .episodeIndex)) ?? 0
        episodeCount = (try? c.decode(Int.self, forKey: .episodeCount)) ?? 0
        positionMs = (try? c.decode(Int.self, forKey: .positionMs)) ?? 0
        durationMs = (try? c.decode(Int.self, forKey: .durationMs)) ?? 0
        time = (try? c.decode(Int64.self, forKey: .time)) ?? 0
        watchedMs = (try? c.decode(Int64.self, forKey: .watchedMs)) ?? 0
        progressTime = (try? c.decode(Int64.self, forKey: .progressTime)) ?? 0
    }
}

/// 可持久化的应用设置，对齐原版 SharedPreferences 的关键项。
/// 按剧集记忆的跳过片头/片尾秒数。
public struct EpisodeSkipSettings: Codable, Equatable, Sendable {
    public var introSeconds: Double = 0
    public var outroSeconds: Double = 0

    public init(introSeconds: Double = 0, outroSeconds: Double = 0) {
        self.introSeconds = introSeconds
        self.outroSeconds = outroSeconds
    }
}

public struct AppPreferences: Codable, Sendable {
    public var quality: String = "720p"
    public var autoplayNext: Bool = true
    public var singleLoop: Bool = false
    public var themeMode: Int = 1                  // 0 跟随系统 / 1 浅色 / 2 深色 / 3 按时间段
    public var homePreview: Bool = true            // 专辑架静音预告
    public var ambientLevel: Int = 0               // 0 关闭 / 1 弱 / 2 中 / 3 强（桌面端默认关）
    public var danmakuEnabled: Bool = true
    public var danmakuSpeedIndex: Int = 1
    public var danmakuSizeIndex: Int = 1
    public var danmakuAlphaIndex: Int = 2
    public var danmakuLineIndex: Int = 0
    public var danmakuPositionIndex: Int = 0
    public var careRemindOn: Bool = true           // 累计观看每 60 分钟提醒
    public var clockMode: Int = 0                  // 0 关闭 / 1 一直显示 / 2 每30分 / 3 每60分
    public var restOn: Bool = false
    public var restStart: Int = 23 * 60 + 30       // 默认 23:30
    public var restEnd: Int = 7 * 60               // 次日 07:00
    public var restWarnSeconds: Int = 60
    public var speedLocked: Bool = false           // 换集保持倍速
    public var playSpeed: Float = 1.0
    public var playbackSpeed: Float = 1.0
    public var sleepTimerMinutes: Int = 0          // 定时停止（0 关闭）
    public var usageConsent: Bool = false          // 首次使用须知同意门
    public var gaplessPlayback: Bool = true        // 预加载下一集无缝连播
    public var autoRestartOnCoreUpdate: Bool = true // Core 热更就绪后 5 秒自动重启
    public var skipBySeries: [String: EpisodeSkipSettings] = [:] // 按剧记忆片头/片尾跳过
    public var videoFitMode: Int = 0               // 0 适应窗口 / 1 铺满裁切 / 2 虚化氛围
    public var videoRotation: Int = 0              // 0/1/2/3 = 0°/90°/180°/270°
    public var sourcePolicyURL: String = "https://zlizpro.github.io/ReelMac/source-policy.json" // 远程签名片源策略地址（空则只用内置/本地策略）
    public var mergeEpisodes: Bool = false          // 多集合一：本季连续时间轴连播
    public var castReceiverEnabled: Bool = true     // DLNA 投屏接收开关
    public var castReceiverName: String = ""        // 空则使用 幕客(主机名)
    public var castPairedDevices: [CastPairedDevice] = []

    enum CodingKeys: String, CodingKey {
        case quality, autoplayNext, singleLoop, themeMode, homePreview, ambientLevel
        case danmakuEnabled, danmakuSpeedIndex, danmakuSizeIndex, danmakuAlphaIndex
        case danmakuLineIndex, danmakuPositionIndex
        case careRemindOn, clockMode, restOn, restStart, restEnd, restWarnSeconds
        case speedLocked, playSpeed, playbackSpeed
        case sleepTimerMinutes, usageConsent, gaplessPlayback, autoRestartOnCoreUpdate
        case skipBySeries, videoFitMode, videoRotation
        case sourcePolicyURL
        case mergeEpisodes
        case castReceiverEnabled, castReceiverName, castPairedDevices
    }

    public init() {}

    /// 旧版 library.json 没有新字段时使用默认值，避免整份设置解码失败。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        quality = (try? c.decodeIfPresent(String.self, forKey: .quality)) ?? "720p"
        autoplayNext = (try? c.decodeIfPresent(Bool.self, forKey: .autoplayNext)) ?? true
        singleLoop = (try? c.decodeIfPresent(Bool.self, forKey: .singleLoop)) ?? false
        themeMode = (try? c.decodeIfPresent(Int.self, forKey: .themeMode)) ?? 1
        homePreview = (try? c.decodeIfPresent(Bool.self, forKey: .homePreview)) ?? true
        ambientLevel = (try? c.decodeIfPresent(Int.self, forKey: .ambientLevel)) ?? 0
        danmakuEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .danmakuEnabled)) ?? true
        danmakuSpeedIndex = (try? c.decodeIfPresent(Int.self, forKey: .danmakuSpeedIndex)) ?? 1
        danmakuSizeIndex = (try? c.decodeIfPresent(Int.self, forKey: .danmakuSizeIndex)) ?? 1
        danmakuAlphaIndex = (try? c.decodeIfPresent(Int.self, forKey: .danmakuAlphaIndex)) ?? 2
        danmakuLineIndex = (try? c.decodeIfPresent(Int.self, forKey: .danmakuLineIndex)) ?? 0
        danmakuPositionIndex = (try? c.decodeIfPresent(Int.self, forKey: .danmakuPositionIndex)) ?? 0
        careRemindOn = (try? c.decodeIfPresent(Bool.self, forKey: .careRemindOn)) ?? true
        clockMode = (try? c.decodeIfPresent(Int.self, forKey: .clockMode)) ?? 0
        restOn = (try? c.decodeIfPresent(Bool.self, forKey: .restOn)) ?? false
        restStart = (try? c.decodeIfPresent(Int.self, forKey: .restStart)) ?? (23 * 60 + 30)
        restEnd = (try? c.decodeIfPresent(Int.self, forKey: .restEnd)) ?? (7 * 60)
        restWarnSeconds = (try? c.decodeIfPresent(Int.self, forKey: .restWarnSeconds)) ?? 60
        speedLocked = (try? c.decodeIfPresent(Bool.self, forKey: .speedLocked)) ?? false
        playSpeed = (try? c.decodeIfPresent(Float.self, forKey: .playSpeed)) ?? 1.0
        playbackSpeed = (try? c.decodeIfPresent(Float.self, forKey: .playbackSpeed)) ?? 1.0
        sleepTimerMinutes = (try? c.decodeIfPresent(Int.self, forKey: .sleepTimerMinutes)) ?? 0
        usageConsent = (try? c.decodeIfPresent(Bool.self, forKey: .usageConsent)) ?? false
        gaplessPlayback = (try? c.decodeIfPresent(Bool.self, forKey: .gaplessPlayback)) ?? true
        autoRestartOnCoreUpdate = (try? c.decodeIfPresent(Bool.self, forKey: .autoRestartOnCoreUpdate)) ?? true
        skipBySeries = (try? c.decodeIfPresent([String: EpisodeSkipSettings].self, forKey: .skipBySeries)) ?? [:]
        videoFitMode = (try? c.decodeIfPresent(Int.self, forKey: .videoFitMode)) ?? 0
        videoRotation = (try? c.decodeIfPresent(Int.self, forKey: .videoRotation)) ?? 0
        sourcePolicyURL = (try? c.decodeIfPresent(String.self, forKey: .sourcePolicyURL))
            ?? "https://zlizpro.github.io/ReelMac/source-policy.json"
        mergeEpisodes = (try? c.decodeIfPresent(Bool.self, forKey: .mergeEpisodes)) ?? false
        castReceiverEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .castReceiverEnabled)) ?? true
        castReceiverName = (try? c.decodeIfPresent(String.self, forKey: .castReceiverName)) ?? ""
        castPairedDevices = (try? c.decodeIfPresent([CastPairedDevice].self, forKey: .castPairedDevices)) ?? []
    }
}

/// 本地收藏 / 历史 / 设置仓库：线程安全，原子落盘，权限 0600。
/// 应用数据目录：首次启动时把旧名 GuoDuoMac 的数据整体迁移到 ReelMac，
/// 保证收藏、历史、观看进度、遥控授权与核心数据不因改名丢失。
public enum AppPaths {
    public static let folderName = "ReelMac"
    private static let legacyFolderName = "GuoDuoMac"

    /// 测试/调试用：非 nil 时 supportDirectory() 直接返回该目录（不做旧目录迁移，不碰真实用户数据）。
    /// 只通过 `withSupportDirectoryOverride` 临时注入，内部加锁保证读取原子性。
    private static let overrideLock = NSLock()
    private static var overrideDirectory: URL? {
        get { overrideLock.lock(); defer { overrideLock.unlock() }; return _overrideDirectory }
        set { overrideLock.lock(); _overrideDirectory = newValue; overrideLock.unlock() }
    }
    private static var _overrideDirectory: URL?

    /// 测试专用：在作用域内把数据目录指向 `directory`，退出时自动恢复。
    static func withSupportDirectoryOverride<T>(_ directory: URL?, _ body: () throws -> T) rethrows -> T {
        let prev = overrideDirectory
        overrideDirectory = directory
        defer { overrideDirectory = prev }
        return try body()
    }

    public static func supportDirectory() -> URL {
        if let override = overrideDirectory {
            try? FileManager.default.createDirectory(at: override, withIntermediateDirectories: true)
            return override
        }
        if let env = ProcessInfo.processInfo.environment["REELMAC_SUPPORT_DIR"], !env.isEmpty {
            let dir = URL(fileURLWithPath: env, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let newDir = support.appendingPathComponent(folderName, isDirectory: true)
        let oldDir = support.appendingPathComponent(legacyFolderName, isDirectory: true)
        let fm = FileManager.default
        if !fm.fileExists(atPath: newDir.path), fm.fileExists(atPath: oldDir.path) {
            try? fm.moveItem(at: oldDir, to: newDir)
        }
        try? fm.createDirectory(at: newDir, withIntermediateDirectories: true)
        return newDir
    }

    /// 幕客默认下载目录：~/Downloads/幕客（不再沿用上游 core 的 Lvguo/muke 默认路径）。
    public static func defaultDownloadDirectory() -> String {
        let fm = FileManager.default
        let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        return downloads.appendingPathComponent("幕客", isDirectory: true).path
    }

    /// 旧版/上游默认目录，首次加载下载设置时迁移到幕客目录。
    public static func isLegacyDownloadDirectory(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let fm = FileManager.default
        let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        let legacy = ["Lvguo", "lvguo", "muke", "Muke", "GuoDuo", "guoduo"].map {
            downloads.appendingPathComponent($0, isDirectory: true).path
        }
        return legacy.contains(trimmed)
    }
}

public final class LocalStore {
    public static let shared = LocalStore()

    private struct Snapshot: Codable {
        var fav: [LibraryEntry] = []
        var history: [LibraryEntry] = []
        var prefs: AppPreferences = AppPreferences()
        var historyDeletedAt: [String: Int64] = [:]

        enum CodingKeys: String, CodingKey { case fav, history, prefs, historyDeletedAt }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            fav = (try? c.decodeIfPresent([LibraryEntry].self, forKey: .fav)) ?? []
            history = (try? c.decodeIfPresent([LibraryEntry].self, forKey: .history)) ?? []
            prefs = (try? c.decodeIfPresent(AppPreferences.self, forKey: .prefs)) ?? AppPreferences()
            historyDeletedAt = (try? c.decodeIfPresent([String: Int64].self, forKey: .historyDeletedAt)) ?? [:]
        }
    }

    private let lock = NSLock()
    private let fileURL: URL
    private let backupURL: URL
    private let legacyFileURL: URL
    private let legacyBackupURL: URL
    private let db: LocalDatabase
    private var snapshot = Snapshot()
    private var primaryValid = true

    public init(dataDir: String? = nil) {
        let base: URL
        if let dataDir {
            base = URL(fileURLWithPath: dataDir, isDirectory: true)
        } else {
            base = AppPaths.supportDirectory()
        }
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("app-state.json")
        backupURL = base.appendingPathComponent("app-state.json.bak")
        // 旧版本幕客快照曾与内核加密库的 library.json 重名；保留只读探测用于迁移，
        // 但不再写入 library.json（那是核心的加密数据文件）。
        legacyFileURL = base.appendingPathComponent("library.json")
        legacyBackupURL = base.appendingPathComponent("library.json.bak")
        db = LocalDatabase(directory: base)
        load()
    }

    // MARK: - 收藏

    public func isFavorite(_ id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return snapshot.fav.contains { $0.seriesId == id }
    }

    public func favorites() -> [LibraryEntry] {
        lock.lock(); defer { lock.unlock() }
        return snapshot.fav
    }

    /// 本地立刻生效；云端结果回来后由 `replaceCloudFavorites` 覆盖，避免旧回包回滚用户意图。
    public func setFavorite(_ id: String, enabled: Bool, entry: LibraryEntry? = nil) {
        lock.lock(); defer { lock.unlock() }
        snapshot.fav.removeAll { $0.seriesId == id }
        if enabled {
            var e = entry ?? LibraryEntry()
            e.seriesId = id
            if e.time == 0 { e.time = Int64(Date().timeIntervalSince1970 * 1000) }
            snapshot.fav.insert(e, at: 0)
        }
        persistLocked()
    }

    /// 从本地备份恢复收藏 / 历史 / 偏好（不涉及账号登录和云端）。
    public func restoreBackup(favorites: [LibraryEntry], history: [LibraryEntry], prefs: AppPreferences) {
        lock.lock(); defer { lock.unlock() }
        snapshot.fav = favorites
        snapshot.history = history
        snapshot.prefs = prefs
        persistLocked()
    }

    public func clearLibrary() {
        lock.lock(); defer { lock.unlock() }
        snapshot.fav = []
        snapshot.history = []
        snapshot.historyDeletedAt = [:]
        persistLocked()
    }

    public func replaceCloudFavorites(_ items: [LibraryEntry]) {
        lock.lock(); defer { lock.unlock() }
        snapshot.fav = items
        persistLocked()
    }

    // MARK: - 历史与进度

    public func history() -> [LibraryEntry] {
        lock.lock(); defer { lock.unlock() }
        return snapshot.history
    }

    public func watched(_ id: String) -> LibraryEntry? {
        lock.lock(); defer { lock.unlock() }
        return snapshot.history.first { $0.seriesId == id }
    }

    /// 记录本地进度；`progressTime` 与收藏时间分开，避免播放把收藏排序顶乱。
    public func recordProgress(_ entry: LibraryEntry, force: Bool = false) {
        guard !entry.seriesId.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        var e = entry
        if e.time == 0 { e.time = now }
        e.progressTime = now
        snapshot.historyDeletedAt.removeValue(forKey: e.seriesId)
        if let idx = snapshot.history.firstIndex(where: { $0.seriesId == e.seriesId }) {
            let old = snapshot.history[idx]
            // 冲突合并：只接受更靠后的集数，或同集更靠后的播放位置
            let newer = force || e.episodeIndex > old.episodeIndex ||
                        (e.episodeIndex == old.episodeIndex && e.positionMs >= old.positionMs)
            if newer {
                e.watchedMs = max(old.watchedMs, e.watchedMs)
                snapshot.history[idx] = e
            }
        } else {
            snapshot.history.insert(e, at: 0)
        }
        if snapshot.history.count > 10_000 { snapshot.history.removeLast(snapshot.history.count - 10_000) }
        persistLocked()
    }

    public func replaceCloudHistory(_ items: [LibraryEntry]) {
        lock.lock(); defer { lock.unlock() }
        // 云端与本地按 progressTime 合并，保留仅本地存在的条目
        var merged: [String: LibraryEntry] = [:]
        for e in snapshot.history { merged[e.seriesId] = e }
        for e in items {
            if let deletedAt = snapshot.historyDeletedAt[e.seriesId] {
                // 云端口径的 progressTime 可能是秒或毫秒，统一比较；删除前的旧记录不复活
                let cloudMs = e.progressTime > 10_000_000_000 ? e.progressTime : e.progressTime * 1000
                if cloudMs <= deletedAt { continue }
                snapshot.historyDeletedAt.removeValue(forKey: e.seriesId)
            }
            if let old = merged[e.seriesId], old.progressTime > e.progressTime { continue }
            merged[e.seriesId] = e
        }
        snapshot.history = merged.values.sorted { $0.progressTime > $1.progressTime }
        persistLocked()
    }

    public func deleteHistory(_ id: String) {
        lock.lock(); defer { lock.unlock() }
        snapshot.history.removeAll { $0.seriesId == id }
        snapshot.historyDeletedAt[id] = Int64(Date().timeIntervalSince1970 * 1000)
        persistLocked()
    }

    public func historyDeletedAt(_ id: String) -> Int64? {
        lock.lock(); defer { lock.unlock() }
        return snapshot.historyDeletedAt[id]
    }

    public func completed(_ id: String, knownEpisodeCount: Int? = nil) -> Bool {
        lock.lock(); defer { lock.unlock() }
        for e in snapshot.fav + snapshot.history where e.seriesId == id {
            if e.episodeCount > 0, e.episodeIndex >= e.episodeCount { return true }
            if let total = knownEpisodeCount, total > 0, e.episodeIndex >= total { return true }
        }
        return false
    }

    public func resumePosition(_ id: String) -> (episodeIndex: Int, positionMs: Int)? {
        lock.lock(); defer { lock.unlock() }
        guard let e = snapshot.history.first(where: { $0.seriesId == id }),
              e.positionMs > 0, e.durationMs <= 0 || e.positionMs < e.durationMs - 3000 else { return nil }
        return (e.episodeIndex, e.positionMs)
    }

    // MARK: - 设置

    public var prefs: AppPreferences {
        get { lock.lock(); defer { lock.unlock() }; return snapshot.prefs }
        set {
            lock.lock(); defer { lock.unlock() }
            snapshot.prefs = newValue
            persistLocked()
        }
    }

    public func updatePrefs(_ mutate: (inout AppPreferences) -> Void) {
        lock.lock(); defer { lock.unlock() }
        mutate(&snapshot.prefs)
        persistLocked()
    }

    // MARK: - 持久化

    private func load() {
        let fm = FileManager.default
        let decoder = JSONDecoder()
        // 1. SQLite WAL 为主存储；成功即用，并修复缺失/损坏的 JSON 镜像。
        if let data = db.read("app_state"),
           let decoded = try? decoder.decode(Snapshot.self, from: data) {
            snapshot = decoded
            primaryValid = true
            let mirrorOK = (try? Data(contentsOf: fileURL))
                .flatMap { try? decoder.decode(Snapshot.self, from: $0) } != nil
            if !mirrorOK {
                try? data.write(to: fileURL, options: .atomic)
                try? data.write(to: backupURL, options: .atomic)
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupURL.path)
            }
            return
        }
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? decoder.decode(Snapshot.self, from: data) {
            snapshot = decoded
            primaryValid = true
            _ = db.write("app_state", data)
            if let backupData = try? Data(contentsOf: backupURL),
               (try? decoder.decode(Snapshot.self, from: backupData)) != nil {
                return
            }
            try? data.write(to: backupURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupURL.path)
            return
        }
        // 主文件缺失/损坏：先从新备份恢复。
        if let data = try? Data(contentsOf: backupURL),
           let decoded = try? decoder.decode(Snapshot.self, from: data) {
            snapshot = decoded
            _ = db.write("app_state", data)
            try? data.write(to: fileURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            primaryValid = true
            return
        }
        // 从旧版 library.json / library.json.bak 迁移（只接受 JSON 快照；核心的 LVG1 密文跳过）。
        for candidate in [legacyFileURL, legacyBackupURL] {
            guard let data = try? Data(contentsOf: candidate),
                  let decoded = try? decoder.decode(Snapshot.self, from: data) else { continue }
            snapshot = decoded
            _ = db.write("app_state", data)
            try? data.write(to: fileURL, options: .atomic)
            try? data.write(to: backupURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupURL.path)
            primaryValid = true
            return
        }
        snapshot = Snapshot()
        primaryValid = !fm.fileExists(atPath: fileURL.path)
    }

    private func persistLocked() {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        let fm = FileManager.default
        // SQLite WAL 先落盘（主存储），JSON 作为可读镜像与调试备份。
        _ = db.write("app_state", data)
        if primaryValid, fm.fileExists(atPath: fileURL.path) {
            try? fm.removeItem(at: backupURL)
            try? fm.copyItem(at: fileURL, to: backupURL)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupURL.path)
        }
        try? data.write(to: fileURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        primaryValid = true
    }
}
