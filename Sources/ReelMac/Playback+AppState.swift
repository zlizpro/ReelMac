import Foundation
import AVFoundation
import AppKit
import Combine
import GuoDuoKit
import MediaPlayer

extension AppState {
    // MARK: - 导航与播放

    public func selectTab(_ tab: MainTab, autoDetachPlayer: Bool = true) {
        if autoDetachPlayer, path.last?.isPlayer == true, hasLivePlayback {
            detachEmbeddedPlayerForBrowsing(to: tab)
            return
        }
        if path.last?.isPlayer == true {
            engine.pause()
            isPlayerDetached = false
            autoDetachedCompact = false
        }
        activeTab = tab
        path.removeAll()
        preview.cancel()
        if tab == .history { historyItems = store.history() }
    }

    /// 正在内嵌播放器播放时换栏目：不暂停，自动转到独立播放器继续播放。
    private var hasLivePlayback: Bool {
        switch engine.state {
        case .loading, .playing, .paused, .buffering: return true
        default: return false
        }
    }

    private func detachEmbeddedPlayerForBrowsing(to tab: MainTab) {
        syncMenuConfig()
        isPlayerDetached = true
        autoDetachedCompact = true
        playerWindowAlwaysOnTop = true
        activeTab = tab
        path.removeAll()
        preview.cancel()
        if tab == .history { historyItems = store.history() }
        autoDetachPlayerRequest &+= 1
        showNotice("已自动转入独立播放器继续播放", seconds: 2.2)
    }

    /// 收回独立播放器：主窗口切回内嵌播放器，独立窗口自行关闭，播放不中断。
    public func attachPlayer() {
        guard isPlayerDetached else { return }
        let id = playbackDetail?.id ?? detail?.id ?? engine.meta.seriesId
        let wasAutoDetached = autoDetachedCompact
        isPlayerDetached = false
        autoDetachedCompact = false
        if !id.isEmpty {
            // 自动独立播放后收回：只压入播放页，返回时回到切换前的栏目，不丢浏览位置。
            path = wasAutoDetached ? [.player(id)] : [.detail(id), .player(id)]
        }
    }

    /// 侧边栏「正在播放」入口：已独立播放则聚焦独立窗，否则回主窗口播放页。
    public func openNowPlaying() {
        if isPlayerDetached {
            focusPlayerWindow()
            return
        }
        guard path.last?.isPlayer != true else { return }
        let id = playbackDetail?.id ?? detail?.id ?? engine.meta.seriesId
        guard !id.isEmpty else { return }
        path = [.player(id)]
    }

    /// 把独立播放器窗口提到前台。
    public func focusPlayerWindow() {
        guard isPlayerDetached else { return }
        NotificationCenter.default.post(name: .guoduoFocusPlayerWindow, object: nil)
    }

    /// 从首页“查看全部”等入口直达指定榜单。
    public func openRank(board: String) {
        rankBoard = board
        selectTab(.rank)
    }

    public func goBack() {
        let leavingPlayer = path.last?.isPlayer == true
        if leavingPlayer {
            engine.pause()
            isPlayerDetached = false
            autoDetachedCompact = false
        }
        if !path.isEmpty { path.removeLast() }
        else if activeTab != .home { activeTab = .home }
        if path.isEmpty && activeTab == .history { historyItems = store.history() }
    }

    public func openSeries(id: String, resumeAtMs: Int64? = nil) async {
        openSeriesToken += 1
        let token = openSeriesToken
        // 若是从焦点预告点进来，把盒面已播的位置作为续播起点
        let previewPos = preview.previewPosition(seriesId: id)
        preview.cancel()
        let startAt = resumeAtMs ?? previewPos ?? 0

        if OtherSources.isOther(id) {
            do {
                let d = try await OtherSources.shared.detail(seriesId: id)
                guard token == openSeriesToken else { return }
                detail = d
                seasons = []
                gears = []
                danmaku = []
                comments = []
                path = [.detail(id)]
                if startAt > 0 { showNotice("从上次观看位置继续") }
            } catch {
                if token == openSeriesToken { setErrorMessage(error.localizedDescription) }
            }
            return
        }

        if let warm = warmDetailLookup(id) {
            detail = warm.detail
            seasons = warm.seasons
            gears = []
            danmaku = []
            comments = []
            path = [.detail(id)]
            if let firstVid = warm.detail.episodes.first?.vid, !firstVid.isEmpty {
                loadFirstComments(seriesId: warm.detail.id, firstVid: firstVid, token: token)
            }
            if startAt > 0 { showNotice("从上次观看位置继续") }
            return
        }

        do {
            let c = catalog
            let d = try await Task.detached { try c.detail(id: id) }.value
            guard token == openSeriesToken else { return }
            let ss = try? await Task.detached { try c.seasons(id: id) }.value
            guard token == openSeriesToken else { return }
            detail = d
            seasons = ss ?? []
            storeWarmDetail(id: id, detail: d, seasons: ss ?? [])
            gears = []
            danmaku = []
            comments = []
            path = [.detail(id)]
            // 首集评论异步加载，避免在主线程做核心/网络调用造成打开详情卡顿。
            if let firstVid = d.episodes.first?.vid, !firstVid.isEmpty {
                loadFirstComments(seriesId: d.id, firstVid: firstVid, token: token)
            }
            if startAt > 0 { showNotice("从上次观看位置继续") }
        } catch {
            if token == openSeriesToken { setErrorMessage(error.localizedDescription) }
        }
    }

    private func loadFirstComments(seriesId: String, firstVid: String, token: Int) {
        let c = catalog
        Task.detached { [weak self] in
            let items = (try? c.comments(id: seriesId, vid: firstVid))?.items ?? []
            await MainActor.run {
                guard let self, self.openSeriesToken == token, self.detail?.id == seriesId else { return }
                self.comments = items
                self.syncMenuConfig()
            }
        }
    }

    public func playEpisode(_ index: Int, startAtMs: Int64? = nil, usePlaybackContext: Bool = false, forceFresh: Bool = false) {
        let chosen = usePlaybackContext ? (playbackDetail ?? detail) : detail
        guard let detail = chosen else { return }
        guard index >= 0, index < detail.episodes.count else { return }
        if !usePlaybackContext && isPlayerDetached { isPlayerDetached = false }
        playbackDetail = detail
        if prefs.mergeEpisodes { rebuildMergedPlan() }
        let clamped = index
        playRequestToken += 1
        let token = playRequestToken
        playbackRecoveryTask?.cancel()
        playbackRecoveryTask = nil
        playbackRecoveryAttempts = 0
        if !forceFresh { crossSourceRecoveryTried = false }
        let ep = detail.episodes[clamped]
        let seriesID = detail.id
        let seriesTitle = detail.title
        let seriesCover = detail.cover ?? ""
        let epVid = ep.vid
        let epNo = ep.index
        let epDuration = ep.duration ?? 0
        let media = self.media
        let catalog = self.catalog
        let quality = prefs.quality
        // 只有上次观看的正是这一集时才恢复进度，避免点第 10 集却跳到上次第 3 集的时间点。
        let resume: Int64 = {
            if let startAtMs { return max(0, startAtMs) }
            guard let r = store.resumePosition(seriesID), r.episodeIndex == epNo else { return 0 }
            if epDuration > 0 && r.positionMs >= epDuration * 1000 - 5000 { return 0 }
            return Int64(max(0, r.positionMs))
        }()
        let introMs = Int64(max(0, prefs.skipBySeries[seriesID]?.introSeconds ?? 0) * 1000)
        let effectiveResume: Int64 = (startAtMs == nil && introMs > 0 && resume <= introMs) ? introMs : resume
        lastOutroSkippedKey = ""
        Task.detached { [weak self] in
            guard let self else { return }
            if OtherSources.isOther(seriesID) {
                do {
                    let list = try await OtherSources.shared.play(seriesId: seriesID, vid: epVid)
                    await MainActor.run {
                        guard self.playRequestToken == token else { return }
                        self.gears = list
                        self.danmaku = []
                        self.comments = []
                        guard let picked = list.first else {
                            self.setErrorMessage("这一集暂无可播放地址")
                            return
                        }
                        self.engine.setRate(self.effectivePlaybackSpeed)
                        self.engine.load(gear: picked, startAt: Double(effectiveResume) / 1000.0, autoPlay: true,
                                         meta: PlaybackMeta(seriesId: seriesID, title: seriesTitle,
                                                            cover: seriesCover,
                                                            episodeIndex: clamped, episodeNo: epNo),
                                         gears: list)
                        self.setErrorMessage(nil)
                        if !self.isPlayerDetached { self.path = [.detail(seriesID), .player(seriesID)] }
                        self.syncMenuConfig()
                        self.preloadNextEpisodeIfNeeded(currentIndex: clamped)
                    }
                } catch {
                    await MainActor.run {
                        guard self.playRequestToken == token else { return }
                        self.setErrorMessage(error.localizedDescription)
                    }
                }
                return
            }
            do {
                let list: [Gear]
                do {
                    list = try media.gears(for: epVid, fresh: forceFresh)
                } catch {
                    if forceFresh { throw error }
                    media.invalidate(epVid)
                    list = try media.gears(for: epVid, fresh: true, online: true)
                }
                let picked = media.pickGear(list, prefer: quality)
                await MainActor.run {
                    guard self.playRequestToken == token else { return }
                    self.gears = list
                    self.danmaku = []
                    self.comments = []
                    if let picked {
                        self.engine.setRate(self.effectivePlaybackSpeed)
                        self.engine.load(gear: picked, startAt: Double(effectiveResume) / 1000.0, autoPlay: true,
                                         meta: PlaybackMeta(seriesId: seriesID, title: seriesTitle,
                                                            cover: seriesCover,
                                                            episodeIndex: clamped, episodeNo: epNo),
                                         gears: list)
                        self.setErrorMessage(nil)
                        if !self.isPlayerDetached { self.path = [.detail(seriesID), .player(seriesID)] }
                        self.syncMenuConfig()
                        self.preloadNextEpisodeIfNeeded(currentIndex: clamped)
                        // 参考绿果 PC：不要在首帧前阻塞等待弹幕/评论请求，避免抢占连接触发上游风控
                        self.refreshEngagement(seriesID: seriesID, vid: epVid,
                                               episodeIndex: clamped, duration: epDuration, token: token,
                                               expectedSeriesID: seriesID)
                    } else {
                        self.setErrorMessage("这一集暂无可播放清晰度")
                    }
                }
            } catch {
                await MainActor.run {
                    guard self.playRequestToken == token else { return }
                    self.setErrorMessage(error.localizedDescription)
                }
            }
        }
    }

    public var currentSkipSettings: EpisodeSkipSettings {
        let id = currentSkipSeriesID
        return prefs.skipBySeries[id] ?? EpisodeSkipSettings()
    }

    public var currentSkipSeriesID: String {
        let meta = engine.meta.seriesId
        if !meta.isEmpty { return meta }
        return playbackDetail?.id ?? detail?.id ?? ""
    }

    public func updateSkipSettings(intro: Double, outro: Double) {
        let id = currentSkipSeriesID
        guard !id.isEmpty else { return }
        let clampedIntro = min(max(0, intro.rounded()), 180)
        let clampedOutro = min(max(0, outro.rounded()), 180)
        updatePrefs { prefs in
            var map = prefs.skipBySeries
            if clampedIntro == 0 && clampedOutro == 0 {
                map.removeValue(forKey: id)
            } else {
                map[id] = EpisodeSkipSettings(introSeconds: clampedIntro, outroSeconds: clampedOutro)
            }
            prefs.skipBySeries = map
        }
        lastOutroSkippedKey = ""
        syncMenuConfig()
    }

     func maybeSkipOutro(detail: Detail, epIndex: Int, ep: DetailEpisode, ms: Int64) {
        guard prefs.autoplayNext,
              let skip = prefs.skipBySeries[detail.id], skip.outroSeconds > 0,
              engine.duration > skip.outroSeconds + 5 else { return }
        let key = "\(detail.id)|\(ep.index)"
        guard key != lastOutroSkippedKey,
              Double(ms) / 1000.0 >= engine.duration - skip.outroSeconds else { return }
        let hasNextEpisode = epIndex + 1 < detail.episodes.count
        let hasNextSeason: Bool = {
            guard let i = seasons.firstIndex(where: { $0.id == detail.id }) else { return false }
            return i + 1 < seasons.count
        }()
        guard hasNextEpisode || hasNextSeason else { return }
        lastOutroSkippedKey = key
        showNotice("已跳过片尾", seconds: 1.2)
        advanceToNextEpisode()
    }

    /// 自动连播：本季下一集；播完最后一集时切到下一季第 1 集。
    public func advanceToNextEpisode() {
        guard let d = playbackDetail ?? detail else { return }
        let next = engine.meta.episodeIndex + 1
        if next < d.episodes.count {
            playEpisode(next, usePlaybackContext: true)
            return
        }
        guard let i = seasons.firstIndex(where: { $0.id == d.id }), i + 1 < seasons.count else { return }
        let nextSeason = seasons[i + 1]
        Task { @MainActor in
            await openSeries(id: nextSeason.id)
            guard detail?.id == nextSeason.id else { return }
            playEpisode(0)
        }
    }

    private func refreshEngagement(seriesID: String, vid: String, episodeIndex: Int,
                                   duration: Int, token: Int, expectedSeriesID: String? = nil) {
        if OtherSources.isOther(seriesID) { return }
        let c = catalog
        Task.detached { [weak self] in
            let dm = try? c.danmaku(id: seriesID, vid: vid, durationSec: duration)
            let cm = try? c.comments(id: seriesID, vid: vid)
            await MainActor.run {
                guard let self, self.playRequestToken == token,
                      self.engine.meta.episodeIndex == episodeIndex else { return }
                if let expected = expectedSeriesID, (self.playbackDetail?.id ?? self.detail?.id) != expected { return }
                self.danmaku = dm?.items ?? []
                self.comments = cm?.items ?? []
                self.syncMenuConfig()
            }
        }
    }

    private func preloadNextEpisodeIfNeeded(currentIndex: Int) {
        guard prefs.gaplessPlayback, prefs.autoplayNext, !prefs.singleLoop else { return }
        guard let d = playbackDetail ?? detail, currentIndex + 1 < d.episodes.count else { return }
        let nextEp = d.episodes[currentIndex + 1]
        let seriesID = d.id
        let title = d.title
        let cover = d.cover ?? ""
        let nextIndex = currentIndex + 1
        let quality = prefs.quality
        if OtherSources.isOther(seriesID) {
            Task.detached { [weak self] in
                guard let list = try? await OtherSources.shared.play(seriesId: seriesID, vid: nextEp.vid),
                      let gear = list.first else { return }
                await MainActor.run {
                    guard let self, self.prefs.gaplessPlayback, self.prefs.autoplayNext, !self.prefs.singleLoop, (self.playbackDetail?.id ?? self.detail?.id) == seriesID,
                          self.engine.meta.episodeIndex == currentIndex else { return }
                    let meta = PlaybackMeta(seriesId: seriesID, title: title, cover: cover,
                                            episodeIndex: nextIndex, episodeNo: nextEp.index)
                    self.engine.enqueueNext(gear: gear, meta: meta, gears: list)
                }
            }
        } else {
            let media = self.media
            Task.detached { [weak self] in
                guard let list = try? media.gears(for: nextEp.vid),
                      let gear = media.pickGear(list, prefer: quality) else { return }
                media.prefetch(vid: nextEp.vid, quality: gear.definition)
                await MainActor.run {
                    guard let self, self.prefs.gaplessPlayback, self.prefs.autoplayNext, !self.prefs.singleLoop, (self.playbackDetail?.id ?? self.detail?.id) == seriesID,
                          self.engine.meta.episodeIndex == currentIndex else { return }
                    let meta = PlaybackMeta(seriesId: seriesID, title: title, cover: cover,
                                            episodeIndex: nextIndex, episodeNo: nextEp.index)
                    self.engine.enqueueNext(gear: gear, meta: meta, gears: list)
                }
            }
        }
    }

     func handleGaplessAdvance(meta: PlaybackMeta, gears: [Gear]) {
        playbackRecoveryTask?.cancel()
        playbackRecoveryTask = nil
        playbackRecoveryAttempts = 0
        if prefs.singleLoop {
            playEpisode(max(0, meta.episodeIndex - 1), startAtMs: 0, usePlaybackContext: true)
            return
        }
        guard let d = playbackDetail ?? detail, d.id == meta.seriesId else { return }
        self.gears = gears
        if abs(engine.rate - effectivePlaybackSpeed) > 0.001 {
            engine.setRate(effectivePlaybackSpeed)
        }
        syncMenuConfig()
        // 预加载无缝切集后同样跳过本剧片头。
        if let skip = prefs.skipBySeries[meta.seriesId], skip.introSeconds > 0,
           engine.currentTime < skip.introSeconds {
            engine.seek(to: skip.introSeconds)
        }
        lastOutroSkippedKey = ""
        if OtherSources.isOther(d.id) {
            danmaku = []
            comments = []
            return
        }
        guard meta.episodeIndex >= 0, meta.episodeIndex < d.episodes.count else { return }
        let ep = d.episodes[meta.episodeIndex]
        let c = catalog
        Task.detached { [weak self] in
            let dm = try? c.danmaku(id: d.id, vid: ep.vid, durationSec: ep.duration ?? 0)
            let cm = try? c.comments(id: d.id, vid: ep.vid)
            await MainActor.run {
                guard let self, self.detail?.id == d.id,
                      self.engine.meta.episodeIndex == meta.episodeIndex else { return }
                self.danmaku = dm?.items ?? []
                self.comments = cm?.items ?? []
                self.syncMenuConfig()
            }
        }
    }

    public func selectGear(_ gear: Gear) {
        engine.switchGear(to: gear)
        updatePrefs { $0.quality = gear.definition ?? $0.quality }
        syncMenuConfig()
        preloadNextEpisodeIfNeeded(currentIndex: engine.meta.episodeIndex)
    }

    public func setSpeed(_ rate: Float) {
        engine.setRate(rate)
        updatePrefs { $0.playbackSpeed = rate }
        syncMenuConfig()
    }

    /// 播放诊断面板的「重试」：强制刷新播放模型（fresh=1）并重载当前集（保留当前进度）。
    public func retryCurrentPlayback() {
        guard let d = playbackDetail ?? detail, !d.episodes.isEmpty else {
            showNotice("当前没有可重试的剧集")
            return
        }
        let idx = max(0, min(engine.meta.episodeIndex, d.episodes.count - 1))
        let vid = d.episodes[idx].vid
        playbackRecoveryTask?.cancel()
        playbackRecoveryTask = nil
        playbackRecoveryAttempts = 0
        crossSourceRecoveryTried = false
        if !OtherSources.isOther(d.id) { media.invalidate(vid) }
        let pos = Int64(max(0, engine.currentTime) * 1000)
        showNotice("正在重试第 \(d.episodes[idx].index) 集…")
        playEpisode(idx, startAtMs: pos, usePlaybackContext: true, forceFresh: true)
    }

    /// 自动恢复：本地流式代理 502 / 最终播放失败时，强制 fresh=1 拉新播放模型并重载。
    /// 先同清晰度重试，之后按 1080→720→540→480→360 逐级降档；同时加 online=1 绕过异常离线文件。
     func recoverFromPlaybackFailure(reason: String) {
        guard let d = playbackDetail ?? detail, !d.episodes.isEmpty else { return }
        let idx = max(0, min(engine.meta.episodeIndex, d.episodes.count - 1))
        guard idx >= 0, idx < d.episodes.count else { return }
        guard playbackRecoveryAttempts < maxPlaybackRecoveryAttempts else {
            if OtherSources.isOther(d.id), !crossSourceRecoveryTried {
                crossSourceRecoveryTried = true
                attemptCrossSourceRecovery(detail: d, episodeIndex: idx, position: engine.currentTime)
                return
            }
            let friendly = "本集暂无可用播放源（已自动刷新 \(playbackRecoveryAttempts) 次）。可换一集、切换清晰度或稍后重试。"
            if engine.errorMessage != friendly { engine.surfaceFailure(friendly) }
            return
        }
        playbackRecoveryAttempts += 1
        let attempt = playbackRecoveryAttempts
        let token = playRequestToken
        let ep = d.episodes[idx]
        let seriesID = d.id
        let pos = max(0, engine.currentTime)
        let previousSide = engine.currentGear?.shortSide ?? 1080
        let lowerSide = media.nextLowerQuality(currentShortSide: previousSide)
        let prefer: String? = attempt <= 1 ? prefs.quality : (lowerSide > 0 ? "\(lowerSide)p" : nil)
        let maxSide = attempt <= 1 ? 1080 : max(360, lowerSide)
        let meta = PlaybackMeta(seriesId: seriesID, title: d.title, cover: d.cover ?? "",
                                episodeIndex: idx, episodeNo: ep.index)
        showNotice("播放源暂时不可用，正在刷新（\(attempt)/\(maxPlaybackRecoveryAttempts)）…", seconds: 2.4)
        let media = self.media
        playbackRecoveryTask?.cancel()
        playbackRecoveryTask = Task.detached { [weak self] in
            guard let self else { return }
            var nextList: [Gear]?
            var errText: String?
            do {
                if OtherSources.isOther(seriesID) {
                    nextList = try await OtherSources.shared.play(seriesId: seriesID, vid: ep.vid)
                } else {
                    media.invalidate(ep.vid)
                    nextList = try media.gears(for: ep.vid, fresh: true, online: attempt > 1)
                }
            } catch {
                errText = error.localizedDescription
            }
            await MainActor.run { [weak self] in
                guard let self, self.playRequestToken == token else { return }
                if let list = nextList, !list.isEmpty,
                   let gear = media.pickGear(list, prefer: prefer, maxShortSide: maxSide) {
                    self.gears = list
                    let useMeta = self.engine.meta.seriesId == seriesID ? self.engine.meta : meta
                    self.engine.load(gear: gear, startAt: pos, autoPlay: true,
                                     meta: useMeta, gears: list)
                    self.syncMenuConfig()
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        guard let self, self.playRequestToken == token,
                              self.engine.state == .playing else { return }
                        self.playbackRecoveryAttempts = 0
                    }
                } else {
                    self.scheduleNextPlaybackRecovery(reason: errText ?? "没有可用播放清晰度")
                }
            }
        }
    }

    private func attemptCrossSourceRecovery(detail d: Detail, episodeIndex idx: Int, position: Double) {
        guard let currentKind = OtherSources.otherSourceKind(of: d.id) else { return }
        let targetKind: OtherSourceKind = currentKind == .xifan ? .hema : .xifan
        let ep = d.episodes[idx]
        let title = d.title
        let episodeNo = ep.index
        let token = playRequestToken
        showNotice("当前片源不可用，正在尝试切换到\(targetKind.label)…", seconds: 2.4)
        Task.detached { [weak self] in
            var newDetail: Detail?
            var targetIndex: Int?
            do {
                let page = try await OtherSources.shared.search(source: targetKind.rawValue,
                                                                keyword: title, page: 1)
                if let series = pickCrossSourceSeries(page.items, title: title) {
                    let detail = try await OtherSources.shared.detail(seriesId: series.id)
                    if let i = pickCrossSourceEpisode(in: detail, episodeNo: episodeNo) {
                        newDetail = detail
                        targetIndex = i
                    }
                }
            } catch {
                // 换源失败时按原错误提示用户，不覆盖当前播放状态。
            }
            await MainActor.run { [weak self] in
                guard let self, self.playRequestToken == token else { return }
                guard let newDetail, let targetIndex else {
                    let friendly = "本集暂无可用播放源（已自动刷新 \(self.playbackRecoveryAttempts) 次）。可换一集、切换清晰度或稍后重试。"
                    if self.engine.errorMessage != friendly { self.engine.surfaceFailure(friendly) }
                    return
                }
                self.detail = newDetail
                self.playbackDetail = newDetail
                self.gears = []
                self.danmaku = []
                self.comments = []
                self.path = [.detail(newDetail.id), .player(newDetail.id)]
                self.showNotice("已切换到\(OtherSources.sourceLabel(forSeriesID: newDetail.id) ?? "其他片源")：\(newDetail.title)")
                self.playEpisode(targetIndex, startAtMs: Int64(max(0, position) * 1000),
                                 usePlaybackContext: true, forceFresh: true)
            }
        }
    }

    private func scheduleNextPlaybackRecovery(reason: String) {
        guard playbackRecoveryAttempts < maxPlaybackRecoveryAttempts else {
            engine.surfaceFailure("本集暂无可用播放源（已自动刷新 \(playbackRecoveryAttempts) 次）。可换一集、切换清晰度或稍后重试。")
            return
        }
        playbackRecoveryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let self, !Task.isCancelled else { return }
            self.recoverFromPlaybackFailure(reason: reason)
        }
    }

    /// 确定性一键自动修复：刷新取流 → 换清晰度 → 换备用线路，逐步实测是否恢复播放。
    @MainActor
    public func autoRepairPlayback() async -> [String] {
        var log: [String] = []
        guard let d = playbackDetail ?? detail, !d.episodes.isEmpty else {
            return ["当前没有可修复的播放会话"]
        }
        let idx = max(0, min(engine.meta.episodeIndex, d.episodes.count - 1))
        let epLabel = "第 \(d.episodes[idx].index) 集"
        showNotice("正在一键自动修复播放…")

        log.append("① 刷新取流并重载 \(epLabel)（清空媒体缓存）")
        retryCurrentPlayback()
        if await waitForPlaybackHealthy(after: engine.currentTime, timeout: 5.0) {
            log.append("✅ 刷新取流后已恢复播放")
            showNotice("自动修复成功：已刷新取流恢复播放")
            return log
        }
        log.append("　刷新后仍未恢复：\(engine.errorMessage ?? "状态 \(engine.state)")")

        if !OtherSources.isOther(d.id), let current = engine.currentGear, gears.count > 1 {
            let others = gears.filter { $0.id != current.id }
            let lower = others.min { $0.shortSide < $1.shortSide } ?? others.first
            if let lower {
                log.append("② 切换清晰度：\(current.definition) → \(lower.definition)")
                let pos = engine.currentTime
                selectGear(lower)
                engine.seek(to: pos)
                if await waitForPlaybackHealthy(after: pos, timeout: 4.0) {
                    log.append("✅ 切换清晰度后已恢复播放")
                    showNotice("自动修复成功：已切换到 \(lower.definition)")
                    return log
                }
                log.append("　切换清晰度后仍未恢复：\(engine.errorMessage ?? "状态 \(engine.state)")")
            }
        } else {
            log.append("② 无可用备用清晰度，跳过降清晰度")
        }

        if let gear = engine.currentGear {
            let backup = (gear.backupUrl ?? "").isEmpty ? (gear.backupUrls ?? []).first ?? "" : gear.backupUrl ?? ""
            if !backup.isEmpty {
                log.append("③ 切换同一清晰度的备用线路并重启播放会话")
                let pos = engine.currentTime
                engine.load(gear: gear, startAt: pos, autoPlay: true, urlOverride: backup)
                if await waitForPlaybackHealthy(after: pos, timeout: 4.0) {
                    log.append("✅ 切换备用线路后已恢复播放")
                    showNotice("自动修复成功：已切换备用线路")
                    return log
                }
                log.append("　切换备用线路后仍未恢复：\(engine.errorMessage ?? "状态 \(engine.state)")")
            } else {
                log.append("③ 当前清晰度没有备用线路，跳过")
            }
        }

        log.append("❌ 自动修复未成功，请检查网络连接、片源可用性或稍后重试")
        showNotice("自动修复未成功，请查看修复记录")
        return log
    }

    @MainActor
    private func waitForPlaybackHealthy(after baseline: Double, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return false }
            if engine.state == .playing && engine.currentTime > baseline + 0.35 {
                return true
            }
            if engine.state == .failed { return false }
        }
        return false
    }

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
           let targetGear = gears.first(where: { ($0.definition ?? "").lowercased() == prefs.quality.lowercased() }),
           (engine.currentGear?.definition ?? "").lowercased() != (targetGear.definition ?? "").lowercased() {
            engine.switchGear(to: targetGear)
            preloadNextEpisodeIfNeeded(currentIndex: engine.meta.episodeIndex)
        }
        if old.homePreview && !prefs.homePreview { preview.cancel() }
        syncRestingState()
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

    // MARK: - 多集合一（连续时间轴）

    public var mergedTotalDuration: Double { mergedPlan?.totalDuration ?? 0 }

    public var mergedCurrentTime: Double {
        guard prefs.mergeEpisodes, let plan = mergedPlan else { return engine.currentTime }
        let idx = engine.meta.episodeIndex
        guard idx >= 0, idx < plan.offsets.count else { return engine.currentTime }
        return plan.offsets[idx] + engine.currentTime
    }

    public var mergedEpisodeCount: Int { mergedPlan?.episodeNumbers.count ?? 0 }

    public func setMergeEpisodes(_ on: Bool) {
        updatePrefs { $0.mergeEpisodes = on }
        if on {
            rebuildMergedPlan()
            if let plan = mergedPlan, plan.totalDuration > 0 {
                showNotice("已开启多集合一：共 \(plan.episodeNumbers.count) 集，进度条可跨集拖动", seconds: 2.6)
            } else {
                showNotice("本剧缺少分集时长，暂时无法合并时间轴", seconds: 2.6)
            }
        } else {
            mergedPlan = nil
            showNotice("已关闭多集合一")
        }
        syncMenuConfig()
    }

    private func rebuildMergedPlan() {
        guard prefs.mergeEpisodes, let d = playbackDetail ?? detail, !d.episodes.isEmpty else {
            if mergedPlan != nil { mergedPlan = nil }
            return
        }
        var offsets: [Double] = []
        var durations: [Double] = []
        var total = 0.0
        for ep in d.episodes {
            var dur = Double(ep.duration ?? 0)
            if dur <= 0 { dur = mergedKnownDurations[ep.vid] ?? 0 }
            if dur < 0 { dur = 0 }
            offsets.append(total)
            durations.append(dur)
            total += dur
        }
        let plan = MergedPlaylistPlan(
            seriesId: d.id,
            episodeVids: d.episodes.map(\.vid),
            episodeNumbers: d.episodes.map(\.index),
            offsets: offsets, durations: durations, totalDuration: total
        )
        if mergedPlan != plan { mergedPlan = plan }
    }

     func noteMergedDuration(_ dur: Double) {
        guard prefs.mergeEpisodes, dur > 0 else { return }
        let idx = engine.meta.episodeIndex
        guard let d = playbackDetail ?? detail, idx >= 0, idx < d.episodes.count else { return }
        let vid = d.episodes[idx].vid
        if let old = mergedKnownDurations[vid], abs(old - dur) < 0.05 { return }
        if let old = mergedKnownDurations[vid], abs(old - dur) >= 0.05 {
            mergedKnownDurations[vid] = dur
            rebuildMergedPlan()
            return
        }
        mergedKnownDurations[vid] = dur
        if let existing = mergedPlan, existing.seriesId == d.id {
            // 只有详情里缺少时长时才需要重建
            let idxInPlan = idx < existing.durations.count ? idx : 0
            if idx < d.episodes.count, (d.episodes[idx].duration ?? 0) <= 0, existing.durations[idxInPlan] != dur {
                rebuildMergedPlan()
            }
        }
    }

    public func seekMerged(to global: Double) {
        guard prefs.mergeEpisodes, let plan = mergedPlan, let d = playbackDetail ?? detail,
              plan.seriesId == d.id, plan.totalDuration > 0 else {
            engine.seek(to: global)
            return
        }
        let target = max(0, min(global, plan.totalDuration))
        var targetIdx = 0
        for i in 0..<plan.offsets.count {
            let start = plan.offsets[i]
            let end = i + 1 < plan.offsets.count ? plan.offsets[i + 1] : plan.totalDuration
            if target >= start && target < max(end, start + 0.05) {
                targetIdx = i
                break
            }
            if i == plan.offsets.count - 1 { targetIdx = i }
        }
        let local = max(0, target - plan.offsets[targetIdx])
        if targetIdx == engine.meta.episodeIndex {
            engine.seek(to: local)
        } else {
            playEpisode(targetIdx, startAtMs: Int64(local * 1000), usePlaybackContext: true)
        }
    }
}
