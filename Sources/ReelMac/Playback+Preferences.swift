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

    public func sendComment(_ text: String) {
        guard let detail, isLoggedIn else { showNotice("请先登录后发表评论"); return }
        let c = catalog
        let vid = detail.episodes.isEmpty ? "" : detail.episodes[min(engine.meta.episodeIndex, detail.episodes.count - 1)].vid
        Task.detached { [weak self] in
            guard let self else { return }
            do {
                _ = try c.commentSend(id: detail.id, vid: vid, text: text)
                let res = try c.comments(id: detail.id, vid: vid)
                await MainActor.run {
                    self.comments = res.items
                    self.showNotice("评论已发送")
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
        let skip = currentSkipSettings
        menuConfig.skipIntroSeconds = skip.introSeconds
        menuConfig.skipOutroSeconds = skip.outroSeconds
        menuConfig.videoFitMode = prefs.videoFitMode
        menuConfig.videoRotation = prefs.videoRotation
        menuConfig.mergeEpisodes = prefs.mergeEpisodes
    }
}
