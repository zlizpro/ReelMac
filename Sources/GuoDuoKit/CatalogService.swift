import Foundation
import GuoDuoCore

///内容服务层：把核心的 JSON action 封装成强类型模型，串行化 C-ABI 调用。
public final class CatalogService {
    private let client: CoreClient
    private let lock = NSLock()

    public let mediaBaseURL: String
    public let target: String
    public let coreVersion: String
    public let coreIsHotLoaded: Bool
    public let coreLoadedPath: String

    public init(dataDir: String) throws {
        let client = try CoreClient(dataDir: dataDir)
        self.client = client
        self.mediaBaseURL = client.initInfo["mediaBaseUrl"] as? String ?? ""
        self.target = client.initInfo["target"] as? String ?? ""
        self.coreVersion = client.initInfo["version"] as? String ?? CoreClient.coreVersion
        self.coreIsHotLoaded = client.isHotLoaded
        self.coreLoadedPath = client.loadedPath
    }

    /// 通用 action 调用，返回原始字典（供未建模的扩展 action 使用）。
    public func raw(_ action: String, params: [String: Any] = [:]) throws -> [String: Any] {
        lock.lock(); defer { lock.unlock() }
        return try client.call(action, params: params)
    }

    public func call<T: Decodable>(_ action: String, params: [String: Any] = [:], as type: T.Type) throws -> T {
        lock.lock(); defer { lock.unlock() }
        return try client.call(action, params: params, as: type)
    }

    // MARK: - 浏览

    public func home() throws -> HomeResponse {
        try call("home", as: HomeResponse.self)
    }

    public func forYou(channel: String = "16", offset: Int = 0, cell: String = "",
                       session: String = "", filterIds: String = "") throws -> ItemPage {
        let page: ForYouResponse = try call("foryou", params: [
            "channel": channel, "offset": offset, "cell": cell,
            "session": session, "filterIds": filterIds,
        ], as: ForYouResponse.self)
        return page.page
    }

    /// 清空核心的榜单/推荐 feed 缓存：通过触发 feedCacheTtlSecs 变更让核心 evict rank:* 缓存。
    public func invalidateFeedCache() {
        _ = try? raw("core.options.set", params: ["feedCacheTtlSecs": 179])
        _ = try? raw("core.options.set", params: ["feedCacheTtlSecs": 180])
    }

    public func rank(board: String = "", offset: Int = 0, session: String = "") throws -> ItemPage {
        try call("rank", params: ["board": board, "offset": offset, "session": session], as: ItemPage.self)
    }

    public func rankFresh(board: String = "", offset: Int = 0, session: String = "") throws -> ItemPage {
        if offset == 0 { invalidateFeedCache() }
        return try rank(board: board, offset: offset, session: session)
    }

    public func categoryList(type: String = "all", board: String = "",
                             selected: [String: String] = [:], offset: Int = 0,
                             session: String = "") throws -> ItemPage {
        try call("category.list", params: [
            "type": type, "board": board, "selected": selected,
            "offset": offset, "session": session,
        ], as: ItemPage.self)
    }

    public func search(q: String, page: Int = 1) throws -> SearchResponse {
        try call("search", params: ["q": q, "page": page], as: SearchResponse.self)
    }

    /// 搜索并对泛词无命中做兜底：核心 app/web 搜索对「短剧」等泛词可能返回
    /// 「搜索服务暂不可用」，此时与核心拼音分支一样，用 suggest 的直达剧集补齐首屏。
    public func searchWithFallback(q: String, page: Int = 1) throws -> SearchResponse {
        do {
            return try search(q: q, page: page)
        } catch {
            guard page == 1, let sg = try? suggest(q: q), let series = sg.series, !series.isEmpty else {
                throw error
            }
            return SearchResponse(items: series, page: 1, total: series.count, more: false)
        }
    }

    public func suggest(q: String) throws -> SuggestResponse {
        try call("suggest", params: ["q": q], as: SuggestResponse.self)
    }

    public struct ShareResolveResult: Codable, Sendable {
        public var bookId: String?
        public var itemId: String?
        public var resolvedUrl: String?
    }

    /// 解析红果分享口令、短链或网页链接，返回 bookId / itemId / resolvedUrl。
    public func shareResolve(q: String) throws -> ShareResolveResult {
        let obj = try raw("share.resolve", params: ["q": q])
        let data = try JSONSerialization.data(withJSONObject: obj)
        return (try? JSONDecoder().decode(ShareResolveResult.self, from: data)) ?? ShareResolveResult()
    }

    public func detail(id: String, lite: Bool = true) throws -> Detail {
        let resp: DetailResponse = try call("detail", params: ["id": id, "lite": lite], as: DetailResponse.self)
        return resp.detail
    }

    public func seasons(id: String, quick: Bool = false) throws -> [Season] {
        let resp: SeasonsResponse = try call("seasons", params: ["id": id, "quick": quick], as: SeasonsResponse.self)
        return resp.items
    }

    // MARK: - 播放与互动

    public func play(vid: String, fresh: Bool = false, quality: String = "",
                     prefetch: Bool = false) throws -> PlayResponse {
        var params: [String: Any] = ["vid": vid]
        if fresh { params["fresh"] = true }
        if !quality.isEmpty { params["q"] = quality }
        if prefetch { params["prefetch"] = true }
        return try call("play", params: params, as: PlayResponse.self)
    }

    /// 让核心 media_server 预热指定分集的媒体缓存（不播放）。
    public func prefetch(vid: String, quality: String = "") {
        _ = try? play(vid: vid, quality: quality, prefetch: true)
    }

    public func danmaku(id: String, vid: String, durationSec: Int = 0) throws -> DanmakuResponse {
        try call("danmaku", params: [
            "id": id, "vid": vid,
            "durationMs": max(0, durationSec) * 1000, "all": true,
        ], as: DanmakuResponse.self)
    }

    public func comments(id: String, vid: String, cursor: String = "") throws -> CommentResponse {
        try call("comments", params: ["id": id, "vid": vid, "cursor": cursor], as: CommentResponse.self)
    }

    /// 上报播放进度。返回 true 表示云端已同步；false 表示仅本地（localOnly），
    /// 调用方应把进度加入离线待同步队列，联网/登录后补报。
    @discardableResult
    public func reportProgress(seriesId: String, vid: String, index: Int,
                               positionMs: Int64, title: String = "", cover: String = "",
                               episodeCount: Int = 0, accountId: String? = nil) throws -> Bool {
        var p: [String: Any] = [
            "seriesId": seriesId, "vid": vid, "index": index,
            "positionMs": positionMs, "title": title, "cover": cover,
            "episodeCount": episodeCount,
        ]
        if let accountId, !accountId.isEmpty { p["accountId"] = accountId }
        let result = try raw("progress.report", params: p)
        return !((result["localOnly"] as? Bool) ?? false)
    }

    public func me() throws -> MeInfo {
        try call("me", as: MeInfo.self)
    }

    // MARK: - 登录与账号

    public func qrStart() throws -> QRLoginStart {
        try call("login.qr.start", as: QRLoginStart.self)
    }

    public func qrPoll(token: String, addAccount: Bool = false) throws -> QRLoginPoll {
        var p: [String: Any] = ["token": token]
        if addAccount { p["addAccount"] = true }
        return try call("login.qr.poll", params: p, as: QRLoginPoll.self)
    }

    public func phoneSendCode(phone: String, sessionId: String = "") throws -> PhoneSession {
        var p: [String: Any] = ["phone": phone]
        if !sessionId.isEmpty { p["sessionId"] = sessionId }
        return try call("login.phone.send", params: p, as: PhoneSession.self)
    }

    public func phoneLogin(phone: String, code: String, sessionId: String,
                           addAccount: Bool = false) throws -> [String: Any] {
        var p: [String: Any] = [
            "sessionId": sessionId, "phone": phone, "code": code,
        ]
        if addAccount { p["addAccount"] = true }
        return try raw("login.phone.login", params: p)
    }

    public func phoneVerifyMFA(sessionId: String, addAccount: Bool = false) throws -> [String: Any] {
        var p: [String: Any] = ["sessionId": sessionId]
        if addAccount { p["addAccount"] = true }
        return try raw("login.phone.verify", params: p)
    }

    public func logout() {
        _ = try? raw("logout")
    }

    // MARK: - 多账号（core accounts.*）

    public func accountsList() throws -> AccountsListResult {
        try call("accounts.list", as: AccountsListResult.self)
    }

    public func accountsSwitch(accountId: String) throws -> AccountsActionResult {
        try call("accounts.switch", params: ["accountId": accountId], as: AccountsActionResult.self)
    }

    public func accountsRemove(accountId: String) throws -> AccountsActionResult {
        try call("accounts.remove", params: ["accountId": accountId], as: AccountsActionResult.self)
    }

    // MARK: - 收藏 / 历史 / 互动

    public func favoritesList() throws -> [LibraryEntry] {
        let obj = try raw("favorites.list")
        return (obj["items"] as? [[String: Any]])?.compactMap { LibraryEntry(dict: $0) } ?? []
    }

    public func favoriteSet(seriesId: String, add: Bool) throws {
        _ = try raw("favorite.set", params: ["seriesId": seriesId, "add": add])
    }

    public func historyList(limit: Int = 200) throws -> [LibraryEntry] {
        let obj = try raw("history.list", params: ["limit": limit])
        return (obj["items"] as? [[String: Any]])?.compactMap { LibraryEntry(dict: $0) } ?? []
    }

    public func historyDelete(seriesId: String) throws {
        _ = try raw("history.delete", params: ["seriesId": seriesId])
    }

    public func commentSend(id: String, vid: String, text: String) throws -> [String: Any] {
        try raw("comments.send", params: ["id": id, "vid": vid, "text": text])
    }

    public func danmakuSend(id: String, vid: String, text: String, offsetMs: Int64,
                            color: String = "", mode: String = "") throws -> [String: Any] {
        try raw("danmaku.send", params: [
            "id": id, "vid": vid, "text": text,
            "offsetMs": offsetMs, "color": color, "mode": mode,
        ])
    }

    public func shutdown() {
        lock.lock(); defer { lock.unlock() }
        client.shutdown()
    }
}

private struct ForYouResponse: Codable {
    var page: ItemPage
    var cell: String?
    var session: String?
}
