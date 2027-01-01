import Foundation
import SwiftUI

extension AppState {
    public func loadResumePromptIfNeeded() {
        guard resumePrompt == nil else { return }
        if let last = LastPlaybackStore.load() {
            resumePrompt = last
            return
        }
        // 兼容从旧版本升级/文件被清理的情况：last-playback.json 不存在时，从本地观看历史恢复上次播放。
        let candidates = store.history().filter {
            !$0.seriesId.isEmpty && !$0.title.isEmpty && $0.episodeIndex > 0 && $0.positionMs >= 5000
        }
        guard let e = candidates.max(by: { ($0.progressTime > 0 ? $0.progressTime : $0.time) < ($1.progressTime > 0 ? $1.progressTime : $1.time) }) else { return }
        let updatedAt: Double = {
            let ms = e.progressTime > 0 ? e.progressTime : e.time
            return ms > 10_000_000_000 ? Double(ms) / 1000 : Double(ms)
        }()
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
