import AppKit
import Foundation
import GuoDuoKit

extension AppState {
    public func updatePrefs(_ mutate: (inout AppPreferences) -> Void) {
        let old = prefs
        store.updatePrefs(mutate)
        prefs = store.prefs
        if prefs.sleepTimerMinutes == 0 { sleepAccumMs = 0 }
        if let mode = ThemeMode(rawValue: prefs.themeMode) { themeMode = mode }
        coreUpdate.cancelAutoRestartIfDisabled()
        // 遥控 / 恢复默认等只改 prefs 的路径，也要同步到播放器实际读取的弹幕设置副本
        let syncedDanmaku = DanmakuSettings(
            enabled: prefs.danmakuEnabled,
            speedIndex: prefs.danmakuSpeedIndex,
            sizeIndex: prefs.danmakuSizeIndex,
            alphaIndex: prefs.danmakuAlphaIndex,
            lineIndex: prefs.danmakuLineIndex,
            placeIndex: prefs.danmakuPositionIndex,
            maxOnScreen: danmakuSettings.maxOnScreen
        )
        if syncedDanmaku != danmakuSettings { danmakuSettings = syncedDanmaku }
        // 单集循环 / 无缝连播 / 自动连播互相影响：已经预加载的下一集要清掉，避免盖过单集循环
        if old.singleLoop != prefs.singleLoop || old.gaplessPlayback != prefs.gaplessPlayback || old.autoplayNext != prefs.autoplayNext {
            if prefs.singleLoop || !prefs.gaplessPlayback || !prefs.autoplayNext {
                engine.clearQueuedNext()
            } else if engine.state == .playing || engine.state == .paused || engine.state == .buffering {
                preloadNextEpisodeIfNeeded(currentIndex: engine.meta.episodeIndex)
            }
        }
        // 换集保持倍速 / 取消保持倍速：立即影响当前播放速度
        if old.speedLocked != prefs.speedLocked {
            let target: Float = prefs.speedLocked ? prefs.playbackSpeed : 1.0
            if abs(engine.rate - target) > 0.001 { engine.setRate(target) }
        }
        // 默认清晰度：正在播放时立即切到对应档位（当前档位相同则跳过）
        if old.quality != prefs.quality,
           [PlaybackEngine.State.playing, .paused, .buffering, .loading].contains(engine.state),
           let targetGear = gears.first(where: { $0.definition.lowercased() == prefs.quality.lowercased() }),
           (engine.currentGear?.definition ?? "").lowercased() != targetGear.definition.lowercased() {
            engine.switchGear(to: targetGear)
            preloadNextEpisodeIfNeeded(currentIndex: engine.meta.episodeIndex)
        }
        if old.homePreview && !prefs.homePreview { preview.cancel() }
        syncRestingState()
        syncCastReceiverWithPrefs(old: old)
        syncMenuConfig()
    }

    /// 休息时段是计算属性驱动的状态：必须发布 isResting，否则休息结束后 SwiftUI
    /// 不会重算 RootView，安静屏会永远停在 00:00 遮住整个窗口（看起来像卡死）。
     func syncRestingState(now: Date = Date()) {
        let resting = care.isResting(prefs: prefs, now: now)
        if isResting != resting { isResting = resting }
        if resting {
            if engine.state == .playing { engine.pause() }
            lastCareTick = now
            if restSecondsLeft != 0 { restSecondsLeft = 0 }
        }
    }

    public func updateDanmakuSettings(_ s: DanmakuSettings) {
        danmakuSettings = s
        updatePrefs { p in
            p.danmakuEnabled = s.enabled
            p.danmakuSpeedIndex = s.speedIndex
            p.danmakuSizeIndex = s.sizeIndex
            p.danmakuAlphaIndex = s.alphaIndex
            p.danmakuLineIndex = s.lineIndex
            p.danmakuPositionIndex = s.placeIndex
        }
    }

    public func openSourceBrowse(_ source: String) {
        activeTab = .search
        path.removeAll()
        search.openSourceBrowse(source)
    }
    public func clearSourceBrowse() { search.clearSourceBrowse() }
    public func updateSearchSuggestions(for q: String) { search.updateSuggestions(for: q) }
    public func clearRecentSearches() { search.clearRecentSearches() }
    public func loadHotKeywordsIfNeeded() async { await search.loadHotKeywordsIfNeeded() }
    public func runSearch(_ q: String) { search.runSearch(q) }
    public func loadMoreSearch() { search.loadMore() }

    func applyCommentPage(_ res: CommentResponse, seriesID: String, vid: String, append: Bool) {
        if append {
            let existing = Set(comments.map(\.id))
            comments.append(contentsOf: res.items.filter { !existing.contains($0.id) })
        } else {
            comments = res.items
        }
        commentsCursor = res.cursor
        commentsHasMore = res.hasMore ?? false
        commentsTotal = res.total
        commentsContextSeriesID = seriesID
        commentsContextVid = vid
        commentsLoadingMore = false
        syncMenuConfig()
    }

    func clearCommentsState() {
        comments = []
        commentsCursor = nil
        commentsHasMore = false
        commentsTotal = nil
        commentsLoadingMore = false
        commentsContextSeriesID = ""
        commentsContextVid = ""
    }

    public func reloadComments() {
        guard !commentsContextSeriesID.isEmpty, !commentsContextVid.isEmpty,
              !OtherSources.isOther(commentsContextSeriesID) else { return }
        let c = catalog
        let sid = commentsContextSeriesID
        let vid = commentsContextVid
        Task.detached { [weak self] in
            let res = try? c.comments(id: sid, vid: vid)
            await MainActor.run {
                guard let self else { return }
                guard self.commentsContextSeriesID == sid, self.commentsContextVid == vid else { return }
                if let res { self.applyCommentPage(res, seriesID: sid, vid: vid, append: false) }
            }
        }
    }

    public func toggleCommentLike(commentId: String, currentlyLiked: Bool) {
        guard isLoggedIn else { showNotice("请先登录后点赞", seconds: 2.2); return }
        guard !OtherSources.isOther(commentsContextSeriesID) else { return }
        let target = !currentlyLiked
        let c = catalog
        Task.detached { [weak self] in
            do {
                _ = try c.raw("comments.like", params: ["commentId": commentId, "liked": target])
                await MainActor.run { self?.reloadComments() }
            } catch {
                await MainActor.run { self?.showNotice("点赞失败：\(error.localizedDescription)", seconds: 2.4) }
            }
        }
    }

    public func replyToComment(commentId: String, text raw: String) {
        guard isLoggedIn else { showNotice("请先登录后回复", seconds: 2.2); return }
        guard !OtherSources.isOther(commentsContextSeriesID),
              !commentsContextSeriesID.isEmpty, !commentsContextVid.isEmpty else {
            showNotice("当前分集暂不支持回复", seconds: 2.2); return
        }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { showNotice("回复内容不能为空", seconds: 2); return }
        guard text.count <= 500 else { showNotice("回复最多 500 字", seconds: 2); return }
        let c = catalog
        let sid = commentsContextSeriesID
        let vid = commentsContextVid
        Task.detached { [weak self] in
            do {
                _ = try c.raw("comments.reply", params: [
                    "seriesId": sid, "vid": vid, "commentId": commentId, "text": text, "images": [],
                ])
                await MainActor.run {
                    self?.showNotice("回复已发送", seconds: 2.2)
                    self?.reloadComments()
                }
            } catch {
                await MainActor.run { self?.showNotice("回复失败：\(error.localizedDescription)", seconds: 2.4) }
            }
        }
    }

    public func loadMoreComments() {
        guard !commentsLoadingMore, commentsHasMore,
              let cursor = commentsCursor, !cursor.isEmpty,
              !commentsContextSeriesID.isEmpty, !commentsContextVid.isEmpty,
              !OtherSources.isOther(commentsContextSeriesID) else { return }
        commentsLoadingMore = true
        let c = catalog
        let sid = commentsContextSeriesID
        let vid = commentsContextVid
        Task.detached { [weak self] in
            let res = try? c.comments(id: sid, vid: vid, cursor: cursor)
            await MainActor.run {
                guard let self else { return }
                guard self.commentsContextSeriesID == sid, self.commentsContextVid == vid else {
                    self.commentsLoadingMore = false
                    return
                }
                if let res {
                    self.applyCommentPage(res, seriesID: sid, vid: vid, append: true)
                } else {
                    self.commentsLoadingMore = false
                    self.showNotice("加载更多评论失败", seconds: 2.2)
                }
            }
        }
    }

    /// 当前真正的播放上下文：独立播放窗口优先 playbackDetail，不用主窗口可能已经切走的 detail。
    func currentEngagementContext() -> (seriesID: String, vid: String, episodeIndex: Int, episodeNo: Int, duration: Int)? {
        guard let d = playbackDetail ?? detail else { return nil }
        guard !d.episodes.isEmpty, !OtherSources.isOther(d.id) else { return nil }
        let idx = max(0, min(engine.meta.episodeIndex, d.episodes.count - 1))
        let ep = d.episodes[idx]
        guard !ep.vid.isEmpty else { return nil }
        let epNo = ep.index > 0 ? ep.index : (engine.meta.episodeNo > 0 ? engine.meta.episodeNo : idx + 1)
        return (d.id, ep.vid, idx, epNo, ep.duration ?? 0)
    }

    public func sendComment(_ raw: String) {
        guard isLoggedIn else { showNotice("请先登录后发表评论"); return }
        guard let ctx = currentEngagementContext() else {
            showNotice(OtherSources.isOther((playbackDetail ?? detail)?.id ?? "") ? "当前片源暂不支持评论" : "当前剧集信息不完整")
            return
        }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { showNotice("评论内容不能为空"); return }
        guard text.count <= 500 else { showNotice("评论最多 500 字"); return }
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            do {
                _ = try c.commentSend(id: ctx.seriesID, vid: ctx.vid, text: text)
                let res = try c.comments(id: ctx.seriesID, vid: ctx.vid)
                await MainActor.run {
                    if (self.playbackDetail?.id ?? self.detail?.id) == ctx.seriesID {
                        self.applyCommentPage(res, seriesID: ctx.seriesID, vid: ctx.vid, append: false)
                    }
                    self.showNotice("评论已发送")
                    self.syncMenuConfig()
                }
            } catch {
                await MainActor.run { self.showNotice("发送失败：\(error.localizedDescription)") }
            }
        }
    }

    public func sendDanmaku(_ raw: String) {
        guard isLoggedIn else { showNotice("请先登录后发送弹幕"); return }
        guard let ctx = currentEngagementContext() else {
            showNotice(OtherSources.isOther((playbackDetail ?? detail)?.id ?? "") ? "当前片源暂不支持弹幕" : "当前剧集信息不完整")
            return
        }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { showNotice("弹幕内容不能为空"); return }
        guard text.count <= 100 else { showNotice("弹幕最多 100 字"); return }
        let offsetMs = Int64(max(0, engine.currentTime) * 1000)
        let local = DanmakuItem(id: "local-\(UUID().uuidString)", text: text, offsetMs: offsetMs,
                                color: nil, mode: nil, likes: 0, plusOnes: 0,
                                createdAt: Int64(Date().timeIntervalSince1970), isMine: true, liked: false)
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            do {
                _ = try c.danmakuSend(id: ctx.seriesID, vid: ctx.vid, text: text, offsetMs: offsetMs)
                let refreshed = try? c.danmaku(id: ctx.seriesID, vid: ctx.vid, durationSec: ctx.duration)
                await MainActor.run {
                    guard self.engine.meta.episodeIndex == ctx.episodeIndex,
                          (self.playbackDetail?.id ?? self.detail?.id) == ctx.seriesID else {
                        self.showNotice("弹幕已发送")
                        return
                    }
                    var items = refreshed?.items ?? self.danmaku
                    let already = items.contains { ($0.isMine == true) && $0.text == text && abs($0.offsetMs - offsetMs) < 1500 }
                    if !already { items.append(local) }
                    self.danmaku = items
                    self.showNotice("弹幕已发送")
                    self.syncMenuConfig()
                }
            } catch {
                await MainActor.run { self.showNotice("发送失败：\(error.localizedDescription)") }
            }
        }
    }

    /// 焦点停稳 1.2 秒后静音预览该片首集 540p；未登录也能看，失败静默回落封面。
    public func schedulePreview(for series: Series) {
        guard prefs.homePreview, !isResting else { preview.cancel(); return }
        let c = catalog
        let m = media
        let resume = Int64(store.resumePosition(series.id)?.positionMs ?? 0)
        preview.schedule(seriesId: series.id, resumeAtMs: resume) {
            await Task.detached {
                guard let d = try? c.detail(id: series.id), let first = d.episodes.first else { return nil }
                let list = (try? m.gears(for: first.vid)) ?? []
                return m.pickGear(list, prefer: "540p") ?? m.pickGear(list, prefer: "720p")
            }.value
        }
    }

    public func syncMenuConfig() {
        let d = playbackDetail ?? detail
        menuConfig.speed = engine.rate
        menuConfig.speedLocked = prefs.speedLocked
        menuConfig.qualityLabel = prefs.quality.uppercased()
        menuConfig.danmakuEnabled = danmakuSettings.enabled
        menuConfig.favorite = d.map { store.isFavorite($0.id) } ?? false
        menuConfig.autoplayNext = prefs.autoplayNext
        menuConfig.ambientLevel = prefs.ambientLevel
        menuConfig.clockMode = prefs.clockMode
        menuConfig.episodes = d?.episodes ?? []
        menuConfig.currentEpisodeIndex = engine.meta.episodeIndex
        if let d, engine.meta.episodeIndex >= 0, engine.meta.episodeIndex < d.episodes.count {
            let epNo = d.episodes[engine.meta.episodeIndex].index
            if nowPlayingEpisodeNo != epNo { nowPlayingEpisodeNo = epNo }
        } else if engine.meta.episodeNo > 0, nowPlayingEpisodeNo != engine.meta.episodeNo {
            nowPlayingEpisodeNo = engine.meta.episodeNo
        }
        menuConfig.gears = gears
        menuConfig.currentGear = engine.currentGear
        menuConfig.danmakuSettings = danmakuSettings
        menuConfig.comments = comments
        menuConfig.commentTotal = comments.count
        menuConfig.isLoggedIn = isLoggedIn
        menuConfig.isOtherSource = d.map { OtherSources.isOther($0.id) } ?? false
        menuConfig.lightsOff = lightsOff
        let skip = currentSkipSettings
        menuConfig.skipIntroSeconds = skip.introSeconds
        menuConfig.skipOutroSeconds = skip.outroSeconds
        menuConfig.videoFitMode = prefs.videoFitMode
        menuConfig.videoRotation = prefs.videoRotation
        menuConfig.mergeEpisodes = prefs.mergeEpisodes
    }
}
