import AppKit
import Combine
import AVFoundation
import Foundation
import GuoDuoKit
import MediaPlayer

extension AppState {
    // MARK: - macOS 媒体控制中心 / Now Playing

    func configureNowPlaying() {
        let cc = MPRemoteCommandCenter.shared()
        cc.playCommand.removeTarget(nil)
        cc.pauseCommand.removeTarget(nil)
        cc.togglePlayPauseCommand.removeTarget(nil)
        cc.nextTrackCommand.removeTarget(nil)
        cc.previousTrackCommand.removeTarget(nil)
        cc.skipForwardCommand.removeTarget(nil)
        cc.skipBackwardCommand.removeTarget(nil)
        cc.changePlaybackPositionCommand.removeTarget(nil)

        cc.playCommand.isEnabled = true
        cc.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.revealPlayerIfNeeded(); self?.engine.play(); self?.updateNowPlayingInfo() }
            return .success
        }
        cc.pauseCommand.isEnabled = true
        cc.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.engine.pause(); self?.updateNowPlayingInfo() }
            return .success
        }
        cc.togglePlayPauseCommand.isEnabled = true
        cc.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.remoteTogglePlay(); self?.updateNowPlayingInfo() }
            return .success
        }
        cc.nextTrackCommand.isEnabled = true
        cc.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let next = self.engine.meta.episodeIndex + 1
                let d = self.playbackDetail ?? self.detail
                if let d, next < d.episodes.count {
                    self.playEpisode(next, usePlaybackContext: true)
                    self.revealPlayerIfNeeded()
                }
            }
            return .success
        }
        cc.previousTrackCommand.isEnabled = true
        cc.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let prev = self.engine.meta.episodeIndex - 1
                if prev >= 0 {
                    self.playEpisode(prev, usePlaybackContext: true)
                    self.revealPlayerIfNeeded()
                }
            }
            return .success
        }
        cc.skipForwardCommand.isEnabled = true
        cc.skipForwardCommand.preferredIntervals = [10]
        cc.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.revealPlayerIfNeeded(); self?.engine.skip(by: 10) }
            return .success
        }
        cc.skipBackwardCommand.isEnabled = true
        cc.skipBackwardCommand.preferredIntervals = [10]
        cc.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.revealPlayerIfNeeded(); self?.engine.skip(by: -10) }
            return .success
        }
        cc.changePlaybackPositionCommand.isEnabled = true
        cc.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let target = e.positionTime
            Task { @MainActor in self?.revealPlayerIfNeeded(); self?.engine.seek(to: target) }
            return .success
        }

        Publishers.CombineLatest4(engine.$state, engine.$meta, engine.$duration, engine.$rate)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.updateNowPlayingInfo() }
            }
            .store(in: &mediaCancellables)
        engine.$currentTime
            .throttle(for: .seconds(5), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.updateNowPlayingInfo() }
            }
            .store(in: &mediaCancellables)
        updateNowPlayingInfo()
    }

    private func updateNowPlayingInfo() {
        guard let d = playbackDetail ?? detail, !engine.meta.title.isEmpty,
              engine.state != .idle else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            return
        }
        let playing = engine.state == .playing || engine.state == .buffering
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: engine.meta.title,
            MPMediaItemPropertyArtist: "幕客",
            MPMediaItemPropertyAlbumTitle: d.title,
            MPMediaItemPropertyPlaybackDuration: max(0, engine.duration),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, engine.currentTime),
            MPNowPlayingInfoPropertyPlaybackRate: playing ? Double(engine.rate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPMediaItemPropertyMediaType: MPMediaType.anyVideo.rawValue,
        ]
        let cover = d.cover ?? ""
        if let art = nowPlayingArtwork[cover] {
            info[MPMediaItemPropertyArtwork] = art
        } else if !cover.isEmpty {
            loadNowPlayingArtwork(cover)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
    }

    private func loadNowPlayingArtwork(_ urlString: String) {
        guard !urlString.isEmpty, !nowPlayingArtworkLoading.contains(urlString) else { return }
        nowPlayingArtworkLoading.insert(urlString)
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            guard let url = URL(string: urlString),
                  let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = NSImage(data: data) else {
                await MainActor.run { _ = self.nowPlayingArtworkLoading.remove(urlString) }
                return
            }
            let art = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            await MainActor.run {
                self.nowPlayingArtwork[urlString] = art
                self.nowPlayingArtworkLoading.remove(urlString)
                self.updateNowPlayingInfo()
            }
        }
    }

    // MARK: - 截图

    @MainActor
    public func captureScreenshot() {
        guard let item = engine.avPlayer.currentItem else {
            showNotice("当前没有可截图的画面")
            return
        }
        let time = CMTime(seconds: engine.currentTime, preferredTimescale: 600)
        let title = engine.meta.title.isEmpty ? (playbackDetail?.title ?? detail?.title ?? "短剧") : engine.meta.title
        let ep = engine.meta.episodeNo > 0 ? engine.meta.episodeNo : (engine.meta.episodeIndex + 1)
        let generator = AVAssetImageGenerator(asset: item.asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                let cg = try generator.copyCGImage(at: time, actualTime: nil)
                let rep = NSBitmapImageRep(cgImage: cg)
                guard let png = rep.representation(using: .png, properties: [:]) else {
                    throw NSError(domain: "ReelMacScreenshot", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "无法编码 PNG"])
                }
                let fm = FileManager.default
                let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first
                    ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
                let dir = downloads.appendingPathComponent("幕客截图", isDirectory: true)
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let df = DateFormatter()
                df.dateFormat = "yyyyMMdd-HHmmss"
                let stamp = df.string(from: Date())
                let safe = title.replacingOccurrences(of: "[\\\\/:*?\"<>|\\s]+", with: "_",
                                                      options: .regularExpression)
                let name = "\(safe)_第\(ep)集_\(stamp).png"
                let url = dir.appendingPathComponent(name)
                try png.write(to: url, options: .atomic)
                await MainActor.run {
                    self.showNotice("截图已保存：Downloads/幕客截图/\(name)", seconds: 3.0)
                }
            } catch {
                await MainActor.run {
                    self.showNotice("截图失败：\(error.localizedDescription)", seconds: 3.0)
                }
            }
        }
    }

    // MARK: - 片源签名策略

    func startSourcePolicyPolling() {
        sourcePolicyStatus = SourcePolicyStore.shared.status()
        sourcePolicyTask?.cancel()
        sourcePolicyTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let url = await MainActor.run { self.prefs.sourcePolicyURL }
                if !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    await self.checkSourcePolicy(silent: true)
                }
                try? await Task.sleep(nanoseconds: 6 * 3600 * 1_000_000_000)
            }
        }
    }

    @MainActor
    public func saveSourcePolicyURL(_ raw: String) {
        let url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        updatePrefs { $0.sourcePolicyURL = url }
        sourcePolicyMessage = url.isEmpty ? "已清空远程策略地址（仅使用内置/本地策略）" : "策略地址已保存，每 6 小时自动检查"
    }

    @MainActor
    public func checkSourcePolicy(silent: Bool = false) async {
        let url = prefs.sourcePolicyURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: url), parsed.scheme == "https" else {
            sourcePolicyMessage = "请填写 HTTPS 策略地址（例如 GitHub Pages 上的 source-policy.json）"
            if !silent { showNotice("片源策略地址需为 HTTPS") }
            return
        }
        guard !sourcePolicyBusy else { return }
        sourcePolicyBusy = true
        let before = SourcePolicyStore.shared.currentVersion
        do {
            let p = try await SourcePolicyStore.shared.refresh(urlString: url)
            sourcePolicyStatus = SourcePolicyStore.shared.status()
            if p.version > before {
                await OtherSources.shared.clearCaches()
                sourcePolicyMessage = "已更新到 v\(p.version)（\(p.xifan.baseURL) / \(p.hema.baseURL)）"
                if !silent { showNotice("片源策略已更新到 v\(p.version)") }
            } else {
                sourcePolicyMessage = "已是最新 v\(p.version)"
                if !silent { showNotice("片源策略已是最新 v\(p.version)") }
            }
        } catch {
            sourcePolicyStatus = SourcePolicyStore.shared.status()
            sourcePolicyMessage = "检查失败：\(error.localizedDescription)（保留当前 v\(SourcePolicyStore.shared.currentVersion)）"
            if !silent { showNotice("片源策略检查失败，已保留当前版本") }
        }
        sourcePolicyBusy = false
    }

    @MainActor
    public func importSourcePolicyFile() {
        let panel = NSOpenPanel()
        panel.title = "选择签名片源策略文件"
        panel.allowedFileTypes = ["json"]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        sourcePolicyBusy = true
        Task { @MainActor in
            defer { sourcePolicyBusy = false }
            do {
                let p = try SourcePolicyStore.shared.installFromFile(url)
                await OtherSources.shared.clearCaches()
                sourcePolicyStatus = SourcePolicyStore.shared.status()
                sourcePolicyMessage = "已导入 v\(p.version)（\(sourcePolicyStatus.source)）"
                showNotice("片源策略已导入到 v\(p.version)")
            } catch {
                sourcePolicyStatus = SourcePolicyStore.shared.status()
                sourcePolicyMessage = "导入失败：\(error.localizedDescription)"
                showNotice("片源策略导入失败")
            }
        }
    }

    @MainActor
    public func exportSourcePolicyFile() {
        let panel = NSSavePanel()
        let ver = SourcePolicyStore.shared.currentVersion
        panel.title = "导出签名片源策略"
        panel.nameFieldStringValue = "source-policy-v\(ver).json"
        panel.allowedFileTypes = ["json"]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try SourcePolicyStore.shared.exportSignedData()
            try data.write(to: url, options: .atomic)
            showNotice("已导出签名片源策略 v\(ver)")
        } catch {
            showNotice("导出失败：\(error.localizedDescription)")
        }
    }

    @MainActor
    public func rollbackSourcePolicy() {
        do {
            let p = try SourcePolicyStore.shared.rollback()
            sourcePolicyStatus = SourcePolicyStore.shared.status()
            sourcePolicyMessage = "已回滚到 v\(p.version)（\(sourcePolicyStatus.source)）"
            showNotice("片源策略已回滚到 v\(p.version)")
        } catch {
            sourcePolicyStatus = SourcePolicyStore.shared.status()
            sourcePolicyMessage = "回滚失败：\(error.localizedDescription)"
            showNotice("片源策略回滚失败")
        }
    }
}
