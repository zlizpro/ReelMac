import AppKit
import Foundation
import GuoDuoKit

extension AppState {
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
                clearCommentsState()
                path = [.detail(id)]
                syncSidebarResumeForOpenedSeries(id)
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
            clearCommentsState()
            path = [.detail(id)]
            syncSidebarResumeForOpenedSeries(id)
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
            detail = d
            seasons = []
            gears = []
            danmaku = []
            clearCommentsState()
            path = [.detail(id)]
            syncSidebarResumeForOpenedSeries(id)
            // 首集评论异步加载，避免在主线程做核心/网络调用造成打开详情卡顿。
            if let firstVid = d.episodes.first?.vid, !firstVid.isEmpty {
                loadFirstComments(seriesId: d.id, firstVid: firstVid, token: token)
            }
            if startAt > 0 { showNotice("从上次观看位置继续") }
            // 季信息不阻塞详情/继续观看：后台补齐，随后更新缓存
            Task.detached { [weak self] in
                let ss = (try? c.seasons(id: id)) ?? []
                await MainActor.run {
                    guard let self, self.openSeriesToken == token, self.detail?.id == id else { return }
                    self.seasons = ss
                    self.storeWarmDetail(id: id, detail: d, seasons: ss)
                }
            }
        } catch {
            if token == openSeriesToken { setErrorMessage(error.localizedDescription) }
        }
    }

    func loadFirstComments(seriesId: String, firstVid: String, token: Int) {
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            let res = try? c.comments(id: seriesId, vid: firstVid)
            await MainActor.run {
                guard self.openSeriesToken == token, self.detail?.id == seriesId else { return }
                if let res { self.applyCommentPage(res, seriesID: seriesId, vid: firstVid, append: false) }
                else { self.clearCommentsState(); self.syncMenuConfig() }
            }
        }
    }

    public func playEpisode(_ index: Int, startAtMs: Int64? = nil, usePlaybackContext: Bool = false, forceFresh: Bool = false) {
        let chosen = usePlaybackContext ? (playbackDetail ?? detail) : detail
        guard let detail = chosen else { return }
        guard index >= 0, index < detail.episodes.count else { return }
        if !usePlaybackContext && isPlayerDetached { isPlayerDetached = false }
        resumePrompt = nil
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
        let quality = prefs.quality
        // 只有上次观看的正是这一集时才恢复进度，避免点第 10 集却跳到上次第 3 集的时间点。
        let resume: Int64 = {
            if let startAtMs { return max(0, startAtMs) }
            guard let r = store.resumePosition(seriesID), r.episodeIndex == epNo else { return 0 }
            if epDuration > 0 && r.positionMs >= epDuration * 1000 - 5000 { return 0 }
            return Int64(max(0, r.positionMs))
        }()
        let introMs = Int64(max(0, prefs.skipBySeries[seriesID]?.introSeconds ?? 0) * 1000)
        var normalizedResume = resume
        // 对齐绿果 TV：片尾最后 1.5 秒内视作已看完，当集从头开始，避免停在最后一秒
        if epDuration > 0 && normalizedResume >= Int64(epDuration) * 1000 - 1500 {
            normalizedResume = 0
        }
        let effectiveResume: Int64 = (startAtMs == nil && introMs > 0 && normalizedResume <= introMs) ? introMs : normalizedResume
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
                        self.persistCurrentPlaybackNow(positionMs: Int64(max(0, effectiveResume)))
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
                        self.persistCurrentPlaybackNow(positionMs: Int64(max(0, effectiveResume)))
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

    func refreshEngagement(seriesID: String, vid: String, episodeIndex: Int,
                                   duration: Int, token: Int, expectedSeriesID: String? = nil) {
        if OtherSources.isOther(seriesID) { return }
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            let dm = try? c.danmaku(id: seriesID, vid: vid, durationSec: duration)
            let cm = try? c.comments(id: seriesID, vid: vid)
            await MainActor.run {
                guard self.playRequestToken == token,
                      self.engine.meta.episodeIndex == episodeIndex else { return }
                if let expected = expectedSeriesID, (self.playbackDetail?.id ?? self.detail?.id) != expected { return }
                self.danmaku = dm?.items ?? []
                if let cm { self.applyCommentPage(cm, seriesID: seriesID, vid: vid, append: false) }
                else { self.clearCommentsState(); self.syncMenuConfig() }
            }
        }
    }

    func preloadNextEpisodeIfNeeded(currentIndex: Int) {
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
                guard let self else { return }
                guard let list = try? await OtherSources.shared.play(seriesId: seriesID, vid: nextEp.vid),
                      let gear = list.first else { return }
                await MainActor.run {
                    guard self.prefs.gaplessPlayback, self.prefs.autoplayNext, !self.prefs.singleLoop, (self.playbackDetail?.id ?? self.detail?.id) == seriesID,
                          self.engine.meta.episodeIndex == currentIndex else { return }
                    let meta = PlaybackMeta(seriesId: seriesID, title: title, cover: cover,
                                            episodeIndex: nextIndex, episodeNo: nextEp.index)
                    self.engine.enqueueNext(gear: gear, meta: meta, gears: list)
                }
            }
        } else {
            let media = self.media
            Task.detached { [weak self] in
                guard let self else { return }
                guard let list = try? media.gears(for: nextEp.vid),
                      let gear = media.pickGear(list, prefer: quality) else { return }
                media.prefetch(vid: nextEp.vid, quality: gear.definition)
                await MainActor.run {
                    guard self.prefs.gaplessPlayback, self.prefs.autoplayNext, !self.prefs.singleLoop, (self.playbackDetail?.id ?? self.detail?.id) == seriesID,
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
            clearCommentsState()
            return
        }
        guard meta.episodeIndex >= 0, meta.episodeIndex < d.episodes.count else { return }
        let ep = d.episodes[meta.episodeIndex]
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            let dm = try? c.danmaku(id: d.id, vid: ep.vid, durationSec: ep.duration ?? 0)
            let cm = try? c.comments(id: d.id, vid: ep.vid)
            await MainActor.run {
                guard self.detail?.id == d.id,
                      self.engine.meta.episodeIndex == meta.episodeIndex else { return }
                self.danmaku = dm?.items ?? []
                if let cm { self.applyCommentPage(cm, seriesID: d.id, vid: ep.vid, append: false) }
                else { self.clearCommentsState(); self.syncMenuConfig() }
            }
        }
    }
}
