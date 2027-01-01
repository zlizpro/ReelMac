import Foundation
import GuoDuoKit
import SwiftUI

private let playbackPersistQueue = DispatchQueue(label: "dev.zliz.reelmac.playback-persist")

extension AppState {
    func enqueuePlaybackPersist(entry: LibraryEntry, last: LastPlayback?, refreshHistory: Bool) {
        let store = self.store
        playbackPersistQueue.async { [weak self] in
            store.recordProgress(entry, force: true)
            if let last { LastPlaybackStore.save(last) }
            if refreshHistory {
                let items = store.history()
                Task { @MainActor in self?.historyItems = items }
            }
        }
    }

    /// 在起播、暂停、Seek、停止时立即落盘当前播放位置，避免等 2 秒轮询期间退出导致丢进度。
    func persistCurrentPlaybackNow(positionMs: Int64? = nil, wait: Bool = false) {
        guard let d = playbackDetail ?? detail,
              engine.meta.seriesId == d.id,
              engine.meta.episodeIndex >= 0,
              engine.meta.episodeIndex < d.episodes.count else { return }
        let stateNow = engine.state
        guard stateNow == .playing || stateNow == .paused || stateNow == .buffering || stateNow == .loading else { return }
        let idx = engine.meta.episodeIndex
        let ep = d.episodes[idx]
        let ms = positionMs ?? Int64(max(0, engine.currentTime) * 1000)
        let entry = LibraryEntry(seriesId: d.id, title: d.title, cover: d.cover ?? "", vid: ep.vid,
                                 episodeIndex: ep.index, episodeCount: d.episodeCount,
                                 positionMs: Int(ms), durationMs: Int(max(0, engine.duration) * 1000))
        let last = LastPlayback(seriesId: d.id, title: d.title, cover: d.cover ?? "",
                                episodeIndex: idx, episodeNumber: ep.index,
                                positionMs: Int64(max(0, ms)), updatedAt: Date().timeIntervalSince1970)
        let refreshHistory = path.last?.isPlayer != true
        if wait {
            playbackPersistQueue.sync {
                store.recordProgress(entry, force: true)
                LastPlaybackStore.save(last)
            }
        } else {
            enqueuePlaybackPersist(entry: entry, last: last, refreshHistory: refreshHistory)
        }
    }

    public func loadResumePromptIfNeeded() {
        guard resumePrompt == nil else { return }
        let fileItem = LastPlaybackStore.load()
        // 兼容旧版本升级/文件滞后：历史通常是最近播放写入的，比较两者更新时间，取更新的那条。
        let candidates = store.history().filter {
            !$0.seriesId.isEmpty && !$0.title.isEmpty && $0.episodeIndex > 0 && $0.positionMs >= 5000
        }
        var historyItem: LastPlayback?
        if let e = candidates.max(by: { ($0.progressTime > 0 ? $0.progressTime : $0.time) < ($1.progressTime > 0 ? $1.progressTime : $1.time) }) {
            let updatedAt: Double = {
                let ms = e.progressTime > 0 ? e.progressTime : e.time
                return ms > 10_000_000_000 ? Double(ms) / 1000 : Double(ms)
            }()
            historyItem = LastPlayback(seriesId: e.seriesId, title: e.title, cover: e.cover,
                                       episodeIndex: max(0, e.episodeIndex - 1), episodeNumber: e.episodeIndex,
                                       positionMs: Int64(max(0, e.positionMs)), updatedAt: updatedAt)
        }
        let chosen: LastPlayback?
        switch (fileItem, historyItem) {
        case let (f?, h?): chosen = h.updatedAt > f.updatedAt ? h : f
        case let (f?, nil): chosen = f
        case let (nil, h?): chosen = h
        default: chosen = nil
        }
        guard let item = chosen else { return }
        resumePrompt = item
        LastPlaybackStore.save(item)
    }

    /// 打开某部剧详情（未播放）时，让侧边栏的「上次播放」卡片同步显示该剧的历史记录。
    func syncSidebarResumeForOpenedSeries(_ seriesID: String) {
        switch engine.state {
        case .playing, .paused, .buffering, .loading: return
        default: break
        }
        if let w = store.watched(seriesID), w.episodeIndex > 0, !w.title.isEmpty {
            let item = LastPlayback(seriesId: w.seriesId, title: w.title, cover: w.cover,
                                    episodeIndex: max(0, w.episodeIndex - 1), episodeNumber: w.episodeIndex,
                                    positionMs: Int64(max(0, w.positionMs)), updatedAt: Date().timeIntervalSince1970)
            resumePrompt = item
            syncMenuConfig()
            return
        }
        if let last = LastPlaybackStore.load(), last.seriesId == seriesID {
            resumePrompt = last
            syncMenuConfig()
        }
    }

    /// 官方历史合并完成后，用更新时间最新的历史刷新侧边栏「上次播放」卡片。
    public func refreshResumePromptFromHistoryIfNeeded() {
        guard engine.state != .playing, engine.state != .paused, engine.state != .buffering, engine.state != .loading else { return }
        let candidates = store.history().filter {
            !$0.seriesId.isEmpty && !$0.title.isEmpty && $0.episodeIndex > 0 && $0.positionMs >= 5000
        }
        guard let e = candidates.max(by: {
            ($0.progressTime > 0 ? $0.progressTime : $0.time) < ($1.progressTime > 0 ? $1.progressTime : $1.time)
        }) else { return }
        let updatedAt: Double = {
            let ms = e.progressTime > 0 ? e.progressTime : e.time
            return ms > 10_000_000_000 ? Double(ms) / 1000 : Double(ms)
        }()
        if let old = resumePrompt, old.updatedAt >= updatedAt { return }
        let item = LastPlayback(seriesId: e.seriesId, title: e.title, cover: e.cover,
                                episodeIndex: max(0, e.episodeIndex - 1), episodeNumber: e.episodeIndex,
                                positionMs: Int64(max(0, e.positionMs)), updatedAt: updatedAt)
        resumePrompt = item
        LastPlaybackStore.save(item)
    }

    public func continueLastPlayback(_ item: LastPlayback) {
        resumePrompt = nil
        Task { @MainActor in
            await openSeries(id: item.seriesId, resumeAtMs: item.positionMs)
            guard let d = detail, d.id == item.seriesId else { return }
            // 用分集编号兜底校正，避免保存的 0-based index 和最新分集列表错位时播到第 1 集
            let idx = d.episodes.firstIndex(where: { $0.index == item.episodeNumber })
                ?? min(max(0, item.episodeIndex), max(0, d.episodes.count - 1))
            playEpisode(idx, startAtMs: item.positionMs, usePlaybackContext: false)
        }
    }

    public func dismissResumePrompt(clear: Bool) {
        resumePrompt = nil
        if clear { LastPlaybackStore.clear() }
    }
}

public struct ResumePlaybackPromptView: View {
    @ObservedObject public var state: AppState
    public let item: LastPlayback

    public init(state: AppState, item: LastPlayback) {
        self.state = state
        self.item = item
    }

    private func timeText(_ ms: Int64) -> String {
        let total = max(0, Int(ms / 1000))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("继续上次播放？")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.rmText)
            HStack(spacing: 12) {
                RMCover(urlString: item.cover.isEmpty ? nil : item.cover,
                        title: item.title, cornerRadius: 8)
                    .frame(width: 90, height: 120)
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.rmText)
                        .lineLimit(2)
                    Text("第 \(item.episodeNumber) 集 · 看到 \(timeText(item.positionMs))")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.rmSecondary)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Button("不再提示") { state.dismissResumePrompt(clear: true) }
                    .buttonStyle(RMGhostButtonStyle())
                Spacer()
                Button("稍后再说") { state.dismissResumePrompt(clear: false) }
                    .buttonStyle(RMGhostButtonStyle())
                Button("继续播放") { state.continueLastPlayback(item) }
                    .buttonStyle(RMPrimaryButtonStyle())
            }
        }
        .padding(20)
        .frame(width: 420)
        .background(Color.rmCanvas)
    }
}
