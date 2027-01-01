import AppKit
import Foundation
import GuoDuoKit

extension AppState {
    public func selectGear(_ gear: Gear) {
        engine.switchGear(to: gear)
        updatePrefs { $0.quality = gear.definition }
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
        recordPlaybackTrace("手动重试：第 \(d.episodes[idx].index) 集 fresh=1")
        showNotice("正在重试第 \(d.episodes[idx].index) 集…")
        playEpisode(idx, startAtMs: pos, usePlaybackContext: true, forceFresh: true)
    }

    /// 自动恢复：本地流式代理 502 / 最终播放失败时，强制 fresh=1 拉新播放模型并重载。
    /// 先同清晰度重试，之后按 1080→720→540→480→360 逐级降档；同时加 online=1 绕过异常离线文件。
     func recoverFromPlaybackFailure(reason: String) {
        guard let d = playbackDetail ?? detail, !d.episodes.isEmpty else { return }
        let idx = max(0, min(engine.meta.episodeIndex, d.episodes.count - 1))
        guard idx >= 0, idx < d.episodes.count else { return }
        recordPlaybackTrace("触发恢复：\(reason)（第 \(engine.meta.episodeNo) 集，已尝试 \(playbackRecoveryAttempts)/\(maxPlaybackRecoveryAttempts)）")
        guard playbackRecoveryAttempts < maxPlaybackRecoveryAttempts else {
            if OtherSources.isOther(d.id), !crossSourceRecoveryTried {
                crossSourceRecoveryTried = true
                attemptCrossSourceRecovery(detail: d, episodeIndex: idx, position: engine.currentTime)
                return
            }
            let friendly = "本集暂无可用播放源（已自动刷新 \(playbackRecoveryAttempts) 次）。可换一集、切换清晰度或稍后重试。"
            recordPlaybackTrace("恢复耗尽：\(friendly)")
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
        recordPlaybackTrace("恢复 #\(attempt)：fresh=1，online=\(attempt > 1 ? "1" : "0")，prefer=\(prefer ?? "auto")")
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
            let listSnapshot = nextList
            let errorSnapshot = errText
            await MainActor.run {
                guard self.playRequestToken == token else { return }
                if let list = listSnapshot, !list.isEmpty,
                   let gear = media.pickGear(list, prefer: prefer, maxShortSide: maxSide) {
                    self.gears = list
                    self.recordPlaybackTrace("恢复 #\(attempt) 成功：\(gear.definition) · \(gear.codec ?? "-")")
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
                    self.recordPlaybackTrace("恢复 #\(attempt) 失败：\(errorSnapshot ?? "没有可用播放清晰度")")
                    self.scheduleNextPlaybackRecovery(reason: errorSnapshot ?? "没有可用播放清晰度")
                }
            }
        }
    }

    func attemptCrossSourceRecovery(detail d: Detail, episodeIndex idx: Int, position: Double) {
        guard let currentKind = OtherSources.otherSourceKind(of: d.id) else { return }
        let targetKind: OtherSourceKind = currentKind == .xifan ? .hema : .xifan
        let ep = d.episodes[idx]
        let title = d.title
        let episodeNo = ep.index
        let token = playRequestToken
        recordPlaybackTrace("换源恢复：\(currentKind.label) → \(targetKind.label)")
        showNotice("当前片源不可用，正在尝试切换到\(targetKind.label)…", seconds: 2.4)
        Task.detached { [weak self] in
            guard let self else { return }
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
            let detailSnapshot = newDetail
            let indexSnapshot = targetIndex
            await MainActor.run {
                guard self.playRequestToken == token else { return }
                guard let newDetail = detailSnapshot, let targetIndex = indexSnapshot else {
                    let friendly = "本集暂无可用播放源（已自动刷新 \(self.playbackRecoveryAttempts) 次）。可换一集、切换清晰度或稍后重试。"
                    if self.engine.errorMessage != friendly { self.engine.surfaceFailure(friendly) }
                    return
                }
                self.detail = newDetail
                self.playbackDetail = newDetail
                self.gears = []
                self.danmaku = []
                self.clearCommentsState()
                self.path = [.detail(newDetail.id), .player(newDetail.id)]
                self.recordPlaybackTrace("换源成功：\(newDetail.title)")
                self.showNotice("已切换到\(OtherSources.sourceLabel(forSeriesID: newDetail.id) ?? "其他片源")：\(newDetail.title)")
                self.playEpisode(targetIndex, startAtMs: Int64(max(0, position) * 1000),
                                 usePlaybackContext: true, forceFresh: true)
            }
        }
    }

    func scheduleNextPlaybackRecovery(reason: String) {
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
        recordPlaybackTrace("一键自动修复开始：\(epLabel)")
        showNotice("正在一键自动修复播放…")

        log.append("① 刷新取流并重载 \(epLabel)（清空媒体缓存）")
        retryCurrentPlayback()
        if await waitForPlaybackHealthy(after: engine.currentTime, timeout: 5.0) {
            log.append("✅ 刷新取流后已恢复播放")
            recordPlaybackTrace("一键自动修复成功：刷新取流")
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
                    recordPlaybackTrace("一键自动修复成功：切换到 \(lower.definition)")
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
                    recordPlaybackTrace("一键自动修复成功：备用线路")
                    showNotice("自动修复成功：已切换备用线路")
                    return log
                }
                log.append("　切换备用线路后仍未恢复：\(engine.errorMessage ?? "状态 \(engine.state)")")
            } else {
                log.append("③ 当前清晰度没有备用线路，跳过")
            }
        }

        log.append("❌ 自动修复未成功，请检查网络连接、片源可用性或稍后重试")
        recordPlaybackTrace("一键自动修复失败")
        showNotice("自动修复未成功，请查看修复记录")
        return log
    }

    @MainActor
    func waitForPlaybackHealthy(after baseline: Double, timeout: TimeInterval) async -> Bool {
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
}
