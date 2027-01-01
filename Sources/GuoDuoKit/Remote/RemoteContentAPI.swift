import Foundation

/// 手机遥控页用到的内容接口（与 Android LocalService 的响应字段保持一致）。
public enum RemoteContentAPI {
    @MainActor
    public static func handle(path: String, method: String, query: [String: String],
                              body: [String: Any], catalog: CatalogProviding,
                              bridge: RemoteControlDelegate,
                              otherSearch: (String, Int) async -> [Series]) async -> (Int, [String: Any]) {
        do {
            switch path {
            case "/api/home", "/api/browse":
                let board = query["board"] ?? "ranklist_hot_sc"
                let filter = query["filter"] ?? ""
                let offset = max(0, Int(query["offset"] ?? "") ?? 0)
                let session = query["session"] ?? ""
                if !filter.isEmpty {
                    guard filter.range(of: "^(cate_[0-9]{1,8}|gender_female|gender_male)$",
                                      options: .regularExpression) != nil else {
                        throw remoteError("分类条件无效")
                    }
                }
                let page: ItemPage
                let wantFresh = offset == 0 && (query["fresh"] == "1" || query["refresh"] == "1")
                if wantFresh { await Task.detached { catalog.invalidateFeedCache() }.value }
                if filter.isEmpty {
                    page = try (wantFresh ? catalog.rankFresh(board: board, offset: offset, session: session)
                                          : catalog.rank(board: board, offset: offset, session: session))
                } else {
                    page = try catalog.categoryList(type: "all", board: board,
                                                    selected: ["精选": filter],
                                                    offset: offset, session: session)
                }
                return (200, ["items": seriesJSON(page.items, bridge: bridge),
                              "offset": page.next ?? offset + page.items.count,
                              "more": page.more ?? false,
                              "session": page.session ?? session,
                              "board": board])

            case "/api/hot":
                let rank = try catalog.rank(board: "ranklist_hot_search_sc", offset: 0, session: "")
                return (200, ["items": seriesJSON(Array(rank.items.prefix(20)), bridge: bridge)])

            case "/api/suggest":
                let q = (query["q"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let sg = try catalog.suggest(q: q)
                var out: [String: Any] = ["words": sg.items ?? []]
                if let series = sg.series { out["series"] = seriesJSON(series, bridge: bridge) }
                return (200, out)

            case "/api/search":
                let q = (query["q"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !q.isEmpty && q.count <= 100 else { throw remoteError("请输入剧名，最多100字") }
                let page = Int(query["page"] ?? "") ?? 1
                let res = try catalog.searchWithFallback(q: q, page: page)
                let others = await otherSearch(q, page)
                var seen = Set(res.items.map { $0.id })
                var merged = res.items
                for s in others where !seen.contains(s.id) {
                    seen.insert(s.id)
                    merged.append(s)
                }
                return (200, ["items": seriesJSON(merged, bridge: bridge), "total": res.total ?? merged.count,
                              "offset": (res.page ?? page) + 1, "more": res.more ?? false, "source": "all"])

            case "/api/detail":
                guard let id = validID(query["id"]) else { throw remoteError("剧集编号无效") }
                if OtherSources.isOther(id) {
                    let d = try await OtherSources.shared.detail(seriesId: id)
                    return (200, detailJSON(d, reserved: false, bridge: bridge))
                }
                let d = try catalog.detail(id: id, lite: true)
                return (200, detailJSON(d, reserved: bridge.remoteIsReserved(id: id), bridge: bridge))

            case "/api/seasons":
                guard let id = validID(query["id"]) else { throw remoteError("剧集编号无效") }
                if OtherSources.isOther(id) {
                    let d = try await OtherSources.shared.detail(seriesId: id)
                    return (200, ["items": [[
                        "id": d.id, "title": d.title, "cover": d.cover ?? "",
                        "number": 1, "count": d.episodes.count,
                    ]]])
                }
                let seasons = try catalog.seasons(id: id, quick: true)
                return (200, ["items": seasons.map { [
                    "id": $0.id, "title": $0.title ?? "", "cover": $0.cover ?? "",
                    "number": $0.number ?? 0, "count": $0.episodes ?? 0,
                ] }])

            case "/api/comments", "/api/reviews":
                guard let id = validID(query["id"]) else { throw remoteError("剧集编号无效") }
                guard !OtherSources.isOther(id) else { throw remoteError("该剧来自其他片源，手机端暂不支持评论") }
                let vid: String
                if path == "/api/reviews" {
                    vid = ""
                } else if let ep = Int(query["episode"] ?? ""), ep > 0 {
                    let d = try catalog.detail(id: id, lite: true)
                    guard let match = d.episodes.first(where: { $0.index == ep }) else {
                        throw remoteError("集数不存在")
                    }
                    vid = match.vid
                } else { vid = "" }
                var cursor = query["offset"] ?? ""
                if cursor == "0" { cursor = "" }
                var params: [String: Any] = ["id": id, "vid": vid, "cursor": cursor]
                if vid.isEmpty { params["offset"] = Int(cursor) ?? 0; params["count"] = 20 }
                let raw = try catalog.raw("comments", params: params)
                return (200, normalizeComments(raw))

            case "/api/comments/replies":
                guard let id = validID(query["id"]) else { throw remoteError("剧集编号无效") }
                let commentId = (query["commentId"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !commentId.isEmpty else { throw remoteError("评论编号无效") }
                let vid: String
                if let ep = Int(query["episode"] ?? ""), ep > 0 {
                    let d = try catalog.detail(id: id, lite: true)
                    guard let match = d.episodes.first(where: { $0.index == ep }) else { throw remoteError("集数不存在") }
                    vid = match.vid
                } else { vid = query["vid"] ?? "" }
                var cursor = query["offset"] ?? ""
                if cursor == "0" { cursor = "" }
                var params: [String: Any] = ["seriesId": id, "vid": vid, "commentId": commentId, "cursor": cursor]
                if vid.isEmpty { params["offset"] = Int(cursor) ?? 0; params["count"] = 20 }
                let raw = try catalog.raw("comments.replies", params: params)
                return (200, normalizeComments(raw))

            case "/api/comments/like" where method == "POST":
                let cid = (body["commentId"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cid.isEmpty else { throw remoteError("评论编号无效") }
                let liked = body["liked"] as? Bool ?? true
                let r = await bridge.remoteCommentLike(commentId: cid, liked: liked)
                if (r["ok"] as? Bool) == false { throw remoteError(r["error"] as? String ?? "点赞失败") }
                return (200, r)

            case "/api/reviews/like" where method == "POST":
                guard let id = validID(body["bookId"] as? String ?? body["id"] as? String) else { throw remoteError("剧集编号无效") }
                let cid = (body["commentId"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cid.isEmpty else { throw remoteError("剧评编号无效") }
                let liked = body["liked"] as? Bool ?? body["like"] as? Bool ?? true
                let r = await bridge.remoteReviewLike(bookId: id, commentId: cid, liked: liked)
                if (r["ok"] as? Bool) == false { throw remoteError(r["error"] as? String ?? "点赞失败") }
                return (200, r)

            case "/api/comments/reply" where method == "POST":
                guard let id = validID(body["id"] as? String) else { throw remoteError("剧集编号无效") }
                let vid = (body["vid"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !vid.isEmpty else { throw remoteError("当前分集编号无效") }
                let cid = (body["commentId"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cid.isEmpty else { throw remoteError("评论编号无效") }
                let text = body["text"] as? String ?? ""
                let images = body["images"] as? [[String: Any]] ?? []
                let r = await bridge.remoteCommentReply(id: id, vid: vid, commentId: cid, text: text, images: images)
                if (r["ok"] as? Bool) == false { throw remoteError(r["error"] as? String ?? "回复失败") }
                return (200, r)

            case "/api/comments/upload" where method == "POST":
                let name = body["name"] as? String ?? "comment.jpg"
                let mime = body["mime"] as? String ?? "image/jpeg"
                let data = body["data"] as? String ?? ""
                let r = await bridge.remoteCommentUpload(name: name, mime: mime, data: data)
                if (r["ok"] as? Bool) == false { throw remoteError(r["error"] as? String ?? "上传失败") }
                return (200, r)

            case "/api/reviews/send" where method == "POST":
                guard let id = validID(body["bookId"] as? String ?? body["id"] as? String) else { throw remoteError("剧集编号无效") }
                let text = body["text"] as? String ?? ""
                let score = body["score"] as? Int ?? 0
                let r = await bridge.remoteSendReview(id: id, text: text, score: score)
                if (r["ok"] as? Bool) == false { throw remoteError(r["error"] as? String ?? "剧评发送失败") }
                return (200, r)

            case "/api/category/options":
                let t = query["type"] ?? "all"
                let opts = try catalog.raw("category.options", params: ["type": t])
                return (200, opts)

            case "/api/category/page":
                let t = query["type"] ?? "all"
                let board = query["board"] ?? ""
                let offset = max(0, Int(query["offset"] ?? "") ?? 0)
                var sel: [String: String] = [:]
                if let raw = query["selected"], let data = raw.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    for (k, v) in obj { if let s = v as? String, !s.isEmpty { sel[k] = s } }
                }
                let page = try catalog.categoryList(type: t, board: board, selected: sel,
                                                    offset: offset, session: query["session"] ?? "")
                return (200, ["items": seriesJSON(page.items, bridge: bridge),
                              "offset": page.next ?? offset + page.items.count,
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
                                          cover: body["cover"] as? String ?? "",
                                          title: body["title"] as? String ?? "")
                return (200, ["ok": true, "favorite": enabled])

            case "/api/profile":
                return (200, bridge.remoteProfile())

            case "/api/accounts":
                return (200, ["items": bridge.remoteAccounts()])

            case "/api/accounts/switch" where method == "POST":
                guard let raw = body["id"] as? String else { throw remoteError("账号编号无效") }
                let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !id.isEmpty, id.count <= 120 else { throw remoteError("账号编号无效") }
                let r = await bridge.remoteAccountSwitch(id: id)
                if (r["ok"] as? Bool) == false { throw remoteError(r["error"] as? String ?? "切换账号失败") }
                return (200, r)

            case "/api/logout" where method == "POST":
                let r = await bridge.remoteLogout()
                if (r["ok"] as? Bool) == false { throw remoteError(r["error"] as? String ?? "退出账号失败") }
                return (200, r)

            case "/api/downloads":
                return (200, ["items": bridge.remoteDownloads()])

            case "/api/download/add" where method == "POST":
                guard let id = validID(body["id"] as? String) else { throw remoteError("剧集编号无效") }
                let scope = body["scope"] as? String ?? "all"
                let index = body["index"] as? Int ?? 0
                let r = await bridge.remoteDownloadAdd(id: id, scope: scope, index: index)
                if (r["ok"] as? Bool) == false { throw remoteError(r["error"] as? String ?? "加入下载失败") }
                return (200, r)

            case "/api/download/merge" where method == "POST":
                let seriesId = (body["seriesId"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !seriesId.isEmpty else { throw remoteError("剧集编号无效") }
                let outputName = body["outputName"] as? String ?? ""
                let r = await bridge.remoteDownloadMerge(seriesId: seriesId, outputName: outputName)
                if (r["ok"] as? Bool) == false { throw remoteError(r["error"] as? String ?? "整剧合并失败") }
                return (200, r)

            case "/api/login/phone/send" where method == "POST":
                let phone = body["phone"] as? String ?? ""
                let r = await bridge.remotePhoneSendCode(phone: phone)
                if (r["ok"] as? Bool) == false { throw remoteError(r["error"] as? String ?? "发送验证码失败") }
                return (200, r)

            case "/api/login/phone/login" where method == "POST":
                let phone = body["phone"] as? String ?? ""
                let code = body["code"] as? String ?? ""
                let sessionId = body["sessionId"] as? String ?? ""
                let r = await bridge.remotePhoneLogin(phone: phone, code: code, sessionId: sessionId)
                if (r["ok"] as? Bool) == false { throw remoteError(r["error"] as? String ?? "登录失败") }
                return (200, r)

            case "/api/download/action" where method == "POST":
                let id = body["id"] as? String ?? ""
                let action = body["action"] as? String ?? ""
                let needsID = !["pause_all", "resume_all", "clear_completed"].contains(action)
                guard !needsID || !id.isEmpty else { throw remoteError("下载任务编号无效") }
                let r = await bridge.remoteDownloadAction(id: id, action: action)
                if (r["ok"] as? Bool) == false { throw remoteError(r["error"] as? String ?? "下载操作失败") }
                return (200, ["ok": true, "items": bridge.remoteDownloads()])

            case "/api/comments/send" where method == "POST":
                guard let id = validID(body["id"] as? String) else { throw remoteError("剧集编号无效") }
                let vid = (body["vid"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !vid.isEmpty else { throw remoteError("当前分集编号无效") }
                let text = body["text"] as? String ?? ""
                let images = body["images"] as? [[String: Any]] ?? []
                let r = await bridge.remoteSendComment(id: id, vid: vid, text: text, images: images)
                if (r["ok"] as? Bool) == false { throw remoteError(r["error"] as? String ?? "评论发送失败") }
                return (200, r)

            case "/api/danmaku/send" where method == "POST":
                guard let id = validID(body["id"] as? String) else { throw remoteError("剧集编号无效") }
                let vid = (body["vid"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !vid.isEmpty else { throw remoteError("当前分集编号无效") }
                let text = body["text"] as? String ?? ""
                let offset = Int64(body["offsetMs"] as? Int ?? 0)
                let r = await bridge.remoteSendDanmaku(id: id, vid: vid, text: text, offsetMs: offset)
                if (r["ok"] as? Bool) == false { throw remoteError(r["error"] as? String ?? "弹幕发送失败") }
                return (200, r)

            case "/api/library":
                let kind = query["kind"] ?? "history"
                guard kind == "history" || kind == "favorites" else { throw remoteError("书架分类不存在") }
                let offset = max(0, Int(query["offset"] ?? "") ?? 0)
                return (200, bridge.remoteLibrary(kind: kind, offset: offset))

            case "/api/reservations":
                return (200, bridge.remoteReservations())

            case "/api/reservation" where method == "POST":
                guard let id = validID(body["id"] as? String) else { throw remoteError("剧集编号无效") }
                guard !OtherSources.isOther(id) else { throw remoteError("其他片源暂不支持预约") }
                let add = body["add"] as? Bool ?? false
                return (200, bridge.remoteReservation(id: id, add: add))

            case "/api/history/clear" where method == "POST":
                return (200, ["operation": bridge.remoteClearHistory()])

            case "/api/history/clear/status":
                let operation = Int(query["operation"] ?? "") ?? 0
                return (200, ["status": operation > 0 ? "success" : "failed"])

            default:
                return (404, ["error": "页面不存在"])
            }
        } catch {
            return (500, ["error": error.localizedDescription])
        }
    }

    private static func validID(_ raw: String?) -> String? {
        guard let raw, raw.count >= 5, raw.count <= 120 else { return nil }
        if raw.count <= 22, raw.allSatisfy({ $0.isASCII && $0.isNumber }) { return raw }
        if OtherSources.isOther(raw),
           raw.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == ":" || $0 == "_" || $0 == "-" || $0 == ".") }) {
            return raw
        }
        return nil
    }

    private static func remoteError(_ message: String) -> Error {
        NSError(domain: "RemoteContentAPI", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    @MainActor
    private static func normalizeComments(_ raw: [String: Any]) -> [String: Any] {
        let src = (raw["items"] as? [[String: Any]]) ?? []
        let items: [[String: Any]] = src.map { c in
            var d: [String: Any] = [
                "id": c["id"] ?? "", "name": c["user"] ?? "观众", "avatar": c["avatar"] ?? "",
                "text": c["text"] ?? "", "likes": c["likes"] ?? 0, "liked": c["liked"] ?? false,
                "replyCount": c["replyCount"] ?? 0, "score": c["score"] ?? "", "rating": c["rating"] ?? 0,
                "images": c["images"] ?? [], "isMine": c["isMine"] ?? false, "created": c["created"] ?? 0,
            ]
            if let sid = c["serviceId"] { d["serviceId"] = sid }
            return d
        }
        let cursor = raw["cursor"] ?? raw["offset"] ?? "0"
        let more = raw["has_more"] ?? raw["hasMore"] ?? false
        return ["items": items, "total": raw["total"] ?? items.count, "offset": cursor, "more": more]
    }

    @MainActor
    private static func detailJSON(_ d: Detail, reserved: Bool, bridge: RemoteControlDelegate) -> [String: Any] {
        let eps = d.episodes.map { ["index": $0.index - 1, "number": $0.index, "vid": $0.vid,
                                    "locked": $0.locked == true] }
        let actorList = Array((d.actors ?? []).prefix(3)).filter { !$0.isEmpty }
        let base: [String: Any] = ["id": d.id, "title": d.title, "intro": d.intro ?? "",
                      "cover": d.cover ?? "", "episodes": eps,
                      "multiSeason": d.multiSeason ?? false, "season": d.seasonIndex ?? 1,
                      "rating": d.rating ?? "", "heat": d.heat ?? "",
                      "category": d.tag ?? "", "free": true,
                      "reserved": reserved, "actors": actorList]
        return bridge.remoteLibraryOverlay(id: d.id, item: base)
    }

    @MainActor
    private static func seriesJSON(_ items: [Series], bridge: RemoteControlDelegate) -> [[String: Any]] {
        items.map { s in
            let base: [String: Any] = ["id": s.id, "title": s.title, "cover": s.cover ?? "",
                                       "count": s.episodes ?? 0, "heat": s.heat ?? s.playText]
            return bridge.remoteLibraryOverlay(id: s.id, item: base)
        }
    }
}
