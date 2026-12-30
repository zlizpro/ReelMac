import AppKit
import Foundation
import GuoDuoKit

// MARK: - RemoteControlDelegate

extension AppState: RemoteControlDelegate {
    public func remoteStatus() -> [String: Any] {
        let bridge = PlaybackRemoteBridge(engine: engine, catalog: catalog)
        bridge.preferredQuality = prefs.quality
        bridge.autoplayNext = prefs.autoplayNext
        bridge.speedLocked = prefs.speedLocked
        bridge.danmakuEnabled = prefs.danmakuEnabled
        var s = bridge.remoteStatus()
        // 遥控协议 episode 是 1 开始的集号（与 Android PlaybackControl 的 ep 对齐），不是 0 开始索引。
        if engine.state == .idle {
            s["episode"] = 0
        } else {
            s["episode"] = engine.meta.episodeNo > 0 ? engine.meta.episodeNo : engine.meta.episodeIndex + 1
        }
        let epIdx = engine.meta.episodeIndex
        if let d = playbackDetail, d.episodes.indices.contains(epIdx) {
            s["vid"] = d.episodes[epIdx].vid
        } else {
            s["vid"] = ""
        }
        s["rest"] = remoteResting()
        s["mergeEpisodes"] = prefs.mergeEpisodes
        s["singleLoop"] = prefs.singleLoop
        s["danmakuEnabled"] = danmakuSettings.enabled
        s["ambientLevel"] = prefs.ambientLevel
        s["clockMode"] = prefs.clockMode
        s["clockModeLabels"] = WatchCare.clockModeLabels
        s["videoFitMode"] = prefs.videoFitMode
        s["videoRotation"] = prefs.videoRotation
        let skipID = playbackDetail?.id ?? detail?.id ?? ""
        let skip = skipID.isEmpty ? nil : prefs.skipBySeries[skipID]
        s["skipIntro"] = skip?.introSeconds ?? 0
        s["skipOutro"] = skip?.outroSeconds ?? 0
        return s
    }

    public func remoteKey(_ key: String, phase: String) -> [String: Any] {
        if remoteResting() { return ["ok": false, "code": 423, "error": "休息时段"] }
        let playerActive = path.last?.isPlayer == true || isPlayerDetached
        switch key {
        case "up", "down", "left", "right":
            if playerActive && key == "left" { engine.skip(by: -10) }
            else if playerActive && key == "right" { engine.skip(by: 10) }
            else if playerActive && key == "up" { playEpisode(engine.meta.episodeIndex - 1, usePlaybackContext: true) }
            else if playerActive && key == "down" { playEpisode(engine.meta.episodeIndex + 1, usePlaybackContext: true) }
            else {
                NotificationCenter.default.post(name: .guoduoRemoteKey, object: nil,
                                                userInfo: ["key": key, "phase": phase])
            }
        case "ok":
            // 按住 OK 2 秒 2 倍速，松开恢复；短按由 RootView 处理选择
            if phase == "down" {
                okPressTask?.cancel()
                if rateBeforeBoost == nil { rateBeforeBoost = engine.rate }
                okPressTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard !Task.isCancelled else { return }
                    self.engine.setRate(2.0)
                }
            } else if phase == "up" || phase == "tap" {
                let wasHeld = phase == "up" && okPressTask != nil && !okPressTask!.isCancelled && engine.rate > 1.5
                okPressTask?.cancel()
                okPressTask = nil
                if wasHeld {
                    let restore = rateBeforeBoost ?? effectivePlaybackSpeed
                    rateBeforeBoost = nil
                    engine.setRate(restore)
                    syncMenuConfig()
                } else if playerActive {
                    rateBeforeBoost = nil
                    engine.togglePlayPause()
                } else {
                    rateBeforeBoost = nil
                    NotificationCenter.default.post(name: .guoduoRemoteKey, object: nil,
                                                   userInfo: ["key": "ok", "phase": "tap"])
                }
            }
        case "back":
            remoteBackAction()
        case "menu":
            if path.last?.isPlayer == true || isPlayerDetached {
                NotificationCenter.default.post(name: Notification.Name("com.guoduo.open.glass.panel"),
                                                object: nil, userInfo: ["panel": "more"])
            } else {
                goBack()
            }
        case "home":
            remoteHomeAction()
        case "playpause":
            remoteTogglePlay()
        default: break
        }
        return ["ok": true]
    }

    /// 手机遥控恢复播放/点播放时：若播放器路由已关闭但引擎仍保留媒体，先恢复播放器显示与主窗口，避免只出声不见画面。
    public func remoteTogglePlay() {
        let st = engine.state
        if st != .playing && st != .buffering && st != .loading {
            revealPlayerIfNeeded()
        }
        engine.togglePlayPause()
    }

    func revealPlayerIfNeeded() {
        let st = engine.state
        guard st != .idle, st != .failed else { return }
        if isPlayerDetached { return }
        if path.last?.isPlayer != true {
            let sid = playbackDetail?.id ?? detail?.id ?? engine.meta.seriesId
            if !sid.isEmpty { path = [.detail(sid), .player(sid)] }
        }
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            if let w = NSApp.windows.first(where: { $0.title.contains("幕客 · ReelMac") && !($0 is NSPanel) }) {
                NSApp.unhide(nil)
                if w.isMiniaturized { w.deminiaturize(nil) }
                w.makeKeyAndOrderFront(nil)
            }
        }
    }

    public func remoteControl(_ action: String, body: [String: Any]) -> [String: Any] {
        let bridge = PlaybackRemoteBridge(engine: engine, catalog: catalog)
        switch action {
        case "next":
            playEpisode(engine.meta.episodeIndex + 1, usePlaybackContext: true)
            revealPlayerIfNeeded()
        case "previous":
            playEpisode(engine.meta.episodeIndex - 1, usePlaybackContext: true)
            revealPlayerIfNeeded()
        case "quality":
            if let key = body["key"] as? String, let g = gears.first(where: { $0.definition == key }) {
                selectGear(g)
            }
        case "speedLock":
            if let on = body["enabled"] as? Bool { updatePrefs { $0.speedLocked = on } }
        case "autoplay":
            if let on = body["enabled"] as? Bool { updatePrefs { $0.autoplayNext = on } }
        case "merge":
            if let on = body["enabled"] as? Bool { setMergeEpisodes(on) }
        case "singleLoop", "single_loop":
            if let on = body["enabled"] as? Bool { updatePrefs { $0.singleLoop = on } }
        case "danmaku", "dm_on":
            if let on = body["enabled"] as? Bool { updatePrefs { $0.danmakuEnabled = on } }
        case "ambient":
            if let lv = body["level"] as? Int { updatePrefs { $0.ambientLevel = max(0, min(3, lv)) } }
        case "clock":
            if let mode = body["mode"] as? Int { updatePrefs { $0.clockMode = mode } }
        case "fit":
            if let mode = body["mode"] as? Int { updatePrefs { $0.videoFitMode = mode }; syncMenuConfig() }
        case "rotation":
            if let deg = body["degrees"] as? Int { updatePrefs { $0.videoRotation = deg }; syncMenuConfig() }
        case "skip":
            if let intro = body["intro"] as? Double, let outro = body["outro"] as? Double {
                updateSkipSettings(intro: intro, outro: outro)
            }
        case "back":
            remoteBackAction()
        case "retry":
            let idx = engine.meta.episodeIndex
            playEpisode(max(0, idx), startAtMs: Int64(engine.currentTime * 1000), usePlaybackContext: true)
            revealPlayerIfNeeded()
        case "toggle":
            remoteTogglePlay()
        case "play":
            revealPlayerIfNeeded()
            engine.play()
        case "pause":
            engine.pause()
        case "seek", "forward", "rewind", "speed", "boost":
            revealPlayerIfNeeded()
            _ = bridge.remoteControl(action, body: body)
        case "episodes", "comments", "menu":
            let panel = action == "episodes" ? "episodes" : (action == "comments" ? "comments" : "more")
            NotificationCenter.default.post(name: Notification.Name("com.guoduo.open.glass.panel"),
                                            object: nil, userInfo: ["panel": panel])
        case "home":
            remoteHomeAction()
        default:
            _ = bridge.remoteControl(action, body: body)
        }
        return ["ok": true, "status": remoteStatus()]
    }

    /// 手机遥控返回：无论内嵌还是独立播放，都要停播并清掉独立播放状态，避免留下僵死小窗。
    public func remoteBackAction() {
        if glassMenuOpen {
            glassMenuOpen = false
            NotificationCenter.default.post(name: Notification.Name("com.guoduo.close.glass.panel"), object: nil)
            return
        }
        if isPlayerDetached {
            engine.pause()
            isPlayerDetached = false
            autoDetachedCompact = false
            goBack()
            return
        }
        if path.last?.isPlayer == true { engine.pause() }
        goBack()
    }

    /// 手机遥控 Home：停播、清掉独立窗状态并回首页。
    public func remoteHomeAction() {
        engine.pause()
        if isPlayerDetached {
            isPlayerDetached = false
            autoDetachedCompact = false
        }
        selectTab(.home, autoDetachPlayer: false)
    }

    public func remoteDialogState() -> [String: Any]? {
        if !prefs.usageConsent {
            return [
                "id": "usage-consent",
                "kind": "confirm",
                "title": "使用须知",
                "message": "继续使用幕客前，请阅读并同意使用须知与隐私说明。",
                "actions": [
                    ["id": "accept", "title": "同意并继续", "primary": true],
                ],
            ]
        }
        if isResting {
            var msg = "已暂停播放，休息结束后可继续使用。"
            if let left = restSecondsLeft, left > 0 {
                msg = "距离休息结束还有 \(left / 60) 分 \(left % 60) 秒，已暂停播放。"
            }
            return [
                "id": "rest",
                "kind": "rest",
                "title": "休息时段",
                "message": msg,
                "actions": [],
            ]
        }
        if let st = coreRestartPrompt {
            let ver = st.readyVersion ?? st.stagedVersion ?? ""
            return [
                "id": "core-update-\(ver)",
                "kind": "update",
                "title": "Core 热更已就绪",
                "message": "幕客内核 \(ver) 已下载完成，重启幕客后生效。",
                "actions": [
                    ["id": "restart", "title": "立即重启", "primary": true],
                    ["id": "later", "title": "稍后", "primary": false],
                ],
            ]
        }
        return nil
    }

    public func remoteDialogAction(dialogId: String, action: String) -> [String: Any] {
        if dialogId == "usage-consent" {
            guard action == "accept" else { return ["ok": false, "error": "未知操作"] }
            updatePrefs { $0.usageConsent = true }
            Task { await start() }
            return ["ok": true]
        }
        if dialogId == "rest" {
            return ["ok": true, "info": "休息时段内仅支持查看，结束或调整设置后恢复"]
        }
        if dialogId.hasPrefix("core-update") {
            if action == "restart" {
                restartForCoreUpdate()
                return ["ok": true]
            }
            if action == "later" {
                snoozeCoreUpdate()
                return ["ok": true]
            }
            return ["ok": false, "error": "未知操作"]
        }
        return ["ok": false, "error": "弹窗已失效"]
    }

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
                do {
                    try c.downloadAction(id: id, action: action, removeFile: action == "delete" || action == "cancel")
                    let items = (try? c.downloadList()) ?? []
                    await MainActor.run {
                        self?.downloads.applyTasks(items, notify: true)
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
                        self?.downloads.applyTasks(list, notify: true)
                        if count > 0 { self?.showNotice("已加入下载队列：\(count) 集") }
                        cont.resume(returning: ["ok": true, "count": count, "items": self?.remoteDownloads() ?? []])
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
                do {
                    let res = try c.downloadMerge(seriesId: seriesId, outputName: outputName)
                    let list = (try? c.downloadList()) ?? []
                    let path = (res["outputPath"] as? String) ?? ""
                    await MainActor.run {
                        self?.downloads.applyTasks(list, notify: true)
                        self?.showNotice(path.isEmpty ? "整剧合并完成" : "已合并：\(path)")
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
                do {
                    _ = try c.phoneLogin(phone: p, code: cd, sessionId: sessionId)
                    await MainActor.run {
                        self?.loginAddAccount = false
                        self?.loadAccount()
                        self?.refreshAccounts()
                        self?.showNotice("登录成功")
                        cont.resume(returning: ["ok": true, "message": "登录成功"])
                    }
                } catch {
                    let msg = error.localizedDescription
                    if msg.contains("MFA") || msg.contains("二次验证") {
                        do {
                            _ = try c.phoneVerifyMFA(sessionId: sessionId)
                            await MainActor.run {
                                self?.loginAddAccount = false
                                self?.loadAccount()
                                self?.refreshAccounts()
                                self?.showNotice("登录成功")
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
                do {
                    let res = try c.raw("comments.send", params: [
                        "id": id, "vid": vid, "text": trimmed, "images": images,
                    ])
                    let refreshed = try? c.comments(id: id, vid: vid)
                    await MainActor.run {
                        if let refreshed { self?.comments = refreshed.items }
                        self?.showNotice("评论已发送")
                        self?.syncMenuConfig()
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
        return await withCheckedContinuation { cont in
            Task.detached { [weak self] in
                do {
                    _ = try c.danmakuSend(id: id, vid: vid, text: trimmed, offsetMs: max(0, offsetMs))
                    await MainActor.run {
                        self?.showNotice("弹幕已发送")
                        cont.resume(returning: ["ok": true])
                    }
                } catch {
                    await MainActor.run { cont.resume(returning: ["ok": false, "error": error.localizedDescription]) }
                }
            }
        }
    }

    public func remoteInput(text: String, submit: Bool) -> Bool {
        search.setQuery(text)
        // 手机通过「扫码输入」(#search) 打字时，电视自动切到搜索页并保持同步；
        // 若当前正在播放，会转入独立播放器继续播放，不打断视频。
        if activeTab != .search || !path.isEmpty {
            selectTab(.search)
        }
        if submit {
            runSearch(text)
        } else {
            updateSearchSuggestions(for: text)
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                search.clearResults()
            }
        }
        return true
    }

    public func remotePlay(id: String, index: Int, resume: Bool, cover: String) throws {
        var targetIndex = max(0, index)
        var startAtMs: Int64 = 0
        if resume, let saved = store.resumePosition(id) {
            // Store 里 episodeIndex 存的是 1 开始的集号；remotePlay 的 index 是 0 开始的数组下标。
            targetIndex = max(0, saved.episodeIndex - 1)
            startAtMs = Int64(saved.positionMs)
        }
        let start = startAtMs
        Task {
            await openSeries(id: id, resumeAtMs: startAtMs)
            playEpisode(targetIndex, startAtMs: start)
            revealPlayerIfNeeded()
        }
    }

    public func remoteFavorite(id: String, enabled: Bool, cover: String, title: String) throws {
        if let d = detail, d.id == id {
            toggleFavorite(id, enabled: enabled)
            return
        }
        var entry = favorites.first(where: { $0.seriesId == id })
            ?? historyItems.first(where: { $0.seriesId == id })
            ?? LocalStore.shared.history().first(where: { $0.seriesId == id })
            ?? LibraryEntry(seriesId: id)
        if entry.title.isEmpty, !title.isEmpty { entry.title = title }
        if entry.cover.isEmpty, !cover.isEmpty { entry.cover = cover }
        LocalStore.shared.setFavorite(id, enabled: enabled, entry: entry)
        favorites = LocalStore.shared.favorites()
        pushFavoriteToCloud(id, add: enabled)
        showNotice(enabled ? "已加入追剧" : "已取消追剧")
        syncMenuConfig()
    }

    public func remoteQualities() -> [[String: Any]] {
        gears.map { ["key": $0.definition ?? "", "label": $0.label, "width": $0.shortSide] }
    }

    public func remoteQualityKey() -> String { prefs.quality }
    public func remoteSpeedLocked() -> Bool { prefs.speedLocked }

    public func remoteSettingsAll() -> [String: Any] {
        let qual = ["1080p", "720p", "540p", "480p", "360p"]
        let qIdx = qual.firstIndex(of: prefs.quality) ?? 1
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.3.1"
        func item(_ key: String, _ type: String, _ title: String, extra: [String: Any] = [:]) -> [String: Any] {
            var d: [String: Any] = ["key": key, "type": type, "title": title]
            for (k, v) in extra { d[k] = v }
            return d
        }
        func group(_ title: String, _ items: [[String: Any]]) -> [String: Any] {
            ["title": title, "foot": "", "items": items]
        }
        let groups: [[String: Any]] = [
            group("播放", [
                item("quality", "choice", "画质", extra: ["options": qual, "value": qIdx, "hint": ""]),
                item("autoplay", "toggle", "自动连播下一集", extra: ["value": prefs.autoplayNext, "hint": ""]),
                item("single_loop", "toggle", "单集循环", extra: ["value": prefs.singleLoop, "hint": ""]),
                item("speedlock", "toggle", "倍速锁定", extra: ["value": prefs.speedLocked, "hint": ""]),
                item("home_preview", "toggle", "首页自动预览", extra: ["value": prefs.homePreview, "hint": ""]),
            ]),
            group("弹幕", [
                item("dm_on", "toggle", "弹幕", extra: ["value": prefs.danmakuEnabled, "hint": ""]),
            ]),
            group("关怀与休息", [
                item("care_remind", "toggle", "久看提醒", extra: ["value": prefs.careRemindOn, "hint": ""]),
                item("clock_mode", "choice", "时钟显示",
                     extra: ["options": WatchCare.clockModeLabels, "value": prefs.clockMode, "hint": ""]),
                item("rest_on", "toggle", "休息时段", extra: ["value": prefs.restOn, "hint": ""]),
                item("rest_range", "range", "休息时间",
                     extra: ["start": prefs.restStart, "end": prefs.restEnd, "hint": ""]),
                item("rest_warn", "choice", "结束前提醒",
                     extra: ["options": ["关闭", "30 秒", "1 分钟", "2 分钟", "5 分钟"],
                             "value": [0, 30, 60, 120, 300].firstIndex(of: prefs.restWarnSeconds) ?? 2,
                             "hint": ""]),
            ]),
            group("账号", [
                item("account_menu", "menu", "账号管理",
                     extra: ["text": isLoggedIn ? (meInfo?.profile?.name ?? "已登录") : "未登录",
                             "facts": [["账号数", "\(accounts.count)"]],
                             "actions": accountActionsForRemote()]),
            ]),
            group("这台电视", [
                item("tv_name", "input", "设备名称",
                     extra: ["text": auth.tvName, "placeholder": "输入电视名称"]),
                item("remote_password", "input", "遥控密码",
                     extra: ["text": auth.hasPassword ? "已设置" : "未设置",
                             "placeholder": auth.hasPassword ? "输入新密码（留空清除）" : "设置遥控密码（留空清除）"]),
                item("remote_url", "info", "遥控地址", extra: ["text": remoteAddressText]),
                item("pair_qr", "action", "显示手机遥控二维码", extra: ["confirm": "将在电视上打开遥控二维码。"]),
            ]),
            group("外观", [
                item("theme", "choice", "主题",
                     extra: ["options": ThemeMode.allCases.map { $0.label },
                             "value": themeMode.rawValue, "hint": ""]),
                item("ambient_level", "choice", "环境光",
                     extra: ["options": ["关", "弱", "中", "强"],
                             "value": prefs.ambientLevel, "hint": ""]),
            ]),
            group("下载", [
                item("downloads", "menu", "下载任务", extra: ["text": "查看与管理", "hint": "手机远程控制电视下载"]),
            ]),
            group("数据", [
                item("history_clear", "action", "清空观看历史",
                     extra: ["confirm": "将清空电视上的观看历史。"]),
                item("cache_clear", "action", "清理缓存",
                     extra: ["confirm": "将清理封面与页面缓存。"]),
            ]),
            group("关于", [
                item("about", "menu", "关于幕客",
                     extra: ["text": version, "hint": "", "actions": [], "facts": []]),
            ]),
        ]
        return ["groups": groups]
    }

    public func remoteSettingsSet(key: String, value: Any) -> [String: Any] {
        let qual = ["1080p", "720p", "540p", "480p", "360p"]
        switch key {
        case "remoteOn":
            if let v = value as? Bool { auth.remoteOn = v }
        case "remote_password":
            if let v = value as? String {
                if v.isEmpty { auth.clearPassword() } else { try? auth.setPassword(v) }
            }
        case "tvName", "tv_name":
            if let v = value as? String { auth.tvName = v; remote.refreshServiceName() }
        case "quality":
            if let idx = value as? Int, qual.indices.contains(idx) {
                updatePrefs { $0.quality = qual[idx] }
            } else if let v = value as? String, qual.contains(v) {
                updatePrefs { $0.quality = v }
            }
        case "autoplay", "autoplay_next":
            if let v = value as? Bool { updatePrefs { $0.autoplayNext = v } }
        case "single_loop":
            if let v = value as? Bool { updatePrefs { $0.singleLoop = v } }
        case "speedlock", "speedLock":
            if let v = value as? Bool { updatePrefs { $0.speedLocked = v } }
        case "dm_on", "danmaku":
            if let v = value as? Bool { updatePrefs { $0.danmakuEnabled = v } }
        case "theme", "themeMode":
            if let v = value as? Int, let mode = ThemeMode(rawValue: v) {
                themeMode = mode
                updatePrefs { $0.themeMode = mode.rawValue }
            }
        case "home_preview":
            if let v = value as? Bool { updatePrefs { $0.homePreview = v }; if !v { preview.cancel() } }
        case "care_remind":
            if let v = value as? Bool { updatePrefs { $0.careRemindOn = v } }
        case "clock_mode", "clockMode":
            if let v = value as? Int { updatePrefs { $0.clockMode = v } }
        case "ambient_level", "ambientLevel":
            if let v = value as? Int { updatePrefs { $0.ambientLevel = v } }
        case "rest_on", "restOn":
            if let v = value as? Bool { updatePrefs { $0.restOn = v } }
        case "restStart", "rest_start":
            if let v = value as? Int { updatePrefs { $0.restStart = ((v % 1440) + 1440) % 1440 } }
        case "restEnd", "rest_end":
            if let v = value as? Int { updatePrefs { $0.restEnd = ((v % 1440) + 1440) % 1440 } }
        case "rest_warn_s":
            if let v = value as? Int { updatePrefs { $0.restWarnSeconds = v } }
        case "rest_warn":
            if let v = value as? Int {
                let opts = [0, 30, 60, 120, 300]
                let idx = max(0, min(v, opts.count - 1))
                updatePrefs { $0.restWarnSeconds = opts[idx] }
            }
        case "rest_range":
            if let s = value as? String {
                let parts = s.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                if parts.count == 2 {
                    let start = ((parts[0] % 1440) + 1440) % 1440
                    let end = ((parts[1] % 1440) + 1440) % 1440
                    updatePrefs { $0.restStart = start; $0.restEnd = end }
                }
            }
        case "cache_clear":
            if let v = value as? Bool, v {
                PageCache.cleanup()
                showNotice("缓存已清理")
            }
        case "pair_qr":
            if let v = value as? Bool, v { RemoteQRWindowController.shared.show(state: self) }
        case "history_clear":
            _ = remoteClearHistory()
        default:
            break
        }
        return remoteSettingsAll()
    }

    public func remoteResting() -> Bool { isResting }

    private func accountActionsForRemote() -> [[String: Any]] {
        let activeId = meInfo?.accountId ?? ""
        var acts: [[String: Any]] = accounts.map { acc in
            [
                "key": "switch_account",
                "id": acc.id,
                "title": (acc.name ?? "红果用户") + (acc.id == activeId ? "（当前）" : ""),
            ]
        }
        if isLoggedIn {
            acts.append(["key": "login_account", "title": "登录 / 添加红果账号"])
            acts.append(["key": "logout", "title": "退出当前账号",
                         "confirm": "退出后手机和电视都会回到未登录状态，确定？"])
        } else {
            acts.append(["key": "login_account", "title": "登录红果账号"])
        }
        return acts
    }

    public func remoteRestUntilText() -> String? {
        guard let date = care.restEndsAt(prefs: prefs) else { return nil }
        return WatchCare.label(minute: Calendar.current.component(.hour, from: date) * 60 +
                               Calendar.current.component(.minute, from: date))
    }

    public func remoteVolumeState() -> [String: Any] {
        PlaybackRemoteBridge().remoteVolumeState()
    }

    public func remoteAdjustVolume(_ key: String) -> [String: Any] {
        PlaybackRemoteBridge().remoteAdjustVolume(key)
    }

    // MARK: - 手机遥控内容扩展

    public func remoteLibrary(kind: String, offset: Int) -> [String: Any] {
        let all = kind == "favorites" ? store.favorites() : store.history()
        let start = min(all.count, max(0, offset))
        let end = min(all.count, start + 30)
        let items: [[String: Any]] = all[start..<end].map { e in
            let base: [String: Any] = ["id": e.seriesId, "title": e.title,
                                       "cover": e.cover, "count": e.episodeCount]
            return remoteLibraryOverlay(id: e.seriesId, item: base)
        }
        return ["items": items, "offset": end, "more": end < all.count, "total": all.count]
    }

    public func remoteLibraryOverlay(id: String, item: [String: Any]) -> [String: Any] {
        var out = item
        let saved = store.watched(id)
        let fav = store.isFavorite(id)
        let active = engine.state != .idle && engine.meta.seriesId == id
        var episodeNo = saved?.episodeIndex ?? 0
        var episodeIndex = max(0, episodeNo - 1)
        var position = saved?.positionMs ?? 0
        var duration = saved?.durationMs ?? 0
        if active {
            episodeIndex = max(0, engine.meta.episodeIndex)
            episodeNo = engine.meta.episodeNo > 0 ? engine.meta.episodeNo : episodeIndex + 1
            position = Int(engine.currentTime * 1000)
            duration = Int(engine.duration * 1000)
        }
        out["watched"] = saved != nil || active
        out["lastEpisode"] = episodeNo
        out["lastIndex"] = episodeIndex
        out["position"] = position
        out["duration"] = duration
        out["favorite"] = fav
        return out
    }

    public func remoteProfile() -> [String: Any] {
        let entries = store.history()
        let watched = entries.reduce(Int64(0)) { $0 + $1.watchedMs }
        let p = meInfo?.profile
        let name: String = {
            if let n = p?.name, !n.isEmpty { return n }
            if let n = activeAccount?.name, !n.isEmpty { return n }
            if let id = meInfo?.accountId, !id.isEmpty, id != "default" { return id }
            return "幕客用户"
        }()
        let avatar = p?.avatar ?? activeAccount?.avatar ?? ""
        let signature = p?.signature ?? ""
        let vip = p?.vip ?? false
        let watchHours = ((p?.watchMs ?? 0) > 0 ? (p?.watchMs ?? 0) : watched) / 3_600_000
        let activeDays = p?.activeDays ?? 0
        return ["loggedIn": isLoggedIn, "name": name, "avatar": avatar, "signature": signature,
                "vip": vip, "watchHours": watchHours, "activeDays": activeDays,
                "uid": p?.uid ?? activeAccount?.uid ?? "",
                "daysLeft": meInfo?.daysLeft ?? activeAccount?.daysLeft ?? 0,
                "history": entries.count, "favorites": store.favorites().count]
    }

    public func remoteReservations() -> [String: Any] {
        let online = onlineReservations
        let upcoming = upcomingReservations
        let rows = (online + upcoming).map { r -> [String: Any] in
            let base: [String: Any] = ["id": r.seriesId, "title": r.title ?? "",
                                       "cover": r.cover ?? "", "count": r.episodeCount ?? 0,
                                       "online": r.online ?? false,
                                       "time": r.time ?? 0,
                                       "publishText": r.publishText ?? ""]
            return remoteLibraryOverlay(id: r.seriesId, item: base)
        }
        return ["items": rows, "total": rows.count,
                "onlineTotal": online.count,
                "offlineTotal": upcoming.count]
    }

    public func remoteClearHistory() -> Int {
        let ids = store.history().map { $0.seriesId }
        for id in ids {
            store.deleteHistory(id)
            if isLoggedIn && !OtherSources.isOther(id) {
                let c = catalog
                Task.detached { try? c.historyDelete(seriesId: id) }
            }
        }
        historyItems = store.history()
        showNotice("观看历史已清空")
        return 1
    }
}

extension Notification.Name {
    public static let guoduoRemoteKey = Notification.Name("com.guoduomac.remote.key")
}

public extension AppRoute {
    var isPlayer: Bool {
        if case .player = self { return true }
        return false
    }
}
