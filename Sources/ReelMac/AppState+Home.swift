import AppKit
import AVFoundation
import Combine
import Foundation
import GuoDuoKit
import MediaPlayer

extension AppState {
    func mergeHomeFeed(incoming: [Series], existing: [Series]) -> [Series] {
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

    func saveHomeSnapshot() {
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
        if homeBoardsInFlight {
            // 首页 .task 可能先发起了普通刷新，此时启动后的强制刷新不能直接丢掉；
            // 标记 pending，当前请求结束后再执行一次绕过核心缓存的强制刷新。
            if force { homeBoardsPendingForce = true }
            return
        }
        let now = Date().timeIntervalSince1970
        if !force && now - lastHomeBoardsRefreshAt < 300 { return }
        homeBoardsInFlight = true
        defer {
            homeBoardsInFlight = false
            if homeBoardsPendingForce {
                homeBoardsPendingForce = false
                Task { await self.refreshHomeBoardsIfNeeded(force: true) }
            }
        }
        let c = catalog
        if force { await Task.detached { c.invalidateFeedCache() }.value }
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
    func prefetchHomeFeed() async {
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
            let pageTask = Task.detached(operation: { () -> ItemPage? in
                try? c.forYou(channel: "16", offset: reqNext, cell: cell, session: reqSession)
            })
            guard let page = await pageTask.value, !page.items.isEmpty else { break }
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

    nonisolated static func fetchFallbackHomeBoards(catalog c: CatalogService) async -> [[Series]] {
        let boards = ["ranklist_hot_sc", "ranklist_hot_play_sc", "ranklist_new_rank_sc",
                      "ranklist_prestige", "ranklist_hot_search_sc",
                      "ranklist_chase_update", "ranklist_must_watch", "ranklist_followed"]
        return await withTaskGroup(of: (Int, [Series]).self) { group in
            for (i, board) in boards.enumerated() {
                group.addTask {
                    let page = await Task.detached { () -> ItemPage? in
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

    /// 预热继续观看前几部和 hero 首部的详情/分集/播放信息，降低点击等待。
    func warmFirstClick() {
        var ids: [String] = historyItems.prefix(3).map(\.seriesId)
        if let hero = homeDeck.hero.first?.id ?? home?.forYou.items.first?.id ?? rankItems.first?.id {
            ids.append(hero)
        }
        var seen = Set<String>()
        for id in ids where !id.isEmpty && !seen.contains(id) {
            seen.insert(id)
            prefetchDetailForContinue(id)
        }
    }

    public func prefetchDetailForContinue(_ id: String) {
        guard !id.isEmpty, !OtherSources.isOther(id), warmDetailLookup(id) == nil,
              !warmPrefetching.contains(id) else { return }
        warmPrefetching.insert(id)
        let c = catalog
        let quality = prefs.quality
        Task.detached { [weak self] in
            guard let self else { return }
            let detail = try? c.detail(id: id)
            let seasons = detail == nil ? [] : ((try? c.seasons(id: id)) ?? [])
            if let ep = detail?.episodes.first, !ep.vid.isEmpty {
                _ = try? c.play(vid: ep.vid, quality: quality)
            }
            await MainActor.run {
                self.warmPrefetching.remove(id)
                if let detail { self.storeWarmDetail(id: id, detail: detail, seasons: seasons) }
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

    func saveHomeCache(home: HomeResponse, rank: ItemPage) {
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
}
