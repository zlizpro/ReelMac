import AppKit
import Foundation
import GuoDuoKit

extension AppState {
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
    var hasLivePlayback: Bool {
        switch engine.state {
        case .loading, .playing, .paused, .buffering: return true
        default: return false
        }
    }

    func detachEmbeddedPlayerForBrowsing(to tab: MainTab) {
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
}
