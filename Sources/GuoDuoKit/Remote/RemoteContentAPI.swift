import Foundation

/// 手机遥控页用到的内容接口（与 Android LocalService 的响应字段保持一致）。
public enum RemoteContentAPI {
    @MainActor
    public static func handle(path: String, method: String, query: [String: String],
                              body: [String: Any], catalog: CatalogService,
                              bridge: RemoteControlDelegate) -> (Int, [String: Any]) {
        do {
            switch path {
            case "/api/home", "/api/browse":
                let board = query["board"] ?? "recommend"
                let offset = Int(query["offset"] ?? "") ?? 0
                let home = try catalog.home()
                let page = try catalog.forYou(cell: home.cell ?? "", session: query["session"] ?? home.session ?? "")
                let items = Array((page.items + home.forYou.items).dropFirst(min(offset, page.items.count)))
                return (200, ["items": seriesJSON(items), "offset": offset + items.count,
                              "more": page.more ?? false, "session": page.session ?? home.session ?? "",
                              "board": board])

            case "/api/hot":
                let rank = try catalog.rank()
                return (200, ["items": seriesJSON(rank.items)])

            case "/api/suggest":
                let q = (query["q"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let sg = try catalog.suggest(q: q)
                return (200, ["words": sg.items ?? []])

            case "/api/search":
                let q = (query["q"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !q.isEmpty && q.count <= 100 else { throw remoteError("请输入剧名，最多100字") }
                let page = Int(query["page"] ?? "") ?? 1
                let res = try catalog.searchWithFallback(q: q, page: page)
                return (200, ["items": seriesJSON(res.items), "total": res.total ?? res.items.count,
                              "offset": (res.page ?? page) + 1, "more": res.more ?? false, "source": "official"])

            case "/api/detail":
                guard let id = validID(query["id"]) else { throw remoteError("剧集编号无效") }
                let d = try catalog.detail(id: id)
                let eps = d.episodes.map { ["index": $0.index - 1, "number": $0.index] }
                return (200, ["id": d.id, "title": d.title, "intro": d.intro ?? "",
                              "cover": d.cover ?? "", "episodes": eps,
                              "multiSeason": d.multiSeason ?? false, "season": d.seasonIndex ?? 1,
                              "rating": d.rating ?? "", "heat": d.heat ?? "",
                              "category": d.tag ?? "", "free": true])

            case "/api/seasons":
                guard let id = validID(query["id"]) else { throw remoteError("剧集编号无效") }
                let seasons = try catalog.seasons(id: id, quick: true)
                return (200, ["items": seasons.map { [
                    "id": $0.id, "title": $0.title ?? "", "cover": $0.cover ?? "",
                    "number": $0.number ?? 0, "count": $0.episodes ?? 0,
                ] }])

            case "/api/comments", "/api/reviews":
                guard let id = validID(query["id"]) else { throw remoteError("剧集编号无效") }
                let vid: String
                if path == "/api/reviews" {
                    vid = ""
                } else if let ep = Int(query["episode"] ?? ""), ep > 0 {
                    let d = try catalog.detail(id: id)
                    guard let match = d.episodes.first(where: { $0.index == ep }) else {
                        throw remoteError("集数不存在")
                    }
                    vid = match.vid
                } else { vid = "" }
                let cursor = query["offset"] ?? ""
                let res = try catalog.comments(id: id, vid: vid, cursor: cursor)
                let items = res.items.map { c in
                    ["id": c.id, "name": c.user ?? "观众", "avatar": "", "text": c.text ?? "",
                     "likes": c.likes ?? 0]
                }
                return (200, ["items": items, "total": res.total ?? items.count,
                              "offset": res.cursor ?? "", "more": res.hasMore ?? false])

            case "/api/category/options":
                let t = query["type"] ?? "all"
                let opts = try catalog.categoryList(type: t)
                return (200, ["type": t, "groups": opts.items.count,
                              "items": seriesJSON(Array(opts.items.prefix(20)))])

            case "/api/category/page":
                let t = query["type"] ?? "all"
                let board = query["board"] ?? "recommend"
                let offset = Int(query["offset"] ?? "") ?? 0
                let page = try catalog.categoryList(type: t, board: board, offset: offset,
                                                    session: query["session"] ?? "")
                return (200, ["items": seriesJSON(page.items), "offset": page.next ?? offset + page.items.count,
                              "more": page.more ?? false, "session": page.session ?? ""])

            case "/api/filters":
                let t = query["type"] ?? "all"
                let opts = try catalog.raw("category.options", params: ["type": t])
                var groups: [[String: Any]] = []
                if let boards = opts["boards"] as? [[String: Any]],
                   let b0 = boards.first,
                   let g = b0["groups"] as? [[String: Any]] {
                    groups = g
                } else if let g = opts["groups"] as? [[String: Any]] {
                    groups = g
                }
                return (200, ["type": t, "groups": groups])

            case "/api/play" where method == "POST":
                guard let id = validID(body["id"] as? String) else { throw remoteError("剧集编号无效") }
                let index = max(0, body["index"] as? Int ?? 0)
                try bridge.remotePlay(id: id, index: index,
                                      resume: body["resume"] as? Bool ?? false,
                                      cover: body["cover"] as? String ?? "")
                return (200, ["ok": true])

            case "/api/favorite" where method == "POST":
                guard let id = validID(body["id"] as? String) else { throw remoteError("剧集编号无效") }
                let enabled = body["enabled"] as? Bool ?? false
                try bridge.remoteFavorite(id: id, enabled: enabled,
                                          cover: body["cover"] as? String ?? "")
                return (200, ["ok": true, "favorite": enabled])

            case "/api/profile":
                let me = try catalog.me()
                return (200, ["loggedIn": me.loggedIn ?? false, "name": me.accountId ?? "",
                              "avatar": "", "history": 0, "favorites": 0])

            case "/api/library":
                return (200, ["items": [], "offset": 0, "more": false, "total": 0])

            case "/api/reservations":
                return (200, ["items": [], "total": 0, "onlineTotal": 0, "offlineTotal": 0])

            case "/api/history/clear" where method == "POST":
                return (200, ["operation": 1])

            case "/api/history/clear/status":
                return (200, ["status": "done"])

            default:
                return (404, ["error": "页面不存在"])
            }
        } catch {
            return (500, ["error": error.localizedDescription])
        }
    }

    private static func validID(_ raw: String?) -> String? {
        guard let raw, raw.count >= 5 && raw.count <= 22,
              raw.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return raw
    }

    private static func remoteError(_ message: String) -> Error {
        NSError(domain: "RemoteContentAPI", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private static func seriesJSON(_ items: [Series]) -> [[String: Any]] {
        items.map { s in
            ["id": s.id, "title": s.title, "cover": s.cover ?? "",
             "count": s.episodes ?? 0, "heat": s.heat ?? s.playText]
        }
    }
}
