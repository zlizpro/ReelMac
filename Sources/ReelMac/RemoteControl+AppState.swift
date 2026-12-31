import AppKit
import Foundation
import GuoDuoKit

// MARK: - RemoteControlDelegate

extension AppState: RemoteControlDelegate {
    public func remoteStatus() -> [String: Any] {
        if let session = castSession { return castRemoteStatus(for: session) }
        let bridge = PlaybackRemoteBridge(engine: engine, catalog: catalog)
        bridge.preferredQuality = prefs.quality
        bridge.autoplayNext = prefs.autoplayNext
        bridge.speedLocked = prefs.speedLocked
        bridge.danmakuEnabled = prefs.danmakuEnabled
        var s = bridge.remoteStatus()
        // 遥控协议 episode 是 1 开始的集号（与 Android PlaybackControl 的 ep 对齐），不是 0 开始索引。
        if engine.state == .idle {
            s["episode"] = 0
        } else {
            s["episode"] = engine.meta.episodeNo > 0 ? engine.meta.episodeNo : engine.meta.episodeIndex + 1
        }
        let epIdx = engine.meta.episodeIndex
        if let d = playbackDetail, d.episodes.indices.contains(epIdx) {
            s["vid"] = d.episodes[epIdx].vid
        } else {
            s["vid"] = ""
        }
        s["rest"] = remoteResting()
        s["mergeEpisodes"] = prefs.mergeEpisodes
        s["singleLoop"] = prefs.singleLoop
        s["danmakuEnabled"] = danmakuSettings.enabled
        s["ambientLevel"] = prefs.ambientLevel
        s["clockMode"] = prefs.clockMode
        s["clockModeLabels"] = WatchCare.clockModeLabels
        s["videoFitMode"] = prefs.videoFitMode
        s["videoRotation"] = prefs.videoRotation
        let skipID = playbackDetail?.id ?? detail?.id ?? ""
        let skip = skipID.isEmpty ? nil : prefs.skipBySeries[skipID]
        s["skipIntro"] = skip?.introSeconds ?? 0
        s["skipOutro"] = skip?.outroSeconds ?? 0
        return s
    }

    public func remoteKey(_ key: String, phase: String) -> [String: Any] {
        if remoteResting() { return ["ok": false, "code": 423, "error": "休息时段"] }
        if castSession != nil {
            switch key {
            case "left": castEngine.skip(by: -10)
            case "right": castEngine.skip(by: 10)
            case "up": castEngine.setVolume(min(1, castEngine.volume + 0.1))
            case "down": castEngine.setVolume(max(0, castEngine.volume - 0.1))
            case "playpause": castEngine.togglePlayPause()
            case "ok":
                if phase == "down" {
                    okPressTask?.cancel()
                    if rateBeforeBoost == nil { rateBeforeBoost = castEngine.rate }
                    okPressTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        guard !Task.isCancelled else { return }
                        self.castEngine.setRate(2.0)
                        self.syncCastSnapshotNow()
                    }
                } else if phase == "up" || phase == "tap" {
                    let wasHeld = phase == "up" && okPressTask != nil && !okPressTask!.isCancelled && castEngine.rate > 1.5
                    okPressTask?.cancel()
                    okPressTask = nil
                    if wasHeld {
                        castEngine.setRate(rateBeforeBoost ?? 1.0)
                        rateBeforeBoost = nil
                    } else {
                        rateBeforeBoost = nil
                        castEngine.togglePlayPause()
                    }
                }
            case "back":
                stopCastPlayback()
                return ["ok": true]
            case "home":
                stopCastPlayback()
                remoteHomeAction()
                return ["ok": true]
            case "menu":
                return ["ok": true]
            default: break
            }
            syncCastSnapshotNow()
            return ["ok": true]
        }
        let playerActive = path.last?.isPlayer == true || isPlayerDetached
        switch key {
        case "up", "down", "left", "right":
            if playerActive && key == "left" { engine.skip(by: -10) }
            else if playerActive && key == "right" { engine.skip(by: 10) }
            else if playerActive && key == "up" { playEpisode(engine.meta.episodeIndex - 1, usePlaybackContext: true) }
            else if playerActive && key == "down" { playEpisode(engine.meta.episodeIndex + 1, usePlaybackContext: true) }
            else {
                NotificationCenter.default.post(name: .guoduoRemoteKey, object: nil,
                                                userInfo: ["key": key, "phase": phase])
            }
        case "ok":
            // 按住 OK 2 秒 2 倍速，松开恢复；短按由 RootView 处理选择
            if phase == "down" {
                okPressTask?.cancel()
                if rateBeforeBoost == nil { rateBeforeBoost = engine.rate }
                okPressTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard !Task.isCancelled else { return }
                    self.engine.setRate(2.0)
                }
            } else if phase == "up" || phase == "tap" {
                let wasHeld = phase == "up" && okPressTask != nil && !okPressTask!.isCancelled && engine.rate > 1.5
                okPressTask?.cancel()
                okPressTask = nil
                if wasHeld {
                    let restore = rateBeforeBoost ?? effectivePlaybackSpeed
                    rateBeforeBoost = nil
                    engine.setRate(restore)
                    syncMenuConfig()
                } else if playerActive {
                    rateBeforeBoost = nil
                    engine.togglePlayPause()
                } else {
                    rateBeforeBoost = nil
                    NotificationCenter.default.post(name: .guoduoRemoteKey, object: nil,
                                                   userInfo: ["key": "ok", "phase": "tap"])
                }
            }
        case "back":
            remoteBackAction()
        case "menu":
            if path.last?.isPlayer == true || isPlayerDetached {
                NotificationCenter.default.post(name: Notification.Name("com.guoduo.open.glass.panel"),
                                                object: nil, userInfo: ["panel": "more"])
            } else {
                goBack()
            }
        case "home":
            remoteHomeAction()
        case "playpause":
            remoteTogglePlay()
        default: break
        }
        return ["ok": true]
    }

    /// 手机遥控恢复播放/点播放时：若播放器路由已关闭但引擎仍保留媒体，先恢复播放器显示与主窗口，避免只出声不见画面。
    public func remoteTogglePlay() {
        let st = engine.state
        if st != .playing && st != .buffering && st != .loading {
            revealPlayerIfNeeded()
        }
        engine.togglePlayPause()
    }

    func revealPlayerIfNeeded() {
        let st = engine.state
        guard st != .idle, st != .failed else { return }
        if isPlayerDetached { return }
        if path.last?.isPlayer != true {
            let sid = playbackDetail?.id ?? detail?.id ?? engine.meta.seriesId
            if !sid.isEmpty { path = [.detail(sid), .player(sid)] }
        }
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            if let w = NSApp.windows.first(where: { $0.title.contains("幕客 · ReelMac") && !($0 is NSPanel) }) {
                NSApp.unhide(nil)
                if w.isMiniaturized { w.deminiaturize(nil) }
                w.makeKeyAndOrderFront(nil)
            }
        }
    }

    private func castRemoteStatus(for session: CastSessionInfo) -> [String: Any] {
        let e = castEngine
        let st = e.state
        let playing = st == .playing || st == .buffering || st == .paused || st == .ended || st == .failed
        return [
            "casting": true, "castSource": "DLNA",
            "error": e.errorMessage ?? "", "errorMessage": e.errorMessage ?? "",
            "id": "dlna-cast", "title": session.title, "cover": "",
            "episode": 0, "episodeCount": 0, "vid": "",
            "position": Int(e.currentTime * 1000), "duration": Int(e.duration * 1000),
            "buffered": e.duration > 0 ? Int(e.buffered / e.duration * 100) : 0,
            "speed": e.rate, "quality": "DLNA", "qualityKey": "dlna", "qualities": [],
            "speedLocked": false, "autoplay": false, "version": e.statusVersion,
            "ended": st == .ended,
            "paused": st == .paused || st == .idle,
            "loading": st == .loading || st == .buffering,
            "loadingElapsed": 0, "playing": playing,
            "rest": remoteResting(), "mergeEpisodes": false, "singleLoop": false,
            "danmakuEnabled": false, "ambientLevel": 0, "clockMode": 0,
            "clockModeLabels": WatchCare.clockModeLabels,
            "videoFitMode": prefs.videoFitMode, "videoRotation": prefs.videoRotation,
            "skipIntro": 0, "skipOutro": 0,
        ]
    }

    public func remoteControl(_ action: String, body: [String: Any]) -> [String: Any] {
        if castSession != nil {
            switch action {
            case "toggle": castEngine.togglePlayPause()
            case "play": castEngine.play()
            case "pause": castEngine.pause()
            case "retry": retryCastPlayback()
            case "seek":
                if let ms = body["position"] as? Int { castEngine.seek(to: Double(ms) / 1000.0) }
                else if let sec = body["seconds"] as? Double { castEngine.seek(to: sec) }
            case "forward": castEngine.skip(by: 10)
            case "rewind": castEngine.skip(by: -10)
            case "speed":
                if let rate = (body["speed"] as? NSNumber)?.floatValue { castEngine.setRate(rate) }
            case "boost":
                let on = body["enabled"] as? Bool ?? (castEngine.rate < 1.9)
                castEngine.setRate(on ? 2.0 : 1.0)
            case "fit":
                if let mode = body["mode"] as? Int { updatePrefs { $0.videoFitMode = mode } }
            case "rotation":
                if let deg = body["degrees"] as? Int { updatePrefs { $0.videoRotation = deg } }
            case "back": stopCastPlayback()
            case "home":
                stopCastPlayback()
                remoteHomeAction()
            case "next", "previous", "episodes", "comments", "menu", "quality", "skip",
                 "speedLock", "autoplay", "merge", "singleLoop", "single_loop",
                 "danmaku", "dm_on", "ambient", "clock":
                return ["ok": false, "error": "投屏中不支持该操作", "status": remoteStatus()]
            default: break
            }
            syncCastSnapshotNow()
            return ["ok": true, "status": remoteStatus()]
        }
        let bridge = PlaybackRemoteBridge(engine: engine, catalog: catalog)
        switch action {
        case "next":
            playEpisode(engine.meta.episodeIndex + 1, usePlaybackContext: true)
            revealPlayerIfNeeded()
        case "previous":
            playEpisode(engine.meta.episodeIndex - 1, usePlaybackContext: true)
            revealPlayerIfNeeded()
        case "quality":
            if let key = body["key"] as? String, let g = gears.first(where: { $0.definition == key }) {
                selectGear(g)
            }
        case "speedLock":
            if let on = body["enabled"] as? Bool { updatePrefs { $0.speedLocked = on } }
        case "autoplay":
            if let on = body["enabled"] as? Bool { updatePrefs { $0.autoplayNext = on } }
        case "merge":
            if let on = body["enabled"] as? Bool { setMergeEpisodes(on) }
        case "singleLoop", "single_loop":
            if let on = body["enabled"] as? Bool { updatePrefs { $0.singleLoop = on } }
        case "danmaku", "dm_on":
            if let on = body["enabled"] as? Bool { updatePrefs { $0.danmakuEnabled = on } }
        case "ambient":
            if let lv = body["level"] as? Int { updatePrefs { $0.ambientLevel = max(0, min(3, lv)) } }
        case "clock":
            if let mode = body["mode"] as? Int { updatePrefs { $0.clockMode = mode } }
        case "fit":
            if let mode = body["mode"] as? Int { updatePrefs { $0.videoFitMode = mode }; syncMenuConfig() }
        case "rotation":
            if let deg = body["degrees"] as? Int { updatePrefs { $0.videoRotation = deg }; syncMenuConfig() }
        case "skip":
            if let intro = body["intro"] as? Double, let outro = body["outro"] as? Double {
                updateSkipSettings(intro: intro, outro: outro)
            }
        case "back":
            remoteBackAction()
        case "retry":
            let idx = engine.meta.episodeIndex
            playEpisode(max(0, idx), startAtMs: Int64(engine.currentTime * 1000), usePlaybackContext: true)
            revealPlayerIfNeeded()
        case "toggle":
            remoteTogglePlay()
        case "play":
            revealPlayerIfNeeded()
            engine.play()
        case "pause":
            engine.pause()
        case "seek", "forward", "rewind", "speed", "boost":
            revealPlayerIfNeeded()
            _ = bridge.remoteControl(action, body: body)
        case "episodes", "comments", "menu":
            let panel = action == "episodes" ? "episodes" : (action == "comments" ? "comments" : "more")
            NotificationCenter.default.post(name: Notification.Name("com.guoduo.open.glass.panel"),
                                            object: nil, userInfo: ["panel": panel])
        case "home":
            remoteHomeAction()
        default:
            _ = bridge.remoteControl(action, body: body)
        }
        return ["ok": true, "status": remoteStatus()]
    }

    /// 手机遥控返回：无论内嵌还是独立播放，都要停播并清掉独立播放状态，避免留下僵死小窗。
    public func remoteBackAction() {
        if glassMenuOpen {
            glassMenuOpen = false
            NotificationCenter.default.post(name: Notification.Name("com.guoduo.close.glass.panel"), object: nil)
            return
        }
        if isPlayerDetached {
            engine.pause()
            isPlayerDetached = false
            autoDetachedCompact = false
            goBack()
            return
        }
        if path.last?.isPlayer == true { engine.pause() }
        goBack()
    }

    /// 手机遥控 Home：停播、清掉独立窗状态并回首页。
    public func remoteHomeAction() {
        engine.pause()
        if isPlayerDetached {
            isPlayerDetached = false
            autoDetachedCompact = false
        }
        selectTab(.home, autoDetachPlayer: false)
    }

    public func remoteDialogState() -> [String: Any]? {
        if !prefs.usageConsent {
            return [
                "id": "usage-consent",
                "kind": "confirm",
                "title": "使用须知",
                "message": "继续使用幕客前，请阅读并同意使用须知与隐私说明。",
                "actions": [
                    ["id": "accept", "title": "同意并继续", "primary": true],
                ],
            ]
        }
        if isResting {
            var msg = "已暂停播放，休息结束后可继续使用。"
            if let left = restSecondsLeft, left > 0 {
                msg = "距离休息结束还有 \(left / 60) 分 \(left % 60) 秒，已暂停播放。"
            }
            return [
                "id": "rest",
                "kind": "rest",
                "title": "休息时段",
                "message": msg,
                "actions": [],
            ]
        }
        if let st = coreRestartPrompt {
            let ver = st.readyVersion
            return [
                "id": "core-update-\(ver)",
                "kind": "update",
                "title": "Core 热更已就绪",
                "message": "幕客内核 \(ver) 已下载完成，重启幕客后生效。",
                "actions": [
                    ["id": "restart", "title": "立即重启", "primary": true],
                    ["id": "later", "title": "稍后", "primary": false],
                ],
            ]
        }
        return nil
    }

    public func remoteDialogAction(dialogId: String, action: String) -> [String: Any] {
        if dialogId == "usage-consent" {
            guard action == "accept" else { return ["ok": false, "error": "未知操作"] }
            updatePrefs { $0.usageConsent = true }
            Task { await start() }
            return ["ok": true]
        }
        if dialogId == "rest" {
            return ["ok": true, "info": "休息时段内仅支持查看，结束或调整设置后恢复"]
        }
        if dialogId.hasPrefix("core-update") {
            if action == "restart" {
                restartForCoreUpdate()
                return ["ok": true]
            }
            if action == "later" {
                snoozeCoreUpdate()
                return ["ok": true]
            }
            return ["ok": false, "error": "未知操作"]
        }
        return ["ok": false, "error": "弹窗已失效"]
    }
}

extension Notification.Name {
    public static let guoduoRemoteKey = Notification.Name("com.guoduomac.remote.key")
}

public extension AppRoute {
    var isPlayer: Bool {
        if case .player = self { return true }
        return false
    }
}
