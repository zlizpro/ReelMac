import AppKit
import Foundation

/// 一条已解析完的遥控 HTTP 请求（TCP 层构造，纯值类型，方便单测）。
public struct RemoteHTTPRequest {
    public var method: String
    public var path: String
    public var query: [String: String]
    public var headers: [String: String]
    public var body: [String: Any]

    public init(method: String = "GET", path: String, query: [String: String] = [:],
                headers: [String: String] = [:], body: [String: Any] = [:]) {
        self.method = method
        self.path = path
        self.query = query
        self.headers = headers
        self.body = body
    }
}

/// 遥控 HTTP 路由：纯函数（不碰 NWConnection），RemoteService 只负责收发。
/// 契约与 Android 版 LocalService 一致；响应为 (状态码, MIME, body, Set-Cookie?)。
public struct RemoteRouter {
    public let auth: RemoteAuth
    public let bridge: RemoteControlDelegate
    public let catalog: CatalogProviding?
    public let port: Int
    /// App 不在前台（或无可见窗口）时把 App 叫到前台；返回 true 表示这次按键已被激活消费。
    public let activateAppIfNeeded: @MainActor () -> Bool
    /// 其他片源（西饭 / 河马）搜索入口；默认走 OtherSources.shared，测试可注入桩。
    public let otherSearch: (String, Int) async -> [Series]

    public init(auth: RemoteAuth, bridge: RemoteControlDelegate, catalog: CatalogProviding? = nil,
                port: Int = 8765,
                activateAppIfNeeded: @escaping @MainActor () -> Bool = RemoteRouter.activateAppIfNeeded,
                otherSearch: @escaping (String, Int) async -> [Series] = { keyword, page in
                    await OtherSources.shared.searchOtherSources(keyword: keyword, page: page)
                }) {
        self.auth = auth
        self.bridge = bridge
        self.catalog = catalog
        self.port = port
        self.activateAppIfNeeded = activateAppIfNeeded
        self.otherSearch = otherSearch
    }

    /// 默认唤前台实现：App 不在前台（或无可见窗口）时把主窗口叫出来。
    @MainActor
    public static func activateAppIfNeeded() -> Bool {
        let noVisible = NSApp.windows.allSatisfy { !$0.isVisible }
        guard !NSApp.isActive || NSApp.isHidden || noVisible else { return false }
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        let target = NSApp.windows.first(where: { $0.title.contains("幕客 · ReelMac") && !$0.title.contains("独立播放器") })
            ?? NSApp.windows.first(where: { $0.isVisible })
        if target?.isMiniaturized == true { target?.deminiaturize(nil) }
        target?.makeKeyAndOrderFront(nil)
        return true
    }


    @MainActor
    public func route(_ req: RemoteHTTPRequest) async -> (Int, String, Data, String?) {
        let path = req.path
        let cookie = req.headers["cookie"]
        let authorization = req.headers["authorization"]
        let bridge = self.bridge

        // 静态遥控页，原样复用 Android 版 companion.html
        if path == "/" || path == "/index.html" || path == "/%23remote" || path == "/%23search" {
            let html = (try? String(contentsOf: Self.companionURL(), encoding: .utf8)) ?? ""
            var page = html.replacingOccurrences(of: "__TV_SESSION__", with: auth.issueToken())
            // 兼容旧二维码：/%23remote、/%23search 被编码成路径时，在页面脚本运行前还原成 hash。
            if path.hasPrefix("/%23") {
                let hash = String(path.dropFirst(4))
                let fix = "<head><script>try{history.replaceState(null,'','/#\(hash)')}catch(e){location.hash='#\(hash)'}</script>"
                page = page.replacingOccurrences(of: "<head>", with: fix)
            }
            return (200, "text/html; charset=utf-8", Data(page.utf8), nil)
        }
        if path == "/manifest.webmanifest" {
            let m = "{\"name\":\"幕客遥控\",\"short_name\":\"幕客\",\"start_url\":\"/\",\"display\":\"standalone\",\"background_color\":\"#0f0f12\",\"theme_color\":\"#0f0f12\",\"icons\":[{\"src\":\"/reelmac-icon.png\",\"sizes\":\"512x512\",\"type\":\"image/png\",\"purpose\":\"any\"}]}"
            return (200, "application/manifest+json", Data(m.utf8), nil)
        }
        // 评论表情（与 Android 版同一套资源）
        if path.hasPrefix("/emoji/"), path.hasSuffix(".webp"), path.count <= 16 {
            let mid = path.dropFirst("/emoji/".count).dropLast(".webp".count)
            if let url = Self.emojiURL(String(mid)), let data = try? Data(contentsOf: url) {
                return (200, "image/webp", data, nil)
            }
            return (404, "text/plain", Data("emoji unavailable".utf8), nil)
        }
        if path == "/app-icon.png" || path == "/reelmac-icon.png" || path == "/guoduo-icon.png" || path == "/brand-logo-v2.webp" {
            if let data = try? Data(contentsOf: Self.iconURL()) {
                return (200, "image/png", data, nil)
            }
            return (404, "text/plain", Data("icon unavailable".utf8), nil)
        }

        // 免鉴权：页面门禁状态
        if path == "/api/remote/state" {
            let authorized = auth.allowed(cookieHeader: cookie, authorization: authorization)
            var r: [String: Any] = [
                "on": auth.remoteOn,
                "needPassword": auth.hasPassword,
                "authorized": authorized,
                "rest": bridge.remoteResting(),
            ]
            if let until = bridge.remoteRestUntilText() { r["restUntil"] = until }
            if authorized, let dialog = bridge.remoteDialogState(), !dialog.isEmpty {
                r["dialog"] = dialog
            }
            return Self.jsonResponse(200, r)
        }
        if path == "/api/pair/info" {
            let r: [String: Any] = [
                "app": "guoduo-tv", "api": 1,
                "id": auth.tvId, "name": auth.tvName,
                "model": "Mac", "version": (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0", "port": port,
                "remoteOn": auth.remoteOn, "needPassword": auth.hasPassword,
                "bound": auth.allowed(cookieHeader: cookie, authorization: authorization),
            ]
            return Self.jsonResponse(200, r)
        }
        if path == "/api/pair/bind" && req.method == "POST" {
            guard auth.remoteOn else { return Self.jsonResponse(403, ["error": "手机遥控已关闭", "remoteOff": true]) }
            if auth.hasPassword {
                let result = auth.login(password: req.body["password"] as? String ?? "")
                guard result.ok else {
                    let msg = result.locked ? "密码错误次数过多，请 \(result.waitSeconds) 秒后再试" : "遥控密码不正确"
                    return Self.jsonResponse(result.locked ? 429 : 403, ["error": msg, "needPassword": true])
                }
            }
            let token = auth.issueToken()
            return Self.jsonResponse(200, ["ok": true, "token": token, "id": auth.tvId, "name": auth.tvName],
                                RemoteAuth.setCookie(token))
        }
        if path == "/api/remote/login" && req.method == "POST" {
            guard auth.remoteOn else { return Self.jsonResponse(403, ["error": "手机遥控已关闭", "remoteOff": true]) }
            if !auth.hasPassword { return Self.jsonResponse(200, ["ok": true]) }
            let result = auth.login(password: req.body["password"] as? String ?? "")
            guard result.ok else {
                let msg = result.locked ? "密码错误次数过多，请 \(result.waitSeconds) 秒后再试" : "密码不正确"
                return Self.jsonResponse(result.locked ? 429 : 403, ["error": msg, "needPassword": true])
            }
            return Self.jsonResponse(200, ["ok": true], result.cookie)
        }

        // 门禁
        guard path.hasPrefix("/api/") else { return Self.jsonResponse(404, ["error": "页面不存在"]) }
        guard auth.remoteOn else { return Self.jsonResponse(403, ["error": "手机遥控已在电视上关闭", "remoteOff": true]) }
        guard auth.allowed(cookieHeader: cookie, authorization: authorization) else {
            return Self.jsonResponse(401, ["error": "请先输入电视上设置的遥控密码", "needPassword": true])
        }
        let renew = auth.renewCookie(cookie)
        if path == "/api/remote/dialog" && req.method == "POST" {
            let dialogId = req.body["id"] as? String ?? ""
            let action = req.body["action"] as? String ?? ""
            var out = bridge.remoteDialogAction(dialogId: dialogId, action: action)
            out["dialog"] = bridge.remoteDialogState() ?? NSNull()
            return Self.jsonResponse((out["ok"] as? Bool) == true ? 200 : 400, out, renew)
        }
        if bridge.remoteResting() && path != "/api/status" && path != "/api/remote/dialog" {
            return Self.jsonResponse(423, ["error": "休息时段内暂不可用", "rest": true])
        }

        // 内容与播放控制
        let (code, obj): (Int, [String: Any])
        switch path {
        case "/api/status":
            var s = bridge.remoteStatus()
            s["rest"] = bridge.remoteResting()
            (code, obj) = (200, s)

        case "/api/remote/key" where req.method == "POST":
            let key = req.body["key"] as? String ?? ""
            let phase = req.body["phase"] as? String ?? "tap"
            // 兼容遥控协议：App 不在前台（或无可见窗口）时，第一下按键只把 App 叫到前台并返回 opened:true。
            if activateAppIfNeeded() {
                (code, obj) = (200, ["ok": true, "opened": true])
            } else if ["vol_up", "vol_down", "mute"].contains(key) {
                (code, obj) = (200, bridge.remoteAdjustVolume(key))
            } else {
                (code, obj) = (200, bridge.remoteKey(key, phase: phase))
            }

        case "/api/control" where req.method == "POST":
            let action = req.body["action"] as? String ?? ""
            let allowed = ["toggle", "play", "pause", "seek", "next", "previous", "forward", "rewind",
                           "back", "episodes", "comments", "menu", "boost", "home", "speed", "quality",
                           "speedLock", "autoplay", "retry"]
            if allowed.contains(action) {
                (code, obj) = (200, bridge.remoteControl(action, body: req.body))
            } else {
                (code, obj) = (400, ["error": "未知操作"])
            }

        case "/api/remote/input" where req.method == "POST":
            let ok = bridge.remoteInput(text: req.body["text"] as? String ?? "",
                                        submit: req.body["submit"] as? Bool ?? false)
            (code, obj) = (200, ["ok": ok])

        case "/api/remote/volume":
            if req.method == "POST", let key = req.body["key"] as? String {
                (code, obj) = (200, bridge.remoteAdjustVolume(key))
            } else {
                (code, obj) = (200, bridge.remoteVolumeState())
            }

        case "/api/tv/settings":
            if req.method == "POST" {
                let key = req.body["key"] as? String ?? ""
                (code, obj) = (200, bridge.remoteSettingsSet(key: key, value: req.body["value"] as Any))
            } else {
                (code, obj) = (200, bridge.remoteSettingsAll())
            }

        case "/api/playback/diagnostics":
            let s = bridge.remoteStatus()
            (code, obj) = (200, ["state": (s["paused"] as? Bool) == true ? "paused" : "playing",
                                 "error": s["error"] ?? "", "quality": s["quality"] ?? "",
                                 "paused": (s["paused"] as? Bool) ?? true])

        default:
            if let catalog = catalog {
                (code, obj) = await RemoteContentAPI.handle(path: path, method: req.method,
                                                      query: req.query, body: req.body,
                                                      catalog: catalog, bridge: bridge,
                                                      otherSearch: otherSearch)
            } else {
                (code, obj) = (404, ["error": "页面不存在"])
            }
        }
        return Self.jsonResponse(code, obj, renew)
    }

    // MARK: - 工具

    private static func jsonResponse(_ code: Int, _ obj: [String: Any], _ setCookie: String? = nil)
        -> (Int, String, Data, String?) {
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [])) ?? Data("{}".utf8)
        return (code, "application/json; charset=utf-8", data, setCookie)
    }

    static func reason(_ code: Int) -> String {
        switch code {
        case 200: return "OK"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 423: return "Locked"
        case 429: return "Too Many Requests"
        default: return "Internal Server Error"
        }
    }

    static func companionURL() -> URL {
        // 打包成 .app 时优先读 Contents/Resources；swift build 直接运行时退回 SwiftPM 资源包。
        if let main = Bundle.main.url(forResource: "companion", withExtension: "html") {
            return main
        }
        if let module = Bundle.module.url(forResource: "companion", withExtension: "html", subdirectory: "Resources") {
            return module
        }
        return URL(fileURLWithPath: "/tmp/guoduo-tv-inspect/res/raw/companion.html")
    }

    static func emojiURL(_ number: String) -> URL? {
        guard number.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let name = "comment_emoji_\(number)"
        if let main = Bundle.main.url(forResource: name, withExtension: "webp", subdirectory: "emoji") {
            return main
        }
        if let module = Bundle.module.url(forResource: name, withExtension: "webp", subdirectory: "emoji") {
            return module
        }
        // SwiftPM 资源包里的实际目录是 Resources/emoji（非 .app 直跑时走这条）
        if let module = Bundle.module.url(forResource: name, withExtension: "webp", subdirectory: "Resources/emoji") {
            return module
        }
        return nil
    }

    static func iconURL() -> URL {
        if let main = Bundle.main.url(forResource: "app-icon", withExtension: "png") {
            return main
        }
        if let module = Bundle.module.url(forResource: "app-icon", withExtension: "png", subdirectory: "Resources") {
            return module
        }
        return URL(fileURLWithPath: "/tmp/reelmac-icon.png")
    }
}
