import AppKit
import AVFoundation
import Combine
import Foundation
import GuoDuoKit
import MediaPlayer

extension AppState {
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
        setupCastReceiverIfNeeded()
        if prefs.castReceiverEnabled { startCastReceiver() }
        syncMenuConfig()
        loadResumePromptIfNeeded()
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
        loadAccount()
        startCloudRefresh()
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
            // 启动时首页快照只用于首帧；首帧后强制刷新榜单/新剧/即将上线，避免 5 分钟 TTL 内展示旧快照
            Task { await self.refreshHomeBoardsIfNeeded(force: true) }
            warmFirstClick()
        } catch {
            status = .failed(error.localizedDescription)
            setErrorMessage(error.localizedDescription)
        }
    }

    public func stop() {
        persistCurrentPlaybackNow(wait: true)
        careTimer?.invalidate()
        coreUpdate.stop()
        sourcePolicyTask?.cancel()
        sourcePolicyTask = nil
        pendingSyncTimer?.invalidate()
        pendingSyncTimer = nil
        cloudRefreshTimer?.invalidate()
        cloudRefreshTimer = nil
        if let cloudRefreshObserver { NotificationCenter.default.removeObserver(cloudRefreshObserver) }
        cloudRefreshObserver = nil
        preview.cancel()
        stopCastReceiver()
        remote.stop()
        catalog.shutdown()
    }

    public func refresh() async {
        do {
            let catalog = self.catalog
            let h = try await Task.detached { try catalog.home() }.value
            let r = try await Task.detached { try catalog.rank() }.value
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
}
