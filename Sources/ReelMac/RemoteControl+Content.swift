import AppKit
import Foundation
import GuoDuoKit

extension AppState {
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
                guard let self else { return }
                do {
                    try c.downloadAction(id: id, action: action, removeFile: action == "delete" || action == "cancel")
                    let items = (try? c.downloadList()) ?? []
                    await MainActor.run {
                        self.downloads.applyTasks(items, notify: true)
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
                guard let self else { return }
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
                        self.downloads.applyTasks(list, notify: true)
                        if count > 0 { self.showNotice("已加入下载队列：\(count) 集") }
                        cont.resume(returning: ["ok": true, "count": count, "items": self.remoteDownloads()])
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
                guard let self else { return }
                do {
                    let res = try c.downloadMerge(seriesId: seriesId, outputName: outputName)
                    let list = (try? c.downloadList()) ?? []
                    let path = (res["outputPath"] as? String) ?? ""
                    await MainActor.run {
                        self.downloads.applyTasks(list, notify: true)
                        self.showNotice(path.isEmpty ? "整剧合并完成" : "已合并：\(path)")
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
                guard let self else { return }
                do {
                    _ = try c.phoneLogin(phone: p, code: cd, sessionId: sessionId)
                    await MainActor.run {
                        self.loginAddAccount = false
                        self.loadAccount()
                        self.refreshAccounts()
                        self.showNotice("登录成功")
                        cont.resume(returning: ["ok": true, "message": "登录成功"])
                    }
                } catch {
                    let msg = error.localizedDescription
                    if msg.contains("MFA") || msg.contains("二次验证") {
                        do {
                            _ = try c.phoneVerifyMFA(sessionId: sessionId)
                            await MainActor.run {
                                self.loginAddAccount = false
                                self.loadAccount()
                                self.refreshAccounts()
                                self.showNotice("登录成功")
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
                guard let self else { return }
                do {
                    let res = try c.raw("comments.send", params: [
                        "id": id, "vid": vid, "text": trimmed, "images": images,
                    ])
                    let refreshed = try? c.comments(id: id, vid: vid)
                    await MainActor.run {
                        if let refreshed { self.applyCommentPage(refreshed, seriesID: id, vid: vid, append: false) }
                        self.showNotice("评论已发送")
                        self.syncMenuConfig()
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
        let offset = max(0, offsetMs)
        let duration = (playbackDetail ?? detail)?.episodes.first(where: { $0.vid == vid })?.duration ?? 0
        var local = DanmakuItem(id: "local-\(UUID().uuidString)", text: trimmed, offsetMs: offset,
                                color: nil, mode: nil, likes: 0, plusOnes: 0,
                                createdAt: Int64(Date().timeIntervalSince1970), isMine: true, liked: false)
        return await withCheckedContinuation { cont in
            Task.detached { [weak self] in
                guard let self else { cont.resume(returning: ["ok": false, "error": "应用已关闭"]); return }
                do {
                    _ = try c.danmakuSend(id: id, vid: vid, text: trimmed, offsetMs: offset)
                    let refreshed = try? c.danmaku(id: id, vid: vid, durationSec: duration)
                    await MainActor.run {
                        let d = self.playbackDetail ?? self.detail
                        let active = (d?.id == id)
                            && (d?.episodes.firstIndex(where: { $0.vid == vid }) == self.engine.meta.episodeIndex)
                        if active {
                            // 手机端用 extrapolated position 发送；若网络/暂停导致偏差过大，按电脑当前进度重新落点，保证能立即看到
                            let nowMs = Int64(max(0, self.engine.currentTime) * 1000)
                            if abs(local.offsetMs - nowMs) > 3000 { local.offsetMs = nowMs }
                            var items = refreshed?.items ?? self.danmaku
                            let already = items.contains { ($0.isMine == true) && $0.text == trimmed && abs($0.offsetMs - local.offsetMs) < 1500 }
                            if !already { items.append(local) }
                            self.danmaku = items
                        }
                        self.showNotice("弹幕已发送")
                        self.syncMenuConfig()
                        cont.resume(returning: ["ok": true])
                    }
                } catch {
                    await MainActor.run { cont.resume(returning: ["ok": false, "error": error.localizedDescription]) }
                }
            }
        }
    }
}
