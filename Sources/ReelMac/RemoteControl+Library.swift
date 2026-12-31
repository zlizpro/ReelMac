import AppKit
import Foundation
import GuoDuoKit

extension AppState {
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
