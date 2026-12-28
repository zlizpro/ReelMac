import AVFoundation
import CoreAudio
import Foundation

/// 遥控服务与 App 主框架之间的桥接。
/// Step 5 的主框架可替换默认实现，接管方向键焦点导航、弹窗与页面跳转。
@MainActor
public protocol RemoteControlDelegate: AnyObject {
    func remoteStatus() -> [String: Any]
    func remoteKey(_ key: String, phase: String) -> [String: Any]
    func remoteControl(_ action: String, body: [String: Any]) -> [String: Any]
    func remoteInput(text: String, submit: Bool) -> Bool
    func remotePlay(id: String, index: Int, resume: Bool, cover: String) throws
    func remoteFavorite(id: String, enabled: Bool, cover: String, title: String) throws
    func remoteQualities() -> [[String: Any]]
    func remoteQualityKey() -> String
    func remoteSpeedLocked() -> Bool
    func remoteSettingsAll() -> [String: Any]
    func remoteSettingsSet(key: String, value: Any) -> [String: Any]
    func remoteResting() -> Bool
    func remoteRestUntilText() -> String?
    func remoteVolumeState() -> [String: Any]
    func remoteAdjustVolume(_ key: String) -> [String: Any]
    // 手机页内容扩展（书架/预约/资料/清历史）；默认空实现，AppState 接管。
    func remoteLibrary(kind: String, offset: Int) -> [String: Any]
    func remoteLibraryOverlay(id: String, item: [String: Any]) -> [String: Any]
    func remoteProfile() -> [String: Any]
    func remoteReservations() -> [String: Any]
    func remoteClearHistory() -> Int
    func remoteDialogState() -> [String: Any]?
    func remoteDialogAction(dialogId: String, action: String) -> [String: Any]
    func remoteReservation(id: String, add: Bool) -> [String: Any]
    func remoteIsReserved(id: String) -> Bool
    func remoteAccounts() -> [[String: Any]]
    func remoteAccountSwitch(id: String) async -> [String: Any]
    func remoteLogout() async -> [String: Any]
    func remoteDownloads() -> [[String: Any]]
    func remoteDownloadAction(id: String, action: String) async -> [String: Any]
    func remoteSendComment(id: String, vid: String, text: String, images: [[String: Any]]) async -> [String: Any]
    func remoteSendDanmaku(id: String, vid: String, text: String, offsetMs: Int64) async -> [String: Any]
    func remoteCommentLike(commentId: String, liked: Bool) async -> [String: Any]
    func remoteReviewLike(bookId: String, commentId: String, liked: Bool) async -> [String: Any]
    func remoteCommentReply(id: String, vid: String, commentId: String, text: String, images: [[String: Any]]) async -> [String: Any]
    func remoteCommentUpload(name: String, mime: String, data: String) async -> [String: Any]
    func remoteSendReview(id: String, text: String, score: Int) async -> [String: Any]
    func remoteDownloadAdd(id: String, scope: String, index: Int) async -> [String: Any]
    func remoteDownloadMerge(seriesId: String, outputName: String) async -> [String: Any]
    func remotePhoneSendCode(phone: String) async -> [String: Any]
    func remotePhoneLogin(phone: String, code: String, sessionId: String) async -> [String: Any]
}

public extension RemoteControlDelegate {
    func remoteLibrary(kind: String, offset: Int) -> [String: Any] {
        ["items": [], "offset": offset, "more": false, "total": 0]
    }
    func remoteLibraryOverlay(id: String, item: [String: Any]) -> [String: Any] { item }
    func remoteProfile() -> [String: Any] {
        ["loggedIn": false, "name": "", "avatar": "", "signature": "",
         "history": 0, "favorites": 0]
    }
    func remoteReservations() -> [String: Any] {
        ["items": [], "total": 0, "onlineTotal": 0, "offlineTotal": 0]
    }
    func remoteClearHistory() -> Int { 0 }
    func remoteDialogState() -> [String: Any]? { nil }
    func remoteDialogAction(dialogId: String, action: String) -> [String: Any] {
        ["ok": false, "error": "当前没有可操作的弹窗"]
    }
    func remoteReservation(id: String, add: Bool) -> [String: Any] {
        ["ok": false, "error": "预约功能不可用"]
    }
    func remoteIsReserved(id: String) -> Bool { false }
    func remoteAccounts() -> [[String: Any]] { [] }
    func remoteAccountSwitch(id: String) async -> [String: Any] { ["ok": false, "error": "账号切换不可用"] }
    func remoteLogout() async -> [String: Any] { ["ok": false, "error": "账号退出不可用"] }
    func remoteDownloads() -> [[String: Any]] { [] }
    func remoteDownloadAction(id: String, action: String) async -> [String: Any] { ["ok": false, "error": "下载控制不可用"] }
    func remoteSendComment(id: String, vid: String, text: String, images: [[String: Any]]) async -> [String: Any] { ["ok": false, "error": "评论不可用"] }
    func remoteSendDanmaku(id: String, vid: String, text: String, offsetMs: Int64) async -> [String: Any] { ["ok": false, "error": "弹幕不可用"] }
    func remoteCommentLike(commentId: String, liked: Bool) async -> [String: Any] { ["ok": false, "error": "评论点赞不可用"] }
    func remoteReviewLike(bookId: String, commentId: String, liked: Bool) async -> [String: Any] { ["ok": false, "error": "剧评点赞不可用"] }
    func remoteCommentReply(id: String, vid: String, commentId: String, text: String, images: [[String: Any]]) async -> [String: Any] { ["ok": false, "error": "回复不可用"] }
    func remoteCommentUpload(name: String, mime: String, data: String) async -> [String: Any] { ["ok": false, "error": "图片上传不可用"] }
    func remoteSendReview(id: String, text: String, score: Int) async -> [String: Any] { ["ok": false, "error": "剧评发送不可用"] }
    func remoteDownloadAdd(id: String, scope: String, index: Int) async -> [String: Any] { ["ok": false, "error": "下载添加不可用"] }
    func remoteDownloadMerge(seriesId: String, outputName: String) async -> [String: Any] { ["ok": false, "error": "整剧合并不可用"] }
    func remotePhoneSendCode(phone: String) async -> [String: Any] { ["ok": false, "error": "登录不可用"] }
    func remotePhoneLogin(phone: String, code: String, sessionId: String) async -> [String: Any] { ["ok": false, "error": "登录不可用"] }
}

/// 默认桥接：直接操作 PlaybackEngine，并用 CoreAudio 读写系统输出音量。
/// 主窗口存在时由 AppState 接管以补齐导航与设置。
@MainActor
open class PlaybackRemoteBridge: RemoteControlDelegate {
    public weak var engine: PlaybackEngine?
    public var catalog: CatalogService?
    public var autoplayNext = true
    public var preferredQuality = "720p"
    public var speedLocked = false
    public var danmakuEnabled = true
    private static var lastNonMutedVolume: Float?

    public init(engine: PlaybackEngine? = nil, catalog: CatalogService? = nil) {
        self.engine = engine
        self.catalog = catalog
    }

    open func remoteStatus() -> [String: Any] {
        let e = engine
        let st = e?.state
        let playing = e != nil && (st == .playing || st == .buffering || st == .paused || st == .ended || st == .failed)
        let current = e?.currentGear
        return [
            "error": e?.errorMessage ?? "",
            "errorMessage": e?.errorMessage ?? "",
            "id": e?.meta.seriesId ?? "",
            "title": e?.meta.title ?? "未在播放",
            "cover": e?.meta.cover ?? "",
            "episode": e?.meta.episodeIndex ?? 0,
            "position": Int((e?.currentTime ?? 0) * 1000),
            "duration": Int((e?.duration ?? 0) * 1000),
            "buffered": e?.duration ?? 0 > 0 ? Int((e?.buffered ?? 0) / (e?.duration ?? 1) * 100) : 0,
            "speed": e?.rate ?? 1.0,
            "quality": current?.definition ?? "720P",
            "qualityKey": remoteQualityKey(),
            "qualities": remoteQualities(),
            "speedLocked": speedLocked,
            "autoplay": autoplayNext,
            "version": e?.statusVersion ?? 1,
            "ended": e?.state == .ended,
            "paused": e == nil || e?.state == .paused || e?.state == .idle,
            "loading": e?.state == .buffering,
            "loadingElapsed": 0,
            "playing": playing,
        ]
    }

    open func remoteKey(_ key: String, phase: String) -> [String: Any] {
        guard let e = engine else { return ["ok": true] }
        Task { @MainActor in
            switch key {
            case "playpause": e.togglePlayPause()
            case "ok":
                if phase == "down" {
                    e.setRate(2.0)
                } else if phase == "up" {
                    e.setRate(1.0)
                } else {
                    e.togglePlayPause()
                }
            case "left": e.skip(by: -10)
            case "right": e.skip(by: 10)
            case "up": e.setVolume(min(1, e.volume + 0.1))
            case "down": e.setVolume(max(0, e.volume - 0.1))
            case "back", "menu", "home": e.pause()
            default: break
            }
        }
        return ["ok": true]
    }

    open func remoteControl(_ action: String, body: [String: Any]) -> [String: Any] {
        guard let e = engine else { return ["ok": true] }
        Task { @MainActor in
            switch action {
            case "toggle": e.togglePlayPause()
            case "play": e.play()
            case "pause": e.pause()
            case "seek":
                if let ms = body["position"] as? Int {
                    e.seek(to: Double(ms) / 1000.0)
                } else if let sec = body["seconds"] as? Double {
                    e.seek(to: sec)
                }
            case "forward": e.skip(by: 10)
            case "rewind": e.skip(by: -10)
            case "speed":
                if let rate = (body["speed"] as? NSNumber)?.floatValue { e.setRate(rate) }
            case "boost":
                let on = body["enabled"] as? Bool ?? (e.rate < 1.9)
                e.setRate(on ? 2.0 : 1.0)
            case "home": e.pause()
            default: break
            }
        }
        return remoteStatus()
    }

    open func remoteInput(text: String, submit: Bool) -> Bool { false }
    open func remotePlay(id: String, index: Int, resume: Bool, cover: String) throws {}
    open func remoteFavorite(id: String, enabled: Bool, cover: String, title: String) throws {}

    open func remoteQualities() -> [[String: Any]] {
        (engine?.availableGears ?? []).map {
            ["key": $0.definition ?? "", "label": $0.label, "width": $0.shortSide]
        }
    }

    open func remoteQualityKey() -> String { preferredQuality }
    open func remoteSpeedLocked() -> Bool { speedLocked }

    open func remoteSettingsAll() -> [String: Any] {
        ["remoteOn": RemoteAuth.shared.remoteOn,
         "needPassword": RemoteAuth.shared.hasPassword,
         "autoplay_next": autoplayNext,
         "quality": preferredQuality,
         "danmaku": danmakuEnabled]
    }

    open func remoteSettingsSet(key: String, value: Any) -> [String: Any] {
        switch key {
        case "remoteOn":
            if let v = value as? Bool { RemoteAuth.shared.remoteOn = v }
        case "remote_password":
            if let v = value as? String {
                if v.isEmpty { RemoteAuth.shared.clearPassword() }
                else { try? RemoteAuth.shared.setPassword(v) }
            }
        case "autoplay_next":
            if let v = value as? Bool { autoplayNext = v }
        case "quality":
            if let v = value as? String { preferredQuality = v }
        case "danmaku":
            if let v = value as? Bool { danmakuEnabled = v }
        default: break
        }
        return ["ok": true, "settings": remoteSettingsAll()]
    }

    open func remoteResting() -> Bool { false }
    open func remoteRestUntilText() -> String? { nil }

    // MARK: - CoreAudio 系统音量（对应 Android AudioManager.adjustStreamVolume）

    open func remoteVolumeState() -> [String: Any] {
        var result: [String: Any] = ["ok": true, "volume": 50, "max": 100, "muted": false]
        let dev = Self.defaultOutputDevice()
        guard dev != 0 else { return result }
        if var addr = Self.volumeAddress(dev) {
            var vol: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &vol) == noErr {
                result["volume"] = Int(round(vol * 100))
            }
        }
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
        if AudioObjectHasProperty(dev, &muteAddr) {
            var mute: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(dev, &muteAddr, 0, nil, &size, &mute) == noErr {
                result["muted"] = mute != 0
            }
        }
        return result
    }

    open func remoteAdjustVolume(_ key: String) -> [String: Any] {
        let dev = Self.defaultOutputDevice()
        if dev != 0, var addr = Self.volumeAddress(dev) {
            var vol: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &vol) == noErr {
                if key == "vol_up" || key == "vol_down" {
                    if key == "vol_up" { vol = min(1, vol + 0.05) }
                    else { vol = max(0, vol - 0.05) }
                    AudioObjectSetPropertyData(dev, &addr, 0, nil, size, &vol)
                    if vol > 0.001 { Self.lastNonMutedVolume = vol }
                } else if key == "mute" {
                    var muteAddr = AudioObjectPropertyAddress(
                        mSelector: kAudioDevicePropertyMute,
                        mScope: kAudioDevicePropertyScopeOutput,
                        mElement: kAudioObjectPropertyElementMain)
                    if AudioObjectHasProperty(dev, &muteAddr) {
                        var mute: UInt32 = 0
                        var msize = UInt32(MemoryLayout<UInt32>.size)
                        if AudioObjectGetPropertyData(dev, &muteAddr, 0, nil, &msize, &mute) == noErr {
                            mute = (mute == 0) ? 1 : 0
                            AudioObjectSetPropertyData(dev, &muteAddr, 0, nil, msize, &mute)
                        }
                    } else if vol > 0.001 {
                        Self.lastNonMutedVolume = vol
                        vol = 0
                        AudioObjectSetPropertyData(dev, &addr, 0, nil, size, &vol)
                    } else {
                        vol = min(1, max(0.05, Self.lastNonMutedVolume ?? 0.5))
                        AudioObjectSetPropertyData(dev, &addr, 0, nil, size, &vol)
                        Self.lastNonMutedVolume = vol
                    }
                }
            }
        }
        return remoteVolumeState()
    }

    /// 优先 VirtualMainVolume（系统混音器），不支持时退回输出设备第 1 声道标量音量。
    private static func volumeAddress(_ dev: AudioObjectID) -> AudioObjectPropertyAddress? {
        let candidates = [
            AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                       mScope: kAudioDevicePropertyScopeOutput,
                                       mElement: kAudioObjectPropertyElementMain),
            AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                       mScope: kAudioDevicePropertyScopeOutput,
                                       mElement: 1),
        ]
        for candidate in candidates {
            var addr = candidate
            if AudioObjectHasProperty(dev, &addr) { return addr }
        }
        return nil
    }

    private static func defaultOutputDevice() -> AudioObjectID {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var dev: AudioObjectID = 0
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev)
        return dev
    }
}
