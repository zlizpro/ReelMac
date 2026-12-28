import AppKit
import Darwin
import Foundation
import Network

/// 局域网手机遥控服务：NWListener(8765~8775) + Bonjour `_guoduo._tcp`，
/// 接口契约与 Android 版 `LocalService` 完全一致，直接复用 `companion.html`。
public final class RemoteService {
    public static let shared = RemoteService()

    public weak var delegate: RemoteControlDelegate?
    public var catalog: CatalogService?
    @MainActor private var fallbackDelegate = PlaybackRemoteBridge()

    private let queue = DispatchQueue(label: "com.guoduomac.remote.http", qos: .userInitiated)
    private var listener: NWListener?
    public private(set) var isRunning = false
    public private(set) var port: Int = 8765

    /// 局域网访问地址（扫码页/手机直连用）。
    public var lanBaseURL: URL? {
        guard let ip = Self.lanIP() else { return nil }
        return URL(string: "http://\(ip):\(port)/")
    }

    public init() {}

    // MARK: - 生命周期

    public func start() {
        guard !isRunning else { return }
        for candidate in 8765...8775 {
            guard let endpoint = NWEndpoint.Port(rawValue: UInt16(candidate)) else { continue }
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = false
            guard let candidateListener = try? NWListener(using: params, on: endpoint) else { continue }
            let ready = DispatchSemaphore(value: 0)
            var bound = false
            candidateListener.stateUpdateHandler = { state in
                switch state {
                case .ready: bound = true; ready.signal()
                case .failed, .cancelled: ready.signal()
                default: break
                }
            }
            candidateListener.newConnectionHandler = { [weak self] conn in
                self?.handle(conn)
            }
            candidateListener.start(queue: queue)
            if ready.wait(timeout: .now() + 1.5) == .success && bound {
                let txt = NWTXTRecord([
                    "id": RemoteAuth.shared.tvId,
                    "api": "1",
                    "app": "guoduo-tv",
                ])
                candidateListener.service = NWListener.Service(
                    name: RemoteAuth.shared.tvName,
                    type: "_guoduo._tcp",
                    domain: nil,
                    txtRecord: txt
                )
                listener = candidateListener
                port = candidate
                isRunning = true
                return
            }
            candidateListener.cancel()
        }
        isRunning = false
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    /// 修改设备名后刷新 Bonjour 广播名称。
    public func refreshServiceName() {
        guard let listener else { return }
        let txt = NWTXTRecord([
            "id": RemoteAuth.shared.tvId,
            "api": "1",
            "app": "guoduo-tv",
        ])
        listener.service = NWListener.Service(
            name: RemoteAuth.shared.tvName,
            type: "_guoduo._tcp",
            domain: nil,
            txtRecord: txt
        )
    }

    // MARK: - HTTP 收发

    private struct Request {
        var method: String
        var path: String
        var query: [String: String]
        var headers: [String: String]
        var body: [String: Any]
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(from: connection, buffer: Data())
    }

    private func read(from connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 18) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }
            if let headerEnd = buf.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buf[..<headerEnd.lowerBound], as: UTF8.self)
                let bodyStart = headerEnd.upperBound
                let lines = head.split(separator: "\r\n", omittingEmptySubsequences: false)
                let requestLine = lines.first.map(String.init) ?? ""
                let parts = requestLine.split(separator: " ")
                let method = parts.first.map(String.init) ?? "GET"
                let target = parts.count > 1 ? String(parts[1]) : "/"
                var headers: [String: String] = [:]
                for line in lines.dropFirst() {
                    guard let colon = line.firstIndex(of: ":") else { continue }
                    headers[String(line[..<colon]).lowercased()] =
                        String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                }
                let contentLength = Int(headers["content-length"] ?? "") ?? 0
                if buf.count - bodyStart >= contentLength {
                    let bodyData = buf.subdata(in: bodyStart..<(bodyStart + contentLength))
                    let body = (try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]) ?? [:]
                    let urlParts = target.split(separator: "?", maxSplits: 1)
                    let path = String(urlParts.first ?? "/")
                    var query: [String: String] = [:]
                    if urlParts.count > 1 {
                        for pair in String(urlParts[1]).split(separator: "&") {
                            let kv = pair.split(separator: "=", maxSplits: 1)
                            if kv.count == 2 {
                                let k = String(kv[0]).removingPercentEncoding ?? String(kv[0])
                                let v = String(kv[1]).removingPercentEncoding ?? String(kv[1])
                                query[k] = v
                            }
                        }
                    }
                    let req = Request(method: method, path: path, query: query, headers: headers, body: body)
                    self.respond(to: connection, request: req)
                    return
                }
            }
            if isComplete || error != nil || buf.count > (1 << 20) {
                connection.cancel()
            } else {
                self.read(from: connection, buffer: buf)
            }
        }
    }

    private func respond(to connection: NWConnection, request: Request) {
        Task { @MainActor in
            let auth = RemoteAuth.shared
            let cookie = request.headers["cookie"]
            let authorization = request.headers["authorization"]
            let (status, mime, body, setCookie) = await self.route(request, auth: auth, cookie: cookie, authorization: authorization)
            let reason = Self.reason(status)
            var header = "HTTP/1.1 \(status) \(reason)\r\n" +
                "Content-Type: \(mime)\r\n" +
                "Content-Length: \(body.count)\r\n" +
                "Cache-Control: no-store\r\n" +
                "Connection: close\r\n"
            if let setCookie { header += "Set-Cookie: \(setCookie)\r\n" }
            header += "\r\n"
            var payload = Data(header.utf8)
            payload.append(body)
            connection.send(content: payload, completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    // MARK: - 路由

    @MainActor
    private func route(_ req: Request, auth: RemoteAuth, cookie: String?, authorization: String?)
        async -> (Int, String, Data, String?) {
        let path = req.path
        let bridge = delegate ?? fallbackDelegate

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
            return jsonResponse(200, r)
        }
        if path == "/api/pair/info" {
            let r: [String: Any] = [
                "app": "guoduo-tv", "api": 1,
                "id": auth.tvId, "name": auth.tvName,
                "model": "Mac", "version": (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0", "port": port,
                "remoteOn": auth.remoteOn, "needPassword": auth.hasPassword,
                "bound": auth.allowed(cookieHeader: cookie, authorization: authorization),
            ]
            return jsonResponse(200, r)
        }
        if path == "/api/pair/bind" && req.method == "POST" {
            guard auth.remoteOn else { return jsonResponse(403, ["error": "手机遥控已关闭", "remoteOff": true]) }
            if auth.hasPassword {
                let result = auth.login(password: req.body["password"] as? String ?? "")
                guard result.ok else {
                    let msg = result.locked ? "密码错误次数过多，请 \(result.waitSeconds) 秒后再试" : "遥控密码不正确"
                    return jsonResponse(result.locked ? 429 : 403, ["error": msg, "needPassword": true])
                }
            }
            let token = auth.issueToken()
            return jsonResponse(200, ["ok": true, "token": token, "id": auth.tvId, "name": auth.tvName],
                                RemoteAuth.setCookie(token))
        }
        if path == "/api/remote/login" && req.method == "POST" {
            guard auth.remoteOn else { return jsonResponse(403, ["error": "手机遥控已关闭", "remoteOff": true]) }
            if !auth.hasPassword { return jsonResponse(200, ["ok": true]) }
            let result = auth.login(password: req.body["password"] as? String ?? "")
            guard result.ok else {
                let msg = result.locked ? "密码错误次数过多，请 \(result.waitSeconds) 秒后再试" : "密码不正确"
                return jsonResponse(result.locked ? 429 : 403, ["error": msg, "needPassword": true])
            }
            return jsonResponse(200, ["ok": true], result.cookie)
        }

        // 门禁
        guard path.hasPrefix("/api/") else { return jsonResponse(404, ["error": "页面不存在"]) }
        guard auth.remoteOn else { return jsonResponse(403, ["error": "手机遥控已在电视上关闭", "remoteOff": true]) }
        guard auth.allowed(cookieHeader: cookie, authorization: authorization) else {
            return jsonResponse(401, ["error": "请先输入电视上设置的遥控密码", "needPassword": true])
        }
        let renew = auth.renewCookie(cookie)
        if path == "/api/remote/dialog" && req.method == "POST" {
            let dialogId = req.body["id"] as? String ?? ""
            let action = req.body["action"] as? String ?? ""
            var out = bridge.remoteDialogAction(dialogId: dialogId, action: action)
            out["dialog"] = bridge.remoteDialogState() ?? NSNull()
            return jsonResponse((out["ok"] as? Bool) == true ? 200 : 400, out, renew)
        }
        if bridge.remoteResting() && path != "/api/status" && path != "/api/remote/dialog" {
            return jsonResponse(423, ["error": "休息时段内暂不可用", "rest": true])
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
            let noVisible = NSApp.windows.allSatisfy { !$0.isVisible }
            if !NSApp.isActive || NSApp.isHidden || noVisible {
                NSApp.unhide(nil)
                NSApp.activate(ignoringOtherApps: true)
                let target = NSApp.windows.first(where: { $0.title.contains("幕客 · ReelMac") && !$0.title.contains("独立播放器") })
                    ?? NSApp.windows.first(where: { $0.isVisible })
                if target?.isMiniaturized == true { target?.deminiaturize(nil) }
                target?.makeKeyAndOrderFront(nil)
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
            if let catalog {
                (code, obj) = await RemoteContentAPI.handle(path: path, method: req.method,
                                                      query: req.query, body: req.body,
                                                      catalog: catalog, bridge: bridge)
            } else {
                (code, obj) = (404, ["error": "页面不存在"])
            }
        }
        return jsonResponse(code, obj, renew)
    }

    // MARK: - 工具

    private static func onMain<T>(_ body: @MainActor () -> T) -> T {
        if Thread.isMainThread { return MainActor.assumeIsolated(body) }
        var box: Any?
        DispatchQueue.main.sync { box = body() }
        return box as! T
    }

    private func jsonResponse(_ code: Int, _ obj: [String: Any], _ setCookie: String? = nil)
        -> (Int, String, Data, String?) {
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [])) ?? Data("{}".utf8)
        return (code, "application/json; charset=utf-8", data, setCookie)
    }

    private static func reason(_ code: Int) -> String {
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

    private static func companionURL() -> URL {
        // 打包成 .app 时优先读 Contents/Resources；swift build 直接运行时退回 SwiftPM 资源包。
        if let main = Bundle.main.url(forResource: "companion", withExtension: "html") {
            return main
        }
        if let module = Bundle.module.url(forResource: "companion", withExtension: "html", subdirectory: "Resources") {
            return module
        }
        return URL(fileURLWithPath: "/tmp/guoduo-tv-inspect/res/raw/companion.html")
    }

    private static func emojiURL(_ number: String) -> URL? {
        guard number.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let name = "comment_emoji_\(number)"
        if let main = Bundle.main.url(forResource: name, withExtension: "webp", subdirectory: "emoji") {
            return main
        }
        if let module = Bundle.module.url(forResource: name, withExtension: "webp", subdirectory: "emoji") {
            return module
        }
        return nil
    }

    private static func iconURL() -> URL {
        if let main = Bundle.main.url(forResource: "app-icon", withExtension: "png") {
            return main
        }
        if let module = Bundle.module.url(forResource: "app-icon", withExtension: "png", subdirectory: "Resources") {
            return module
        }
        return URL(fileURLWithPath: "/tmp/reelmac-icon.png")
    }

    private static func lanIP() -> String? {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0, var current = addresses else { return nil }
        defer { freeifaddrs(addresses) }
        while true {
            let cur = current.pointee
            if let sa = cur.ifa_addr, sa.pointee.sa_family == AF_INET {
                let addr = UnsafeMutablePointer<sockaddr_in>(OpaquePointer(sa)).pointee
                let name = String(cString: cur.ifa_name)
                if name.hasPrefix("en") {
                    let host = String(cString: inet_ntoa(addr.sin_addr))
                    if host != "127.0.0.1" { return host }
                }
            }
            guard let next = cur.ifa_next else { break }
            current = next
        }
        return nil
    }
}
