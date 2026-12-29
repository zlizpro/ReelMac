import Foundation
import GuoDuoKit

/// 搜索状态与三源合并搜索：近期搜索、热词、建议词、分页加载与来源浏览。
@MainActor
public final class SearchCoordinator: ObservableObject {
    @Published public var query = ""
    @Published public var results: [Series] = []
    @Published public var more = false
    @Published public var loading = false
    @Published public var loadingMore = false
    @Published public var sourceFilter: String?
    @Published public var suggestions: [String] = []
    @Published public var suggestionSeries: [Series] = []
    @Published public var recentSearches: [String] = []
    @Published public var hotKeywords: [String] = []

    private let catalog: CatalogService
    private let onNotice: @MainActor (String) -> Void
    private let onError: @MainActor (String?) -> Void
    private let onOpenSeries: @MainActor (String) -> Void

    private var searchToken = 0
    private var suggestionToken = 0
    private var activeQuery = ""
    private var corePage = 1
    private var xifanPage = 1
    private var hemaPage = 1
    private var coreMore = false
    private var xifanMore = false
    private var hemaMore = false
    private var sourceBrowsePage = 1
    private var sourceBrowseMore = false
    private var hotKeywordsLoadedAt: TimeInterval = 0

    public init(catalog: CatalogService,
                onNotice: @escaping @MainActor (String) -> Void,
                onError: @escaping @MainActor (String?) -> Void,
                onOpenSeries: @escaping @MainActor (String) -> Void) {
        self.catalog = catalog
        self.onNotice = onNotice
        self.onError = onError
        self.onOpenSeries = onOpenSeries
        if let recent = PageCache.read(CachedRecentSearches.self, key: "search:recent") {
            recentSearches = recent.items
        }
        if let hot = PageCache.read(CachedHotKeywords.self, key: "search:hot") {
            hotKeywords = hot.items
            hotKeywordsLoadedAt = hot.savedAt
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

    private func fetchSearchPage(query: String, corePage: Int,
                                 xifanPage: Int, hemaPage: Int) async -> SearchFetch {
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

    /// 首页“西饭/河马”查看全部：直接展示该来源的浏览结果。
    public func openSourceBrowse(_ source: String) {
        searchToken += 1
        let token = searchToken
        sourceFilter = source
        query = ""
        activeQuery = ""
        results = []
        loading = true
        loadingMore = false
        more = false
        suggestions = []
        suggestionSeries = []
        sourceBrowsePage = 1
        sourceBrowseMore = false
        Task.detached { [weak self] in
            let page = try? await OtherSources.shared.browse(source: source, genre: "", page: 1)
            await MainActor.run { [weak self] in
                guard let self, token == self.searchToken else { return }
                self.results = page?.items ?? []
                self.sourceBrowseMore = page?.hasMore ?? false
                self.more = self.sourceBrowseMore
                self.loading = false
            }
        }
    }

    public func setQuery(_ text: String) { query = text }

    public func clearResults() {
        results = []
        loading = false
    }

    public func clearSourceBrowse() {
        searchToken += 1
        sourceFilter = nil
        sourceBrowseMore = false
        results = []
        more = false
        loading = false
        loadingMore = false
        query = ""
        activeQuery = ""
    }

    public func updateSuggestions(for q: String) {
        suggestionToken += 1
        let token = suggestionToken
        let query = q.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            if !suggestions.isEmpty { suggestions = [] }
            if !suggestionSeries.isEmpty { suggestionSeries = [] }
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
                self.suggestions = top
                self.suggestionSeries = series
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
        if q.range(of: "^[0-9]{15,}$", options: .regularExpression) != nil { return true }
        return false
    }

    public func runSearch(_ q: String) {
        query = q
        searchToken += 1
        let token = searchToken
        loadingMore = false
        more = false
        sourceFilter = nil
        sourceBrowseMore = false
        suggestions = []
        suggestionSeries = []
        let trimmed = q.trimmingCharacters(in: .whitespacesAndNewlines)
        activeQuery = trimmed
        guard !trimmed.isEmpty else {
            results = []
            loading = false
            return
        }
        recordRecentSearch(trimmed)
        loading = true
        if Self.looksLikeShareLink(trimmed) {
            let c = catalog
            Task.detached { [weak self] in
                guard let self else { return }
                let res = try? c.shareResolve(q: trimmed)
                let bookId = (res?.bookId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                await MainActor.run {
                    guard token == self.searchToken else { return }
                    if !bookId.isEmpty {
                        self.loading = false
                        self.onNotice("已通过分享链接定位剧集")
                        self.onOpenSeries(bookId)
                    } else {
                        self.beginKeywordSearch(query: trimmed, token: token)
                    }
                }
            }
            return
        }
        beginKeywordSearch(query: trimmed, token: token)
    }

    private func beginKeywordSearch(query: String, token: Int) {
        loading = true
        corePage = 1; xifanPage = 1; hemaPage = 1
        coreMore = false; xifanMore = false; hemaMore = false
        Task.detached { [weak self] in
            guard let self else { return }
            let res = await self.fetchSearchPage(query: query, corePage: 1, xifanPage: 1, hemaPage: 1)
            let coreItems = res.core?.items ?? []
            let other = (res.xifan?.items ?? []) + (res.hema?.items ?? [])
            let combined = coreItems + other.filter { o in !coreItems.contains(where: { $0.id == o.id }) }
            let coreError = res.coreError
            await MainActor.run {
                guard token == self.searchToken else { return }
                self.results = combined
                self.loading = false
                self.corePage = 1; self.xifanPage = 1; self.hemaPage = 1
                self.coreMore = res.core?.more ?? false
                self.xifanMore = res.xifan?.hasMore ?? false
                self.hemaMore = res.hema?.hasMore ?? false
                self.more = self.coreMore || self.xifanMore || self.hemaMore
                if coreItems.isEmpty && !other.isEmpty { self.onError(nil) }
                else if let coreError, combined.isEmpty { self.onError(coreError) }
                else { self.onError(nil) }
            }
        }
    }

    public func loadMore() {
        guard !loading, !loadingMore, more else { return }
        if let source = sourceFilter {
            guard sourceBrowseMore else { return }
            loadingMore = true
            let token = searchToken
            let nextPage = sourceBrowsePage + 1
            Task.detached { [weak self] in
                let page = try? await OtherSources.shared.browse(source: source, genre: "", page: nextPage)
                await MainActor.run { [weak self] in
                    guard let self, token == self.searchToken else { return }
                    self.results = self.mergeSearchItems(existing: self.results,
                                                         incoming: page?.items ?? [])
                    self.sourceBrowsePage = nextPage
                    self.sourceBrowseMore = page?.hasMore ?? false
                    self.loadingMore = false
                    self.more = self.sourceBrowseMore
                }
            }
            return
        }
        let query = activeQuery
        guard !query.isEmpty else { return }
        let token = searchToken
        let coreMore = coreMore
        let xMore = xifanMore
        let hMore = hemaMore
        let corePage = coreMore ? self.corePage + 1 : 0
        let xPage = xMore ? xifanPage + 1 : 0
        let hPage = hMore ? hemaPage + 1 : 0
        guard corePage > 0 || xPage > 0 || hPage > 0 else {
            more = false
            return
        }
        loadingMore = true
        Task.detached { [weak self] in
            guard let self else { return }
            let res = await self.fetchSearchPage(query: query, corePage: corePage, xifanPage: xPage, hemaPage: hPage)
            await MainActor.run {
                guard token == self.searchToken else { return }
                if corePage > 0, let core = res.core {
                    self.corePage = corePage
                    self.coreMore = core.more ?? false
                } else if corePage > 0 {
                    self.coreMore = false
                }
                if xPage > 0 {
                    if let x = res.xifan {
                        self.xifanPage = xPage
                        self.xifanMore = x.hasMore
                    } else {
                        self.xifanMore = false
                    }
                }
                if hPage > 0 {
                    if let h = res.hema {
                        self.hemaPage = hPage
                        self.hemaMore = h.hasMore
                    } else {
                        self.hemaMore = false
                    }
                }
                let incoming = (res.core?.items ?? []) + (res.xifan?.items ?? []) + (res.hema?.items ?? [])
                self.results = self.mergeSearchItems(existing: self.results, incoming: incoming)
                self.loadingMore = false
                self.more = self.coreMore || self.xifanMore || self.hemaMore
            }
        }
    }
}
