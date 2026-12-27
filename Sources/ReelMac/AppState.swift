import AppKit
import Foundation
import GuoDuoKit

public enum MainTab: String, CaseIterable, Identifiable {
    case home = "首页"
    case rank = "榜单"
    case category = "分类"
    case search = "搜索"
    case favorites = "收藏"
    case history = "历史"
    case appointments = "预约"
    case downloads = "下载"
    case settings = "设置"

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .home: return "house"
        case .rank: return "chart.bar"
        case .category: return "square.grid.2x2"
        case .search: return "magnifyingglass"
        case .favorites: return "heart"
        case .history: return "clock.arrow.circlepath"
        case .appointments: return "calendar"
        case .downloads: return "arrow.down.circle"
        case .settings: return "gearshape"
        }
    }
}

public enum ThemeMode: Int, CaseIterable, Identifiable {
    case system = 0, light = 1, dark = 2, timeBased = 3
    public var id: Int { rawValue }
    public var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        case .timeBased: return "按时间段"
        }
    }
}

public enum AppRoute: Hashable {
    case detail(String)
    case player(String)
    case settings
    case remoteQR
    case login
}

/// 主框架状态：串联核心、播放、遥控、本地库、关怀与导航。
@MainActor
public final class AppState: ObservableObject {
    public enum Status: Equatable {
        case idle, loading, ready, failed(String)
    }

    @Published public var status: Status = .idle
    @Published public var activeTab: MainTab = .home
    @Published public var path: [AppRoute] = []
    @Published public var home: HomeResponse?
    @Published public var rankItems: [Series] = []
    @Published public var feedItems: [Series] = []
    @Published public var detail: Detail?
    @Published public var seasons: [Season] = []
    @Published public var gears: [Gear] = []
    @Published public var danmaku: [DanmakuItem] = []
    @Published public var comments: [CommentItem] = []
    @Published public var searchQuery = ""
    @Published public var searchResults: [Series] = []
    @Published public var themeMode: ThemeMode = .dark
    @Published public var errorMessage: String?
    @Published public var notice: String?
    @Published public var remoteURL: URL?
    @Published public var remoteConnected = false

    // Step 6：本地库 / 登录 / 关怀 / 预告
    @Published public var meInfo: MeInfo?
    @Published public var favorites: [LibraryEntry] = []
    @Published public var historyItems: [LibraryEntry] = []
    @Published public var prefs = AppPreferences()
    @Published public var danmakuSettings = DanmakuSettings()
    @Published public var careMessage: String?
    @Published public var clockOverlay: String?
    @Published public var restSecondsLeft: Int?
    @Published public var menuConfig = GlassMenu.Configuration()

    public let catalog: CatalogService
    public let media: MediaService
    public let engine = PlaybackEngine()
    public let remote = RemoteService.shared
    public let auth = RemoteAuth.shared
    public let store = LocalStore.shared
    public let care = WatchCare.shared
    public let preview = ShelfPreviewPlayer()

    private var started = false
    private var okPressTask: Task<Void, Never>?
    private var careTimer: Timer?
    private var noticeTask: Task<Void, Never>?
    private var lastCareTick = Date()

    public init() {
        let dataDir = AppPaths.supportDirectory().path
        try? FileManager.default.createDirectory(atPath: dataDir, withIntermediateDirectories: true)
        do {
            catalog = try CatalogService(dataDir: dataDir)
        } catch {
            fatalError("核心初始化失败: \(error)")
        }
        media = MediaService(catalog: catalog)
        prefs = store.prefs
        themeMode = ThemeMode(rawValue: prefs.themeMode) ?? .light
        danmakuSettings = DanmakuSettings(
            enabled: prefs.danmakuEnabled, speedIndex: prefs.danmakuSpeedIndex,
            sizeIndex: prefs.danmakuSizeIndex, alphaIndex: prefs.danmakuAlphaIndex,
            lineIndex: prefs.danmakuLineIndex, placeIndex: prefs.danmakuPositionIndex
        )
        favorites = store.favorites()
        historyItems = store.history()
        engine.setRate(prefs.playbackSpeed)

        engine.fallbackGearProvider = { [weak self] side in
            guard let self else { return nil }
            return self.media.pickGear(self.gears, maxShortSide: self.media.nextLowerQuality(currentShortSide: side))
        }
        engine.onEpisodeEnd = { [weak self] in
            guard let self, self.prefs.autoplayNext else { return }
            Task { @MainActor in self.playEpisode(self.engine.meta.episodeIndex + 1) }
        }
        engine.onProgressMs = { [weak self] ms in
            guard let self, let detail = self.detail,
                  self.engine.meta.episodeIndex < detail.episodes.count else { return }
            let ep = detail.episodes[self.engine.meta.episodeIndex]
            let durationMs = Int64(self.engine.duration * 1000)
            let entry = LibraryEntry(seriesId: detail.id, title: detail.title,
                                     cover: detail.cover ?? "", vid: ep.vid,
                                     episodeIndex: ep.index, episodeCount: detail.episodeCount,
                                     positionMs: Int(ms), durationMs: Int(durationMs))
            self.store.recordProgress(entry)
            self.historyItems = self.store.history()
            try? self.catalog.reportProgress(seriesId: detail.id, vid: ep.vid,
                                             index: ep.index, positionMs: ms,
                                             title: detail.title, cover: detail.cover ?? "",
                                             episodeCount: detail.episodeCount)
        }
    }

    public var isDark: Bool {
        switch themeMode {
        case .light: return false
        case .dark: return true
        case .system: return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        case .timeBased:
            let m = Calendar.current.component(.hour, from: Date()) * 60 +
                    Calendar.current.component(.minute, from: Date())
            return m >= 19 * 60 || m < 7 * 60
        }
    }

    public var isLoggedIn: Bool { meInfo?.loggedIn == true }
    public var remoteAddressText: String { remote.lanBaseURL?.absoluteString ?? "局域网不可用" }
    public var isResting: Bool { care.isResting(prefs: prefs) }

    // MARK: - 启动 / 停止

    public func start() async {
        guard !started else { return }
        started = true
        status = .loading
        remote.catalog = catalog
        remote.delegate = self
        remote.start()
        remoteURL = remote.lanBaseURL
        remoteConnected = remote.isRunning
        syncMenuConfig()
        startCareTimer()
        await loadAccount()
        do {
            let catalog = self.catalog
            async let h: HomeResponse = Task.detached { try catalog.home() }.value
            async let r: ItemPage = Task.detached { try catalog.rank() }.value
            let (homeData, rankData) = try await (h, r)
            self.home = homeData
            self.rankItems = rankData.items
            self.feedItems = homeData.forYou.items
            status = .ready
        } catch {
            status = .failed(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    public func stop() {
        careTimer?.invalidate()
        preview.cancel()
        remote.stop()
        catalog.shutdown()
    }

    public func refresh() async {
        do {
            let h = try await Task.detached { try self.catalog.home() }.value
            let r = try await Task.detached { try self.catalog.rank() }.value
            home = h
            rankItems = r.items
            feedItems = h.forYou.items
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func showNotice(_ text: String, seconds: Double = 2.6) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled { notice = nil }
        }
    }

    // MARK: - 账号 / 收藏 / 历史

    public func loadAccount() {
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            let me = try? c.me()
            var favs: [LibraryEntry] = []
            var hist: [LibraryEntry] = []
            if me?.loggedIn == true {
                favs = (try? c.favoritesList()) ?? []
                hist = (try? c.historyList(limit: 200)) ?? []
            }
            await MainActor.run {
                self.meInfo = me
                if me?.loggedIn == true {
                    self.store.replaceCloudFavorites(favs)
                    self.store.replaceCloudHistory(hist)
                }
                self.favorites = self.store.favorites()
                self.historyItems = self.store.history()
                self.syncMenuConfig()
            }
        }
    }

    public func logout() {
        catalog.logout()
        meInfo = nil
        showNotice("已退出登录")
    }

    public func toggleFavorite(_ id: String, enabled: Bool? = nil) {
        guard let detail = detail, detail.id == id else {
            let entry = favorites.first(where: { $0.seriesId == id })
                ?? historyItems.first(where: { $0.seriesId == id })
            let next = enabled ?? (entry == nil)
            LocalStore.shared.setFavorite(id, enabled: next, entry: entry)
            favorites = LocalStore.shared.favorites()
            pushFavoriteToCloud(id, add: next)
            showNotice(next ? "已加入追剧" : "已取消追剧")
            syncMenuConfig()
            return
        }
        let next = enabled ?? !store.isFavorite(id)
        store.setFavorite(id, enabled: next, entry: LibraryEntry(
            seriesId: detail.id, title: detail.title, cover: detail.cover ?? "",
            vid: detail.episodes.first?.vid ?? "", episodeCount: detail.episodeCount
        ))
        favorites = store.favorites()
        pushFavoriteToCloud(id, add: next)
        showNotice(next ? "已加入追剧" : "已取消追剧")
        syncMenuConfig()
    }

    private func pushFavoriteToCloud(_ id: String, add: Bool) {
        guard isLoggedIn else { return }
        let c = catalog
        Task.detached {
            try? c.favoriteSet(seriesId: id, add: add)
        }
    }

    public func deleteHistory(_ id: String) {
        store.deleteHistory(id)
        historyItems = store.history()
        if isLoggedIn {
            let c = catalog
            Task.detached { try? c.historyDelete(seriesId: id) }
        }
        showNotice("已从观看历史移除")
    }

    // MARK: - 导航与播放

    public func selectTab(_ tab: MainTab) {
        activeTab = tab
        path.removeAll()
        preview.cancel()
    }

    public func goBack() {
        if !path.isEmpty { path.removeLast() }
        else if activeTab != .home { activeTab = .home }
    }

    public func openSeries(id: String, resumeAtMs: Int64? = nil) async {
        // 若是从焦点预告点进来，把盒面已播的位置作为续播起点
        let previewPos = preview.previewPosition(seriesId: id)
        preview.cancel()
        let startAt = resumeAtMs ?? previewPos ?? 0
        do {
            let c = catalog
            let d = try await Task.detached { try c.detail(id: id) }.value
            let ss = try? await Task.detached { try c.seasons(id: id) }.value
            detail = d
            seasons = ss ?? []
            gears = []
            danmaku = []
            comments = (try? c.comments(id: d.id, vid: d.episodes.first?.vid ?? ""))?.items ?? []
            path = [.detail(id)]
            if startAt > 0 { showNotice("从上次观看位置继续") }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func playEpisode(_ index: Int, startAtMs: Int64 = 0) {
        guard let detail else { return }
        let clamped = max(0, min(index, detail.episodes.count - 1))
        guard clamped < detail.episodes.count else { return }
        let ep = detail.episodes[clamped]
        let seriesID = detail.id
        let seriesTitle = detail.title
        let seriesCover = detail.cover ?? ""
        let epVid = ep.vid
        let epNo = ep.index
        let epDuration = ep.duration ?? 0
        let media = self.media
        let catalog = self.catalog
        let quality = prefs.quality
        let resume = startAtMs > 0 ? startAtMs : Int64((store.resumePosition(seriesID)?.positionMs ?? 0))
        Task.detached { [weak self] in
            guard let self else { return }
            do {
                let list = try media.gears(for: epVid)
                let picked = media.pickGear(list, prefer: quality)
                let dm = try? catalog.danmaku(id: seriesID, vid: epVid, durationSec: epDuration)
                let cm = try? catalog.comments(id: seriesID, vid: epVid)
                await MainActor.run {
                    self.gears = list
                    self.danmaku = dm?.items ?? []
                    self.comments = cm?.items ?? []
                    if let picked {
                        self.engine.setRate(self.prefs.playbackSpeed)
                        self.engine.load(gear: picked, startAt: Double(resume) / 1000.0, autoPlay: true,
                                         meta: PlaybackMeta(seriesId: seriesID, title: seriesTitle,
                                                            cover: seriesCover,
                                                            episodeIndex: clamped, episodeNo: epNo),
                                         gears: list)
                        self.path = [.detail(seriesID), .player(seriesID)]
                        self.syncMenuConfig()
                    }
                }
            } catch {
                await MainActor.run { self.errorMessage = error.localizedDescription }
            }
        }
    }

    public func selectGear(_ gear: Gear) {
        engine.switchGear(to: gear)
        updatePrefs { $0.quality = gear.definition ?? $0.quality }
        syncMenuConfig()
    }

    public func setSpeed(_ rate: Float) {
        engine.setRate(rate)
        updatePrefs { $0.playbackSpeed = rate }
        syncMenuConfig()
    }

    public func updatePrefs(_ mutate: (inout AppPreferences) -> Void) {
        store.updatePrefs(mutate)
        prefs = store.prefs
        if let mode = ThemeMode(rawValue: prefs.themeMode) { themeMode = mode }
        syncMenuConfig()
    }

    public func updateDanmakuSettings(_ s: DanmakuSettings) {
        danmakuSettings = s
        updatePrefs { p in
            p.danmakuEnabled = s.enabled
            p.danmakuSpeedIndex = s.speedIndex
            p.danmakuSizeIndex = s.sizeIndex
            p.danmakuAlphaIndex = s.alphaIndex
            p.danmakuLineIndex = s.lineIndex
            p.danmakuPositionIndex = s.placeIndex
        }
    }

    public func runSearch(_ q: String) {
        searchQuery = q
        guard !q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { searchResults = []; return }
        Task.detached { [weak self] in
            guard let self else { return }
            do {
                let res = try self.catalog.searchWithFallback(q: q)
                await MainActor.run { self.searchResults = res.items }
            } catch {
                await MainActor.run {
                    self.searchResults = (try? self.catalog.suggest(q: q).series) ?? []
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    public func sendComment(_ text: String) {
        guard let detail, isLoggedIn else { showNotice("请先登录后发表评论"); return }
        let c = catalog
        let vid = detail.episodes.isEmpty ? "" : detail.episodes[min(engine.meta.episodeIndex, detail.episodes.count - 1)].vid
        Task.detached { [weak self] in
            guard let self else { return }
            do {
                _ = try c.commentSend(id: detail.id, vid: vid, text: text)
                let res = try c.comments(id: detail.id, vid: vid)
                await MainActor.run {
                    self.comments = res.items
                    self.showNotice("评论已发送")
                    self.syncMenuConfig()
                }
            } catch {
                await MainActor.run { self.showNotice("发送失败：\(error.localizedDescription)") }
            }
        }
    }

    /// 焦点停稳 1.2 秒后静音预览该片首集 540p；未登录也能看，失败静默回落封面。
    public func schedulePreview(for series: Series) {
        guard prefs.homePreview, !isResting else { preview.cancel(); return }
        let c = catalog
        let m = media
        let resume = Int64(store.resumePosition(series.id)?.positionMs ?? 0)
        preview.schedule(seriesId: series.id, resumeAtMs: resume) {
            await Task.detached {
                guard let d = try? c.detail(id: series.id), let first = d.episodes.first else { return nil }
                let list = (try? m.gears(for: first.vid)) ?? []
                return m.pickGear(list, prefer: "540p") ?? m.pickGear(list, prefer: "720p")
            }.value
        }
    }

    public func syncMenuConfig() {
        menuConfig.speed = engine.rate
        menuConfig.speedLocked = prefs.speedLocked
        menuConfig.qualityLabel = prefs.quality.uppercased()
        menuConfig.danmakuEnabled = danmakuSettings.enabled
        menuConfig.favorite = detail.map { store.isFavorite($0.id) } ?? false
        menuConfig.autoplayNext = prefs.autoplayNext
        menuConfig.ambientLevel = prefs.ambientLevel
        menuConfig.clockMode = prefs.clockMode
        menuConfig.episodes = detail?.episodes ?? []
        menuConfig.currentEpisodeIndex = engine.meta.episodeIndex
        menuConfig.gears = gears
        menuConfig.currentGear = engine.currentGear
        menuConfig.danmakuSettings = danmakuSettings
        menuConfig.comments = comments
        menuConfig.isLoggedIn = isLoggedIn
    }

    // MARK: - 关怀计时

    private func startCareTimer() {
        careTimer?.invalidate()
        careTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.careTick() }
        }
    }

    private func careTick() {
        guard engine.state == .playing else { return }
        let now = Date()
        let delta = now.timeIntervalSince(lastCareTick)
        lastCareTick = now
        guard delta < 10 else { return }   // 暂停或后台回来不补算

        if let minutes = care.onWatching(remindOn: prefs.careRemindOn, now: now) {
            careMessage = "已连续观看 \(WatchCare.durationLabel(minutes))，休息一下吧"
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if self.careMessage?.contains("已连续观看") == true { self.careMessage = nil }
            }
        }
        if let clock = care.clockDue(mode: prefs.clockMode, now: now) {
            clockOverlay = clock
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if self.clockOverlay == clock { self.clockOverlay = nil }
            }
        }
        restSecondsLeft = care.secondsUntilRest(prefs: prefs, now: now)
    }
}

// MARK: - RemoteControlDelegate

extension AppState: RemoteControlDelegate {
    public func remoteStatus() -> [String: Any] {
        let bridge = PlaybackRemoteBridge(engine: engine, catalog: catalog)
        bridge.preferredQuality = prefs.quality
        bridge.autoplayNext = prefs.autoplayNext
        var s = bridge.remoteStatus()
        s["rest"] = remoteResting()
        return s
    }

    public func remoteKey(_ key: String, phase: String) -> [String: Any] {
        if remoteResting() { return ["ok": false, "code": 423, "error": "休息时段"] }
        switch key {
        case "up", "down", "left", "right":
            NotificationCenter.default.post(name: .guoduoRemoteKey, object: nil,
                                            userInfo: ["key": key, "phase": phase])
        case "ok":
            // 按住 OK 2 秒 2 倍速，松开恢复；短按由 RootView 处理选择
            if phase == "down" {
                okPressTask?.cancel()
                okPressTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard !Task.isCancelled else { return }
                    self.engine.setRate(2.0)
                }
            } else if phase == "up" {
                let wasHeld = okPressTask != nil && !okPressTask!.isCancelled
                okPressTask?.cancel()
                okPressTask = nil
                if wasHeld && engine.rate > 1.5 {
                    engine.setRate(prefs.playbackSpeed)
                } else {
                    NotificationCenter.default.post(name: .guoduoRemoteKey, object: nil,
                                                   userInfo: ["key": "ok", "phase": "tap"])
                }
            } else {
                NotificationCenter.default.post(name: .guoduoRemoteKey, object: nil,
                                               userInfo: ["key": "ok", "phase": "tap"])
            }
        case "back", "menu":
            if path.last?.isPlayer == true { engine.pause() }
            goBack()
        case "home":
            engine.pause()
            selectTab(.home)
        case "playpause":
            engine.togglePlayPause()
        default: break
        }
        return ["ok": true]
    }

    public func remoteControl(_ action: String, body: [String: Any]) -> [String: Any] {
        let bridge = PlaybackRemoteBridge(engine: engine, catalog: catalog)
        switch action {
        case "next": playEpisode(engine.meta.episodeIndex + 1)
        case "previous": playEpisode(engine.meta.episodeIndex - 1)
        case "quality":
            if let key = body["key"] as? String, let g = gears.first(where: { $0.definition == key }) {
                selectGear(g)
            }
        case "speedLock":
            if let on = body["enabled"] as? Bool { updatePrefs { $0.speedLocked = on } }
        case "autoplay":
            if let on = body["enabled"] as? Bool { updatePrefs { $0.autoplayNext = on } }
        default:
            return bridge.remoteControl(action, body: body)
        }
        return remoteStatus()
    }

    public func remoteInput(text: String, submit: Bool) -> Bool {
        searchQuery = text
        // 只在发现页搜索态同步；在详情/播放/其它页时不强行跳转
        if activeTab == .search && path.isEmpty {
            if submit { runSearch(text) }
        }
        return true
    }

    public func remotePlay(id: String, index: Int, resume: Bool, cover: String) throws {
        let resumeAt: Int64? = resume ? Int64(store.resumePosition(id)?.positionMs ?? 0) : 0
        Task {
            await openSeries(id: id, resumeAtMs: resumeAt)
            playEpisode(index, startAtMs: resumeAt ?? 0)
        }
    }

    public func remoteFavorite(id: String, enabled: Bool, cover: String) throws {
        toggleFavorite(id, enabled: enabled)
    }

    public func remoteQualities() -> [[String: Any]] {
        gears.map { ["key": $0.definition ?? "", "label": $0.label, "width": $0.shortSide] }
    }

    public func remoteQualityKey() -> String { prefs.quality }
    public func remoteSpeedLocked() -> Bool { prefs.speedLocked }

    public func remoteSettingsAll() -> [String: Any] {
        ["remoteOn": auth.remoteOn, "needPassword": auth.hasPassword,
         "tvName": auth.tvName, "quality": prefs.quality,
         "autoplay_next": prefs.autoplayNext, "themeMode": themeMode.rawValue,
         "home_preview": prefs.homePreview, "care_remind": prefs.careRemindOn,
         "clock_mode": prefs.clockMode, "ambient_level": prefs.ambientLevel,
         "rest_on": prefs.restOn, "restStart": prefs.restStart, "restEnd": prefs.restEnd,
         "rest_warn_s": prefs.restWarnSeconds]
    }

    public func remoteSettingsSet(key: String, value: Any) -> [String: Any] {
        switch key {
        case "remoteOn":
            if let v = value as? Bool { auth.remoteOn = v }
        case "remote_password":
            if let v = value as? String {
                if v.isEmpty { auth.clearPassword() } else { try? auth.setPassword(v) }
            }
        case "tvName", "tv_name":
            if let v = value as? String { auth.tvName = v; remote.refreshServiceName() }
        case "quality":
            if let v = value as? String { updatePrefs { $0.quality = v } }
        case "autoplay_next":
            if let v = value as? Bool { updatePrefs { $0.autoplayNext = v } }
        case "theme", "themeMode":
            if let v = value as? Int, let mode = ThemeMode(rawValue: v) {
                themeMode = mode
                updatePrefs { $0.themeMode = mode.rawValue }
            }
        case "home_preview":
            if let v = value as? Bool { updatePrefs { $0.homePreview = v }; if !v { preview.cancel() } }
        case "care_remind":
            if let v = value as? Bool { updatePrefs { $0.careRemindOn = v } }
        case "clock_mode", "clockMode":
            if let v = value as? Int { updatePrefs { $0.clockMode = v } }
        case "ambient_level", "ambientLevel":
            if let v = value as? Int { updatePrefs { $0.ambientLevel = v } }
        case "rest_on", "restOn":
            if let v = value as? Bool { updatePrefs { $0.restOn = v } }
        case "restStart":
            if let v = value as? Int { updatePrefs { $0.restStart = ((v % 1440) + 1440) % 1440 } }
        case "restEnd":
            if let v = value as? Int { updatePrefs { $0.restEnd = ((v % 1440) + 1440) % 1440 } }
        case "rest_warn_s":
            if let v = value as? Int { updatePrefs { $0.restWarnSeconds = v } }
        default: break
        }
        return ["ok": true, "settings": remoteSettingsAll()]
    }

    public func remoteResting() -> Bool { isResting }

    public func remoteRestUntilText() -> String? {
        guard let date = care.restEndsAt(prefs: prefs) else { return nil }
        return WatchCare.label(minute: Calendar.current.component(.hour, from: date) * 60 +
                               Calendar.current.component(.minute, from: date))
    }

    public func remoteVolumeState() -> [String: Any] {
        PlaybackRemoteBridge().remoteVolumeState()
    }

    public func remoteAdjustVolume(_ key: String) -> [String: Any] {
        PlaybackRemoteBridge().remoteAdjustVolume(key)
    }
}

extension Notification.Name {
    public static let guoduoRemoteKey = Notification.Name("com.guoduomac.remote.key")
}

public extension AppRoute {
    var isPlayer: Bool {
        if case .player = self { return true }
        return false
    }
}
