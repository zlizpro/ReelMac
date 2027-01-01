import AppKit
import AVFoundation
import Combine
import Foundation
import GuoDuoKit
import MediaPlayer

extension AppState {
    // MARK: - 账号 / 收藏 / 历史

    public func loadAccount() {
        accountLoadGeneration += 1
        let generation = accountLoadGeneration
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
            // 快照成 let 再进 MainActor.run，避免把 var 捕获进并发闭包
            let favsFinal = favs
            let histFinal = hist
            let onlineFinal = onlineRes
            let upcomingFinal = upcomingRes
            let flushedFinal = flushedCount
            await MainActor.run {
                guard self.accountLoadGeneration == generation else { return }
                self.meInfo = me
                self.accounts = accountsRes
                self.pendingSyncCount = PendingSyncStore.shared.count(for: me?.accountId ?? "")
                if let me {
                    PageCache.write(CachedMe(me: me, savedAt: Date().timeIntervalSince1970), key: "me")
                }
                if me?.loggedIn == true {
                    self.store.replaceCloudFavorites(favsFinal)
                    self.store.replaceCloudHistory(histFinal)
                    if flushedFinal > 0 { self.showNotice("已同步 \(flushedFinal) 条离线收藏/历史变更", seconds: 2.2) }
                    self.onlineReservations = onlineFinal
                    self.upcomingReservations = upcomingFinal
                    PageCache.write(CachedReservations(online: onlineFinal, upcoming: upcomingFinal,
                                                       savedAt: Date().timeIntervalSince1970),
                                    key: "reservations")
                } else {
                    self.onlineReservations = []
                    self.upcomingReservations = []
                }
                self.favorites = self.store.favorites()
                self.historyItems = self.store.history()
                self.refreshResumePromptFromHistoryIfNeeded()
                self.cloudRefreshInFlight = false
                self.lastCloudRefreshAt = Date().timeIntervalSince1970
                self.syncMenuConfig()
                StartupTrace.mark("accountLoaded")
            }
        }
    }

    public func refreshAccounts() {
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            let res = try? c.accountsList()
            await MainActor.run {
                if let accounts = res?.accounts { self.accounts = accounts }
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
            guard let self else { return }
            // 先回放当前账号的待同步队列；未清空则中止切换，避免旧账号数据丢失/串入新账号。
            let flushed = Self.flushPendingQueue(catalog: c, accountId: fromAccount)
            if flushed.remaining > 0 {
                await MainActor.run {
                    self.accountSwitchInProgress = false
                    self.accountSwitchingId = nil
                    self.refreshPendingSyncCount()
                    completion?(L10n.format("当前有 %d 条未同步变更，请联网后重试", flushed.remaining))
                }
                return
            }
            do {
                let res = try c.accountsSwitch(accountId: id)
                await MainActor.run {
                    self.accountSwitchingId = nil
                    self.accountSwitchInProgress = false
                    if let me = res.me {
                        self.meInfo = me
                        PageCache.write(CachedMe(me: me, savedAt: Date().timeIntervalSince1970), key: "me")
                    }
                    if let accs = res.accounts { self.accounts = accs }
                    self.store.clearLibrary()
                    self.favorites = []
                    self.historyItems = []
                    self.onlineReservations = []
                    self.upcomingReservations = []
                    self.loadAccount()
                    self.refreshPendingSyncCount()
                    self.showNotice(L10n.t("已切换账号"))
                    completion?(nil)
                }
            } catch {
                await MainActor.run {
                    self.accountSwitchingId = nil
                    self.accountSwitchInProgress = false
                    self.refreshPendingSyncCount()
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
            guard let self else { return }
            do {
                let res = try c.accountsRemove(accountId: id)
                PendingSyncStore.shared.clear(for: id)
                await MainActor.run {
                    self.accountSwitchingId = nil
                    if let accs = res.accounts { self.accounts = accs }
                    self.refreshPendingSyncCount()
                    self.showNotice(L10n.t("已移除账号"))
                    completion?(nil)
                }
            } catch {
                await MainActor.run {
                    self.accountSwitchingId = nil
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
            guard let self else { return }
            _ = Self.flushPendingQueue(catalog: c, accountId: accountId)
            c.logout()
            PendingSyncStore.shared.clear(for: accountId)
            let remaining = (try? c.accountsList())?.accounts ?? []
            await MainActor.run {
                self.accountSwitchInProgress = false
                self.meInfo = nil
                self.accounts = remaining
                self.loginAddAccount = false
                self.store.clearLibrary()
                self.favorites = []
                self.historyItems = []
                self.onlineReservations = []
                self.upcomingReservations = []
                self.warmDetails.removeAll()
                self.warmOrder.removeAll()
                PageCache.remove(key: "me")
                self.refreshPendingSyncCount()
                self.showNotice(L10n.t("已退出当前账号"))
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
}


extension AppState {
    /// 官方历史/收藏定时或回到前台时静默拉取（默认最多每 60 秒一次，定时 5 分钟）。
    public func startCloudRefresh() {
        if cloudRefreshTimer == nil {
            let timer = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard NSApp.isActive else { return }
                    self?.refreshCloudLibraryIfNeeded()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            cloudRefreshTimer = timer
        }
        if cloudRefreshObserver == nil {
            cloudRefreshObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.refreshCloudLibraryIfNeeded() }
            }
        }
    }

    public func refreshCloudLibraryIfNeeded(force: Bool = false) {
        guard isLoggedIn, !cloudRefreshInFlight else { return }
        let now = Date().timeIntervalSince1970
        if !force && now - lastCloudRefreshAt < 60 { return }
        cloudRefreshInFlight = true
        lastCloudRefreshAt = now
        loadAccount()
    }
}


extension AppState {
    public func refreshCloudLibraryNow() {
        guard isLoggedIn else {
            showNotice("请先登录后刷新官方历史/收藏", seconds: 2.2)
            return
        }
        guard !cloudRefreshInFlight else {
            showNotice("正在从官方刷新…", seconds: 1.6)
            return
        }
        showNotice("正在从官方刷新历史/收藏…", seconds: 1.8)
        refreshCloudLibraryIfNeeded(force: true)
    }
}
