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
    /// 玻璃菜单/浮层当前是否打开（遥控器返回键优先关闭菜单）
    public var glassMenuOpen = false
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
    public var searchQuery: String { search.query }
    public var searchResults: [Series] { search.results }
    public var searchMore: Bool { search.more }
    public var searchLoading: Bool { search.loading }
    public var searchLoadingMore: Bool { search.loadingMore }
    public var searchSourceFilter: String? { search.sourceFilter }
    public var searchSuggestions: [String] { search.suggestions }
    public var searchSuggestionSeries: [Series] { search.suggestionSeries }
    public var recentSearches: [String] { search.recentSearches }
    public var hotKeywords: [String] { search.hotKeywords }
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
    private var lastTimeBasedDark: Bool?
    public var downloadTasks: [DownloadTaskItem] { downloads.tasks }
    public var downloadSettings: DownloadSettings { downloads.settings }
    public var mergeProgressText: String? { downloads.mergeProgressText }
    @Published public var sourcePolicyStatus: SourcePolicyStatus = SourcePolicyStore.shared.status()
    @Published public var sourcePolicyBusy = false
    @Published public var sourcePolicyMessage: String?
    @Published public var mergedPlan: MergedPlaylistPlan?
     var mergedKnownDurations: [String: Double] = [:]
    public var coreUpdateStatus: CoreUpdateStatus? { coreUpdate.status }
    public var coreUpdateBusy: Bool { coreUpdate.busy }
    public var coreRestartPrompt: CoreUpdateStatus? { coreUpdate.restartPrompt }
    public var autoRestartCountdown: Int? { coreUpdate.autoRestartCountdown }
    public var coreRollbackRestartPending: Bool { coreUpdate.rollbackRestartPending }

    public let catalog: CatalogService
    public let media: MediaService
    public let engine = PlaybackEngine()
    public let remote = RemoteService.shared
    public let auth = RemoteAuth.shared
    public let store = LocalStore.shared
    public let care = WatchCare.shared
    public let preview = ShelfPreviewPlayer()

    public lazy var coreUpdate: CoreUpdateCoordinator = {
        CoreUpdateCoordinator(
            catalog: catalog,
            autoRestartEnabled: { [weak self] in self?.prefs.autoRestartOnCoreUpdate ?? false },
            canAutoCheck: { [weak self] in
                guard let self else { return false }
                return self.started && self.prefs.usageConsent
                    && ![.playing, .paused, .buffering, .loading].contains(self.engine.state)
            },
            onNotice: { [weak self] msg in self?.showNotice(msg) },
            onRestart: { [weak self] in self?.restartApp() }
        )
    }()

    public lazy var search: SearchCoordinator = {
        SearchCoordinator(
            catalog: catalog,
            onNotice: { [weak self] msg in self?.showNotice(msg) },
            onError: { [weak self] msg in self?.setErrorMessage(msg) },
            onOpenSeries: { [weak self] id in
                Task { @MainActor in await self?.openSeries(id: id) }
            }
        )
    }()

    public lazy var downloads: DownloadCoordinator = {
        DownloadCoordinator(
            catalog: catalog,
            onNotice: { [weak self] msg, seconds in self?.showNotice(msg, seconds: seconds) },
            onAttention: { NSApp.requestUserAttention(.informationalRequest) },
            onTaskCompleted: { [weak self] vid in self?.media.invalidate(vid) }
        )
    }()

    private var started = false
    var okPressTask: Task<Void, Never>?
    var rateBeforeBoost: Float?
    var effectivePlaybackSpeed: Float { prefs.speedLocked ? prefs.playbackSpeed : 1.0 }
     var careTimer: Timer?
    private var noticeTask: Task<Void, Never>?
    private var errorDismissTask: Task<Void, Never>?
     var playbackRecoveryAttempts = 0
     var crossSourceRecoveryTried = false
     var playbackRecoveryTask: Task<Void, Never>?
     let maxPlaybackRecoveryAttempts = 4
     var lastCareTick = Date()
     var sleepAccumMs: Double = 0
    var sourcePolicyTask: Task<Void, Never>?
    private var pendingSyncTimer: Timer?
    private var pendingSyncInFlight = false
    var mediaCancellables = Set<AnyCancellable>()
    var nowPlayingArtwork: [String: MPMediaItemArtwork] = [:]
    var nowPlayingArtworkLoading = Set<String>()
    private var coreUpdateCancellable: AnyCancellable?
    private var downloadCancellable: AnyCancellable?
    private var searchCancellable: AnyCancellable?
    private var lastProgressPersistAt: TimeInterval = 0
    private var lastProgressReportAt: TimeInterval = 0
    private var lastProgressEpisodeKey = ""
     var lastOutroSkippedKey = ""
     var openSeriesToken = 0
     var playRequestToken = 0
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
    @Published public internal(set) var isResting: Bool = false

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
        if coreUpdateCancellable == nil {
            coreUpdateCancellable = coreUpdate.objectWillChange.sink { [weak self] _ in
                self?.objectWillChange.send()
            }
        }
        coreUpdate.start()
        if searchCancellable == nil {
            searchCancellable = search.objectWillChange.sink { [weak self] _ in
                self?.objectWillChange.send()
            }
        }
        if downloadCancellable == nil {
            downloadCancellable = downloads.objectWillChange.sink { [weak self] _ in
                self?.objectWillChange.send()
            }
        }
        downloads.loadInitial()
        startSourcePolicyPolling()
        startPendingSyncTimer()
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
        coreUpdate.stop()
        sourcePolicyTask?.cancel()
        sourcePolicyTask = nil
        pendingSyncTimer?.invalidate()
        pendingSyncTimer = nil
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
        async let fallback = Self.fetchFallbackHomeBoards(catalog: c)
        var rounds = 0
        while more && shown.count < target && rounds < 2 {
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
        let fetched = await fallback
        if token != homeFeedToken { return }
        // 推荐流重复/提前结束时，用并发预取的各榜单补足目标条数（去重）。
        for items in fetched where shown.count < target {
            for s in items where !seen.contains(s.id) {
                shown.append(s); seen.insert(s.id)
                if shown.count >= target { break }
            }
        }
        guard token == homeFeedToken else { return }
        let oldIds = homeDeck.shown.map(\.id)
        if oldIds != shown.map(\.id) {
            homeDeck.shown = shown
            saveHomeSnapshot()
        }
    }

    nonisolated private static func fetchFallbackHomeBoards(catalog c: CatalogService) async -> [[Series]] {
        let boards = ["ranklist_hot_sc", "ranklist_hot_play_sc", "ranklist_new_rank_sc",
                      "ranklist_prestige", "ranklist_hot_search_sc",
                      "ranklist_chase_update", "ranklist_must_watch", "ranklist_followed"]
        return await withTaskGroup(of: (Int, [Series]).self) { group in
            for (i, board) in boards.enumerated() {
                group.addTask {
                    let page = try? await Task.detached { () -> ItemPage? in
                        try? c.rank(board: board, offset: 0, session: "")
                    }.value
                    return (i, page?.items ?? [])
                }
            }
            var out = [[Series]](repeating: [], count: boards.count)
            for await (i, items) in group { out[i] = items }
            return out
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

     func warmDetailLookup(_ id: String) -> (detail: Detail, seasons: [Season])? {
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

     func storeWarmDetail(id: String, detail: Detail, seasons: [Season]) {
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

    public func refreshDownloads() { downloads.refresh() }
    public func addDownload(detail: Detail, episodes: [DetailEpisode]) {
        downloads.addDownload(detail: detail, episodes: episodes, quality: prefs.quality)
    }
    public func downloadAction(id: String, action: String) { downloads.action(id: id, action: action) }
    public func deleteDownload(id: String) { downloads.delete(id: id) }
    public func deleteCompletedDownloads() { downloads.deleteCompleted(removeFile: true) }
    public func mergeDownloadSeries(seriesId: String, seriesTitle: String) {
        downloads.mergeSeries(seriesId: seriesId, seriesTitle: seriesTitle)
    }
    public func openDownloadFolder(id: String) { downloads.openFolder(id: id) }
    public func updateDownloadSettings(_ next: DownloadSettings) { downloads.updateSettings(next) }
    public func mutateDownloadSettings(_ mutate: (inout DownloadSettings) -> Void) {
        downloads.mutateSettings(mutate)
    }

    // MARK: - Core 热更（宿主式 dylib 热替换 + Ed25519 签名源）

    public func restartApp() {
        let path = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-n", path]
        try? p.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { NSApp.terminate(nil) }
    }

    public func restartForCoreUpdate() { coreUpdate.restartForCoreUpdate() }
    public func snoozeCoreUpdate() { coreUpdate.snooze() }
    public func refreshCoreUpdateStatus() { coreUpdate.refreshStatus() }
    public func checkCoreUpdate() { coreUpdate.check() }
    public func setCoreUpdateChannel(mode: String, customUrl: String? = nil) {
        coreUpdate.setChannel(mode: mode, customUrl: customUrl)
    }
    public func rollbackCoreUpdate() { coreUpdate.rollback() }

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

    func pushFavoriteToCloud(_ id: String, add: Bool) {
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
}
