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
    @Published public var commentsCursor: String?
    @Published public var commentsHasMore = false
    @Published public var commentsLoadingMore = false
    @Published public var commentsTotal: Int?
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
    @Published public var playbackRecoveryTrace: [String] = []
    @Published public var lightsOff = false
    @Published public var resumePrompt: LastPlayback?
    @Published public var remoteURL: URL?
    @Published public var remoteConnected = false

    // Step 6：本地库 / 登录 / 关怀 / 预告
    @Published public var meInfo: MeInfo?
    @Published public var accounts: [AccountSummary] = []
    @Published public var accountSwitchingId: String?
    @Published public var loginAddAccount = false
    @Published public var pendingSyncCount = 0
    @Published public var reopenAccountSwitcherAfterLogin = false
    var accountSwitchInProgress = false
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
    var lastTimeBasedDark: Bool?
    public var downloadTasks: [DownloadTaskItem] { downloads.tasks }
    public var downloadSettings: DownloadSettings { downloads.settings }
    public var mergeProgressText: String? { downloads.mergeProgressText }
    public var downloadAuditText: String? { downloads.auditText }
    @Published public var sourcePolicyStatus: SourcePolicyStatus = SourcePolicyStore.shared.status()
    @Published public var sourcePolicyBusy = false
    @Published public var sourcePolicyMessage: String?
    @Published public var castReceiverRunning = false
    @Published public var castReceiverPort: UInt16 = 0
    @Published public var castReceiverError: String?
    @Published public var castSession: CastSessionInfo?
    @Published public var castPairRequest: CastPairRequest?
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
    public let castReceiver = DLNACastReceiver()
    public let castEngine = PlaybackEngine()
    var castReceiverConfigured = false
    var castPairContinuation: CheckedContinuation<Bool, Never>?
    var castPairTimeoutTask: Task<Void, Never>?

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

    var started = false
    var okPressTask: Task<Void, Never>?
    var rateBeforeBoost: Float?
    var effectivePlaybackSpeed: Float { prefs.speedLocked ? prefs.playbackSpeed : 1.0 }
     var careTimer: Timer?
    var noticeTask: Task<Void, Never>?
    var errorDismissTask: Task<Void, Never>?
     var playbackRecoveryAttempts = 0
     func recordPlaybackTrace(_ message: String) {
         let f = DateFormatter()
         f.dateFormat = "HH:mm:ss"
         playbackRecoveryTrace.append("[\(f.string(from: Date()))] \(message)")
         if playbackRecoveryTrace.count > 40 { playbackRecoveryTrace.removeFirst(playbackRecoveryTrace.count - 40) }
     }
     public func clearPlaybackRecoveryTrace() { playbackRecoveryTrace.removeAll() }
     var crossSourceRecoveryTried = false
     var playbackRecoveryTask: Task<Void, Never>?
     let maxPlaybackRecoveryAttempts = 4
     var lastCareTick = Date()
     var sleepAccumMs: Double = 0
    var sourcePolicyTask: Task<Void, Never>?
    var pendingSyncTimer: Timer?
    var pendingSyncInFlight = false
    var mediaCancellables = Set<AnyCancellable>()
    var nowPlayingArtwork: [String: MPMediaItemArtwork] = [:]
    var nowPlayingArtworkLoading = Set<String>()
    var coreUpdateCancellable: AnyCancellable?
    var downloadCancellable: AnyCancellable?
    var searchCancellable: AnyCancellable?
    var lastProgressPersistAt: TimeInterval = 0
    var lastProgressReportAt: TimeInterval = 0
    var lastProgressEpisodeKey = ""
    var commentsContextSeriesID = ""
    var commentsContextVid = ""
     var lastOutroSkippedKey = ""
     var openSeriesToken = 0
     var playRequestToken = 0
    var homeBoardsInFlight = false
    var homeBoardsPendingForce = false
    var lastHomeBoardsRefreshAt: TimeInterval = 0
    let homeCacheURL: URL
    let rankCacheURL: URL
    var homeFeedToken = 0
    var warmDetails: [String: (detail: Detail, seasons: [Season], at: Date)] = [:]
    var warmOrder: [String] = []
    var warmPrefetching = Set<String>()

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
        engine.onSnapshot = { [weak self] ms in
            Task { @MainActor in self?.persistCurrentPlaybackNow(positionMs: ms) }
        }
        engine.onProgressMs = { [weak self] ms in
            guard let self, let detail = self.playbackDetail ?? self.detail,
                  self.engine.meta.episodeIndex < detail.episodes.count,
                  self.engine.state != .loading else { return }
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
                let stateNow = self.engine.state
                let activeNow = stateNow == .playing || stateNow == .paused || stateNow == .buffering
                let savedIdx = detail.episodes.firstIndex(where: { $0.index == ep.index })
                    ?? max(0, self.engine.meta.episodeIndex)
                let lastPlay = activeNow ? LastPlayback(
                    seriesId: detail.id, title: detail.title, cover: detail.cover ?? "",
                    episodeIndex: max(0, savedIdx), episodeNumber: ep.index,
                    positionMs: Int64(max(0, ms)), updatedAt: now
                ) : nil
                Task.detached { [weak self] in
                    guard let self else { return }
                    store.recordProgress(entry, force: true)
                    if let lastPlay { LastPlaybackStore.save(lastPlay) }
                    if refreshHistory {
                        let items = store.history()
                        await MainActor.run { self.historyItems = items }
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
                        guard let self else { return }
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
                        await MainActor.run { self.refreshPendingSyncCount() }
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
    func installThemeObservers() {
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
}
