import AppKit
import AVFoundation
import Combine
import Foundation
import GuoDuoKit
import MediaPlayer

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

/// 首页首屏所需的全部数据块，AppState.init 从磁盘快照同步恢复，保证首帧完整。
public struct HomeDeck: Equatable, Sendable {
    public var hero: [Series] = []
    public var shown: [Series] = []
    public var hot: [Series] = []
    public var fresh: [Series] = []
    public var upcoming: [Series] = []
    public var xifan: [Series] = []
    public var hema: [Series] = []
}

public struct MergedPlaylistPlan: Equatable, Sendable {
    public var seriesId: String
    public var episodeVids: [String]
    public var episodeNumbers: [Int]
    public var offsets: [Double]
    public var durations: [Double]
    public var totalDuration: Double
}

/// 主框架状态：串联核心、播放、遥控、本地库、关怀与导航。
@MainActor
public final class AppState: ObservableObject {
    public enum Status: Equatable {
        case idle, loading, ready, failed(String)
    }

    @Published public var status: Status = .idle
    @Published public var activeTab: MainTab = .home
    @Published public var rankBoard = "ranklist_hot_sc"
    @Published public var isPlayerDetached = false
    @Published public var playerWindowAlwaysOnTop = false
    @Published public var autoDetachPlayerRequest = 0
    @Published public var autoDetachedCompact = false
    @Published public var path: [AppRoute] = []
    @Published public var home: HomeResponse?
    @Published public var homeDeck = HomeDeck()
    @Published public var rankItems: [Series] = []
    @Published public var feedItems: [Series] = []
    @Published public var detail: Detail?
    @Published public var playbackDetail: Detail?
    @Published public var nowPlayingEpisodeNo: Int = 0
    @Published public var seasons: [Season] = []
    @Published public var gears: [Gear] = []
    @Published public var danmaku: [DanmakuItem] = []
    @Published public var comments: [CommentItem] = []
    @Published public var searchQuery = ""
    @Published public var searchResults: [Series] = []
    @Published public var searchMore = false
    @Published public var searchLoading = false
    @Published public var searchLoadingMore = false
    @Published public var searchSourceFilter: String?
    @Published public var searchSuggestions: [String] = []
    @Published public var searchSuggestionSeries: [Series] = []
    @Published public var recentSearches: [String] = []
    @Published public var hotKeywords: [String] = []
    @Published public var themeMode: ThemeMode = .dark
    @Published public var errorMessage: String?
    @Published public var notice: String?
    @Published public var remoteURL: URL?
    @Published public var remoteConnected = false

    // Step 6：本地库 / 登录 / 关怀 / 预告
    @Published public var meInfo: MeInfo?
    @Published public var accounts: [AccountSummary] = []
    @Published public var accountSwitchingId: String?
    @Published public var loginAddAccount = false
    @Published public var pendingSyncCount = 0
    @Published public var reopenAccountSwitcherAfterLogin = false
    private var accountSwitchInProgress = false
    @Published public var favorites: [LibraryEntry] = []
    @Published public var historyItems: [LibraryEntry] = []
    @Published public var prefs = AppPreferences()
    @Published public var danmakuSettings = DanmakuSettings()
    @Published public var careMessage: String?
    @Published public var clockOverlay: String?
    @Published public var restSecondsLeft: Int?
    @Published public var menuConfig = GlassMenu.Configuration()
    @Published public var onlineReservations: [ReservationItem] = []
    @Published public var upcomingReservations: [ReservationItem] = []
    @Published public var downloadTasks: [DownloadTaskItem] = []
    private var lastDownloadStatuses: [String: String] = [:]
    private var lastTimeBasedDark: Bool?
    private var downloadPollTicks = 0
    @Published public var downloadSettings = DownloadSettings()
    @Published public var coreUpdateStatus: CoreUpdateStatus?
    @Published public var coreUpdateBusy = false
    @Published public var sourcePolicyStatus: SourcePolicyStatus = SourcePolicyStore.shared.status()
    @Published public var sourcePolicyBusy = false
    @Published public var sourcePolicyMessage: String?
    @Published public var mergedPlan: MergedPlaylistPlan?
    private var mergedKnownDurations: [String: Double] = [:]
    @Published public var coreRestartPrompt: CoreUpdateStatus?
    @Published public var autoRestartCountdown: Int?
    @Published public var coreRollbackRestartPending = false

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
    private var rateBeforeBoost: Float?
    private var effectivePlaybackSpeed: Float { prefs.speedLocked ? prefs.playbackSpeed : 1.0 }
    private var careTimer: Timer?
    private var noticeTask: Task<Void, Never>?
    private var errorDismissTask: Task<Void, Never>?
    private var playbackRecoveryAttempts = 0
    private var crossSourceRecoveryTried = false
    private var playbackRecoveryTask: Task<Void, Never>?
    private let maxPlaybackRecoveryAttempts = 4
    private var lastCareTick = Date()
    private var sleepAccumMs: Double = 0
    private var coreUpdateTimer: Timer?
    private var sourcePolicyTask: Task<Void, Never>?
    private var pendingSyncTimer: Timer?
    private var pendingSyncInFlight = false
    private var mediaCancellables = Set<AnyCancellable>()
    private var nowPlayingArtwork: [String: MPMediaItemArtwork] = [:]
    private var nowPlayingArtworkLoading = Set<String>()
    private var autoRestartTask: Task<Void, Never>?
    private var promptedCoreVersion = ""
    private var corePollInFlight = false
    private var coreAutoCheckInFlight = false
    private var lastCoreAutoCheckAttempt: Date?
    private var coreActiveObserver: NSObjectProtocol?
    private var downloadPollInFlight = false
    private var lastProgressPersistAt: TimeInterval = 0
    private var lastProgressReportAt: TimeInterval = 0
    private var lastProgressEpisodeKey = ""
    private var lastOutroSkippedKey = ""
    private var openSeriesToken = 0
    private var playRequestToken = 0
    private var searchToken = 0
    private var searchActiveQuery = ""
    private var searchCorePage = 1
    private var searchXifanPage = 1
    private var searchHemaPage = 1
    private var searchCoreMore = false
    private var searchXifanMore = false
    private var searchHemaMore = false
    private var suggestionToken = 0
    private var sourceBrowsePage = 1
    private var sourceBrowseMore = false
    private var hotKeywordsLoadedAt: TimeInterval = 0
    private var homeBoardsInFlight = false
    private var lastHomeBoardsRefreshAt: TimeInterval = 0
    private let homeCacheURL: URL
    private let rankCacheURL: URL
    private var homeFeedToken = 0
    private var warmDetails: [String: (detail: Detail, seasons: [Season], at: Date)] = [:]
    private var warmOrder: [String] = []

    public init() {
        StartupTrace.mark("stateInitStart")
        let support = AppPaths.supportDirectory()
        let dataDir = support.path
        homeCacheURL = support.appendingPathComponent("home_cache.json")
        rankCacheURL = support.appendingPathComponent("rank_cache.json")
        try? FileManager.default.createDirectory(atPath: dataDir, withIntermediateDirectories: true)
        do {
            catalog = try CatalogService(dataDir: dataDir)
        } catch {
            fatalError("核心初始化失败: \(error)")
        }
        media = MediaService(catalog: catalog)
        prefs = store.prefs
        isResting = care.isResting(prefs: prefs)
        themeMode = ThemeMode(rawValue: prefs.themeMode) ?? .light
        danmakuSettings = DanmakuSettings(
            enabled: prefs.danmakuEnabled, speedIndex: prefs.danmakuSpeedIndex,
            sizeIndex: prefs.danmakuSizeIndex, alphaIndex: prefs.danmakuAlphaIndex,
            lineIndex: prefs.danmakuLineIndex, placeIndex: prefs.danmakuPositionIndex
        )
        favorites = store.favorites()
        historyItems = store.history()
        // 启动先用上次成功拉取的首页/榜单缓存填满首屏，网络刷新回来后再覆盖，避免启动空白转圈。
        if let data = try? Data(contentsOf: homeCacheURL),
           let cachedHome = try? JSONDecoder().decode(HomeResponse.self, from: data) {
            home = cachedHome
            feedItems = cachedHome.forYou.items
        }
        if let data = try? Data(contentsOf: rankCacheURL),
           let cachedRank = try? JSONDecoder().decode(ItemPage.self, from: data) {
            rankItems = cachedRank.items
        }
        if let cachedRes = PageCache.read(CachedReservations.self, key: "reservations") {
            onlineReservations = cachedRes.online
            upcomingReservations = cachedRes.upcoming
        }
        // 首帧快照：hero/多行推荐/各横排 + 账号、历史本地缓存，窗口出现后无需等待网络。
        if let snap = PageCache.read(CachedHomeDeck.self, key: "home:snapshot") {
            homeDeck = HomeDeck(hero: snap.hero, shown: snap.shown, hot: snap.hot,
                                fresh: snap.fresh, upcoming: snap.upcoming,
                                xifan: snap.xifan, hema: snap.hema)
        } else if let old = PageCache.read(CachedHomeBoards.self, key: "home:boards") {
            homeDeck = HomeDeck(hot: old.hot, fresh: old.fresh, upcoming: old.upcoming,
                                xifan: old.xifan, hema: old.hema)
        }
        if homeDeck.shown.isEmpty { homeDeck.shown = home?.forYou.items ?? [] }
        if homeDeck.hero.isEmpty { homeDeck.hero = Array((home?.forYou.items ?? rankItems).prefix(5)) }
        if let cachedMe = PageCache.read(CachedMe.self, key: "me") {
            meInfo = cachedMe.me
        }
        if let recent = PageCache.read(CachedRecentSearches.self, key: "search:recent") {
            recentSearches = recent.items
        }
        if let hot = PageCache.read(CachedHotKeywords.self, key: "search:hot") {
            hotKeywords = hot.items
            hotKeywordsLoadedAt = hot.savedAt
        }
        lastHomeBoardsRefreshAt = PageCache.read(CachedHomeDeck.self, key: "home:snapshot")?.boardsUpdatedAt
            ?? PageCache.read(CachedHomeDeck.self, key: "home:snapshot")?.savedAt ?? 0
        Task.detached(priority: .utility) { PageCache.cleanup() }
        engine.setRate(prefs.playbackSpeed)

        engine.fallbackGearProvider = { [weak self] side in
            guard let self else { return nil }
            return self.media.pickGear(self.gears, maxShortSide: self.media.nextLowerQuality(currentShortSide: side))
        }
        engine.onEpisodeEnd = { [weak self] in
            guard let self else { return }
            if self.prefs.singleLoop {
                Task { @MainActor in
                    self.engine.seek(to: 0)
                    self.engine.play()
                }
                return
            }
            guard self.prefs.autoplayNext else { return }
            Task { @MainActor in self.advanceToNextEpisode() }
        }
        engine.onGaplessAdvance = { [weak self] meta, gears in
            guard let self else { return }
            Task { @MainActor in self.handleGaplessAdvance(meta: meta, gears: gears) }
        }
        // 参考绿果 PC / 果多 TV 的失败恢复：本地流式代理失败先刷新播放模型（fresh=1），
        // 再逐级降档/换在线线路，而不是对同一个已失效地址做长时间退避重试。
        engine.onRecoverableFailure = { [weak self] message in
            Task { @MainActor in self?.recoverFromPlaybackFailure(reason: message) }
        }
        engine.onFinalFailure = { [weak self] message in
            Task { @MainActor in self?.recoverFromPlaybackFailure(reason: message) }
        }
        engine.onProgressMs = { [weak self] ms in
            guard let self, let detail = self.playbackDetail ?? self.detail,
                  self.engine.meta.episodeIndex < detail.episodes.count else { return }
            let ep = detail.episodes[self.engine.meta.episodeIndex]
            self.noteMergedDuration(self.engine.duration)
            self.maybeSkipOutro(detail: detail, epIndex: self.engine.meta.episodeIndex, ep: ep, ms: ms)
            let now = Date().timeIntervalSince1970
            let key = "\(detail.id)|\(ep.vid)|\(ep.index)"
            let episodeChanged = key != self.lastProgressEpisodeKey

            // 本地进度：最多每 2 秒落盘一次；播放页可见时不刷新 @Published historyItems，
            // 避免每 2 秒触发整棵 SwiftUI 视图树重绘。切到历史页时会重新读取。
            if episodeChanged || now - self.lastProgressPersistAt >= 2.0 {
                self.lastProgressPersistAt = now
                let durationMs = Int64(self.engine.duration * 1000)
                let entry = LibraryEntry(seriesId: detail.id, title: detail.title,
                                         cover: detail.cover ?? "", vid: ep.vid,
                                         episodeIndex: ep.index, episodeCount: detail.episodeCount,
                                         positionMs: Int(ms), durationMs: Int(durationMs))
                let store = self.store
                let refreshHistory = self.path.last?.isPlayer != true
                Task.detached { [weak self] in
                    store.recordProgress(entry)
                    if refreshHistory {
                        let items = store.history()
                        await MainActor.run { self?.historyItems = items }
                    }
                }
            }

            // 云端进度上报：后台线程，最多每 10 秒一次，换集时立即上报。
            if episodeChanged || now - self.lastProgressReportAt >= 10.0 {
                self.lastProgressReportAt = now
                self.lastProgressEpisodeKey = key
                let c = self.catalog
                let seriesId = detail.id
                let vid = ep.vid
                let index = ep.index
                let title = detail.title
                let cover = detail.cover ?? ""
                let episodeCount = detail.episodeCount
                let position = ms
                let reportAccountId = self.isLoggedIn ? (self.meInfo?.accountId ?? "") : ""
                let progressOp = PendingSyncOp(kind: "progress", seriesId: seriesId,
                                               accountId: reportAccountId.isEmpty ? nil : reportAccountId,
                                               vid: vid, episodeIndex: index,
                                               positionMs: Int(position), title: title,
                                               cover: cover, episodeCount: episodeCount)
                if !self.accountSwitchInProgress {
                    Task.detached { [weak self] in
                        do {
                            let synced = try c.reportProgress(seriesId: seriesId, vid: vid, index: index,
                                                              positionMs: position, title: title,
                                                              cover: cover, episodeCount: episodeCount,
                                                              accountId: reportAccountId.isEmpty ? nil : reportAccountId)
                            if synced {
                                PendingSyncStore.shared.remove(kind: "progress", seriesId: seriesId, accountId: progressOp.accountId)
                            } else {
                                PendingSyncStore.shared.enqueue(progressOp)
                            }
                        } catch {
                            PendingSyncStore.shared.enqueue(progressOp)
                        }
                        await MainActor.run { self?.refreshPendingSyncCount() }
                    }
                }
            }
        }
        self.accounts = (try? catalog.accountsList())?.accounts ?? []
        self.pendingSyncCount = PendingSyncStore.shared.count(for: self.meInfo?.accountId ?? "")
        configureNowPlaying()
        installThemeObservers()
        lastTimeBasedDark = isDark
        StartupTrace.mark("stateInitEnd")
    }

    public var isDark: Bool {
        switch themeMode {
        case .light: return false
        case .dark: return true
        case .system: return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        case .timeBased:
            let now = Date()
            let m = Calendar.current.component(.hour, from: now) * 60 +
                    Calendar.current.component(.minute, from: now)
            return m >= 19 * 60 || m < 7 * 60
        }
    }

    /// 跟随系统 / 按时间段主题需要在外部变化时重绘根视图。
    private func installThemeObservers() {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.themeMode == .system else { return }
                self.objectWillChange.send()
            }
        }
    }

    public func refreshTimeBasedThemeIfNeeded() {
        guard themeMode == .timeBased else { return }
        let dark = isDark
        if lastTimeBasedDark != dark {
            lastTimeBasedDark = dark
            objectWillChange.send()
        }
    }

    public var isLoggedIn: Bool { meInfo?.loggedIn == true }
    public var activeAccount: AccountSummary? {
        accounts.first(where: { $0.active == true }) ??
        accounts.first(where: { $0.id == meInfo?.accountId }) ??
        accounts.first
    }
    public var accountDisplayName: String {
        if let n = meInfo?.profile?.name, !n.isEmpty { return n }
        if let n = activeAccount?.name, !n.isEmpty { return n }
        if let id = meInfo?.accountId, !id.isEmpty, id != "default" { return id }
        return L10n.t("幕客用户")
    }
    public var accountAvatarURL: String {
        if let a = meInfo?.profile?.avatar, !a.isEmpty { return a }
        return activeAccount?.avatar ?? ""
    }
    public var remoteAddressText: String { remote.lanBaseURL?.absoluteString ?? "局域网不可用" }
    @Published public private(set) var isResting: Bool = false

    // MARK: - 启动 / 停止

    public func start() async {
        guard prefs.usageConsent else { return }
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
        startCoreUpdatePolling()
        startSourcePolicyPolling()
        startPendingSyncTimer()
        // 下载设置/任务与 Core 状态不阻塞启动首帧，后台读取后再发布。
        let startupCatalog = catalog
        Task.detached { [weak self] in
            var ds = (try? startupCatalog.downloadSettings()) ?? DownloadSettings()
            let trimmed = ds.downloadDir.trimmingCharacters(in: .whitespacesAndNewlines)
            if AppPaths.isLegacyDownloadDirectory(trimmed) {
                ds.downloadDir = AppPaths.defaultDownloadDirectory()
                _ = try? startupCatalog.downloadSetSettings(ds)
            } else if trimmed != ds.downloadDir {
                ds.downloadDir = trimmed
            }
            let tasks = (try? startupCatalog.downloadList()) ?? []
            await MainActor.run {
                guard let self else { return }
                self.downloadSettings = ds
                self.applyDownloadTasks(tasks, notify: false)
            }
        }
        await loadAccount()
        do {
            let catalog = self.catalog
            async let h: HomeResponse = Task.detached { try catalog.home() }.value
            async let r: ItemPage = Task.detached { try catalog.rank() }.value
            let (homeData, rankData) = try await (h, r)
            self.home = homeData
            self.rankItems = rankData.items
            self.feedItems = homeData.forYou.items
            self.homeDeck.shown = mergeHomeFeed(incoming: homeData.forYou.items, existing: homeDeck.shown)
            if homeDeck.hero.isEmpty { homeDeck.hero = Array(homeData.forYou.items.prefix(5)) }
            saveHomeCache(home: homeData, rank: rankData)
            saveHomeSnapshot()
            status = .ready
            StartupTrace.mark("homeLoaded")
            Task { await self.prefetchHomeFeed() }
            warmFirstClick()
        } catch {
            status = .failed(error.localizedDescription)
            setErrorMessage(error.localizedDescription)
        }
    }

    public func stop() {
        careTimer?.invalidate()
        coreUpdateTimer?.invalidate()
        coreUpdateTimer = nil
        if let observer = coreActiveObserver {
            NotificationCenter.default.removeObserver(observer)
            coreActiveObserver = nil
        }
        sourcePolicyTask?.cancel()
        sourcePolicyTask = nil
        pendingSyncTimer?.invalidate()
        pendingSyncTimer = nil
        autoRestartTask?.cancel()
        autoRestartTask = nil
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
            homeDeck.shown = mergeHomeFeed(incoming: h.forYou.items, existing: homeDeck.shown)
            if homeDeck.hero.isEmpty { homeDeck.hero = Array(h.forYou.items.prefix(5)) }
            saveHomeCache(home: h, rank: r)
            saveHomeSnapshot()
            Task { await self.prefetchHomeFeed() }
            warmFirstClick()
            Task { await self.refreshHomeBoardsIfNeeded(force: true) }
            setErrorMessage(nil)
        } catch {
            setErrorMessage(error.localizedDescription)
        }
    }

    private func mergeHomeFeed(incoming: [Series], existing: [Series]) -> [Series] {
        if existing.isEmpty { return incoming }
        var out: [Series] = []
        var seen = Set<String>()
        for s in incoming where !seen.contains(s.id) {
            out.append(s); seen.insert(s.id)
        }
        // 保留已缓存的后续行，刷新首页时不缩水回 6 条
        for s in existing where !seen.contains(s.id) {
            out.append(s); seen.insert(s.id)
        }
        return out
    }

    public func applyHomeDeck(_ deck: HomeDeck, refreshedAt: TimeInterval = Date().timeIntervalSince1970) {
        lastHomeBoardsRefreshAt = refreshedAt
        if deck != homeDeck { homeDeck = deck }
        saveHomeSnapshot()
    }

    private func saveHomeSnapshot() {
        let deck = homeDeck
        let boardsAt = lastHomeBoardsRefreshAt
        Task.detached(priority: .utility) {
            PageCache.write(CachedHomeDeck(hero: deck.hero, shown: deck.shown, hot: deck.hot,
                                           fresh: deck.fresh, upcoming: deck.upcoming,
                                           xifan: deck.xifan, hema: deck.hema,
                                           savedAt: Date().timeIntervalSince1970,
                                           boardsUpdatedAt: boardsAt),
                            key: "home:snapshot")
        }
    }

    /// 首页横排数据：5 分钟 TTL + in-flight 防重；手动刷新/过期才重新请求。
    public func refreshHomeBoardsIfNeeded(force: Bool = false) async {
        if homeBoardsInFlight { return }
        let now = Date().timeIntervalSince1970
        if !force && now - lastHomeBoardsRefreshAt < 300 { return }
        homeBoardsInFlight = true
        defer { homeBoardsInFlight = false }
        let c = catalog
        async let heroTask = Task.detached { Array(((try? c.rank(board: "ranklist_hot_sc").items) ?? []).prefix(5)) }.value
        async let hotTask = Task.detached { (try? c.rank(board: "ranklist_hot_play_sc").items) ?? [] }.value
        async let newTask = Task.detached { (try? c.rank(board: "ranklist_new_rank_sc").items) ?? [] }.value
        async let upcomingTask = Task.detached { (try? c.rank(board: "ranklist_subscribe").items) ?? [] }.value
        async let xfTask: OtherSources.OtherPage? = try? OtherSources.shared.browse(
            source: OtherSourceKind.xifan.rawValue, genre: "", page: 1)
        async let hmTask: OtherSources.OtherPage? = try? OtherSources.shared.browse(
            source: OtherSourceKind.hema.rawValue, genre: "", page: 1)
        let hero = await heroTask
        let hot = await hotTask
        let fresh = await newTask
        let upcoming = await upcomingTask
        let xf = await xfTask
        let hm = await hmTask
        var deck = homeDeck
        if !hero.isEmpty { deck.hero = hero }
        if !hot.isEmpty { deck.hot = hot }
        if !fresh.isEmpty { deck.fresh = fresh }
        if !upcoming.isEmpty { deck.upcoming = upcoming }
        if let items = xf?.items, !items.isEmpty { deck.xifan = items }
        if let items = hm?.items, !items.isEmpty { deck.hema = items }
        applyHomeDeck(deck, refreshedAt: Date().timeIntervalSince1970)
    }

    /// 首页推荐首屏之后后台继续预取，凑够多行缓存；失败/重复自动停止。
    private func prefetchHomeFeed() async {
        guard let h = home else { return }
        homeFeedToken += 1
        let token = homeFeedToken
        let c = catalog
        let cell = h.cell ?? ""
        var shown = homeDeck.shown.isEmpty ? h.forYou.items : homeDeck.shown
        var seen = Set(shown.map(\.id))
        var more = h.forYou.more ?? false
        var next = h.forYou.next ?? 0
        var session = h.forYou.session ?? h.session ?? ""
        let target = 24
        var rounds = 0
        while more && shown.count < target && rounds < 6 {
            if token != homeFeedToken { return }
            let reqNext = next
            let reqSession = session
            guard let page = try? await Task.detached { () -> ItemPage? in
                try? c.forYou(channel: "16", offset: reqNext, cell: cell, session: reqSession)
            }.value, !page.items.isEmpty else { break }
            for s in page.items where !seen.contains(s.id) {
                shown.append(s); seen.insert(s.id)
            }
            more = page.more ?? false
            if let n = page.next { next = n }
            if let sess = page.session, !sess.isEmpty { session = sess }
            rounds += 1
        }
        // 推荐流重复/提前结束时，从各榜单补足到目标条数（去重），保证首页推荐不只有几条。
        let fallbackBoards = ["ranklist_hot_sc", "ranklist_hot_play_sc", "ranklist_new_rank_sc",
                              "ranklist_prestige", "ranklist_hot_search_sc",
                              "ranklist_chase_update", "ranklist_must_watch", "ranklist_followed"]
        var bi = 0
        var boff = 0
        var bsess = ""
        while shown.count < target && bi < fallbackBoards.count {
            if token != homeFeedToken { return }
            let board = fallbackBoards[bi]
            let off = boff
            let sess = bsess
            let page = try? await Task.detached { () -> ItemPage? in
                try? c.rank(board: board, offset: off, session: sess)
            }.value
            guard let page, !page.items.isEmpty else {
                bi += 1; boff = 0; bsess = ""; continue
            }
            var added = 0
            for s in page.items where !seen.contains(s.id) {
                shown.append(s); seen.insert(s.id); added += 1
            }
            if added == 0 || !(page.more ?? false) {
                bi += 1; boff = 0; bsess = ""
            } else {
                boff = page.next ?? boff
                bsess = page.session ?? bsess
            }
        }
        guard token == homeFeedToken else { return }
        let oldIds = homeDeck.shown.map(\.id)
        if oldIds != shown.map(\.id) {
            homeDeck.shown = shown
            saveHomeSnapshot()
        }
    }

    /// 首个可能点击项（继续观看第一部或 hero 第一部）180ms 后预热详情/分集/播放信息。
    private func warmFirstClick() {
        let id: String? = historyItems.first?.seriesId
            ?? homeDeck.hero.first?.id
            ?? home?.forYou.items.first?.id
            ?? rankItems.first?.id
        guard let id, !id.isEmpty, !OtherSources.isOther(id) else { return }
        if warmDetailLookup(id) != nil { return }
        let c = catalog
        Task.detached { [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard let detail = try? c.detail(id: id) else { return }
            let seasons = (try? c.seasons(id: id)) ?? []
            if let ep = detail.episodes.first, !ep.vid.isEmpty {
                _ = try? c.play(vid: ep.vid)
            }
            await MainActor.run { [weak self] in
                self?.storeWarmDetail(id: id, detail: detail, seasons: seasons)
            }
        }
    }

    private func warmDetailLookup(_ id: String) -> (detail: Detail, seasons: [Season])? {
        guard let entry = warmDetails[id] else { return nil }
        if Date().timeIntervalSince(entry.at) > 600 {
            warmDetails[id] = nil
            warmOrder.removeAll { $0 == id }
            return nil
        }
        warmOrder.removeAll { $0 == id }
        warmOrder.append(id)
        return (entry.detail, entry.seasons)
    }

    private func storeWarmDetail(id: String, detail: Detail, seasons: [Season]) {
        warmDetails[id] = (detail, seasons, Date())
        warmOrder.removeAll { $0 == id }
        warmOrder.append(id)
        while warmOrder.count > 8 {
            let old = warmOrder.removeFirst()
            warmDetails[old] = nil
        }
    }

    private func saveHomeCache(home: HomeResponse, rank: ItemPage) {
        let homeURL = homeCacheURL
        let rankURL = rankCacheURL
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(home) {
                try? data.write(to: homeURL, options: .atomic)
            }
            if let data = try? JSONEncoder().encode(rank) {
                try? data.write(to: rankURL, options: .atomic)
            }
        }
    }

    public func showNotice(_ text: String, seconds: Double = 2.6) {
        notice = L10n.t(text)
        noticeTask?.cancel()
        noticeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled { notice = nil }
        }
    }

    public func setErrorMessage(_ raw: String?) {
        errorDismissTask?.cancel()
        errorDismissTask = nil
        guard let raw, !raw.isEmpty else {
            if errorMessage != nil { errorMessage = nil }
            return
        }
        var msg = raw
        if msg.contains("GuoDuoCore") || msg.contains("未能完成操作") {
            msg = "播放源暂时不可用，请稍后重试或换一集"
        }
        errorMessage = msg
        let shown = msg
        errorDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled, errorMessage == shown { setErrorMessage(nil) }
        }
    }

    // MARK: - 账号 / 收藏 / 历史

    public func loadAccount() {
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            let me = try? c.me()
            let accountsRes = (try? c.accountsList())?.accounts ?? []
            let accountKey = me?.accountId ?? ""
            var favs: [LibraryEntry] = []
            var hist: [LibraryEntry] = []
            var onlineRes: [ReservationItem] = []
            var upcomingRes: [ReservationItem] = []
            var flushedCount = 0
            if me?.loggedIn == true {
                // 只回放当前账号队列；未成功的操作继续覆盖列表。
                let flushed = Self.flushPendingQueue(catalog: c, accountId: accountKey)
                flushedCount = flushed.sent
                favs = (try? c.favoritesList()) ?? []
                hist = (try? c.historyList(limit: 200)) ?? []
                let pending = PendingSyncStore.shared.all(for: accountKey)
                for op in pending where op.kind == "favorite" {
                    if op.add == false {
                        favs.removeAll { $0.seriesId == op.seriesId }
                    } else if !favs.contains(where: { $0.seriesId == op.seriesId }),
                              let local = LocalStore.shared.favorites().first(where: { $0.seriesId == op.seriesId }) {
                        favs.insert(local, at: 0)
                    }
                }
                let deleted = Set(pending.filter { $0.kind == "historyDelete" }.map { $0.seriesId })
                if !deleted.isEmpty { hist.removeAll { deleted.contains($0.seriesId) } }
                onlineRes = (try? c.reservations(online: true)) ?? []
                upcomingRes = (try? c.reservations(online: false)) ?? []
            }
            await MainActor.run {
                self.meInfo = me
                self.accounts = accountsRes
                self.pendingSyncCount = PendingSyncStore.shared.count(for: me?.accountId ?? "")
                if let me {
                    PageCache.write(CachedMe(me: me, savedAt: Date().timeIntervalSince1970), key: "me")
                }
                if me?.loggedIn == true {
                    self.store.replaceCloudFavorites(favs)
                    self.store.replaceCloudHistory(hist)
                    if flushedCount > 0 { self.showNotice("已同步 \(flushedCount) 条离线收藏/历史变更", seconds: 2.2) }
                    self.onlineReservations = onlineRes
                    self.upcomingReservations = upcomingRes
                    PageCache.write(CachedReservations(online: onlineRes, upcoming: upcomingRes,
                                                       savedAt: Date().timeIntervalSince1970),
                                    key: "reservations")
                } else {
                    self.onlineReservations = []
                    self.upcomingReservations = []
                }
                self.favorites = self.store.favorites()
                self.historyItems = self.store.history()
                self.syncMenuConfig()
                StartupTrace.mark("accountLoaded")
            }
        }
    }

    public func refreshAccounts() {
        let c = catalog
        Task.detached { [weak self] in
            let res = try? c.accountsList()
            await MainActor.run {
                if let accounts = res?.accounts { self?.accounts = accounts }
            }
        }
    }

    public func beginLogin(addAccount: Bool = false) {
        loginAddAccount = addAccount
        path = [.login]
    }

    public func switchAccount(_ id: String, completion: ((String?) -> Void)? = nil) {
        guard accountSwitchingId == nil else { return }
        let fromAccount = meInfo?.accountId ?? ""
        guard id != fromAccount else { completion?(nil); return }
        // 切换前暂停当前播放并停止旧账号进度上报，避免把播放进度写到新账号。
        accountSwitchInProgress = true
        engine.pause()
        isPlayerDetached = false
        path = []
        activeTab = .home
        accountSwitchingId = id
        let c = catalog
        Task.detached { [weak self] in
            // 先回放当前账号的待同步队列；未清空则中止切换，避免旧账号数据丢失/串入新账号。
            let flushed = Self.flushPendingQueue(catalog: c, accountId: fromAccount)
            if flushed.remaining > 0 {
                await MainActor.run {
                    self?.accountSwitchInProgress = false
                    self?.accountSwitchingId = nil
                    self?.refreshPendingSyncCount()
                    completion?(L10n.format("当前有 %d 条未同步变更，请联网后重试", flushed.remaining))
                }
                return
            }
            do {
                let res = try c.accountsSwitch(accountId: id)
                await MainActor.run {
                    self?.accountSwitchingId = nil
                    self?.accountSwitchInProgress = false
                    if let me = res.me {
                        self?.meInfo = me
                        PageCache.write(CachedMe(me: me, savedAt: Date().timeIntervalSince1970), key: "me")
                    }
                    if let accs = res.accounts { self?.accounts = accs }
                    self?.store.clearLibrary()
                    self?.favorites = []
                    self?.historyItems = []
                    self?.onlineReservations = []
                    self?.upcomingReservations = []
                    self?.loadAccount()
                    self?.refreshPendingSyncCount()
                    self?.showNotice(L10n.t("已切换账号"))
                    completion?(nil)
                }
            } catch {
                await MainActor.run {
                    self?.accountSwitchingId = nil
                    self?.accountSwitchInProgress = false
                    self?.refreshPendingSyncCount()
                    completion?(error.localizedDescription)
                }
            }
        }
    }

    public func removeAccount(_ id: String, completion: ((String?) -> Void)? = nil) {
        guard accountSwitchingId == nil else { return }
        guard id != (meInfo?.accountId ?? "") else {
            completion?(L10n.t("不能移除当前使用中的账号"))
            return
        }
        accountSwitchingId = id
        let c = catalog
        Task.detached { [weak self] in
            do {
                let res = try c.accountsRemove(accountId: id)
                PendingSyncStore.shared.clear(for: id)
                await MainActor.run {
                    self?.accountSwitchingId = nil
                    if let accs = res.accounts { self?.accounts = accs }
                    self?.refreshPendingSyncCount()
                    self?.showNotice(L10n.t("已移除账号"))
                    completion?(nil)
                }
            } catch {
                await MainActor.run {
                    self?.accountSwitchingId = nil
                    completion?(error.localizedDescription)
                }
            }
        }
    }

    public func logoutCurrentAccount(completion: (() -> Void)? = nil) {
        let accountId = meInfo?.accountId ?? ""
        accountSwitchInProgress = true
        engine.pause()
        isPlayerDetached = false
        let c = catalog
        Task.detached { [weak self] in
            _ = Self.flushPendingQueue(catalog: c, accountId: accountId)
            c.logout()
            PendingSyncStore.shared.clear(for: accountId)
            let remaining = (try? c.accountsList())?.accounts ?? []
            await MainActor.run {
                self?.accountSwitchInProgress = false
                self?.meInfo = nil
                self?.accounts = remaining
                self?.loginAddAccount = false
                self?.store.clearLibrary()
                self?.favorites = []
                self?.historyItems = []
                self?.onlineReservations = []
                self?.upcomingReservations = []
                self?.warmDetails.removeAll()
                self?.warmOrder.removeAll()
                PageCache.remove(key: "me")
                self?.refreshPendingSyncCount()
                self?.showNotice(L10n.t("已退出当前账号"))
                completion?()
            }
        }
    }

    public func logout() {
        catalog.logout()
        meInfo = nil
        accounts = []
        store.clearLibrary()
        favorites = []
        historyItems = []
        onlineReservations = []
        upcomingReservations = []
        warmDetails.removeAll()
        warmOrder.removeAll()
        PageCache.remove(key: "me")
        showNotice("已退出登录")
    }

    // MARK: - 预约（Phase 2）

    public func isReserved(_ seriesId: String) -> Bool {
        upcomingReservations.contains { $0.seriesId == seriesId }
    }

    public func loadReservations() {
        guard isLoggedIn else {
            onlineReservations = []
            upcomingReservations = []
            return
        }
        let c = catalog
        Task.detached { [weak self] in
            let on = (try? c.reservations(online: true)) ?? []
            let off = (try? c.reservations(online: false)) ?? []
            await MainActor.run {
                self?.onlineReservations = on
                self?.upcomingReservations = off
                PageCache.write(CachedReservations(online: on, upcoming: off,
                                                   savedAt: Date().timeIntervalSince1970),
                                key: "reservations")
            }
        }
    }

    public func setReservation(seriesId: String, add: Bool) {
        guard isLoggedIn else {
            showNotice("请先登录后预约上线提醒")
            return
        }
        let c = catalog
        Task.detached { [weak self] in
            do {
                try c.setReservation(seriesId: seriesId, add: add)
                let on = (try? c.reservations(online: true)) ?? []
                let off = (try? c.reservations(online: false)) ?? []
                await MainActor.run {
                    self?.onlineReservations = on
                    self?.upcomingReservations = off
                    PageCache.write(CachedReservations(online: on, upcoming: off,
                                                       savedAt: Date().timeIntervalSince1970),
                                    key: "reservations")
                    self?.showNotice(add ? "已预约" : "已取消预约")
                }
            } catch {
                await MainActor.run {
                    self?.showNotice("预约失败：\(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - 离线下载（Phase 3）

    private func applyDownloadTasks(_ items: [DownloadTaskItem], notify: Bool) {
        if notify, downloadSettings.notifyOnComplete {
            for t in items {
                let new = t.status ?? ""
                guard let old = lastDownloadStatuses[t.id], old != new,
                      new == "completed" || new == "failed" || new == "canceled" else { continue }
                let ep = (t.episodeIndex ?? 0) > 0 ? "第 \(t.episodeIndex ?? 0) 集" : ""
                let name = "\((t.seriesTitle ?? "离线下载")) \(ep)".trimmingCharacters(in: .whitespaces)
                let msg: String
                if new == "completed" { msg = "下载完成：\(name)" }
                else if new == "failed" { msg = "下载失败：\(name)" }
                else { msg = "下载已取消：\(name)" }
                showNotice(msg, seconds: 4)
                if new == "completed" || new == "failed" {
                    NSApp.requestUserAttention(.informationalRequest)
                }
            }
        }
        lastDownloadStatuses = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.status ?? "") })
        if downloadTasks != items { downloadTasks = items }
    }

    public func refreshDownloads() {
        guard !downloadPollInFlight else { return }
        downloadPollInFlight = true
        let c = catalog
        Task.detached { [weak self] in
            let items = (try? c.downloadList()) ?? []
            await MainActor.run {
                guard let self else { return }
                self.downloadPollInFlight = false
                self.applyDownloadTasks(items, notify: true)
            }
        }
    }

    public func addDownload(detail: Detail, episodes: [DetailEpisode]) {
        guard !episodes.isEmpty else { return }
        let c = catalog
        let quality = prefs.quality
        let items: [[String: Any]] = episodes.map { ep in
            [
                "seriesId": detail.id,
                "seriesTitle": detail.title,
                "cover": detail.cover ?? "",
                "vid": ep.vid,
                "episodeIndex": ep.index,
                "episodeTitle": ep.title ?? "",
                "definition": quality
            ]
        }
        Task.detached { [weak self] in
            do {
                let count = try c.downloadAddBatch(items: items)
                await MainActor.run {
                    self?.showNotice(count > 0 ? "已加入下载队列：\(count) 集" : "没有新增下载任务")
                    self?.refreshDownloads()
                }
            } catch {
                await MainActor.run { self?.showNotice("加入下载失败：\(error.localizedDescription)") }
            }
        }
    }

    public func downloadAction(id: String, action: String) {
        let c = catalog
        Task.detached { [weak self] in
            do {
                try c.downloadAction(id: id, action: action,
                                     removeFile: action == "delete" || action == "cancel")
                await MainActor.run {
                    self?.refreshDownloads()
                    if action == "clear_completed" { self?.showNotice("已清理完成任务") }
                }
            } catch {
                await MainActor.run { self?.showNotice("下载操作失败：\(error.localizedDescription)") }
            }
        }
    }

    public func deleteDownload(id: String) {
        downloadAction(id: id, action: "delete")
    }

    public func mergeDownloadSeries(seriesId: String, seriesTitle: String) {
        let c = catalog
        Task.detached { [weak self] in
            do {
                let res = try c.downloadMerge(seriesId: seriesId, outputName: seriesTitle)
                let path = (res["outputPath"] as? String) ?? ""
                await MainActor.run {
                    self?.refreshDownloads()
                    self?.showNotice(path.isEmpty ? "整剧合并完成" : "已合并：\(path)")
                }
            } catch {
                await MainActor.run { self?.showNotice("合并失败：\(error.localizedDescription)") }
            }
        }
    }

    public func openDownloadFolder(id: String) {
        let c = catalog
        Task.detached { [weak self] in
            do { try c.downloadOpen(id: id) }
            catch { await MainActor.run { self?.showNotice("打开失败：\(error.localizedDescription)") } }
        }
    }

    public func updateDownloadSettings(_ next: DownloadSettings) {
        downloadSettings = next
        let c = catalog
        Task.detached { [weak self] in
            if let saved = try? c.downloadSetSettings(next) {
                await MainActor.run { self?.downloadSettings = saved }
            }
        }
    }

    public func mutateDownloadSettings(_ mutate: (inout DownloadSettings) -> Void) {
        var next = downloadSettings
        mutate(&next)
        let trimmed = next.downloadDir.trimmingCharacters(in: .whitespacesAndNewlines)
        next.downloadDir = trimmed.isEmpty ? AppPaths.defaultDownloadDirectory() : trimmed
        updateDownloadSettings(next)
    }

    // MARK: - Core 热更（宿主式 dylib 热替换 + Ed25519 签名源）

    private func startCoreUpdatePolling() {
        coreUpdateTimer?.invalidate()
        if let observer = coreActiveObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        coreActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.maybeAutoCheckCoreUpdate() }
        }
        pollCoreUpdateStatus()
        coreUpdateTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollCoreUpdateStatus() }
        }
    }

    private func pollCoreUpdateStatus() {
        guard !corePollInFlight else { return }
        corePollInFlight = true
        let c = catalog
        Task.detached { [weak self] in
            let st = try? c.coreUpdateStatus()
            await MainActor.run {
                self?.corePollInFlight = false
                if let st { self?.applyCoreUpdateStatus(st) }
                self?.maybeAutoCheckCoreUpdate()
            }
        }
    }

    private func maybeAutoCheckCoreUpdate() {
        guard started, prefs.usageConsent, !coreUpdateBusy, !coreAutoCheckInFlight,
              coreRestartPrompt == nil,
              ![.playing, .paused, .buffering, .loading].contains(engine.state) else { return }
        if let last = lastCoreAutoCheckAttempt,
           Date().timeIntervalSince(last) < 60 { return }
        guard CoreUpdateCadence.shouldCheck(lastCheckAt: coreUpdateStatus?.lastCheckAt) else { return }
        lastCoreAutoCheckAttempt = Date()
        coreAutoCheckInFlight = true
        let c = catalog
        Task.detached { [weak self] in
            let st = try? c.coreUpdateCheck(autoDownload: true)
            await MainActor.run {
                self?.coreAutoCheckInFlight = false
                if let st { self?.applyCoreUpdateStatus(st) }
            }
        }
    }

    private func applyCoreUpdateStatus(_ st: CoreUpdateStatus, promptIfReady: Bool = true) {
        if coreUpdateStatus != st { coreUpdateStatus = st }
        guard promptIfReady, st.isRestartReady else { return }
        let ver = st.readyVersion
        guard !ver.isEmpty, coreRestartPrompt == nil, promptedCoreVersion != ver else { return }
        coreRestartPrompt = st
        startAutoRestartCountdownIfNeeded()
    }

    private func startAutoRestartCountdownIfNeeded() {
        autoRestartTask?.cancel()
        autoRestartTask = nil
        guard prefs.autoRestartOnCoreUpdate else {
            autoRestartCountdown = nil
            return
        }
        autoRestartCountdown = 5
        autoRestartTask = Task { @MainActor [weak self] in
            for n in stride(from: 4, through: 0, by: -1) {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                guard let self, !Task.isCancelled else { return }
                self.autoRestartCountdown = n
            }
            if Task.isCancelled { return }
            self?.restartForCoreUpdate()
        }
    }

    public func restartForCoreUpdate() {
        autoRestartTask?.cancel()
        autoRestartTask = nil
        autoRestartCountdown = nil
        coreRestartPrompt = nil
        coreRollbackRestartPending = false
        restartApp()
    }

    public func snoozeCoreUpdate() {
        autoRestartTask?.cancel()
        autoRestartTask = nil
        if let st = coreRestartPrompt { promptedCoreVersion = st.readyVersion }
        coreRestartPrompt = nil
        autoRestartCountdown = nil
        showNotice("已暂缓重启，可在设置 → 更新中立即重启")
    }

    public func restartApp() {
        let path = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-n", path]
        try? p.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { NSApp.terminate(nil) }
    }

    public func refreshCoreUpdateStatus() {
        let c = catalog
        Task.detached { [weak self] in
            if let st = try? c.coreUpdateStatus() {
                await MainActor.run { self?.applyCoreUpdateStatus(st, promptIfReady: false) }
            }
        }
    }

    public func checkCoreUpdate() {
        guard !coreUpdateBusy else { return }
        coreUpdateBusy = true
        let c = catalog
        Task.detached { [weak self] in
            do {
                let st = try c.coreUpdateCheck(autoDownload: true)
                await MainActor.run {
                    self?.coreUpdateBusy = false
                    self?.applyCoreUpdateStatus(st)
                    if st.isRestartReady {
                        // 弹窗与自动重启已在 applyCoreUpdateStatus 中触发
                    } else if let err = st.lastError, !err.isEmpty {
                        self?.showNotice("Core 更新检查失败：\(err)")
                    } else {
                        self?.showNotice("Core 已是最新（v\(st.currentVersion ?? self?.catalog.coreVersion ?? "")）")
                    }
                }
            } catch {
                await MainActor.run {
                    self?.coreUpdateBusy = false
                    self?.showNotice("Core 更新检查失败：\(error.localizedDescription)")
                }
            }
        }
    }

    public func setCoreUpdateChannel(mode: String, customUrl: String? = nil) {
        let c = catalog
        Task.detached { [weak self] in
            do {
                let st = try c.coreUpdateChannel(mode: mode, customUrl: customUrl)
                await MainActor.run {
                    self?.applyCoreUpdateStatus(st, promptIfReady: false)
                    self?.showNotice("Core 更新渠道：\(st.modeLabel)")
                }
            } catch {
                await MainActor.run { self?.showNotice("切换 Core 更新渠道失败：\(error.localizedDescription)") }
            }
        }
    }

    public func rollbackCoreUpdate() {
        autoRestartTask?.cancel()
        autoRestartTask = nil
        autoRestartCountdown = nil
        coreRestartPrompt = nil
        promptedCoreVersion = ""
        let c = catalog
        Task.detached { [weak self] in
            do {
                let st = try c.coreUpdateRollback()
                await MainActor.run {
                    self?.applyCoreUpdateStatus(st, promptIfReady: false)
                    self?.coreRollbackRestartPending = true
                    self?.showNotice("已清除热更 Core，重启应用后恢复内置基线")
                }
            } catch {
                await MainActor.run { self?.showNotice("回滚 Core 失败：\(error.localizedDescription)") }
            }
        }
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

    public func refreshPendingSyncCount() {
        let key = isLoggedIn ? (meInfo?.accountId ?? "") : ""
        let n = PendingSyncStore.shared.count(for: key)
        if pendingSyncCount != n { pendingSyncCount = n }
    }

    private func pushFavoriteToCloud(_ id: String, add: Bool) {
        guard !OtherSources.isOther(id) else { return }
        let accountId = isLoggedIn ? meInfo?.accountId : nil
        let op = PendingSyncOp(kind: "favorite", seriesId: id, add: add, accountId: accountId)
        if !isLoggedIn {
            // 未登录也记录意图，登录后 loadAccount 会先回放队列再拉云端列表。
            PendingSyncStore.shared.enqueue(op)
            refreshPendingSyncCount()
            return
        }
        let c = catalog
        Task.detached { [weak self] in
            do {
                try c.favoriteSet(seriesId: id, add: add)
                PendingSyncStore.shared.remove(kind: "favorite", seriesId: id, accountId: accountId)
            } catch {
                PendingSyncStore.shared.enqueue(op)
                await MainActor.run {
                    self?.showNotice("云端同步失败，已加入待同步队列", seconds: 2.2)
                }
            }
            await MainActor.run { self?.refreshPendingSyncCount() }
        }
    }

    public func deleteHistory(_ id: String) {
        store.deleteHistory(id)
        historyItems = store.history()
        let accountId = isLoggedIn ? meInfo?.accountId : nil
        let op = PendingSyncOp(kind: "historyDelete", seriesId: id, accountId: accountId)
        if isLoggedIn {
            let c = catalog
            Task.detached { [weak self] in
                do {
                    try c.historyDelete(seriesId: id)
                    PendingSyncStore.shared.remove(kind: "historyDelete", seriesId: id, accountId: accountId)
                } catch {
                    PendingSyncStore.shared.enqueue(op)
                    await MainActor.run {
                        self?.showNotice("离线删除已加入待同步队列", seconds: 2.2)
                    }
                }
                await MainActor.run { self?.refreshPendingSyncCount() }
            }
        } else {
            PendingSyncStore.shared.enqueue(op)
            refreshPendingSyncCount()
        }
        showNotice("已从观看历史移除")
    }

    // MARK: - 离线同步队列

    nonisolated private static func flushPendingQueue(catalog: CatalogService, accountId: String) -> (sent: Int, remaining: Int) {
        let ops = PendingSyncStore.shared.all(for: accountId)
        guard !ops.isEmpty else { return (0, 0) }
        var remaining: [PendingSyncOp] = []
        var sent = 0
        for op in ops {
            do {
                switch op.kind {
                case "favorite":
                    try catalog.favoriteSet(seriesId: op.seriesId, add: op.add ?? false)
                case "historyDelete":
                    try catalog.historyDelete(seriesId: op.seriesId)
                case "progress":
                    guard let vid = op.vid, !vid.isEmpty else { continue }
                    let synced = try catalog.reportProgress(
                        seriesId: op.seriesId, vid: vid, index: op.episodeIndex ?? 1,
                        positionMs: Int64(op.positionMs ?? 0), title: op.title ?? "",
                        cover: op.cover ?? "", episodeCount: op.episodeCount ?? 0,
                        accountId: accountId.isEmpty ? nil : accountId
                    )
                    if !synced { remaining.append(op); continue }
                default:
                    continue
                }
                sent += 1
            } catch {
                remaining.append(op)
            }
        }
        PendingSyncStore.shared.replace(for: accountId, with: remaining)
        return (sent, remaining.count)
    }

    private func startPendingSyncTimer() {
        pendingSyncTimer?.invalidate()
        pendingSyncTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.syncPendingQueueIfNeeded() }
        }
    }

    public func syncPendingQueueIfNeeded() {
        guard isLoggedIn, !pendingSyncInFlight else { return }
        let accountId = meInfo?.accountId ?? ""
        guard PendingSyncStore.shared.count(for: accountId) > 0 else {
            refreshPendingSyncCount()
            return
        }
        pendingSyncInFlight = true
        let c = catalog
        Task.detached { [weak self] in
            let result = Self.flushPendingQueue(catalog: c, accountId: accountId)
            await MainActor.run {
                self?.pendingSyncInFlight = false
                self?.refreshPendingSyncCount()
                if result.sent > 0 {
                    self?.showNotice("已同步 \(result.sent) 条离线收藏/历史变更", seconds: 2.2)
                    self?.favorites = LocalStore.shared.favorites()
                    self?.historyItems = LocalStore.shared.history()
                }
            }
        }
    }

    // MARK: - 导航与播放

    public func selectTab(_ tab: MainTab, autoDetachPlayer: Bool = true) {
        if autoDetachPlayer, path.last?.isPlayer == true, hasLivePlayback {
            detachEmbeddedPlayerForBrowsing(to: tab)
            return
        }
        if path.last?.isPlayer == true {
            engine.pause()
            isPlayerDetached = false
            autoDetachedCompact = false
        }
        activeTab = tab
        path.removeAll()
        preview.cancel()
        if tab == .history { historyItems = store.history() }
    }

    /// 正在内嵌播放器播放时换栏目：不暂停，自动转到独立播放器继续播放。
    private var hasLivePlayback: Bool {
        switch engine.state {
        case .loading, .playing, .paused, .buffering: return true
        default: return false
        }
    }

    private func detachEmbeddedPlayerForBrowsing(to tab: MainTab) {
        syncMenuConfig()
        isPlayerDetached = true
        autoDetachedCompact = true
        playerWindowAlwaysOnTop = true
        activeTab = tab
        path.removeAll()
        preview.cancel()
        if tab == .history { historyItems = store.history() }
        autoDetachPlayerRequest &+= 1
        showNotice("已自动转入独立播放器继续播放", seconds: 2.2)
    }

    /// 收回独立播放器：主窗口切回内嵌播放器，独立窗口自行关闭，播放不中断。
    public func attachPlayer() {
        guard isPlayerDetached else { return }
        let id = playbackDetail?.id ?? detail?.id ?? engine.meta.seriesId
        let wasAutoDetached = autoDetachedCompact
        isPlayerDetached = false
        autoDetachedCompact = false
        if !id.isEmpty {
            // 自动独立播放后收回：只压入播放页，返回时回到切换前的栏目，不丢浏览位置。
            path = wasAutoDetached ? [.player(id)] : [.detail(id), .player(id)]
        }
    }

    /// 侧边栏「正在播放」入口：已独立播放则聚焦独立窗，否则回主窗口播放页。
    public func openNowPlaying() {
        if isPlayerDetached {
            focusPlayerWindow()
            return
        }
        guard path.last?.isPlayer != true else { return }
        let id = playbackDetail?.id ?? detail?.id ?? engine.meta.seriesId
        guard !id.isEmpty else { return }
        path = [.player(id)]
    }

    /// 把独立播放器窗口提到前台。
    public func focusPlayerWindow() {
        guard isPlayerDetached else { return }
        NotificationCenter.default.post(name: .guoduoFocusPlayerWindow, object: nil)
    }

    /// 从首页“查看全部”等入口直达指定榜单。
    public func openRank(board: String) {
        rankBoard = board
        selectTab(.rank)
    }

    public func goBack() {
        let leavingPlayer = path.last?.isPlayer == true
        if leavingPlayer {
            engine.pause()
            isPlayerDetached = false
            autoDetachedCompact = false
        }
        if !path.isEmpty { path.removeLast() }
        else if activeTab != .home { activeTab = .home }
        if path.isEmpty && activeTab == .history { historyItems = store.history() }
    }

    public func openSeries(id: String, resumeAtMs: Int64? = nil) async {
        openSeriesToken += 1
        let token = openSeriesToken
        // 若是从焦点预告点进来，把盒面已播的位置作为续播起点
        let previewPos = preview.previewPosition(seriesId: id)
        preview.cancel()
        let startAt = resumeAtMs ?? previewPos ?? 0

        if OtherSources.isOther(id) {
            do {
                let d = try await OtherSources.shared.detail(seriesId: id)
                guard token == openSeriesToken else { return }
                detail = d
                seasons = []
                gears = []
                danmaku = []
                comments = []
                path = [.detail(id)]
                if startAt > 0 { showNotice("从上次观看位置继续") }
            } catch {
                if token == openSeriesToken { setErrorMessage(error.localizedDescription) }
            }
            return
        }

        if let warm = warmDetailLookup(id) {
            detail = warm.detail
            seasons = warm.seasons
            gears = []
            danmaku = []
            comments = []
            path = [.detail(id)]
            if let firstVid = warm.detail.episodes.first?.vid, !firstVid.isEmpty {
                loadFirstComments(seriesId: warm.detail.id, firstVid: firstVid, token: token)
            }
            if startAt > 0 { showNotice("从上次观看位置继续") }
            return
        }

        do {
            let c = catalog
            let d = try await Task.detached { try c.detail(id: id) }.value
            guard token == openSeriesToken else { return }
            let ss = try? await Task.detached { try c.seasons(id: id) }.value
            guard token == openSeriesToken else { return }
            detail = d
            seasons = ss ?? []
            storeWarmDetail(id: id, detail: d, seasons: ss ?? [])
            gears = []
            danmaku = []
            comments = []
            path = [.detail(id)]
            // 首集评论异步加载，避免在主线程做核心/网络调用造成打开详情卡顿。
            if let firstVid = d.episodes.first?.vid, !firstVid.isEmpty {
                loadFirstComments(seriesId: d.id, firstVid: firstVid, token: token)
            }
            if startAt > 0 { showNotice("从上次观看位置继续") }
        } catch {
            if token == openSeriesToken { setErrorMessage(error.localizedDescription) }
        }
    }

    private func loadFirstComments(seriesId: String, firstVid: String, token: Int) {
        let c = catalog
        Task.detached { [weak self] in
            let items = (try? c.comments(id: seriesId, vid: firstVid))?.items ?? []
            await MainActor.run {
                guard let self, self.openSeriesToken == token, self.detail?.id == seriesId else { return }
                self.comments = items
                self.syncMenuConfig()
            }
        }
    }

    public func playEpisode(_ index: Int, startAtMs: Int64? = nil, usePlaybackContext: Bool = false, forceFresh: Bool = false) {
        let chosen = usePlaybackContext ? (playbackDetail ?? detail) : detail
        guard let detail = chosen else { return }
        guard index >= 0, index < detail.episodes.count else { return }
        if !usePlaybackContext && isPlayerDetached { isPlayerDetached = false }
        playbackDetail = detail
        if prefs.mergeEpisodes { rebuildMergedPlan() }
        let clamped = index
        playRequestToken += 1
        let token = playRequestToken
        playbackRecoveryTask?.cancel()
        playbackRecoveryTask = nil
        playbackRecoveryAttempts = 0
        if !forceFresh { crossSourceRecoveryTried = false }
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
        // 只有上次观看的正是这一集时才恢复进度，避免点第 10 集却跳到上次第 3 集的时间点。
        let resume: Int64 = {
            if let startAtMs { return max(0, startAtMs) }
            guard let r = store.resumePosition(seriesID), r.episodeIndex == epNo else { return 0 }
            if epDuration > 0 && r.positionMs >= epDuration * 1000 - 5000 { return 0 }
            return Int64(max(0, r.positionMs))
        }()
        let introMs = Int64(max(0, prefs.skipBySeries[seriesID]?.introSeconds ?? 0) * 1000)
        let effectiveResume: Int64 = (startAtMs == nil && introMs > 0 && resume <= introMs) ? introMs : resume
        lastOutroSkippedKey = ""
        Task.detached { [weak self] in
            guard let self else { return }
            if OtherSources.isOther(seriesID) {
                do {
                    let list = try await OtherSources.shared.play(seriesId: seriesID, vid: epVid)
                    await MainActor.run {
                        guard self.playRequestToken == token else { return }
                        self.gears = list
                        self.danmaku = []
                        self.comments = []
                        guard let picked = list.first else {
                            self.setErrorMessage("这一集暂无可播放地址")
                            return
                        }
                        self.engine.setRate(self.effectivePlaybackSpeed)
                        self.engine.load(gear: picked, startAt: Double(effectiveResume) / 1000.0, autoPlay: true,
                                         meta: PlaybackMeta(seriesId: seriesID, title: seriesTitle,
                                                            cover: seriesCover,
                                                            episodeIndex: clamped, episodeNo: epNo),
                                         gears: list)
                        self.setErrorMessage(nil)
                        if !self.isPlayerDetached { self.path = [.detail(seriesID), .player(seriesID)] }
                        self.syncMenuConfig()
                        self.preloadNextEpisodeIfNeeded(currentIndex: clamped)
                    }
                } catch {
                    await MainActor.run {
                        guard self.playRequestToken == token else { return }
                        self.setErrorMessage(error.localizedDescription)
                    }
                }
                return
            }
            do {
                let list: [Gear]
                do {
                    list = try media.gears(for: epVid, fresh: forceFresh)
                } catch {
                    if forceFresh { throw error }
                    media.invalidate(epVid)
                    list = try media.gears(for: epVid, fresh: true, online: true)
                }
                let picked = media.pickGear(list, prefer: quality)
                await MainActor.run {
                    guard self.playRequestToken == token else { return }
                    self.gears = list
                    self.danmaku = []
                    self.comments = []
                    if let picked {
                        self.engine.setRate(self.effectivePlaybackSpeed)
                        self.engine.load(gear: picked, startAt: Double(effectiveResume) / 1000.0, autoPlay: true,
                                         meta: PlaybackMeta(seriesId: seriesID, title: seriesTitle,
                                                            cover: seriesCover,
                                                            episodeIndex: clamped, episodeNo: epNo),
                                         gears: list)
                        self.setErrorMessage(nil)
                        if !self.isPlayerDetached { self.path = [.detail(seriesID), .player(seriesID)] }
                        self.syncMenuConfig()
                        self.preloadNextEpisodeIfNeeded(currentIndex: clamped)
                        // 参考绿果 PC：不要在首帧前阻塞等待弹幕/评论请求，避免抢占连接触发上游风控
                        self.refreshEngagement(seriesID: seriesID, vid: epVid,
                                               episodeIndex: clamped, duration: epDuration, token: token,
                                               expectedSeriesID: seriesID)
                    } else {
                        self.setErrorMessage("这一集暂无可播放清晰度")
                    }
                }
            } catch {
                await MainActor.run {
                    guard self.playRequestToken == token else { return }
                    self.setErrorMessage(error.localizedDescription)
                }
            }
        }
    }

    public var currentSkipSettings: EpisodeSkipSettings {
        let id = currentSkipSeriesID
        return prefs.skipBySeries[id] ?? EpisodeSkipSettings()
    }

    public var currentSkipSeriesID: String {
        let meta = engine.meta.seriesId
        if !meta.isEmpty { return meta }
        return playbackDetail?.id ?? detail?.id ?? ""
    }

    public func updateSkipSettings(intro: Double, outro: Double) {
        let id = currentSkipSeriesID
        guard !id.isEmpty else { return }
        let clampedIntro = min(max(0, intro.rounded()), 180)
        let clampedOutro = min(max(0, outro.rounded()), 180)
        updatePrefs { prefs in
            var map = prefs.skipBySeries
            if clampedIntro == 0 && clampedOutro == 0 {
                map.removeValue(forKey: id)
            } else {
                map[id] = EpisodeSkipSettings(introSeconds: clampedIntro, outroSeconds: clampedOutro)
            }
            prefs.skipBySeries = map
        }
        lastOutroSkippedKey = ""
        syncMenuConfig()
    }

    private func maybeSkipOutro(detail: Detail, epIndex: Int, ep: DetailEpisode, ms: Int64) {
        guard prefs.autoplayNext,
              let skip = prefs.skipBySeries[detail.id], skip.outroSeconds > 0,
              engine.duration > skip.outroSeconds + 5 else { return }
        let key = "\(detail.id)|\(ep.index)"
        guard key != lastOutroSkippedKey,
              Double(ms) / 1000.0 >= engine.duration - skip.outroSeconds else { return }
        let hasNextEpisode = epIndex + 1 < detail.episodes.count
        let hasNextSeason: Bool = {
            guard let i = seasons.firstIndex(where: { $0.id == detail.id }) else { return false }
            return i + 1 < seasons.count
        }()
        guard hasNextEpisode || hasNextSeason else { return }
        lastOutroSkippedKey = key
        showNotice("已跳过片尾", seconds: 1.2)
        advanceToNextEpisode()
    }

    /// 自动连播：本季下一集；播完最后一集时切到下一季第 1 集。
    public func advanceToNextEpisode() {
        guard let d = playbackDetail ?? detail else { return }
        let next = engine.meta.episodeIndex + 1
        if next < d.episodes.count {
            playEpisode(next, usePlaybackContext: true)
            return
        }
        guard let i = seasons.firstIndex(where: { $0.id == d.id }), i + 1 < seasons.count else { return }
        let nextSeason = seasons[i + 1]
        Task { @MainActor in
            await openSeries(id: nextSeason.id)
            guard detail?.id == nextSeason.id else { return }
            playEpisode(0)
        }
    }

    private func refreshEngagement(seriesID: String, vid: String, episodeIndex: Int,
                                   duration: Int, token: Int, expectedSeriesID: String? = nil) {
        if OtherSources.isOther(seriesID) { return }
        let c = catalog
        Task.detached { [weak self] in
            let dm = try? c.danmaku(id: seriesID, vid: vid, durationSec: duration)
            let cm = try? c.comments(id: seriesID, vid: vid)
            await MainActor.run {
                guard let self, self.playRequestToken == token,
                      self.engine.meta.episodeIndex == episodeIndex else { return }
                if let expected = expectedSeriesID, (self.playbackDetail?.id ?? self.detail?.id) != expected { return }
                self.danmaku = dm?.items ?? []
                self.comments = cm?.items ?? []
                self.syncMenuConfig()
            }
        }
    }

    private func preloadNextEpisodeIfNeeded(currentIndex: Int) {
        guard prefs.gaplessPlayback, prefs.autoplayNext, !prefs.singleLoop else { return }
        guard let d = playbackDetail ?? detail, currentIndex + 1 < d.episodes.count else { return }
        let nextEp = d.episodes[currentIndex + 1]
        let seriesID = d.id
        let title = d.title
        let cover = d.cover ?? ""
        let nextIndex = currentIndex + 1
        let quality = prefs.quality
        if OtherSources.isOther(seriesID) {
            Task.detached { [weak self] in
                guard let list = try? await OtherSources.shared.play(seriesId: seriesID, vid: nextEp.vid),
                      let gear = list.first else { return }
                await MainActor.run {
                    guard let self, self.prefs.gaplessPlayback, self.prefs.autoplayNext, !self.prefs.singleLoop, (self.playbackDetail?.id ?? self.detail?.id) == seriesID,
                          self.engine.meta.episodeIndex == currentIndex else { return }
                    let meta = PlaybackMeta(seriesId: seriesID, title: title, cover: cover,
                                            episodeIndex: nextIndex, episodeNo: nextEp.index)
                    self.engine.enqueueNext(gear: gear, meta: meta, gears: list)
                }
            }
        } else {
            let media = self.media
            Task.detached { [weak self] in
                guard let list = try? media.gears(for: nextEp.vid),
                      let gear = media.pickGear(list, prefer: quality) else { return }
                await MainActor.run {
                    guard let self, self.prefs.gaplessPlayback, self.prefs.autoplayNext, !self.prefs.singleLoop, (self.playbackDetail?.id ?? self.detail?.id) == seriesID,
                          self.engine.meta.episodeIndex == currentIndex else { return }
                    let meta = PlaybackMeta(seriesId: seriesID, title: title, cover: cover,
                                            episodeIndex: nextIndex, episodeNo: nextEp.index)
                    self.engine.enqueueNext(gear: gear, meta: meta, gears: list)
                }
            }
        }
    }

    private func handleGaplessAdvance(meta: PlaybackMeta, gears: [Gear]) {
        playbackRecoveryTask?.cancel()
        playbackRecoveryTask = nil
        playbackRecoveryAttempts = 0
        if prefs.singleLoop {
            playEpisode(max(0, meta.episodeIndex - 1), startAtMs: 0, usePlaybackContext: true)
            return
        }
        guard let d = playbackDetail ?? detail, d.id == meta.seriesId else { return }
        self.gears = gears
        if abs(engine.rate - effectivePlaybackSpeed) > 0.001 {
            engine.setRate(effectivePlaybackSpeed)
        }
        syncMenuConfig()
        // 预加载无缝切集后同样跳过本剧片头。
        if let skip = prefs.skipBySeries[meta.seriesId], skip.introSeconds > 0,
           engine.currentTime < skip.introSeconds {
            engine.seek(to: skip.introSeconds)
        }
        lastOutroSkippedKey = ""
        if OtherSources.isOther(d.id) {
            danmaku = []
            comments = []
            return
        }
        guard meta.episodeIndex >= 0, meta.episodeIndex < d.episodes.count else { return }
        let ep = d.episodes[meta.episodeIndex]
        let c = catalog
        Task.detached { [weak self] in
            let dm = try? c.danmaku(id: d.id, vid: ep.vid, durationSec: ep.duration ?? 0)
            let cm = try? c.comments(id: d.id, vid: ep.vid)
            await MainActor.run {
                guard let self, self.detail?.id == d.id,
                      self.engine.meta.episodeIndex == meta.episodeIndex else { return }
                self.danmaku = dm?.items ?? []
                self.comments = cm?.items ?? []
                self.syncMenuConfig()
            }
        }
    }

    public func selectGear(_ gear: Gear) {
        engine.switchGear(to: gear)
        updatePrefs { $0.quality = gear.definition ?? $0.quality }
        syncMenuConfig()
        preloadNextEpisodeIfNeeded(currentIndex: engine.meta.episodeIndex)
    }

    public func setSpeed(_ rate: Float) {
        engine.setRate(rate)
        updatePrefs { $0.playbackSpeed = rate }
        syncMenuConfig()
    }

    /// 播放诊断面板的「重试」：强制刷新播放模型（fresh=1）并重载当前集（保留当前进度）。
    public func retryCurrentPlayback() {
        guard let d = playbackDetail ?? detail, !d.episodes.isEmpty else {
            showNotice("当前没有可重试的剧集")
            return
        }
        let idx = max(0, min(engine.meta.episodeIndex, d.episodes.count - 1))
        let vid = d.episodes[idx].vid
        playbackRecoveryTask?.cancel()
        playbackRecoveryTask = nil
        playbackRecoveryAttempts = 0
        crossSourceRecoveryTried = false
        if !OtherSources.isOther(d.id) { media.invalidate(vid) }
        let pos = Int64(max(0, engine.currentTime) * 1000)
        showNotice("正在重试第 \(d.episodes[idx].index) 集…")
        playEpisode(idx, startAtMs: pos, usePlaybackContext: true, forceFresh: true)
    }

    /// 自动恢复：本地流式代理 502 / 最终播放失败时，强制 fresh=1 拉新播放模型并重载。
    /// 先同清晰度重试，之后按 1080→720→540→480→360 逐级降档；同时加 online=1 绕过异常离线文件。
    private func recoverFromPlaybackFailure(reason: String) {
        guard let d = playbackDetail ?? detail, !d.episodes.isEmpty else { return }
        let idx = max(0, min(engine.meta.episodeIndex, d.episodes.count - 1))
        guard idx >= 0, idx < d.episodes.count else { return }
        guard playbackRecoveryAttempts < maxPlaybackRecoveryAttempts else {
            if OtherSources.isOther(d.id), !crossSourceRecoveryTried {
                crossSourceRecoveryTried = true
                attemptCrossSourceRecovery(detail: d, episodeIndex: idx, position: engine.currentTime)
                return
            }
            let friendly = "本集暂无可用播放源（已自动刷新 \(playbackRecoveryAttempts) 次）。可换一集、切换清晰度或稍后重试。"
            if engine.errorMessage != friendly { engine.surfaceFailure(friendly) }
            return
        }
        playbackRecoveryAttempts += 1
        let attempt = playbackRecoveryAttempts
        let token = playRequestToken
        let ep = d.episodes[idx]
        let seriesID = d.id
        let pos = max(0, engine.currentTime)
        let previousSide = engine.currentGear?.shortSide ?? 1080
        let lowerSide = media.nextLowerQuality(currentShortSide: previousSide)
        let prefer: String? = attempt <= 1 ? prefs.quality : (lowerSide > 0 ? "\(lowerSide)p" : nil)
        let maxSide = attempt <= 1 ? 1080 : max(360, lowerSide)
        let meta = PlaybackMeta(seriesId: seriesID, title: d.title, cover: d.cover ?? "",
                                episodeIndex: idx, episodeNo: ep.index)
        showNotice("播放源暂时不可用，正在刷新（\(attempt)/\(maxPlaybackRecoveryAttempts)）…", seconds: 2.4)
        let media = self.media
        playbackRecoveryTask?.cancel()
        playbackRecoveryTask = Task.detached { [weak self] in
            guard let self else { return }
            var nextList: [Gear]?
            var errText: String?
            do {
                if OtherSources.isOther(seriesID) {
                    nextList = try await OtherSources.shared.play(seriesId: seriesID, vid: ep.vid)
                } else {
                    media.invalidate(ep.vid)
                    nextList = try media.gears(for: ep.vid, fresh: true, online: attempt > 1)
                }
            } catch {
                errText = error.localizedDescription
            }
            await MainActor.run { [weak self] in
                guard let self, self.playRequestToken == token else { return }
                if let list = nextList, !list.isEmpty,
                   let gear = media.pickGear(list, prefer: prefer, maxShortSide: maxSide) {
                    self.gears = list
                    let useMeta = self.engine.meta.seriesId == seriesID ? self.engine.meta : meta
                    self.engine.load(gear: gear, startAt: pos, autoPlay: true,
                                     meta: useMeta, gears: list)
                    self.syncMenuConfig()
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        guard let self, self.playRequestToken == token,
                              self.engine.state == .playing else { return }
                        self.playbackRecoveryAttempts = 0
                    }
                } else {
                    self.scheduleNextPlaybackRecovery(reason: errText ?? "没有可用播放清晰度")
                }
            }
        }
    }

    private func attemptCrossSourceRecovery(detail d: Detail, episodeIndex idx: Int, position: Double) {
        guard let currentKind = OtherSources.otherSourceKind(of: d.id) else { return }
        let targetKind: OtherSourceKind = currentKind == .xifan ? .hema : .xifan
        let ep = d.episodes[idx]
        let title = d.title
        let episodeNo = ep.index
        let token = playRequestToken
        showNotice("当前片源不可用，正在尝试切换到\(targetKind.label)…", seconds: 2.4)
        Task.detached { [weak self] in
            var newDetail: Detail?
            var targetIndex: Int?
            do {
                let page = try await OtherSources.shared.search(source: targetKind.rawValue,
                                                                keyword: title, page: 1)
                if let series = pickCrossSourceSeries(page.items, title: title) {
                    let detail = try await OtherSources.shared.detail(seriesId: series.id)
                    if let i = pickCrossSourceEpisode(in: detail, episodeNo: episodeNo) {
                        newDetail = detail
                        targetIndex = i
                    }
                }
            } catch {
                // 换源失败时按原错误提示用户，不覆盖当前播放状态。
            }
            await MainActor.run { [weak self] in
                guard let self, self.playRequestToken == token else { return }
                guard let newDetail, let targetIndex else {
                    let friendly = "本集暂无可用播放源（已自动刷新 \(self.playbackRecoveryAttempts) 次）。可换一集、切换清晰度或稍后重试。"
                    if self.engine.errorMessage != friendly { self.engine.surfaceFailure(friendly) }
                    return
                }
                self.detail = newDetail
                self.playbackDetail = newDetail
                self.gears = []
                self.danmaku = []
                self.comments = []
                self.path = [.detail(newDetail.id), .player(newDetail.id)]
                self.showNotice("已切换到\(OtherSources.sourceLabel(forSeriesID: newDetail.id) ?? "其他片源")：\(newDetail.title)")
                self.playEpisode(targetIndex, startAtMs: Int64(max(0, position) * 1000),
                                 usePlaybackContext: true, forceFresh: true)
            }
        }
    }

    private func scheduleNextPlaybackRecovery(reason: String) {
        guard playbackRecoveryAttempts < maxPlaybackRecoveryAttempts else {
            engine.surfaceFailure("本集暂无可用播放源（已自动刷新 \(playbackRecoveryAttempts) 次）。可换一集、切换清晰度或稍后重试。")
            return
        }
        playbackRecoveryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let self, !Task.isCancelled else { return }
            self.recoverFromPlaybackFailure(reason: reason)
        }
    }

    /// 确定性一键自动修复：刷新取流 → 换清晰度 → 换备用线路，逐步实测是否恢复播放。
    @MainActor
    public func autoRepairPlayback() async -> [String] {
        var log: [String] = []
        guard let d = playbackDetail ?? detail, !d.episodes.isEmpty else {
            return ["当前没有可修复的播放会话"]
        }
        let idx = max(0, min(engine.meta.episodeIndex, d.episodes.count - 1))
        let epLabel = "第 \(d.episodes[idx].index) 集"
        showNotice("正在一键自动修复播放…")

        log.append("① 刷新取流并重载 \(epLabel)（清空媒体缓存）")
        retryCurrentPlayback()
        if await waitForPlaybackHealthy(after: engine.currentTime, timeout: 5.0) {
            log.append("✅ 刷新取流后已恢复播放")
            showNotice("自动修复成功：已刷新取流恢复播放")
            return log
        }
        log.append("　刷新后仍未恢复：\(engine.errorMessage ?? "状态 \(engine.state)")")

        if !OtherSources.isOther(d.id), let current = engine.currentGear, gears.count > 1 {
            let others = gears.filter { $0.id != current.id }
            let lower = others.min { $0.shortSide < $1.shortSide } ?? others.first
            if let lower {
                log.append("② 切换清晰度：\(current.definition) → \(lower.definition)")
                let pos = engine.currentTime
                selectGear(lower)
                engine.seek(to: pos)
                if await waitForPlaybackHealthy(after: pos, timeout: 4.0) {
                    log.append("✅ 切换清晰度后已恢复播放")
                    showNotice("自动修复成功：已切换到 \(lower.definition)")
                    return log
                }
                log.append("　切换清晰度后仍未恢复：\(engine.errorMessage ?? "状态 \(engine.state)")")
            }
        } else {
            log.append("② 无可用备用清晰度，跳过降清晰度")
        }

        if let gear = engine.currentGear {
            let backup = (gear.backupUrl ?? "").isEmpty ? (gear.backupUrls ?? []).first ?? "" : gear.backupUrl ?? ""
            if !backup.isEmpty {
                log.append("③ 切换同一清晰度的备用线路并重启播放会话")
                let pos = engine.currentTime
                engine.load(gear: gear, startAt: pos, autoPlay: true, urlOverride: backup)
                if await waitForPlaybackHealthy(after: pos, timeout: 4.0) {
                    log.append("✅ 切换备用线路后已恢复播放")
                    showNotice("自动修复成功：已切换备用线路")
                    return log
                }
                log.append("　切换备用线路后仍未恢复：\(engine.errorMessage ?? "状态 \(engine.state)")")
            } else {
                log.append("③ 当前清晰度没有备用线路，跳过")
            }
        }

        log.append("❌ 自动修复未成功，请检查网络连接、片源可用性或稍后重试")
        showNotice("自动修复未成功，请查看修复记录")
        return log
    }

    @MainActor
    private func waitForPlaybackHealthy(after baseline: Double, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return false }
            if engine.state == .playing && engine.currentTime > baseline + 0.35 {
                return true
            }
            if engine.state == .failed { return false }
        }
        return false
    }

    public func updatePrefs(_ mutate: (inout AppPreferences) -> Void) {
        let old = prefs
        store.updatePrefs(mutate)
        prefs = store.prefs
        if prefs.sleepTimerMinutes == 0 { sleepAccumMs = 0 }
        if let mode = ThemeMode(rawValue: prefs.themeMode) { themeMode = mode }
        if !prefs.autoRestartOnCoreUpdate, autoRestartCountdown != nil {
            autoRestartTask?.cancel()
            autoRestartTask = nil
            autoRestartCountdown = nil
        }
        // 遥控 / 恢复默认等只改 prefs 的路径，也要同步到播放器实际读取的弹幕设置副本
        let syncedDanmaku = DanmakuSettings(
            enabled: prefs.danmakuEnabled,
            speedIndex: prefs.danmakuSpeedIndex,
            sizeIndex: prefs.danmakuSizeIndex,
            alphaIndex: prefs.danmakuAlphaIndex,
            lineIndex: prefs.danmakuLineIndex,
            placeIndex: prefs.danmakuPositionIndex,
            maxOnScreen: danmakuSettings.maxOnScreen
        )
        if syncedDanmaku != danmakuSettings { danmakuSettings = syncedDanmaku }
        // 单集循环 / 无缝连播 / 自动连播互相影响：已经预加载的下一集要清掉，避免盖过单集循环
        if old.singleLoop != prefs.singleLoop || old.gaplessPlayback != prefs.gaplessPlayback || old.autoplayNext != prefs.autoplayNext {
            if prefs.singleLoop || !prefs.gaplessPlayback || !prefs.autoplayNext {
                engine.clearQueuedNext()
            } else if engine.state == .playing || engine.state == .paused || engine.state == .buffering {
                preloadNextEpisodeIfNeeded(currentIndex: engine.meta.episodeIndex)
            }
        }
        // 换集保持倍速 / 取消保持倍速：立即影响当前播放速度
        if old.speedLocked != prefs.speedLocked {
            let target: Float = prefs.speedLocked ? prefs.playbackSpeed : 1.0
            if abs(engine.rate - target) > 0.001 { engine.setRate(target) }
        }
        // 默认清晰度：正在播放时立即切到对应档位（当前档位相同则跳过）
        if old.quality != prefs.quality,
           [PlaybackEngine.State.playing, .paused, .buffering, .loading].contains(engine.state),
           let targetGear = gears.first(where: { ($0.definition ?? "").lowercased() == prefs.quality.lowercased() }),
           (engine.currentGear?.definition ?? "").lowercased() != (targetGear.definition ?? "").lowercased() {
            engine.switchGear(to: targetGear)
            preloadNextEpisodeIfNeeded(currentIndex: engine.meta.episodeIndex)
        }
        if old.homePreview && !prefs.homePreview { preview.cancel() }
        syncRestingState()
        syncMenuConfig()
    }

    /// 休息时段是计算属性驱动的状态：必须发布 isResting，否则休息结束后 SwiftUI
    /// 不会重算 RootView，安静屏会永远停在 00:00 遮住整个窗口（看起来像卡死）。
    private func syncRestingState(now: Date = Date()) {
        let resting = care.isResting(prefs: prefs, now: now)
        if isResting != resting { isResting = resting }
        if resting {
            if engine.state == .playing { engine.pause() }
            lastCareTick = now
            if restSecondsLeft != 0 { restSecondsLeft = 0 }
        }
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

    private struct SearchFetch {
        var core: SearchResponse?
        var coreError: String?
        var xifan: OtherSources.OtherPage?
        var hema: OtherSources.OtherPage?
        var corePage: Int
        var xifanPage: Int
        var hemaPage: Int
    }

    private func fetchSearchPage(query: String, corePage: Int, xifanPage: Int, hemaPage: Int) async -> SearchFetch {
        let c = catalog
        return await Task.detached {
            let xTask = Task { () -> OtherSources.OtherPage? in
                guard xifanPage > 0 else { return nil }
                return try? await OtherSources.shared.search(source: OtherSourceKind.xifan.rawValue,
                                                             keyword: query, page: xifanPage)
            }
            let hTask = Task { () -> OtherSources.OtherPage? in
                guard hemaPage > 0 else { return nil }
                return try? await OtherSources.shared.search(source: OtherSourceKind.hema.rawValue,
                                                             keyword: query, page: hemaPage)
            }
            var coreRes: SearchResponse?
            var coreErr: String?
            if corePage > 0 {
                do {
                    coreRes = try c.searchWithFallback(q: query, page: corePage)
                } catch {
                    coreErr = error.localizedDescription
                    if corePage == 1 {
                        let sg = (try? c.suggest(q: query).series) ?? []
                        if !sg.isEmpty {
                            coreRes = SearchResponse(items: sg, page: 1, total: sg.count, more: false)
                        }
                    }
                }
            }
            let x = await xTask.value
            let h = await hTask.value
            return SearchFetch(core: coreRes, coreError: coreErr, xifan: x, hema: h,
                               corePage: corePage, xifanPage: xifanPage, hemaPage: hemaPage)
        }.value
    }

    private func mergeSearchItems(existing: [Series], incoming: [Series]) -> [Series] {
        var seen = Set(existing.map(\.id))
        var out = existing
        for s in incoming where !seen.contains(s.id) {
            out.append(s)
            seen.insert(s.id)
        }
        return out
    }

    /// 首页“西饭/河马”查看全部：进入搜索页并直接展示该来源的浏览结果。
    public func openSourceBrowse(_ source: String) {
        let token = searchToken + 1
        searchToken = token
        searchSourceFilter = source
        searchQuery = ""
        searchActiveQuery = ""
        searchResults = []
        searchLoading = true
        searchLoadingMore = false
        searchMore = false
        searchSuggestions = []
        searchSuggestionSeries = []
        sourceBrowsePage = 1
        sourceBrowseMore = false
        activeTab = .search
        path.removeAll()
        Task.detached { [weak self] in
            let page = try? await OtherSources.shared.browse(source: source, genre: "", page: 1)
            await MainActor.run { [weak self] in
                guard let self, token == self.searchToken else { return }
                self.searchResults = page?.items ?? []
                self.sourceBrowseMore = page?.hasMore ?? false
                self.searchMore = self.sourceBrowseMore
                self.searchLoading = false
            }
        }
    }

    public func clearSourceBrowse() {
        searchToken += 1
        searchSourceFilter = nil
        sourceBrowseMore = false
        searchResults = []
        searchMore = false
        searchLoading = false
        searchLoadingMore = false
        searchQuery = ""
        searchActiveQuery = ""
    }

    public func updateSearchSuggestions(for q: String) {
        suggestionToken += 1
        let token = suggestionToken
        let query = q.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            if !searchSuggestions.isEmpty { searchSuggestions = [] }
            if !searchSuggestionSeries.isEmpty { searchSuggestionSeries = [] }
            return
        }
        let c = catalog
        Task.detached { [weak self] in
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled else { return }
            let sg = try? c.suggest(q: query)
            var words = sg?.items ?? []
            if let series = sg?.series {
                words.append(contentsOf: series.prefix(4).map(\.title))
            }
            var seen = Set<String>()
            let merged = words.filter { !$0.isEmpty && seen.insert($0).inserted }
            let top = Array(merged.prefix(8))
            let series = Array((sg?.series ?? []).prefix(4))
            await MainActor.run { [weak self] in
                guard let self, token == self.suggestionToken else { return }
                self.searchSuggestions = top
                self.searchSuggestionSeries = series
            }
        }
    }

    private func recordRecentSearch(_ query: String) {
        var items = recentSearches.filter { $0 != query }
        items.insert(query, at: 0)
        if items.count > 12 { items = Array(items.prefix(12)) }
        recentSearches = items
        let snapshot = items
        Task.detached(priority: .utility) {
            PageCache.write(CachedRecentSearches(items: snapshot, savedAt: Date().timeIntervalSince1970),
                            key: "search:recent")
        }
    }

    public func clearRecentSearches() {
        recentSearches = []
        PageCache.remove(key: "search:recent")
    }

    public func loadHotKeywordsIfNeeded() async {
        let now = Date().timeIntervalSince1970
        if !hotKeywords.isEmpty && now - hotKeywordsLoadedAt < 600 { return }
        let c = catalog
        let result = await Task.detached { () -> [String] in
            if let res = try? c.raw("search.hot", params: ["limit": 20]),
               let items = res["items"] as? [[String: Any]] {
                let titles = items.compactMap { $0["title"] as? String }.filter { !$0.isEmpty }
                if !titles.isEmpty { return titles }
            }
            if let rank = try? c.rank(board: "ranklist_hot_search_sc", offset: 0).items {
                return rank.prefix(20).map(\.title).filter { !$0.isEmpty }
            }
            return []
        }.value
        if !result.isEmpty {
            hotKeywords = result
            hotKeywordsLoadedAt = now
            Task.detached(priority: .utility) {
                PageCache.write(CachedHotKeywords(items: result, savedAt: now), key: "search:hot")
            }
        }
    }

    private static func looksLikeShareLink(_ q: String) -> Bool {
        let lower = q.lowercased()
        if lower.contains("http://") || lower.contains("https://") { return true }
        if lower.contains("hongguoduanju.com") || lower.contains("hongguo") && lower.contains("player") { return true }
        // 纯 15 位以上数字/字母编号：红果分享 ID
        if q.range(of: "^[0-9]{15,}$", options: .regularExpression) != nil { return true }
        return false
    }

    public func runSearch(_ q: String) {
        searchQuery = q
        searchToken += 1
        let token = searchToken
        searchLoadingMore = false
        searchMore = false
        searchSourceFilter = nil
        sourceBrowseMore = false
        searchSuggestions = []
        searchSuggestionSeries = []
        let query = q.trimmingCharacters(in: .whitespacesAndNewlines)
        searchActiveQuery = query
        guard !query.isEmpty else {
            searchResults = []
            searchLoading = false
            return
        }
        recordRecentSearch(query)
        searchLoading = true
        if Self.looksLikeShareLink(query) {
            let catalog = self.catalog
            Task.detached { [weak self] in
                guard let self else { return }
                let res = try? catalog.shareResolve(q: query)
                let bookId = (res?.bookId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                await MainActor.run {
                    guard token == self.searchToken else { return }
                    if !bookId.isEmpty {
                        self.searchLoading = false
                        self.showNotice("已通过分享链接定位剧集")
                        Task { await self.openSeries(id: bookId) }
                    } else {
                        self.beginKeywordSearch(query: query, token: token)
                    }
                }
            }
            return
        }
        beginKeywordSearch(query: query, token: token)
    }

    private func beginKeywordSearch(query: String, token: Int) {
        searchLoading = true
        searchCorePage = 1
        searchXifanPage = 1
        searchHemaPage = 1
        searchCoreMore = false
        searchXifanMore = false
        searchHemaMore = false
        Task.detached { [weak self] in
            guard let self else { return }
            let res = await self.fetchSearchPage(query: query, corePage: 1, xifanPage: 1, hemaPage: 1)
            let coreItems = res.core?.items ?? []
            let other = (res.xifan?.items ?? []) + (res.hema?.items ?? [])
            let combined = coreItems + other.filter { o in !coreItems.contains(where: { $0.id == o.id }) }
            let coreError = res.coreError
            await MainActor.run {
                guard token == self.searchToken else { return }
                self.searchResults = combined
                self.searchLoading = false
                self.searchCorePage = 1; self.searchXifanPage = 1; self.searchHemaPage = 1
                self.searchCoreMore = res.core?.more ?? false
                self.searchXifanMore = res.xifan?.hasMore ?? false
                self.searchHemaMore = res.hema?.hasMore ?? false
                self.searchMore = self.searchCoreMore || self.searchXifanMore || self.searchHemaMore
                if coreItems.isEmpty && !other.isEmpty { self.setErrorMessage(nil) }
                else if let coreError, combined.isEmpty { self.setErrorMessage(coreError) }
                else { self.setErrorMessage(nil) }
            }
        }
    }

    public func loadMoreSearch() {
        guard !searchLoading, !searchLoadingMore, searchMore else { return }
        if let source = searchSourceFilter {
            guard sourceBrowseMore else { return }
            searchLoadingMore = true
            let token = searchToken
            let nextPage = sourceBrowsePage + 1
            Task.detached { [weak self] in
                let page = try? await OtherSources.shared.browse(source: source, genre: "", page: nextPage)
                await MainActor.run { [weak self] in
                    guard let self, token == self.searchToken else { return }
                    self.searchResults = self.mergeSearchItems(existing: self.searchResults,
                                                               incoming: page?.items ?? [])
                    self.sourceBrowsePage = nextPage
                    self.sourceBrowseMore = page?.hasMore ?? false
                    self.searchLoadingMore = false
                    self.searchMore = self.sourceBrowseMore
                }
            }
            return
        }
        let query = searchActiveQuery
        guard !query.isEmpty else { return }
        let token = searchToken
        let coreMore = searchCoreMore
        let xMore = searchXifanMore
        let hMore = searchHemaMore
        let corePage = coreMore ? searchCorePage + 1 : 0
        let xPage = xMore ? searchXifanPage + 1 : 0
        let hPage = hMore ? searchHemaPage + 1 : 0
        guard corePage > 0 || xPage > 0 || hPage > 0 else {
            searchMore = false
            return
        }
        searchLoadingMore = true
        Task.detached { [weak self] in
            guard let self else { return }
            let res = await self.fetchSearchPage(query: query, corePage: corePage, xifanPage: xPage, hemaPage: hPage)
            await MainActor.run {
                guard token == self.searchToken else { return }
                if corePage > 0, let core = res.core {
                    self.searchCorePage = corePage
                    self.searchCoreMore = core.more ?? false
                } else if corePage > 0 {
                    self.searchCoreMore = false
                }
                if xPage > 0 {
                    if let x = res.xifan {
                        self.searchXifanPage = xPage
                        self.searchXifanMore = x.hasMore
                    } else {
                        self.searchXifanMore = false
                    }
                }
                if hPage > 0 {
                    if let h = res.hema {
                        self.searchHemaPage = hPage
                        self.searchHemaMore = h.hasMore
                    } else {
                        self.searchHemaMore = false
                    }
                }
                let incoming = (res.core?.items ?? []) + (res.xifan?.items ?? []) + (res.hema?.items ?? [])
                self.searchResults = self.mergeSearchItems(existing: self.searchResults, incoming: incoming)
                self.searchLoadingMore = false
                self.searchMore = self.searchCoreMore || self.searchXifanMore || self.searchHemaMore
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
        let d = playbackDetail ?? detail
        menuConfig.speed = engine.rate
        menuConfig.speedLocked = prefs.speedLocked
        menuConfig.qualityLabel = prefs.quality.uppercased()
        menuConfig.danmakuEnabled = danmakuSettings.enabled
        menuConfig.favorite = d.map { store.isFavorite($0.id) } ?? false
        menuConfig.autoplayNext = prefs.autoplayNext
        menuConfig.ambientLevel = prefs.ambientLevel
        menuConfig.clockMode = prefs.clockMode
        menuConfig.episodes = d?.episodes ?? []
        menuConfig.currentEpisodeIndex = engine.meta.episodeIndex
        if let d, engine.meta.episodeIndex >= 0, engine.meta.episodeIndex < d.episodes.count {
            let epNo = d.episodes[engine.meta.episodeIndex].index
            if nowPlayingEpisodeNo != epNo { nowPlayingEpisodeNo = epNo }
        } else if engine.meta.episodeNo > 0, nowPlayingEpisodeNo != engine.meta.episodeNo {
            nowPlayingEpisodeNo = engine.meta.episodeNo
        }
        menuConfig.gears = gears
        menuConfig.currentGear = engine.currentGear
        menuConfig.danmakuSettings = danmakuSettings
        menuConfig.comments = comments
        menuConfig.commentTotal = comments.count
        menuConfig.isLoggedIn = isLoggedIn
        let skip = currentSkipSettings
        menuConfig.skipIntroSeconds = skip.introSeconds
        menuConfig.skipOutroSeconds = skip.outroSeconds
        menuConfig.videoFitMode = prefs.videoFitMode
        menuConfig.videoRotation = prefs.videoRotation
        menuConfig.mergeEpisodes = prefs.mergeEpisodes
    }

    // MARK: - 多集合一（连续时间轴）

    public var mergedTotalDuration: Double { mergedPlan?.totalDuration ?? 0 }

    public var mergedCurrentTime: Double {
        guard prefs.mergeEpisodes, let plan = mergedPlan else { return engine.currentTime }
        let idx = engine.meta.episodeIndex
        guard idx >= 0, idx < plan.offsets.count else { return engine.currentTime }
        return plan.offsets[idx] + engine.currentTime
    }

    public var mergedEpisodeCount: Int { mergedPlan?.episodeNumbers.count ?? 0 }

    public func setMergeEpisodes(_ on: Bool) {
        updatePrefs { $0.mergeEpisodes = on }
        if on {
            rebuildMergedPlan()
            if let plan = mergedPlan, plan.totalDuration > 0 {
                showNotice("已开启多集合一：共 \(plan.episodeNumbers.count) 集，进度条可跨集拖动", seconds: 2.6)
            } else {
                showNotice("本剧缺少分集时长，暂时无法合并时间轴", seconds: 2.6)
            }
        } else {
            mergedPlan = nil
            showNotice("已关闭多集合一")
        }
        syncMenuConfig()
    }

    private func rebuildMergedPlan() {
        guard prefs.mergeEpisodes, let d = playbackDetail ?? detail, !d.episodes.isEmpty else {
            if mergedPlan != nil { mergedPlan = nil }
            return
        }
        var offsets: [Double] = []
        var durations: [Double] = []
        var total = 0.0
        for ep in d.episodes {
            var dur = Double(ep.duration ?? 0)
            if dur <= 0 { dur = mergedKnownDurations[ep.vid] ?? 0 }
            if dur < 0 { dur = 0 }
            offsets.append(total)
            durations.append(dur)
            total += dur
        }
        let plan = MergedPlaylistPlan(
            seriesId: d.id,
            episodeVids: d.episodes.map(\.vid),
            episodeNumbers: d.episodes.map(\.index),
            offsets: offsets, durations: durations, totalDuration: total
        )
        if mergedPlan != plan { mergedPlan = plan }
    }

    private func noteMergedDuration(_ dur: Double) {
        guard prefs.mergeEpisodes, dur > 0 else { return }
        let idx = engine.meta.episodeIndex
        guard let d = playbackDetail ?? detail, idx >= 0, idx < d.episodes.count else { return }
        let vid = d.episodes[idx].vid
        if let old = mergedKnownDurations[vid], abs(old - dur) < 0.05 { return }
        if let old = mergedKnownDurations[vid], abs(old - dur) >= 0.05 {
            mergedKnownDurations[vid] = dur
            rebuildMergedPlan()
            return
        }
        mergedKnownDurations[vid] = dur
        if let existing = mergedPlan, existing.seriesId == d.id {
            // 只有详情里缺少时长时才需要重建
            let idxInPlan = idx < existing.durations.count ? idx : 0
            if idx < d.episodes.count, (d.episodes[idx].duration ?? 0) <= 0, existing.durations[idxInPlan] != dur {
                rebuildMergedPlan()
            }
        }
    }

    public func seekMerged(to global: Double) {
        guard prefs.mergeEpisodes, let plan = mergedPlan, let d = playbackDetail ?? detail,
              plan.seriesId == d.id, plan.totalDuration > 0 else {
            engine.seek(to: global)
            return
        }
        let target = max(0, min(global, plan.totalDuration))
        var targetIdx = 0
        for i in 0..<plan.offsets.count {
            let start = plan.offsets[i]
            let end = i + 1 < plan.offsets.count ? plan.offsets[i + 1] : plan.totalDuration
            if target >= start && target < max(end, start + 0.05) {
                targetIdx = i
                break
            }
            if i == plan.offsets.count - 1 { targetIdx = i }
        }
        let local = max(0, target - plan.offsets[targetIdx])
        if targetIdx == engine.meta.episodeIndex {
            engine.seek(to: local)
        } else {
            playEpisode(targetIdx, startAtMs: Int64(local * 1000), usePlaybackContext: true)
        }
    }

    // MARK: - macOS 媒体控制中心 / Now Playing

    private func configureNowPlaying() {
        let cc = MPRemoteCommandCenter.shared()
        cc.playCommand.removeTarget(nil)
        cc.pauseCommand.removeTarget(nil)
        cc.togglePlayPauseCommand.removeTarget(nil)
        cc.nextTrackCommand.removeTarget(nil)
        cc.previousTrackCommand.removeTarget(nil)
        cc.skipForwardCommand.removeTarget(nil)
        cc.skipBackwardCommand.removeTarget(nil)
        cc.changePlaybackPositionCommand.removeTarget(nil)

        cc.playCommand.isEnabled = true
        cc.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.engine.play(); self?.updateNowPlayingInfo() }
            return .success
        }
        cc.pauseCommand.isEnabled = true
        cc.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.engine.pause(); self?.updateNowPlayingInfo() }
            return .success
        }
        cc.togglePlayPauseCommand.isEnabled = true
        cc.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.engine.togglePlayPause(); self?.updateNowPlayingInfo() }
            return .success
        }
        cc.nextTrackCommand.isEnabled = true
        cc.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let next = self.engine.meta.episodeIndex + 1
                let d = self.playbackDetail ?? self.detail
                if let d, next < d.episodes.count {
                    self.playEpisode(next, usePlaybackContext: true)
                }
            }
            return .success
        }
        cc.previousTrackCommand.isEnabled = true
        cc.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let prev = self.engine.meta.episodeIndex - 1
                if prev >= 0 {
                    self.playEpisode(prev, usePlaybackContext: true)
                }
            }
            return .success
        }
        cc.skipForwardCommand.isEnabled = true
        cc.skipForwardCommand.preferredIntervals = [10]
        cc.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.engine.skip(by: 10) }
            return .success
        }
        cc.skipBackwardCommand.isEnabled = true
        cc.skipBackwardCommand.preferredIntervals = [10]
        cc.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.engine.skip(by: -10) }
            return .success
        }
        cc.changePlaybackPositionCommand.isEnabled = true
        cc.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let target = e.positionTime
            Task { @MainActor in self?.engine.seek(to: target) }
            return .success
        }

        Publishers.CombineLatest4(engine.$state, engine.$meta, engine.$duration, engine.$rate)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.updateNowPlayingInfo() }
            }
            .store(in: &mediaCancellables)
        engine.$currentTime
            .throttle(for: .seconds(5), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.updateNowPlayingInfo() }
            }
            .store(in: &mediaCancellables)
        updateNowPlayingInfo()
    }

    private func updateNowPlayingInfo() {
        guard let d = playbackDetail ?? detail, !engine.meta.title.isEmpty,
              engine.state != .idle else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            return
        }
        let playing = engine.state == .playing || engine.state == .buffering
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: engine.meta.title,
            MPMediaItemPropertyArtist: "幕客",
            MPMediaItemPropertyAlbumTitle: d.title,
            MPMediaItemPropertyPlaybackDuration: max(0, engine.duration),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, engine.currentTime),
            MPNowPlayingInfoPropertyPlaybackRate: playing ? Double(engine.rate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPMediaItemPropertyMediaType: MPMediaType.anyVideo.rawValue,
        ]
        let cover = d.cover ?? ""
        if let art = nowPlayingArtwork[cover] {
            info[MPMediaItemPropertyArtwork] = art
        } else if !cover.isEmpty {
            loadNowPlayingArtwork(cover)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
    }

    private func loadNowPlayingArtwork(_ urlString: String) {
        guard !urlString.isEmpty, !nowPlayingArtworkLoading.contains(urlString) else { return }
        nowPlayingArtworkLoading.insert(urlString)
        Task.detached(priority: .utility) { [weak self] in
            guard let url = URL(string: urlString),
                  let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = NSImage(data: data) else {
                await MainActor.run { self?.nowPlayingArtworkLoading.remove(urlString) }
                return
            }
            let art = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            await MainActor.run {
                self?.nowPlayingArtwork[urlString] = art
                self?.nowPlayingArtworkLoading.remove(urlString)
                self?.updateNowPlayingInfo()
            }
        }
    }

    // MARK: - 截图

    @MainActor
    public func captureScreenshot() {
        guard let item = engine.avPlayer.currentItem else {
            showNotice("当前没有可截图的画面")
            return
        }
        let time = CMTime(seconds: engine.currentTime, preferredTimescale: 600)
        let title = engine.meta.title.isEmpty ? (playbackDetail?.title ?? detail?.title ?? "短剧") : engine.meta.title
        let ep = engine.meta.episodeNo > 0 ? engine.meta.episodeNo : (engine.meta.episodeIndex + 1)
        let generator = AVAssetImageGenerator(asset: item.asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let cg = try generator.copyCGImage(at: time, actualTime: nil)
                let rep = NSBitmapImageRep(cgImage: cg)
                guard let png = rep.representation(using: .png, properties: [:]) else {
                    throw NSError(domain: "ReelMacScreenshot", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "无法编码 PNG"])
                }
                let fm = FileManager.default
                let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first
                    ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
                let dir = downloads.appendingPathComponent("幕客截图", isDirectory: true)
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let df = DateFormatter()
                df.dateFormat = "yyyyMMdd-HHmmss"
                let stamp = df.string(from: Date())
                let safe = title.replacingOccurrences(of: "[\\\\/:*?\"<>|\\s]+", with: "_",
                                                      options: .regularExpression)
                let name = "\(safe)_第\(ep)集_\(stamp).png"
                let url = dir.appendingPathComponent(name)
                try png.write(to: url, options: .atomic)
                await MainActor.run {
                    self?.showNotice("截图已保存：Downloads/幕客截图/\(name)", seconds: 3.0)
                }
            } catch {
                await MainActor.run {
                    self?.showNotice("截图失败：\(error.localizedDescription)", seconds: 3.0)
                }
            }
        }
    }

    // MARK: - 片源签名策略

    private func startSourcePolicyPolling() {
        sourcePolicyStatus = SourcePolicyStore.shared.status()
        sourcePolicyTask?.cancel()
        sourcePolicyTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let url = await MainActor.run { self.prefs.sourcePolicyURL }
                if !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    await self.checkSourcePolicy(silent: true)
                }
                try? await Task.sleep(nanoseconds: 6 * 3600 * 1_000_000_000)
            }
        }
    }

    @MainActor
    public func saveSourcePolicyURL(_ raw: String) {
        let url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        updatePrefs { $0.sourcePolicyURL = url }
        sourcePolicyMessage = url.isEmpty ? "已清空远程策略地址（仅使用内置/本地策略）" : "策略地址已保存，每 6 小时自动检查"
    }

    @MainActor
    public func checkSourcePolicy(silent: Bool = false) async {
        let url = prefs.sourcePolicyURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: url), parsed.scheme == "https" else {
            sourcePolicyMessage = "请填写 HTTPS 策略地址（例如 GitHub Pages 上的 source-policy.json）"
            if !silent { showNotice("片源策略地址需为 HTTPS") }
            return
        }
        guard !sourcePolicyBusy else { return }
        sourcePolicyBusy = true
        let before = SourcePolicyStore.shared.currentVersion
        do {
            let p = try await SourcePolicyStore.shared.refresh(urlString: url)
            sourcePolicyStatus = SourcePolicyStore.shared.status()
            if p.version > before {
                await OtherSources.shared.clearCaches()
                sourcePolicyMessage = "已更新到 v\(p.version)（\(p.xifan.baseURL) / \(p.hema.baseURL)）"
                if !silent { showNotice("片源策略已更新到 v\(p.version)") }
            } else {
                sourcePolicyMessage = "已是最新 v\(p.version)"
                if !silent { showNotice("片源策略已是最新 v\(p.version)") }
            }
        } catch {
            sourcePolicyStatus = SourcePolicyStore.shared.status()
            sourcePolicyMessage = "检查失败：\(error.localizedDescription)（保留当前 v\(SourcePolicyStore.shared.currentVersion)）"
            if !silent { showNotice("片源策略检查失败，已保留当前版本") }
        }
        sourcePolicyBusy = false
    }

    @MainActor
    public func rollbackSourcePolicy() {
        do {
            let p = try SourcePolicyStore.shared.rollback()
            sourcePolicyStatus = SourcePolicyStore.shared.status()
            sourcePolicyMessage = "已回滚到 v\(p.version)（\(sourcePolicyStatus.source)）"
            showNotice("片源策略已回滚到 v\(p.version)")
        } catch {
            sourcePolicyStatus = SourcePolicyStore.shared.status()
            sourcePolicyMessage = "回滚失败：\(error.localizedDescription)"
            showNotice("片源策略回滚失败")
        }
    }

    // MARK: - 关怀计时

    private func startCareTimer() {
        careTimer?.invalidate()
        careTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.careTick() }
        }
    }

    private func careTick() {
        let now = Date()
        refreshTimeBasedThemeIfNeeded()
        syncRestingState(now: now)
        downloadPollTicks += 1
        if downloadPollTicks % 2 == 0,
           downloadTasks.contains(where: { let s = $0.status ?? ""; return s == "downloading" || s == "queued" }) {
            refreshDownloads()
        }
        if isResting { return }
        guard engine.state == .playing else {
            lastCareTick = now
            return
        }
        let delta = now.timeIntervalSince(lastCareTick)
        lastCareTick = now
        guard delta < 10 else { return }   // 暂停或后台回来不补算

        // 定时停止：只累计真正播放的时间
        if prefs.sleepTimerMinutes > 0 {
            sleepAccumMs += delta * 1000
            if sleepAccumMs >= Double(prefs.sleepTimerMinutes) * 60_000 {
                sleepAccumMs = 0
                engine.pause()
                showNotice("定时停止：已暂停播放")
            }
        } else {
            sleepAccumMs = 0
        }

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
        let seconds = care.secondsUntilRest(prefs: prefs, now: now)
        if restSecondsLeft != seconds { restSecondsLeft = seconds }
    }
}

// MARK: - RemoteControlDelegate

extension AppState: RemoteControlDelegate {
    public func remoteStatus() -> [String: Any] {
        let bridge = PlaybackRemoteBridge(engine: engine, catalog: catalog)
        bridge.preferredQuality = prefs.quality
        bridge.autoplayNext = prefs.autoplayNext
        bridge.speedLocked = prefs.speedLocked
        bridge.danmakuEnabled = prefs.danmakuEnabled
        var s = bridge.remoteStatus()
        // 遥控协议 episode 是 1 开始的集号（与 Android PlaybackControl 的 ep 对齐），不是 0 开始索引。
        if engine.state == .idle {
            s["episode"] = 0
        } else {
            s["episode"] = engine.meta.episodeNo > 0 ? engine.meta.episodeNo : engine.meta.episodeIndex + 1
        }
        let epIdx = engine.meta.episodeIndex
        if let d = playbackDetail, d.episodes.indices.contains(epIdx) {
            s["vid"] = d.episodes[epIdx].vid
        } else {
            s["vid"] = ""
        }
        s["rest"] = remoteResting()
        return s
    }

    public func remoteKey(_ key: String, phase: String) -> [String: Any] {
        if remoteResting() { return ["ok": false, "code": 423, "error": "休息时段"] }
        let playerActive = path.last?.isPlayer == true || isPlayerDetached
        switch key {
        case "up", "down", "left", "right":
            if playerActive && key == "left" { engine.skip(by: -10) }
            else if playerActive && key == "right" { engine.skip(by: 10) }
            else if playerActive && key == "up" { playEpisode(engine.meta.episodeIndex - 1, usePlaybackContext: true) }
            else if playerActive && key == "down" { playEpisode(engine.meta.episodeIndex + 1, usePlaybackContext: true) }
            else {
                NotificationCenter.default.post(name: .guoduoRemoteKey, object: nil,
                                                userInfo: ["key": key, "phase": phase])
            }
        case "ok":
            // 按住 OK 2 秒 2 倍速，松开恢复；短按由 RootView 处理选择
            if phase == "down" {
                okPressTask?.cancel()
                if rateBeforeBoost == nil { rateBeforeBoost = engine.rate }
                okPressTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard !Task.isCancelled else { return }
                    self.engine.setRate(2.0)
                }
            } else if phase == "up" || phase == "tap" {
                let wasHeld = phase == "up" && okPressTask != nil && !okPressTask!.isCancelled && engine.rate > 1.5
                okPressTask?.cancel()
                okPressTask = nil
                if wasHeld {
                    let restore = rateBeforeBoost ?? effectivePlaybackSpeed
                    rateBeforeBoost = nil
                    engine.setRate(restore)
                    syncMenuConfig()
                } else if playerActive {
                    rateBeforeBoost = nil
                    engine.togglePlayPause()
                } else {
                    rateBeforeBoost = nil
                    NotificationCenter.default.post(name: .guoduoRemoteKey, object: nil,
                                                   userInfo: ["key": "ok", "phase": "tap"])
                }
            }
        case "back":
            remoteBackAction()
        case "menu":
            if path.last?.isPlayer == true || isPlayerDetached {
                NotificationCenter.default.post(name: Notification.Name("com.guoduo.open.glass.panel"),
                                                object: nil, userInfo: ["panel": "more"])
            } else {
                goBack()
            }
        case "home":
            remoteHomeAction()
        case "playpause":
            engine.togglePlayPause()
        default: break
        }
        return ["ok": true]
    }

    public func remoteControl(_ action: String, body: [String: Any]) -> [String: Any] {
        let bridge = PlaybackRemoteBridge(engine: engine, catalog: catalog)
        switch action {
        case "next":
            playEpisode(engine.meta.episodeIndex + 1, usePlaybackContext: true)
        case "previous":
            playEpisode(engine.meta.episodeIndex - 1, usePlaybackContext: true)
        case "quality":
            if let key = body["key"] as? String, let g = gears.first(where: { $0.definition == key }) {
                selectGear(g)
            }
        case "speedLock":
            if let on = body["enabled"] as? Bool { updatePrefs { $0.speedLocked = on } }
        case "autoplay":
            if let on = body["enabled"] as? Bool { updatePrefs { $0.autoplayNext = on } }
        case "back":
            remoteBackAction()
        case "retry":
            let idx = engine.meta.episodeIndex
            playEpisode(max(0, idx), startAtMs: Int64(engine.currentTime * 1000), usePlaybackContext: true)
        case "episodes", "comments", "menu":
            let panel = action == "episodes" ? "episodes" : (action == "comments" ? "comments" : "more")
            NotificationCenter.default.post(name: Notification.Name("com.guoduo.open.glass.panel"),
                                            object: nil, userInfo: ["panel": panel])
        case "home":
            remoteHomeAction()
        default:
            _ = bridge.remoteControl(action, body: body)
        }
        return ["ok": true, "status": remoteStatus()]
    }

    /// 手机遥控返回：无论内嵌还是独立播放，都要停播并清掉独立播放状态，避免留下僵死小窗。
    public func remoteBackAction() {
        if isPlayerDetached {
            engine.pause()
            isPlayerDetached = false
            autoDetachedCompact = false
            goBack()
            return
        }
        if path.last?.isPlayer == true { engine.pause() }
        goBack()
    }

    /// 手机遥控 Home：停播、清掉独立窗状态并回首页。
    public func remoteHomeAction() {
        engine.pause()
        if isPlayerDetached {
            isPlayerDetached = false
            autoDetachedCompact = false
        }
        selectTab(.home, autoDetachPlayer: false)
    }

    public func remoteDialogState() -> [String: Any]? {
        if !prefs.usageConsent {
            return [
                "id": "usage-consent",
                "kind": "confirm",
                "title": "使用须知",
                "message": "继续使用幕客前，请阅读并同意使用须知与隐私说明。",
                "actions": [
                    ["id": "accept", "title": "同意并继续", "primary": true],
                ],
            ]
        }
        if isResting {
            var msg = "已暂停播放，休息结束后可继续使用。"
            if let left = restSecondsLeft, left > 0 {
                msg = "距离休息结束还有 \(left / 60) 分 \(left % 60) 秒，已暂停播放。"
            }
            return [
                "id": "rest",
                "kind": "rest",
                "title": "休息时段",
                "message": msg,
                "actions": [],
            ]
        }
        if let st = coreRestartPrompt {
            let ver = st.readyVersion ?? st.stagedVersion ?? ""
            return [
                "id": "core-update-\(ver)",
                "kind": "update",
                "title": "Core 热更已就绪",
                "message": "幕客内核 \(ver) 已下载完成，重启幕客后生效。",
                "actions": [
                    ["id": "restart", "title": "立即重启", "primary": true],
                    ["id": "later", "title": "稍后", "primary": false],
                ],
            ]
        }
        return nil
    }

    public func remoteDialogAction(dialogId: String, action: String) -> [String: Any] {
        if dialogId == "usage-consent" {
            guard action == "accept" else { return ["ok": false, "error": "未知操作"] }
            updatePrefs { $0.usageConsent = true }
            Task { await start() }
            return ["ok": true]
        }
        if dialogId == "rest" {
            return ["ok": true, "info": "休息时段内仅支持查看，结束或调整设置后恢复"]
        }
        if dialogId.hasPrefix("core-update") {
            if action == "restart" {
                restartForCoreUpdate()
                return ["ok": true]
            }
            if action == "later" {
                snoozeCoreUpdate()
                return ["ok": true]
            }
            return ["ok": false, "error": "未知操作"]
        }
        return ["ok": false, "error": "弹窗已失效"]
    }

    public func remoteReservation(id: String, add: Bool) -> [String: Any] {
        guard isLoggedIn else { return ["ok": false, "error": "请先登录后预约"] }
        guard !id.isEmpty else { return ["ok": false, "error": "剧集编号无效"] }
        setReservation(seriesId: id, add: add)
        return ["ok": true, "reservation": add]
    }

    public func remoteIsReserved(id: String) -> Bool {
        upcomingReservations.contains { $0.seriesId == id } || onlineReservations.contains { $0.seriesId == id }
    }

    public func remoteAccounts() -> [[String: Any]] {
        let activeId = meInfo?.accountId ?? ""
        return accounts.map { acc in
            [
                "id": acc.id,
                "name": acc.name ?? "红果用户",
                "uid": acc.uid ?? "",
                "vip": acc.vip ?? false,
                "daysLeft": acc.daysLeft ?? 0,
                "active": acc.active == true || acc.id == activeId,
            ]
        }
    }

    public func remoteAccountSwitch(id: String) async -> [String: Any] {
        await withCheckedContinuation { cont in
            switchAccount(id) { err in
                if let err { cont.resume(returning: ["ok": false, "error": err]) }
                else { cont.resume(returning: ["ok": true]) }
            }
        }
    }

    public func remoteLogout() async -> [String: Any] {
        guard isLoggedIn else { return ["ok": false, "error": "当前未登录"] }
        return await withCheckedContinuation { cont in
            logoutCurrentAccount { cont.resume(returning: ["ok": true]) }
        }
    }

    public func remoteDownloads() -> [[String: Any]] {
        downloadTasks.map { t in
            [
                "id": t.id,
                "seriesId": t.seriesId ?? "",
                "title": t.seriesTitle ?? "未命名",
                "episode": t.episodeIndex ?? 0,
                "status": t.status ?? "",
                "statusLabel": t.statusLabel,
                "progress": t.progress,
                "downloadedBytes": t.downloadedBytes ?? 0,
                "totalBytes": t.totalBytes ?? 0,
                "speedBytesPerSec": t.speedBytesPerSec ?? 0,
                "error": t.error ?? "",
            ]
        }
    }

    public func remoteDownloadAction(id: String, action: String) async -> [String: Any] {
        guard ["pause", "resume", "cancel", "delete", "pause_all", "resume_all", "clear_completed", "open"].contains(action) else {
            return ["ok": false, "error": "不支持的下载操作"]
        }
        let c = catalog
        if action == "open" {
            do { try c.downloadOpen(id: id); return ["ok": true] }
            catch { return ["ok": false, "error": error.localizedDescription] }
        }
        return await withCheckedContinuation { cont in
            Task.detached { [weak self] in
                do {
                    try c.downloadAction(id: id, action: action, removeFile: action == "delete" || action == "cancel")
                    let items = (try? c.downloadList()) ?? []
                    await MainActor.run {
                        self?.applyDownloadTasks(items, notify: true)
                        cont.resume(returning: ["ok": true])
                    }
                } catch {
                    await MainActor.run { cont.resume(returning: ["ok": false, "error": error.localizedDescription]) }
                }
            }
        }
    }

    public func remoteDownloadAdd(id: String, scope: String, index: Int) async -> [String: Any] {
        guard !OtherSources.isOther(id) else { return ["ok": false, "error": "其他片源暂不支持下载"] }
        guard ["all", "first", "episode"].contains(scope) else { return ["ok": false, "error": "下载范围无效"] }
        let quality = prefs.quality
        let local: Detail? = (playbackDetail?.id == id ? playbackDetail : (detail?.id == id ? detail : nil))
        let c = catalog
        return await withCheckedContinuation { cont in
            Task.detached { [weak self] in
                do {
                    let d: Detail = try local ?? c.detail(id: id)
                    let eps: [DetailEpisode]
                    switch scope {
                    case "first": eps = Array(d.episodes.prefix(10))
                    case "episode":
                        guard d.episodes.indices.contains(index) else {
                            throw NSError(domain: "RemoteDownload", code: 1, userInfo: [NSLocalizedDescriptionKey: "分集不存在"])
                        }
                        eps = [d.episodes[index]]
                    default: eps = d.episodes
                    }
                    guard !eps.isEmpty else {
                        throw NSError(domain: "RemoteDownload", code: 2, userInfo: [NSLocalizedDescriptionKey: "该剧暂无可下载分集"])
                    }
                    let items: [[String: Any]] = eps.map { ep in
                        ["seriesId": d.id, "seriesTitle": d.title, "cover": d.cover ?? "",
                         "vid": ep.vid, "episodeIndex": ep.index, "episodeTitle": ep.title ?? "",
                         "definition": quality]
                    }
                    let count = try c.downloadAddBatch(items: items)
                    let list = (try? c.downloadList()) ?? []
                    await MainActor.run {
                        self?.applyDownloadTasks(list, notify: true)
                        if count > 0 { self?.showNotice("已加入下载队列：\(count) 集") }
                        cont.resume(returning: ["ok": true, "count": count, "items": self?.remoteDownloads() ?? []])
                    }
                } catch {
                    await MainActor.run { cont.resume(returning: ["ok": false, "error": error.localizedDescription]) }
                }
            }
        }
    }

    public func remoteDownloadMerge(seriesId: String, outputName: String) async -> [String: Any] {
        guard !seriesId.isEmpty else { return ["ok": false, "error": "剧集编号无效"] }
        let c = catalog
        return await withCheckedContinuation { cont in
            Task.detached { [weak self] in
                do {
                    let res = try c.downloadMerge(seriesId: seriesId, outputName: outputName)
                    let list = (try? c.downloadList()) ?? []
                    let path = (res["outputPath"] as? String) ?? ""
                    await MainActor.run {
                        self?.applyDownloadTasks(list, notify: true)
                        self?.showNotice(path.isEmpty ? "整剧合并完成" : "已合并：\(path)")
                        cont.resume(returning: ["ok": true, "path": path, "result": res])
                    }
                } catch {
                    await MainActor.run { cont.resume(returning: ["ok": false, "error": error.localizedDescription]) }
                }
            }
        }
    }

    public func remotePhoneSendCode(phone: String) async -> [String: Any] {
        let p = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard p.count >= 6, p.allSatisfy({ $0.isNumber }) else { return ["ok": false, "error": "请输入正确的手机号"] }
        let c = catalog
        return await withCheckedContinuation { cont in
            Task.detached {
                do {
                    let res = try c.phoneSendCode(phone: p)
                    cont.resume(returning: ["ok": true, "sessionId": res.sessionId ?? "", "message": res.message ?? ""])
                } catch { cont.resume(returning: ["ok": false, "error": error.localizedDescription]) }
            }
        }
    }

    public func remotePhoneLogin(phone: String, code: String, sessionId: String) async -> [String: Any] {
        let p = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        let cd = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard p.count >= 6, p.allSatisfy({ $0.isNumber }) else { return ["ok": false, "error": "请输入正确的手机号"] }
        guard !cd.isEmpty, !sessionId.isEmpty else { return ["ok": false, "error": "请先获取验证码"] }
        let c = catalog
        return await withCheckedContinuation { cont in
            Task.detached { [weak self] in
                do {
                    _ = try c.phoneLogin(phone: p, code: cd, sessionId: sessionId)
                    await MainActor.run {
                        self?.loginAddAccount = false
                        self?.loadAccount()
                        self?.refreshAccounts()
                        self?.showNotice("登录成功")
                        cont.resume(returning: ["ok": true, "message": "登录成功"])
                    }
                } catch {
                    let msg = error.localizedDescription
                    if msg.contains("MFA") || msg.contains("二次验证") {
                        do {
                            _ = try c.phoneVerifyMFA(sessionId: sessionId)
                            await MainActor.run {
                                self?.loginAddAccount = false
                                self?.loadAccount()
                                self?.refreshAccounts()
                                self?.showNotice("登录成功")
                                cont.resume(returning: ["ok": true, "message": "登录成功"])
                            }
                        } catch {
                            await MainActor.run { cont.resume(returning: ["ok": false, "error": error.localizedDescription]) }
                        }
                    } else {
                        cont.resume(returning: ["ok": false, "error": msg])
                    }
                }
            }
        }
    }

    public func remoteSendComment(id: String, vid: String, text: String, images: [[String: Any]]) async -> [String: Any] {
        guard isLoggedIn else { return ["ok": false, "error": "请先登录后发表评论"] }
        guard !OtherSources.isOther(id) else { return ["ok": false, "error": "其他片源暂不支持评论"] }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !images.isEmpty else { return ["ok": false, "error": "评论内容不能为空"] }
        guard trimmed.count <= 500 else { return ["ok": false, "error": "评论最多 500 字"] }
        let c = catalog
        return await withCheckedContinuation { cont in
            Task.detached { [weak self] in
                do {
                    let res = try c.raw("comments.send", params: [
                        "id": id, "vid": vid, "text": trimmed, "images": images,
                    ])
                    let refreshed = try? c.comments(id: id, vid: vid)
                    await MainActor.run {
                        if let refreshed { self?.comments = refreshed.items }
                        self?.showNotice("评论已发送")
                        self?.syncMenuConfig()
                        cont.resume(returning: ["ok": true, "result": res])
                    }
                } catch {
                    await MainActor.run { cont.resume(returning: ["ok": false, "error": error.localizedDescription]) }
                }
            }
        }
    }

    public func remoteCommentLike(commentId: String, liked: Bool) async -> [String: Any] {
        guard isLoggedIn else { return ["ok": false, "error": "请先登录后点赞"] }
        guard !commentId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return ["ok": false, "error": "评论编号无效"] }
        let c = catalog
        return await withCheckedContinuation { cont in
            Task.detached {
                do {
                    let res = try c.raw("comments.like", params: ["commentId": commentId, "liked": liked])
                    cont.resume(returning: ["ok": true, "liked": res["liked"] ?? liked, "id": commentId])
                } catch { cont.resume(returning: ["ok": false, "error": error.localizedDescription]) }
            }
        }
    }

    public func remoteReviewLike(bookId: String, commentId: String, liked: Bool) async -> [String: Any] {
        guard isLoggedIn else { return ["ok": false, "error": "请先登录后点赞"] }
        guard !bookId.isEmpty, !commentId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return ["ok": false, "error": "剧评编号无效"] }
        let c = catalog
        return await withCheckedContinuation { cont in
            Task.detached {
                do {
                    let res = try c.raw("reviews.like", params: ["bookId": bookId, "commentId": commentId, "like": liked])
                    cont.resume(returning: ["ok": true, "liked": res["liked"] ?? res["like"] ?? liked, "id": commentId])
                } catch { cont.resume(returning: ["ok": false, "error": error.localizedDescription]) }
            }
        }
    }

    public func remoteCommentReply(id: String, vid: String, commentId: String, text: String, images: [[String: Any]]) async -> [String: Any] {
        guard isLoggedIn else { return ["ok": false, "error": "请先登录后回复"] }
        guard !OtherSources.isOther(id) else { return ["ok": false, "error": "其他片源暂不支持回复"] }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !images.isEmpty else { return ["ok": false, "error": "回复内容不能为空"] }
        guard trimmed.count <= 500 else { return ["ok": false, "error": "回复最多 500 字"] }
        let c = catalog
        return await withCheckedContinuation { cont in
            Task.detached {
                do {
                    let res = try c.raw("comments.reply", params: [
                        "seriesId": id, "vid": vid, "commentId": commentId,
                        "text": trimmed, "images": images,
                    ])
                    cont.resume(returning: ["ok": true, "result": res])
                } catch { cont.resume(returning: ["ok": false, "error": error.localizedDescription]) }
            }
        }
    }

    public func remoteCommentUpload(name: String, mime: String, data: String) async -> [String: Any] {
        guard isLoggedIn else { return ["ok": false, "error": "请先登录后上传图片"] }
        guard !data.isEmpty else { return ["ok": false, "error": "图片内容为空"] }
        let c = catalog
        return await withCheckedContinuation { cont in
            Task.detached {
                do {
                    let res = try c.raw("comments.upload", params: [
                        "name": name.isEmpty ? "comment.jpg" : name,
                        "mime": mime.isEmpty ? "image/jpeg" : mime,
                        "data": data,
                    ])
                    cont.resume(returning: ["ok": true, "image": res])
                } catch { cont.resume(returning: ["ok": false, "error": error.localizedDescription]) }
            }
        }
    }

    public func remoteSendReview(id: String, text: String, score: Int) async -> [String: Any] {
        guard isLoggedIn else { return ["ok": false, "error": "请先登录后发表剧评"] }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ["ok": false, "error": "剧评内容不能为空"] }
        guard trimmed.count <= 500 else { return ["ok": false, "error": "剧评最多 500 字"] }
        let c = catalog
        return await withCheckedContinuation { cont in
            Task.detached {
                do {
                    let res = try c.raw("reviews.send", params: ["bookId": id, "id": id, "text": trimmed, "score": max(1, min(10, score))])
                    cont.resume(returning: ["ok": true, "result": res])
                } catch { cont.resume(returning: ["ok": false, "error": error.localizedDescription]) }
            }
        }
    }

    public func remoteSendDanmaku(id: String, vid: String, text: String, offsetMs: Int64) async -> [String: Any] {
        guard isLoggedIn else { return ["ok": false, "error": "请先登录后发送弹幕"] }
        guard !OtherSources.isOther(id) else { return ["ok": false, "error": "其他片源暂不支持弹幕"] }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ["ok": false, "error": "弹幕内容不能为空"] }
        guard trimmed.count <= 100 else { return ["ok": false, "error": "弹幕最多 100 字"] }
        let c = catalog
        return await withCheckedContinuation { cont in
            Task.detached { [weak self] in
                do {
                    _ = try c.danmakuSend(id: id, vid: vid, text: trimmed, offsetMs: max(0, offsetMs))
                    await MainActor.run {
                        self?.showNotice("弹幕已发送")
                        cont.resume(returning: ["ok": true])
                    }
                } catch {
                    await MainActor.run { cont.resume(returning: ["ok": false, "error": error.localizedDescription]) }
                }
            }
        }
    }

    public func remoteInput(text: String, submit: Bool) -> Bool {
        searchQuery = text
        // 手机通过「扫码输入」(#search) 打字时，电视自动切到搜索页并保持同步；
        // 若当前正在播放，会转入独立播放器继续播放，不打断视频。
        if activeTab != .search || !path.isEmpty {
            selectTab(.search)
        }
        if submit {
            runSearch(text)
        } else {
            updateSearchSuggestions(for: text)
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                searchResults = []
                searchLoading = false
            }
        }
        return true
    }

    public func remotePlay(id: String, index: Int, resume: Bool, cover: String) throws {
        var targetIndex = max(0, index)
        var startAtMs: Int64 = 0
        if resume, let saved = store.resumePosition(id) {
            // Store 里 episodeIndex 存的是 1 开始的集号；remotePlay 的 index 是 0 开始的数组下标。
            targetIndex = max(0, saved.episodeIndex - 1)
            startAtMs = Int64(saved.positionMs)
        }
        let start = startAtMs
        Task {
            await openSeries(id: id, resumeAtMs: startAtMs)
            playEpisode(targetIndex, startAtMs: start)
        }
    }

    public func remoteFavorite(id: String, enabled: Bool, cover: String, title: String) throws {
        if let d = detail, d.id == id {
            toggleFavorite(id, enabled: enabled)
            return
        }
        var entry = favorites.first(where: { $0.seriesId == id })
            ?? historyItems.first(where: { $0.seriesId == id })
            ?? LocalStore.shared.history().first(where: { $0.seriesId == id })
            ?? LibraryEntry(seriesId: id)
        if entry.title.isEmpty, !title.isEmpty { entry.title = title }
        if entry.cover.isEmpty, !cover.isEmpty { entry.cover = cover }
        LocalStore.shared.setFavorite(id, enabled: enabled, entry: entry)
        favorites = LocalStore.shared.favorites()
        pushFavoriteToCloud(id, add: enabled)
        showNotice(enabled ? "已加入追剧" : "已取消追剧")
        syncMenuConfig()
    }

    public func remoteQualities() -> [[String: Any]] {
        gears.map { ["key": $0.definition ?? "", "label": $0.label, "width": $0.shortSide] }
    }

    public func remoteQualityKey() -> String { prefs.quality }
    public func remoteSpeedLocked() -> Bool { prefs.speedLocked }

    public func remoteSettingsAll() -> [String: Any] {
        let qual = ["1080p", "720p", "540p", "480p", "360p"]
        let qIdx = qual.firstIndex(of: prefs.quality) ?? 1
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.3.1"
        func item(_ key: String, _ type: String, _ title: String, extra: [String: Any] = [:]) -> [String: Any] {
            var d: [String: Any] = ["key": key, "type": type, "title": title]
            for (k, v) in extra { d[k] = v }
            return d
        }
        func group(_ title: String, _ items: [[String: Any]]) -> [String: Any] {
            ["title": title, "foot": "", "items": items]
        }
        let groups: [[String: Any]] = [
            group("播放", [
                item("quality", "choice", "画质", extra: ["options": qual, "value": qIdx, "hint": ""]),
                item("autoplay", "toggle", "自动连播下一集", extra: ["value": prefs.autoplayNext, "hint": ""]),
                item("single_loop", "toggle", "单集循环", extra: ["value": prefs.singleLoop, "hint": ""]),
                item("speedlock", "toggle", "倍速锁定", extra: ["value": prefs.speedLocked, "hint": ""]),
                item("home_preview", "toggle", "首页自动预览", extra: ["value": prefs.homePreview, "hint": ""]),
            ]),
            group("弹幕", [
                item("dm_on", "toggle", "弹幕", extra: ["value": prefs.danmakuEnabled, "hint": ""]),
            ]),
            group("关怀与休息", [
                item("care_remind", "toggle", "久看提醒", extra: ["value": prefs.careRemindOn, "hint": ""]),
                item("clock_mode", "choice", "时钟显示",
                     extra: ["options": WatchCare.clockModeLabels, "value": prefs.clockMode, "hint": ""]),
                item("rest_on", "toggle", "休息时段", extra: ["value": prefs.restOn, "hint": ""]),
                item("rest_range", "range", "休息时间",
                     extra: ["start": prefs.restStart, "end": prefs.restEnd, "hint": ""]),
                item("rest_warn", "choice", "结束前提醒",
                     extra: ["options": ["关闭", "30 秒", "1 分钟", "2 分钟", "5 分钟"],
                             "value": [0, 30, 60, 120, 300].firstIndex(of: prefs.restWarnSeconds) ?? 2,
                             "hint": ""]),
            ]),
            group("账号", [
                item("account_menu", "menu", "账号管理",
                     extra: ["text": isLoggedIn ? (meInfo?.profile?.name ?? "已登录") : "未登录",
                             "facts": [["账号数", "\(accounts.count)"]],
                             "actions": accountActionsForRemote()]),
            ]),
            group("这台电视", [
                item("tv_name", "input", "设备名称",
                     extra: ["text": auth.tvName, "placeholder": "输入电视名称"]),
                item("remote_password", "input", "遥控密码",
                     extra: ["text": auth.hasPassword ? "已设置" : "未设置",
                             "placeholder": auth.hasPassword ? "输入新密码（留空清除）" : "设置遥控密码（留空清除）"]),
                item("remote_url", "info", "遥控地址", extra: ["text": remoteAddressText]),
                item("pair_qr", "action", "显示手机遥控二维码", extra: ["confirm": "将在电视上打开遥控二维码。"]),
            ]),
            group("外观", [
                item("theme", "choice", "主题",
                     extra: ["options": ThemeMode.allCases.map { $0.label },
                             "value": themeMode.rawValue, "hint": ""]),
                item("ambient_level", "choice", "环境光",
                     extra: ["options": ["关", "弱", "中", "强"],
                             "value": prefs.ambientLevel, "hint": ""]),
            ]),
            group("下载", [
                item("downloads", "menu", "下载任务", extra: ["text": "查看与管理", "hint": "手机远程控制电视下载"]),
            ]),
            group("数据", [
                item("history_clear", "action", "清空观看历史",
                     extra: ["confirm": "将清空电视上的观看历史。"]),
                item("cache_clear", "action", "清理缓存",
                     extra: ["confirm": "将清理封面与页面缓存。"]),
            ]),
            group("关于", [
                item("about", "menu", "关于幕客",
                     extra: ["text": version, "hint": "", "actions": [], "facts": []]),
            ]),
        ]
        return ["groups": groups]
    }

    public func remoteSettingsSet(key: String, value: Any) -> [String: Any] {
        let qual = ["1080p", "720p", "540p", "480p", "360p"]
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
            if let idx = value as? Int, qual.indices.contains(idx) {
                updatePrefs { $0.quality = qual[idx] }
            } else if let v = value as? String, qual.contains(v) {
                updatePrefs { $0.quality = v }
            }
        case "autoplay", "autoplay_next":
            if let v = value as? Bool { updatePrefs { $0.autoplayNext = v } }
        case "single_loop":
            if let v = value as? Bool { updatePrefs { $0.singleLoop = v } }
        case "speedlock", "speedLock":
            if let v = value as? Bool { updatePrefs { $0.speedLocked = v } }
        case "dm_on", "danmaku":
            if let v = value as? Bool { updatePrefs { $0.danmakuEnabled = v } }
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
        case "restStart", "rest_start":
            if let v = value as? Int { updatePrefs { $0.restStart = ((v % 1440) + 1440) % 1440 } }
        case "restEnd", "rest_end":
            if let v = value as? Int { updatePrefs { $0.restEnd = ((v % 1440) + 1440) % 1440 } }
        case "rest_warn_s":
            if let v = value as? Int { updatePrefs { $0.restWarnSeconds = v } }
        case "rest_warn":
            if let v = value as? Int {
                let opts = [0, 30, 60, 120, 300]
                let idx = max(0, min(v, opts.count - 1))
                updatePrefs { $0.restWarnSeconds = opts[idx] }
            }
        case "rest_range":
            if let s = value as? String {
                let parts = s.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                if parts.count == 2 {
                    let start = ((parts[0] % 1440) + 1440) % 1440
                    let end = ((parts[1] % 1440) + 1440) % 1440
                    updatePrefs { $0.restStart = start; $0.restEnd = end }
                }
            }
        case "cache_clear":
            if let v = value as? Bool, v {
                PageCache.cleanup()
                showNotice("缓存已清理")
            }
        case "pair_qr":
            if let v = value as? Bool, v { path.append(.remoteQR) }
        case "history_clear":
            _ = remoteClearHistory()
        default:
            break
        }
        return remoteSettingsAll()
    }

    public func remoteResting() -> Bool { isResting }

    private func accountActionsForRemote() -> [[String: Any]] {
        let activeId = meInfo?.accountId ?? ""
        var acts: [[String: Any]] = accounts.map { acc in
            [
                "key": "switch_account",
                "id": acc.id,
                "title": (acc.name ?? "红果用户") + (acc.id == activeId ? "（当前）" : ""),
            ]
        }
        if isLoggedIn {
            acts.append(["key": "login_account", "title": "登录 / 添加红果账号"])
            acts.append(["key": "logout", "title": "退出当前账号",
                         "confirm": "退出后手机和电视都会回到未登录状态，确定？"])
        } else {
            acts.append(["key": "login_account", "title": "登录红果账号"])
        }
        return acts
    }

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

    // MARK: - 手机遥控内容扩展

    public func remoteLibrary(kind: String, offset: Int) -> [String: Any] {
        let all = kind == "favorites" ? store.favorites() : store.history()
        let start = min(all.count, max(0, offset))
        let end = min(all.count, start + 30)
        let items: [[String: Any]] = all[start..<end].map { e in
            let base: [String: Any] = ["id": e.seriesId, "title": e.title,
                                       "cover": e.cover, "count": e.episodeCount]
            return remoteLibraryOverlay(id: e.seriesId, item: base)
        }
        return ["items": items, "offset": end, "more": end < all.count, "total": all.count]
    }

    public func remoteLibraryOverlay(id: String, item: [String: Any]) -> [String: Any] {
        var out = item
        let saved = store.watched(id)
        let fav = store.isFavorite(id)
        let active = engine.state != .idle && engine.meta.seriesId == id
        var episodeNo = saved?.episodeIndex ?? 0
        var episodeIndex = max(0, episodeNo - 1)
        var position = saved?.positionMs ?? 0
        var duration = saved?.durationMs ?? 0
        if active {
            episodeIndex = max(0, engine.meta.episodeIndex)
            episodeNo = engine.meta.episodeNo > 0 ? engine.meta.episodeNo : episodeIndex + 1
            position = Int(engine.currentTime * 1000)
            duration = Int(engine.duration * 1000)
        }
        out["watched"] = saved != nil || active
        out["lastEpisode"] = episodeNo
        out["lastIndex"] = episodeIndex
        out["position"] = position
        out["duration"] = duration
        out["favorite"] = fav
        return out
    }

    public func remoteProfile() -> [String: Any] {
        let entries = store.history()
        let watched = entries.reduce(Int64(0)) { $0 + $1.watchedMs }
        let p = meInfo?.profile
        let name: String = {
            if let n = p?.name, !n.isEmpty { return n }
            if let n = activeAccount?.name, !n.isEmpty { return n }
            if let id = meInfo?.accountId, !id.isEmpty, id != "default" { return id }
            return "幕客用户"
        }()
        let avatar = p?.avatar ?? activeAccount?.avatar ?? ""
        let signature = p?.signature ?? ""
        let vip = p?.vip ?? false
        let watchHours = ((p?.watchMs ?? 0) > 0 ? (p?.watchMs ?? 0) : watched) / 3_600_000
        let activeDays = p?.activeDays ?? 0
        return ["loggedIn": isLoggedIn, "name": name, "avatar": avatar, "signature": signature,
                "vip": vip, "watchHours": watchHours, "activeDays": activeDays,
                "uid": p?.uid ?? activeAccount?.uid ?? "",
                "daysLeft": meInfo?.daysLeft ?? activeAccount?.daysLeft ?? 0,
                "history": entries.count, "favorites": store.favorites().count]
    }

    public func remoteReservations() -> [String: Any] {
        let online = onlineReservations
        let upcoming = upcomingReservations
        let rows = (online + upcoming).map { r -> [String: Any] in
            let base: [String: Any] = ["id": r.seriesId, "title": r.title ?? "",
                                       "cover": r.cover ?? "", "count": r.episodeCount ?? 0,
                                       "online": r.online ?? false,
                                       "time": r.time ?? 0,
                                       "publishText": r.publishText ?? ""]
            return remoteLibraryOverlay(id: r.seriesId, item: base)
        }
        return ["items": rows, "total": rows.count,
                "onlineTotal": online.count,
                "offlineTotal": upcoming.count]
    }

    public func remoteClearHistory() -> Int {
        let ids = store.history().map { $0.seriesId }
        for id in ids {
            store.deleteHistory(id)
            if isLoggedIn && !OtherSources.isOther(id) {
                let c = catalog
                Task.detached { try? c.historyDelete(seriesId: id) }
            }
        }
        historyItems = store.history()
        showNotice("观看历史已清空")
        return 1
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
