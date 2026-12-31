import XCTest
@testable import GuoDuoKit

// MARK: - 测试基础设施

private func makeTempStateURL(_ name: String = "remote-state.json") -> (dir: URL, url: URL) {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("reelmac-remote-tests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return (dir, dir.appendingPathComponent(name))
}

private func decodeJSON<T: Decodable>(_ type: T.Type, _ json: String) -> T {
    try! JSONDecoder().decode(T.self, from: Data(json.utf8))
}

private func jsonBody(_ data: Data) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
}

private func jsonArray(_ dict: [String: Any], _ key: String) -> [[String: Any]] {
    (dict[key] as? [[String: Any]]) ?? []
}

/// 假 delegate：记录调用、可控返回值（不碰 AppState / PlaybackEngine）。
@MainActor
final class FakeRemoteDelegate: RemoteControlDelegate {
    var calls: [String] = []
    var resting = false
    var dialog: [String: Any]?
    var inputResult = true
    var status: [String: Any] = ["title": "测试剧", "paused": true, "error": "", "quality": "720p"]
    var settingsAll: [String: Any] = ["groups": []]
    var volume: [String: Any] = ["volume": 40]
    var reservedIDs: Set<String> = []

    func remoteStatus() -> [String: Any] { status }
    func remoteKey(_ key: String, phase: String) -> [String: Any] {
        calls.append("key:\(key):\(phase)")
        return ["ok": true, "key": key, "phase": phase]
    }
    func remoteControl(_ action: String, body: [String: Any]) -> [String: Any] {
        calls.append("control:\(action)")
        return ["ok": true, "action": action]
    }
    func remoteInput(text: String, submit: Bool) -> Bool {
        calls.append("input:\(text):\(submit)")
        return inputResult
    }
    func remotePlay(id: String, index: Int, resume: Bool, cover: String) throws {
        calls.append("play:\(id):\(index):\(resume)")
    }
    func remoteFavorite(id: String, enabled: Bool, cover: String, title: String) throws {
        calls.append("favorite:\(id):\(enabled)")
    }
    func remoteQualities() -> [[String: Any]] { [] }
    func remoteQualityKey() -> String { "720p" }
    func remoteSpeedLocked() -> Bool { false }
    func remoteSettingsAll() -> [String: Any] { settingsAll }
    func remoteSettingsSet(key: String, value: Any) -> [String: Any] {
        calls.append("settingsSet:\(key)")
        return ["ok": true]
    }
    func remoteResting() -> Bool { resting }
    func remoteRestUntilText() -> String? { nil }
    func remoteVolumeState() -> [String: Any] { volume }
    func remoteAdjustVolume(_ key: String) -> [String: Any] {
        calls.append("volume:\(key)")
        return ["volume": 50]
    }
    func remoteDialogState() -> [String: Any]? { dialog }
    func remoteDialogAction(dialogId: String, action: String) -> [String: Any] {
        calls.append("dialog:\(dialogId):\(action)")
        return ["ok": true]
    }
    func remoteIsReserved(id: String) -> Bool { reservedIDs.contains(id) }
}

/// 假核心目录：RemoteContentAPI 的 CatalogProviding 桩。
final class FakeCatalog: CatalogProviding {
    var calls: [String] = []
    var rankPage = ItemPage(items: [Series(id: "1001", title: "假剧", cover: "https://x/c.jpg", episodes: 8)],
                            more: true, next: 20, session: "sess-x")
    var searchResponse = SearchResponse(items: [Series(id: "1001", title: "甲"), Series(id: "1002", title: "乙")],
                                        page: 1, total: 2, more: true)
    var detailModel: Detail = decodeJSON(Detail.self, #"""
    {"id":"123456","title":"详情剧","cover":"c","episodes":[{"index":1,"title":"第1集","vid":"v1"},{"index":2,"title":"第2集","vid":"v2"}]}
    """#)
    var seasonsList: [Season] = decodeJSON([Season].self, #"""
    [{"id":"s1","title":"第一季","cover":"c","number":1,"episodes":8,"current":true}]
    """#)
    var suggestResponse = SuggestResponse(items: ["关键词"], series: nil)
    var rawResponses: [String: [String: Any]] = [:]

    func rank(board: String, offset: Int, session: String) throws -> ItemPage {
        calls.append("rank:\(board):\(offset):\(session)")
        return rankPage
    }
    func categoryList(type: String, board: String, selected: [String: String],
                      offset: Int, session: String) throws -> ItemPage {
        calls.append("categoryList:\(type):\(board):\(selected):\(offset):\(session)")
        return rankPage
    }
    func suggest(q: String) throws -> SuggestResponse {
        calls.append("suggest:\(q)")
        return suggestResponse
    }
    func searchWithFallback(q: String, page: Int) throws -> SearchResponse {
        calls.append("search:\(q):\(page)")
        return searchResponse
    }
    func detail(id: String, lite: Bool) throws -> Detail {
        calls.append("detail:\(id):\(lite)")
        return detailModel
    }
    func seasons(id: String, quick: Bool) throws -> [Season] {
        calls.append("seasons:\(id):\(quick)")
        return seasonsList
    }
    func raw(_ action: String, params: [String: Any] = [:]) throws -> [String: Any] {
        calls.append("raw:\(action)")
        return rawResponses[action] ?? [:]
    }
}

// MARK: - (1) RemoteAuth · 鉴权与限流

final class RemoteAuthTests: XCTestCase {
    private var dir: URL!
    private var stateURL: URL!

    override func setUp() {
        super.setUp()
        let t = makeTempStateURL()
        dir = t.dir
        stateURL = t.url
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    private func makeAuth(clock: @escaping () -> Date = Date.init) -> RemoteAuth {
        RemoteAuth(stateURL: stateURL, clock: clock)
    }

    func testPasswordValidFormat() {
        XCTAssertTrue(RemoteAuth.validFormat("1234"))
        XCTAssertTrue(RemoteAuth.validFormat("123456"))
        XCTAssertFalse(RemoteAuth.validFormat("123"))
        XCTAssertFalse(RemoteAuth.validFormat("1234567"))
        XCTAssertFalse(RemoteAuth.validFormat("12a4"))
        XCTAssertFalse(RemoteAuth.validFormat("12 45"))
        XCTAssertFalse(RemoteAuth.validFormat(""))
    }

    func testSetPasswordAndClear() {
        let auth = makeAuth()
        XCTAssertFalse(auth.hasPassword)
        XCTAssertThrowsError(try auth.setPassword("12")) { _ in }
        try? auth.setPassword("1234")
        XCTAssertTrue(auth.hasPassword)
        auth.clearPassword()
        XCTAssertFalse(auth.hasPassword)
    }

    func testNoPasswordModeAllowsEverything() {
        let auth = makeAuth()
        XCTAssertTrue(auth.allowed(cookieHeader: nil))
        XCTAssertTrue(auth.allowed(cookieHeader: "garbage", authorization: "nope"))
        // 没设密码时 login 永远不成功（match 要求 hasPassword）
        XCTAssertFalse(auth.login(password: "1234").ok)
    }

    func testLoginCorrectAndWrongPassword() {
        let auth = makeAuth()
        try? auth.setPassword("1234")
        let ok = auth.login(password: "1234")
        XCTAssertTrue(ok.ok)
        XCTAssertNotNil(ok.cookie)
        XCTAssertTrue(ok.cookie?.contains(RemoteAuth.cookieName) ?? false)

        let bad = auth.login(password: "9999")
        XCTAssertFalse(bad.ok)
        XCTAssertFalse(bad.locked)
    }

    func testLockoutAfterFiveFailuresAndRecovery() {
        var now = Date(timeIntervalSince1970: 1_700_000_000)
        let auth = makeAuth(clock: { now })
        try? auth.setPassword("1234")

        for _ in 0..<4 {
            let r = auth.login(password: "0000")
            XCTAssertFalse(r.ok)
            XCTAssertFalse(r.locked)
        }
        let fifth = auth.login(password: "0000")
        XCTAssertFalse(fifth.ok)
        XCTAssertTrue(fifth.locked)

        // 锁期内正确密码也不放行
        let blocked = auth.login(password: "1234")
        XCTAssertFalse(blocked.ok)
        XCTAssertTrue(blocked.locked)
        XCTAssertGreaterThan(blocked.waitSeconds, 0)

        // 注入时钟推进 61 秒后解锁
        now = now.addingTimeInterval(61)
        XCTAssertTrue(auth.login(password: "1234").ok)
    }

    func testTokenAuthorizationAndTamper() {
        let auth = makeAuth()
        try? auth.setPassword("1234")
        let token = auth.issueToken()
        XCTAssertTrue(auth.authorized(cookieHeader: "\(RemoteAuth.cookieName)=\(token)"))

        var tampered = token
        tampered.removeLast()
        tampered.append(token.hasSuffix("a") ? "b" : "a")
        XCTAssertFalse(auth.authorized(cookieHeader: "\(RemoteAuth.cookieName)=\(tampered)"))
        XCTAssertFalse(auth.authorized(cookieHeader: "other=\(token)"))
        XCTAssertFalse(auth.authorized(cookieHeader: nil))
        XCTAssertFalse(auth.authorized(cookieHeader: "\(RemoteAuth.cookieName)=not-a-token"))
    }

    func testLegacyCookieNameStillAccepted() {
        let auth = makeAuth()
        try? auth.setPassword("1234")
        let token = auth.issueToken()
        XCTAssertTrue(auth.authorized(cookieHeader: "lvguo_remote=\(token)"))
    }

    func testBearerHeader() {
        let auth = makeAuth()
        try? auth.setPassword("1234")
        let token = auth.issueToken()
        XCTAssertTrue(auth.bearerOk("Bearer \(token)"))
        XCTAssertTrue(auth.bearerOk("bearer \(token)"))
        XCTAssertFalse(auth.bearerOk("Token \(token)"))
        XCTAssertFalse(auth.bearerOk("Bearer "))
        XCTAssertFalse(auth.bearerOk(nil))
    }

    func testAllowedCombinations() {
        let auth = makeAuth()
        try? auth.setPassword("1234")
        let token = auth.issueToken()
        XCTAssertFalse(auth.allowed(cookieHeader: nil, authorization: nil))
        XCTAssertTrue(auth.allowed(cookieHeader: "\(RemoteAuth.cookieName)=\(token)"))
        XCTAssertTrue(auth.allowed(cookieHeader: nil, authorization: "Bearer \(token)"))
        XCTAssertFalse(auth.allowed(cookieHeader: "\(RemoteAuth.cookieName)=bad", authorization: "Bearer bad"))
    }

    func testRenewCookie() {
        let auth = makeAuth()
        try? auth.setPassword("1234")
        let token = auth.issueToken()
        let renewed = auth.renewCookie("\(RemoteAuth.cookieName)=\(token)")
        XCTAssertNotNil(renewed)
        XCTAssertTrue(renewed?.hasPrefix("\(RemoteAuth.cookieName)=\(token)") ?? false)
        XCTAssertTrue(renewed?.contains("HttpOnly") ?? false)
        XCTAssertNil(auth.renewCookie("\(RemoteAuth.cookieName)=bad"))
        XCTAssertNil(auth.renewCookie(nil))
    }

    func testCookieValueParsing() {
        XCTAssertEqual(RemoteAuth.cookieValue("a=1; reelmac_remote=xyz; b=2", name: "reelmac_remote"), "xyz")
        XCTAssertNil(RemoteAuth.cookieValue("a=1; b=2", name: "reelmac_remote"))
        XCTAssertNil(RemoteAuth.cookieValue("reelmac_remote=", name: "reelmac_remote"))
        XCTAssertNil(RemoteAuth.cookieValue(nil, name: "reelmac_remote"))
    }

    func testStatePersistsAcrossInstances() {
        let first = makeAuth()
        try? first.setPassword("1234")
        let token = first.issueToken()
        let tvId = first.tvId

        let second = makeAuth()
        XCTAssertEqual(second.tvId, tvId)
        XCTAssertTrue(second.hasPassword)
        XCTAssertTrue(second.authorized(cookieHeader: "\(RemoteAuth.cookieName)=\(token)"))
    }

    func testIdentifyingFieldsSurviveReload() {
        let first = makeAuth()
        first.tvName = "客厅电视"
        first.remoteOn = false
        let second = makeAuth()
        XCTAssertEqual(second.tvName, "客厅电视")
        XCTAssertFalse(second.remoteOn)
    }

    /// 现状记录：残缺 / 损坏的状态文件不会被半途采用，而是整体回退成全新状态。
    func testMalformedStateFileFallsBackToFresh() {
        try? Data(#"{"tvName":"旧名"}"#.utf8).write(to: stateURL)
        let auth = makeAuth()
        XCTAssertEqual(auth.tvName, "幕客")
        XCTAssertFalse(auth.hasPassword)
        XCTAssertFalse(auth.tvId.isEmpty)
    }

    func testSupportDirectoryOverride() {
        AppPaths.withSupportDirectoryOverride(dir) {
            XCTAssertEqual(AppPaths.supportDirectory().standardizedFileURL, dir.standardizedFileURL)
        }
        XCTAssertNotEqual(AppPaths.supportDirectory().standardizedFileURL, dir.standardizedFileURL)
    }
}

// MARK: - (2)(3) RemoteRouter · 路由 / 静态资源 / 控制接口

@MainActor
final class RemoteRouterTests: XCTestCase {
    private var dir: URL!
    private var auth: RemoteAuth!
    private var delegate: FakeRemoteDelegate!
    private var catalog: FakeCatalog!

    override func setUp() {
        super.setUp()
        let t = makeTempStateURL()
        dir = t.dir
        auth = RemoteAuth(stateURL: t.url)
        delegate = FakeRemoteDelegate()
        catalog = FakeCatalog()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    /// 不带目录的纯路由（控制类接口够用）；`withCatalog` 时挂上假目录。
    private func makeRouter(withCatalog: Bool = false) -> RemoteRouter {
        RemoteRouter(auth: auth, bridge: delegate,
                     catalog: withCatalog ? catalog : nil,
                     port: 8765,
                     activateAppIfNeeded: { false })
    }

    private func get(_ router: RemoteRouter, _ path: String,
                     query: [String: String] = [:], headers: [String: String] = [:]) async
        -> (Int, String, Data, String?) {
        await router.route(RemoteHTTPRequest(method: "GET", path: path, query: query, headers: headers))
    }

    private func post(_ router: RemoteRouter, _ path: String, body: [String: Any] = [:],
                      headers: [String: String] = [:]) async -> (Int, String, Data, String?) {
        await router.route(RemoteHTTPRequest(method: "POST", path: path, headers: headers, body: body))
    }

    // MARK: 静态资源

    func testRootPageInjectsSessionToken() async {
        let r = makeRouter()
        let (code, mime, body, cookie) = await get(r, "/")
        XCTAssertEqual(code, 200)
        XCTAssertTrue(mime.contains("text/html"))
        XCTAssertNil(cookie)
        let html = String(decoding: body, as: UTF8.self)
        XCTAssertFalse(html.contains("__TV_SESSION__"))
        // 从 <meta name="tv-session" content="..."> 里抠出注入的 token，应能通过鉴权
        guard let range = html.range(of: #"name="tv-session" content="([^"]+)""#,
                                     options: .regularExpression) else {
            return XCTFail("没找到 tv-session meta")
        }
        let meta = String(html[range])
        let token = meta.split(separator: "\"").last.map(String.init) ?? ""
        XCTAssertTrue(auth.authorized(cookieHeader: "\(RemoteAuth.cookieName)=\(token)"))
    }

    func testIndexHtmlSameAsRoot() async {
        let r = makeRouter()
        let (code, _, body, _) = await get(r, "/index.html")
        XCTAssertEqual(code, 200)
        XCTAssertGreaterThan(body.count, 1000)
    }

    func testLegacyHashPathInjectsFixScript() async {
        let r = makeRouter()
        let (code, _, body, _) = await get(r, "/%23remote")
        XCTAssertEqual(code, 200)
        let html = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(html.contains("history.replaceState"))
        XCTAssertTrue(html.contains("#remote"))
    }

    func testManifest() async {
        let r = makeRouter()
        let (code, mime, body, _) = await get(r, "/manifest.webmanifest")
        XCTAssertEqual(code, 200)
        XCTAssertEqual(mime, "application/manifest+json")
        let obj = jsonBody(body)
        XCTAssertEqual(obj["name"] as? String, "幕客遥控")
    }

    func testEmojiResource() async {
        let r = makeRouter()
        let (code, mime, body, _) = await get(r, "/emoji/1.webp")
        XCTAssertEqual(code, 200)
        XCTAssertEqual(mime, "image/webp")
        XCTAssertFalse(body.isEmpty)
        // 不存在 / 路径超长的表情 → 404
        let (code2, _, _, _) = await get(r, "/emoji/99999.webp")
        XCTAssertEqual(code2, 404)
    }

    func testUnknownPathIs404() async {
        let r = makeRouter()
        let (code, _, body, _) = await get(r, "/no-such-page")
        XCTAssertEqual(code, 404)
        XCTAssertEqual(jsonBody(body)["error"] as? String, "页面不存在")
    }

    func testApiRequiresAuthWhenPasswordSet() async {
        try? auth.setPassword("1234")
        let r = makeRouter()
        let (code, _, body, _) = await get(r, "/api/status")
        XCTAssertEqual(code, 401)
        XCTAssertEqual(jsonBody(body)["needPassword"] as? Bool, true)

        let token = auth.issueToken()
        let (code2, _, _, _) = await get(r, "/api/status",
                                         headers: ["cookie": "\(RemoteAuth.cookieName)=\(token)"])
        XCTAssertEqual(code2, 200)
    }

    func testRemoteOffBlocksApi() async {
        auth.remoteOn = false
        let r = makeRouter()
        let (code, _, body, _) = await get(r, "/api/status")
        XCTAssertEqual(code, 403)
        XCTAssertEqual(jsonBody(body)["remoteOff"] as? Bool, true)

        let (bindCode, _, _, _) = await post(r, "/api/pair/bind", body: ["password": "1234"])
        XCTAssertEqual(bindCode, 403)
    }

    func testPairInfo() async {
        let r = makeRouter()
        let (code, _, body, _) = await get(r, "/api/pair/info")
        XCTAssertEqual(code, 200)
        let obj = jsonBody(body)
        XCTAssertEqual(obj["app"] as? String, "guoduo-tv")
        XCTAssertEqual(obj["api"] as? Int, 1)
        XCTAssertEqual(obj["id"] as? String, auth.tvId)
        XCTAssertEqual(obj["port"] as? Int, 8765)
        XCTAssertEqual(obj["needPassword"] as? Bool, false)
        XCTAssertEqual(obj["bound"] as? Bool, true)
    }

    func testPairBindWithoutPasswordIssuesCookie() async {
        let r = makeRouter()
        let (code, _, body, setCookie) = await post(r, "/api/pair/bind")
        XCTAssertEqual(code, 200)
        let obj = jsonBody(body)
        XCTAssertEqual(obj["ok"] as? Bool, true)
        let token = obj["token"] as? String ?? ""
        XCTAssertFalse(token.isEmpty)
        XCTAssertTrue(setCookie?.contains(RemoteAuth.cookieName) ?? false)
        XCTAssertTrue(auth.authorized(cookieHeader: "\(RemoteAuth.cookieName)=\(token)"))
    }

    func testPairBindWithPassword() async {
        try? auth.setPassword("1234")
        let r = makeRouter()
        let (badCode, _, badBody, _) = await post(r, "/api/pair/bind", body: ["password": "0000"])
        XCTAssertEqual(badCode, 403)
        XCTAssertEqual(jsonBody(badBody)["needPassword"] as? Bool, true)

        let (okCode, _, _, okCookie) = await post(r, "/api/pair/bind", body: ["password": "1234"])
        XCTAssertEqual(okCode, 200)
        XCTAssertNotNil(okCookie)
    }

    func testLoginEndpoint() async {
        try? auth.setPassword("1234")
        let r = makeRouter()
        let (badCode, _, _, _) = await post(r, "/api/remote/login", body: ["password": "0000"])
        XCTAssertEqual(badCode, 403)
        let (okCode, _, okBody, cookie) = await post(r, "/api/remote/login", body: ["password": "1234"])
        XCTAssertEqual(okCode, 200)
        XCTAssertEqual(jsonBody(okBody)["ok"] as? Bool, true)
        XCTAssertNotNil(cookie)
    }

    func testLoginLockoutReturns429() async {
        try? auth.setPassword("1234")
        let r = makeRouter()
        for _ in 0..<5 {
            _ = await post(r, "/api/remote/login", body: ["password": "0000"])
        }
        let (code, _, body, _) = await post(r, "/api/remote/login", body: ["password": "1234"])
        XCTAssertEqual(code, 429)
        XCTAssertTrue((jsonBody(body)["error"] as? String ?? "").contains("次数过多"))
    }

    func testMethodMismatch() async {
        let r = makeRouter()
        // 只认 POST 的接口用 GET 打 → 落到默认分支（没挂目录 → 404）
        let (code, _, _, _) = await get(r, "/api/remote/key")
        XCTAssertEqual(code, 404)
        // /api/status 不分方法，GET/POST 都是 200（现状）
        let (code2, _, _, _) = await post(r, "/api/status")
        XCTAssertEqual(code2, 200)
    }

    // MARK: 控制接口（假 delegate）

    func testStatusPassthrough() async {
        delegate.status = ["title": "自定义", "paused": false]
        let r = makeRouter()
        let (code, _, body, _) = await get(r, "/api/status")
        XCTAssertEqual(code, 200)
        let obj = jsonBody(body)
        XCTAssertEqual(obj["title"] as? String, "自定义")
        XCTAssertEqual(obj["paused"] as? Bool, false)
        XCTAssertEqual(obj["rest"] as? Bool, false)
    }

    func testKeyPassthrough() async {
        let r = makeRouter()
        let (code, _, body, _) = await post(r, "/api/remote/key", body: ["key": "right", "phase": "tap"])
        XCTAssertEqual(code, 200)
        XCTAssertEqual(jsonBody(body)["key"] as? String, "right")
        XCTAssertEqual(delegate.calls, ["key:right:tap"])
    }

    func testKeyDefaultsPhaseToTap() async {
        let r = makeRouter()
        _ = await post(r, "/api/remote/key", body: ["key": "play"])
        XCTAssertEqual(delegate.calls, ["key:play:tap"])
    }

    func testVolumeKeysGoThroughAdjustVolume() async {
        let r = makeRouter()
        let (code, _, body, _) = await post(r, "/api/remote/key", body: ["key": "vol_up"])
        XCTAssertEqual(code, 200)
        XCTAssertEqual(jsonBody(body)["volume"] as? Int, 50)
        XCTAssertEqual(delegate.calls, ["volume:vol_up"])
    }

    func testActivationGuardConsumesKey() async {
        let r = RemoteRouter(auth: auth, bridge: delegate, port: 8765, activateAppIfNeeded: { true })
        let (code, _, body, _) = await post(r, "/api/remote/key", body: ["key": "play"])
        XCTAssertEqual(code, 200)
        XCTAssertEqual(jsonBody(body)["opened"] as? Bool, true)
        XCTAssertTrue(delegate.calls.isEmpty)
    }

    func testControlAllowedAction() async {
        let r = makeRouter()
        let (code, _, body, _) = await post(r, "/api/control", body: ["action": "play"])
        XCTAssertEqual(code, 200)
        XCTAssertEqual(jsonBody(body)["action"] as? String, "play")
        XCTAssertEqual(delegate.calls, ["control:play"])
    }

    func testControlUnknownActionIs400() async {
        let r = makeRouter()
        let (code, _, body, _) = await post(r, "/api/control", body: ["action": "dance"])
        XCTAssertEqual(code, 400)
        XCTAssertEqual(jsonBody(body)["error"] as? String, "未知操作")
        XCTAssertTrue(delegate.calls.isEmpty)
    }

    func testVolumeStateAndAdjust() async {
        let r = makeRouter()
        let (code, _, body, _) = await get(r, "/api/remote/volume")
        XCTAssertEqual(code, 200)
        XCTAssertEqual(jsonBody(body)["volume"] as? Int, 40)

        let (code2, _, body2, _) = await post(r, "/api/remote/volume", body: ["key": "down"])
        XCTAssertEqual(code2, 200)
        XCTAssertEqual(jsonBody(body2)["volume"] as? Int, 50)
        XCTAssertEqual(delegate.calls, ["volume:down"])
    }

    func testRemoteInput() async {
        let r = makeRouter()
        let (code, _, body, _) = await post(r, "/api/remote/input", body: ["text": "剧名", "submit": true])
        XCTAssertEqual(code, 200)
        XCTAssertEqual(jsonBody(body)["ok"] as? Bool, true)
        XCTAssertEqual(delegate.calls, ["input:剧名:true"])
    }

    func testDialogActionPassthrough() async {
        let r = makeRouter()
        let (code, _, body, _) = await post(r, "/api/remote/dialog", body: ["id": "dlg1", "action": "accept"])
        XCTAssertEqual(code, 200)
        let obj = jsonBody(body)
        XCTAssertEqual(obj["ok"] as? Bool, true)
        XCTAssertTrue(obj["dialog"] is NSNull)
        XCTAssertEqual(delegate.calls, ["dialog:dlg1:accept"])
    }

    func testRestModeBlocksRequests() async {
        delegate.resting = true
        let r = makeRouter()
        let (code, _, body, _) = await get(r, "/api/tv/settings")
        XCTAssertEqual(code, 423)
        XCTAssertEqual(jsonBody(body)["rest"] as? Bool, true)
        // 休息时段仍允许查状态
        let (statusCode, _, _, _) = await get(r, "/api/status")
        XCTAssertEqual(statusCode, 200)
    }

    func testPlaybackDiagnostics() async {
        delegate.status = ["paused": true, "error": "网络断了", "quality": "720p"]
        let r = makeRouter()
        let (code, _, body, _) = await get(r, "/api/playback/diagnostics")
        XCTAssertEqual(code, 200)
        let obj = jsonBody(body)
        XCTAssertEqual(obj["state"] as? String, "paused")
        XCTAssertEqual(obj["error"] as? String, "网络断了")
        XCTAssertEqual(obj["quality"] as? String, "720p")
    }
}

// MARK: - (4) RemoteContentAPI · 内容聚合（假目录）

@MainActor
final class RemoteContentAPITests: XCTestCase {
    private var dir: URL!
    private var auth: RemoteAuth!
    private var delegate: FakeRemoteDelegate!
    private var catalog: FakeCatalog!

    override func setUp() {
        super.setUp()
        let t = makeTempStateURL()
        dir = t.dir
        auth = RemoteAuth(stateURL: t.url)
        delegate = FakeRemoteDelegate()
        catalog = FakeCatalog()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    private func makeRouter(otherSearch: @escaping (String, Int) async -> [Series] = { keyword, page in
        await OtherSources.shared.searchOtherSources(keyword: keyword, page: page)
    }) -> RemoteRouter {
        RemoteRouter(auth: auth, bridge: delegate, catalog: catalog, port: 8765,
                     activateAppIfNeeded: { false }, otherSearch: otherSearch)
    }

    private func get(_ router: RemoteRouter, _ path: String,
                     query: [String: String] = [:]) async -> (Int, [String: Any]) {
        let (code, _, body, _) = await router.route(
            RemoteHTTPRequest(method: "GET", path: path, query: query))
        return (code, jsonBody(body))
    }

    private func post(_ router: RemoteRouter, _ path: String,
                      body: [String: Any] = [:]) async -> (Int, [String: Any]) {
        let (code, _, data, _) = await router.route(
            RemoteHTTPRequest(method: "POST", path: path, body: body))
        return (code, jsonBody(data))
    }

    func testHomeMapsItems() async {
        let r = makeRouter()
        let (code, obj) = await get(r, "/api/home")
        XCTAssertEqual(code, 200)
        XCTAssertEqual(jsonArray(obj, "items").first?["id"] as? String, "1001")
        XCTAssertEqual(jsonArray(obj, "items").first?["title"] as? String, "假剧")
        XCTAssertEqual(obj["more"] as? Bool, true)
        XCTAssertEqual(obj["offset"] as? Int, 20)
        XCTAssertEqual(obj["session"] as? String, "sess-x")
        XCTAssertEqual(obj["board"] as? String, "ranklist_hot_sc")
        XCTAssertTrue(catalog.calls.contains("rank:ranklist_hot_sc:0:"))
    }

    func testHomeRejectsInvalidFilter() async {
        let r = makeRouter()
        let (code, obj) = await get(r, "/api/home", query: ["filter": "bad;drop"])
        XCTAssertEqual(code, 500)
        XCTAssertEqual(obj["error"] as? String, "分类条件无效")
    }

    func testHomeWithCategoryFilterUsesCategoryList() async {
        let r = makeRouter()
        let (code, _) = await get(r, "/api/home", query: ["filter": "cate_12", "offset": "5"])
        XCTAssertEqual(code, 200)
        XCTAssertTrue(catalog.calls.contains { $0.hasPrefix("categoryList:all:ranklist_hot_sc:[\"精选\": \"cate_12\"]:5:") })
    }

    func testHotUsesHotSearchBoard() async {
        let r = makeRouter()
        let (code, obj) = await get(r, "/api/hot")
        XCTAssertEqual(code, 200)
        XCTAssertTrue(catalog.calls.contains("rank:ranklist_hot_search_sc:0:"))
        XCTAssertEqual(jsonArray(obj, "items").count, 1)
    }

    func testSuggest() async {
        let r = makeRouter()
        let (code, obj) = await get(r, "/api/suggest", query: ["q": " 长风 "])
        XCTAssertEqual(code, 200)
        XCTAssertEqual(obj["words"] as? [String], ["关键词"])
        XCTAssertTrue(catalog.calls.contains("suggest:长风"))
    }

    func testSearchValidatesQuery() async {
        let r = makeRouter()
        let (code, obj) = await get(r, "/api/search", query: ["q": "  "])
        XCTAssertEqual(code, 500)
        XCTAssertEqual(obj["error"] as? String, "请输入剧名，最多100字")
    }

    func testSearchMergesAndDedupes() async {
        let r = makeRouter(otherSearch: { _, _ in
            [Series(id: "1001", title: "甲（重复）"), Series(id: "xifan:12345", title: "西饭剧")]
        })
        let (code, obj) = await get(r, "/api/search", query: ["q": "长风", "page": "2"])
        XCTAssertEqual(code, 200)
        let ids = jsonArray(obj, "items").compactMap { $0["id"] as? String }
        XCTAssertEqual(ids, ["1001", "1002", "xifan:12345"])
        XCTAssertEqual(obj["source"] as? String, "all")
        XCTAssertEqual(obj["offset"] as? Int, 2)  // (res.page ?? page) + 1 = 1 + 1
        XCTAssertTrue(catalog.calls.contains("search:长风:2"))
    }

    func testDetailRejectsInvalidID() async {
        let r = makeRouter()
        let (code, obj) = await get(r, "/api/detail", query: ["id": "ab"])
        XCTAssertEqual(code, 500)
        XCTAssertEqual(obj["error"] as? String, "剧集编号无效")
    }

    func testDetailMapsEpisodes() async {
        let r = makeRouter()
        let (code, obj) = await get(r, "/api/detail", query: ["id": "123456"])
        XCTAssertEqual(code, 200)
        XCTAssertEqual(obj["id"] as? String, "123456")
        XCTAssertEqual(obj["title"] as? String, "详情剧")
        let eps = jsonArray(obj, "episodes")
        XCTAssertEqual(eps.count, 2)
        XCTAssertEqual(eps.first?["index"] as? Int, 0)   // 0-based
        XCTAssertEqual(eps.first?["number"] as? Int, 1)
        XCTAssertEqual(eps.first?["vid"] as? String, "v1")
        XCTAssertEqual(obj["reserved"] as? Bool, false)
    }

    func testDetailReservedFlag() async {
        delegate.reservedIDs = ["123456"]
        let r = makeRouter()
        let (_, obj) = await get(r, "/api/detail", query: ["id": "123456"])
        XCTAssertEqual(obj["reserved"] as? Bool, true)
    }

    func testSeasons() async {
        let r = makeRouter()
        let (code, obj) = await get(r, "/api/seasons", query: ["id": "123456"])
        XCTAssertEqual(code, 200)
        let items = jsonArray(obj, "items")
        XCTAssertEqual(items.first?["id"] as? String, "s1")
        XCTAssertEqual(items.first?["count"] as? Int, 8)
        XCTAssertTrue(catalog.calls.contains("seasons:123456:true"))
    }

    func testCommentsNormalize() async {
        catalog.rawResponses["comments"] = [
            "items": [["id": "c1", "user": "观众甲", "text": "好看", "likes": 3]],
            "cursor": "20", "has_more": true, "total": 99,
        ]
        let r = makeRouter()
        let (code, obj) = await get(r, "/api/comments", query: ["id": "123456", "offset": "0"])
        XCTAssertEqual(code, 200)
        XCTAssertEqual(jsonArray(obj, "items").first?["name"] as? String, "观众甲")
        XCTAssertEqual(jsonArray(obj, "items").first?["text"] as? String, "好看")
        XCTAssertEqual(obj["total"] as? Int, 99)
        XCTAssertEqual(obj["offset"] as? String, "20")
        XCTAssertEqual(obj["more"] as? Bool, true)
        XCTAssertTrue(catalog.calls.contains("raw:comments"))
    }

    func testPlayRequiresValidID() async {
        let r = makeRouter()
        let (code, obj) = await post(r, "/api/play", body: ["id": "12"])
        XCTAssertEqual(code, 500)
        XCTAssertEqual(obj["error"] as? String, "剧集编号无效")
        XCTAssertTrue(delegate.calls.isEmpty)

        let (code2, _) = await post(r, "/api/play", body: ["id": "123456", "index": 2])
        XCTAssertEqual(code2, 200)
        XCTAssertEqual(delegate.calls, ["play:123456:2:false"])
    }

    func testFavoritePassthrough() async {
        let r = makeRouter()
        let (code, obj) = await post(r, "/api/favorite", body: ["id": "123456", "enabled": true])
        XCTAssertEqual(code, 200)
        XCTAssertEqual(obj["favorite"] as? Bool, true)
        XCTAssertEqual(delegate.calls, ["favorite:123456:true"])
    }

    func testFiltersUsesCategoryOptions() async {
        catalog.rawResponses["category.options"] = [
            "boards": [["groups": [["id": "g1", "name": "题材"]]]],
        ]
        let r = makeRouter()
        let (code, obj) = await get(r, "/api/filters", query: ["type": "all"])
        XCTAssertEqual(code, 200)
        XCTAssertEqual(jsonArray(obj, "groups").count, 1)
        XCTAssertEqual(jsonArray(obj, "groups").first?["id"] as? String, "g1")
    }

    func testCategoryOptionsPassthrough() async {
        catalog.rawResponses["category.options"] = ["groups": [["id": "gg"]]]
        let r = makeRouter()
        let (code, obj) = await get(r, "/api/category/options", query: ["type": "movie"])
        XCTAssertEqual(code, 200)
        XCTAssertEqual(jsonArray(obj, "groups").count, 1)
        XCTAssertTrue(catalog.calls.contains("raw:category.options"))
    }

    func testUnknownApiPathIs404() async {
        let r = makeRouter()
        let (code, obj) = await get(r, "/api/nowhere")
        XCTAssertEqual(code, 404)
        XCTAssertEqual(obj["error"] as? String, "页面不存在")
    }

    /// 挂空目录时，内容接口统一 404（与改造前一致）
    func testContentApiWithoutCatalog() async {
        let r = RemoteRouter(auth: auth, bridge: delegate, catalog: nil, port: 8765,
                             activateAppIfNeeded: { false })
        let (code, _, body, _) = await r.route(RemoteHTTPRequest(method: "GET", path: "/api/home"))
        XCTAssertEqual(code, 404)
        XCTAssertEqual(jsonBody(body)["error"] as? String, "页面不存在")
    }
}
