import AppKit
import Foundation
import GuoDuoKit

extension AppState {
    public func remoteSettingsAll() -> [String: Any] {
        let qual = ["1080p", "720p", "540p", "480p", "360p"]
        let qIdx = qual.firstIndex(of: prefs.quality) ?? 1
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.3.1"
        func item(_ key: String, _ type: String, _ title: String, extra: [String: Any] = [:]) -> [String: Any] {
            var d: [String: Any] = ["key": key, "type": type, "title": title]
            for (k, v) in extra { d[k] = v }
            return d
        }
        func group(_ title: String, _ items: [[String: Any]]) -> [String: Any] {
            ["title": title, "foot": "", "items": items]
        }
        let groups: [[String: Any]] = [
            group("播放", [
                item("quality", "choice", "画质", extra: ["options": qual, "value": qIdx, "hint": ""]),
                item("autoplay", "toggle", "自动连播下一集", extra: ["value": prefs.autoplayNext, "hint": ""]),
                item("single_loop", "toggle", "单集循环", extra: ["value": prefs.singleLoop, "hint": ""]),
                item("speedlock", "toggle", "倍速锁定", extra: ["value": prefs.speedLocked, "hint": ""]),
                item("home_preview", "toggle", "首页自动预览", extra: ["value": prefs.homePreview, "hint": ""]),
            ]),
            group("弹幕", [
                item("dm_on", "toggle", "弹幕", extra: ["value": prefs.danmakuEnabled, "hint": ""]),
            ]),
            group("关怀与休息", [
                item("care_remind", "toggle", "久看提醒", extra: ["value": prefs.careRemindOn, "hint": ""]),
                item("clock_mode", "choice", "时钟显示",
                     extra: ["options": WatchCare.clockModeLabels, "value": prefs.clockMode, "hint": ""]),
                item("rest_on", "toggle", "休息时段", extra: ["value": prefs.restOn, "hint": ""]),
                item("rest_range", "range", "休息时间",
                     extra: ["start": prefs.restStart, "end": prefs.restEnd, "hint": ""]),
                item("rest_warn", "choice", "结束前提醒",
                     extra: ["options": ["关闭", "30 秒", "1 分钟", "2 分钟", "5 分钟"],
                             "value": [0, 30, 60, 120, 300].firstIndex(of: prefs.restWarnSeconds) ?? 2,
                             "hint": ""]),
            ]),
            group("账号", [
                item("account_menu", "menu", "账号管理",
                     extra: ["text": isLoggedIn ? (meInfo?.profile?.name ?? "已登录") : "未登录",
                             "facts": [["账号数", "\(accounts.count)"]],
                             "actions": accountActionsForRemote()]),
            ]),
            group("这台电视", [
                item("tv_name", "input", "设备名称",
                     extra: ["text": auth.tvName, "placeholder": "输入电视名称"]),
                item("remote_password", "input", "遥控密码",
                     extra: ["text": auth.hasPassword ? "已设置" : "未设置",
                             "placeholder": auth.hasPassword ? "输入新密码（留空清除）" : "设置遥控密码（留空清除）"]),
                item("remote_url", "info", "遥控地址", extra: ["text": remoteAddressText]),
                item("pair_qr", "action", "显示手机遥控二维码", extra: ["confirm": "将在电视上打开遥控二维码。"]),
            ]),
            group("外观", [
                item("theme", "choice", "主题",
                     extra: ["options": ThemeMode.allCases.map { $0.label },
                             "value": themeMode.rawValue, "hint": ""]),
                item("ambient_level", "choice", "环境光",
                     extra: ["options": ["关", "弱", "中", "强"],
                             "value": prefs.ambientLevel, "hint": ""]),
            ]),
            group("下载", [
                item("downloads", "menu", "下载任务", extra: ["text": "查看与管理", "hint": "手机远程控制电视下载"]),
            ]),
            group("数据", [
                item("history_clear", "action", "清空观看历史",
                     extra: ["confirm": "将清空电视上的观看历史。"]),
                item("cache_clear", "action", "清理缓存",
                     extra: ["confirm": "将清理封面与页面缓存。"]),
            ]),
            group("关于", [
                item("about", "menu", "关于幕客",
                     extra: ["text": version, "hint": "", "actions": [], "facts": []]),
            ]),
        ]
        return ["groups": groups]
    }

    public func remoteSettingsSet(key: String, value: Any) -> [String: Any] {
        let qual = ["1080p", "720p", "540p", "480p", "360p"]
        switch key {
        case "remoteOn":
            if let v = value as? Bool { auth.remoteOn = v }
        case "remote_password":
            if let v = value as? String {
                if v.isEmpty { auth.clearPassword() } else { try? auth.setPassword(v) }
            }
        case "tvName", "tv_name":
            if let v = value as? String { auth.tvName = v; remote.refreshServiceName() }
        case "quality":
            if let idx = value as? Int, qual.indices.contains(idx) {
                updatePrefs { $0.quality = qual[idx] }
            } else if let v = value as? String, qual.contains(v) {
                updatePrefs { $0.quality = v }
            }
        case "autoplay", "autoplay_next":
            if let v = value as? Bool { updatePrefs { $0.autoplayNext = v } }
        case "single_loop":
            if let v = value as? Bool { updatePrefs { $0.singleLoop = v } }
        case "speedlock", "speedLock":
            if let v = value as? Bool { updatePrefs { $0.speedLocked = v } }
        case "dm_on", "danmaku":
            if let v = value as? Bool { updatePrefs { $0.danmakuEnabled = v } }
        case "theme", "themeMode":
            if let v = value as? Int, let mode = ThemeMode(rawValue: v) {
                themeMode = mode
                updatePrefs { $0.themeMode = mode.rawValue }
            }
        case "home_preview":
            if let v = value as? Bool { updatePrefs { $0.homePreview = v }; if !v { preview.cancel() } }
        case "care_remind":
            if let v = value as? Bool { updatePrefs { $0.careRemindOn = v } }
        case "clock_mode", "clockMode":
            if let v = value as? Int { updatePrefs { $0.clockMode = v } }
        case "ambient_level", "ambientLevel":
            if let v = value as? Int { updatePrefs { $0.ambientLevel = v } }
        case "rest_on", "restOn":
            if let v = value as? Bool { updatePrefs { $0.restOn = v } }
        case "restStart", "rest_start":
            if let v = value as? Int { updatePrefs { $0.restStart = ((v % 1440) + 1440) % 1440 } }
        case "restEnd", "rest_end":
            if let v = value as? Int { updatePrefs { $0.restEnd = ((v % 1440) + 1440) % 1440 } }
        case "rest_warn_s":
            if let v = value as? Int { updatePrefs { $0.restWarnSeconds = v } }
        case "rest_warn":
            if let v = value as? Int {
                let opts = [0, 30, 60, 120, 300]
                let idx = max(0, min(v, opts.count - 1))
                updatePrefs { $0.restWarnSeconds = opts[idx] }
            }
        case "rest_range":
            if let s = value as? String {
                let parts = s.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                if parts.count == 2 {
                    let start = ((parts[0] % 1440) + 1440) % 1440
                    let end = ((parts[1] % 1440) + 1440) % 1440
                    updatePrefs { $0.restStart = start; $0.restEnd = end }
                }
            }
        case "cache_clear":
            if let v = value as? Bool, v {
                PageCache.cleanup()
                showNotice("缓存已清理")
            }
        case "pair_qr":
            if let v = value as? Bool, v { RemoteQRWindowController.shared.show(state: self) }
        case "history_clear":
            _ = remoteClearHistory()
        default:
            break
        }
        return remoteSettingsAll()
    }

    public func remoteResting() -> Bool { isResting }

    private func accountActionsForRemote() -> [[String: Any]] {
        let activeId = meInfo?.accountId ?? ""
        var acts: [[String: Any]] = accounts.map { acc in
            [
                "key": "switch_account",
                "id": acc.id,
                "title": (acc.name ?? "红果用户") + (acc.id == activeId ? "（当前）" : ""),
            ]
        }
        if isLoggedIn {
            acts.append(["key": "login_account", "title": "登录 / 添加红果账号"])
            acts.append(["key": "logout", "title": "退出当前账号",
                         "confirm": "退出后手机和电视都会回到未登录状态，确定？"])
        } else {
            acts.append(["key": "login_account", "title": "登录红果账号"])
        }
        return acts
    }
}
