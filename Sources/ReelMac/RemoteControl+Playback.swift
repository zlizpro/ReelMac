import AppKit
import Foundation
import GuoDuoKit

extension AppState {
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
}
