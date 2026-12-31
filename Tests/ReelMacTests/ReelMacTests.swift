import XCTest
import Network
@testable import GuoDuoCore
@testable import GuoDuoKit

final class CoreLoaderTests: XCTestCase {
    func testVersionComparison() {
        XCTAssertTrue(CoreLoader.isNewerVersion("1.5.3", "1.5.2"))
        XCTAssertTrue(CoreLoader.isNewerVersion("v2.0.0", "1.9.9"))
        XCTAssertTrue(CoreLoader.isNewerVersion("1.5.2-beta", "1.5.1"))
        XCTAssertFalse(CoreLoader.isNewerVersion("1.5.2", "1.5.2"))
        XCTAssertFalse(CoreLoader.isNewerVersion("1.5.2", "1.5.10"))
        XCTAssertFalse(CoreLoader.isNewerVersion("1.5", "1.5.0"))
        XCTAssertFalse(CoreLoader.isNewerVersion("garbage", "1.0.0"))
    }
}

final class SSRFGuardTests: XCTestCase {
    func testURLPolicy() {
        XCTAssertTrue(SSRFGuard.isPublicURLString("https://api.example.com/path"))
        XCTAssertFalse(SSRFGuard.isPublicURLString("http://api.example.com/path"))
        XCTAssertFalse(SSRFGuard.isPublicURLString("https://user:pass@api.example.com/"))
        XCTAssertFalse(SSRFGuard.isPublicURLString("https://127.0.0.1/"))
        XCTAssertFalse(SSRFGuard.isPublicURLString("https://192.168.1.10/"))
        XCTAssertFalse(SSRFGuard.isPublicURLString("https://198.18.0.1/"))
        XCTAssertFalse(SSRFGuard.isPublicURLString("https://10.0.0.1/"))
        XCTAssertFalse(SSRFGuard.isPublicURLString("https://[::1]/"))
        XCTAssertFalse(SSRFGuard.isPublicURLString("https://[fd00::1]/"))
        XCTAssertFalse(SSRFGuard.isPublicURLString("https://localhost/"))
        XCTAssertFalse(SSRFGuard.isPublicURLString("https://printer.local/"))
        XCTAssertFalse(SSRFGuard.isPublicURLString("https://intranet/"))
        XCTAssertTrue(SSRFGuard.isPublicURLString("https://[2606:4700:4700::1111]/"))
        XCTAssertFalse(SSRFGuard.isPublicURLString("not a url"))
    }

    func testFakeIPDetection() {
        XCTAssertTrue(SSRFGuard.isFakeIPv4([198, 18, 1, 2]))
        XCTAssertTrue(SSRFGuard.isFakeIPv4([198, 19, 255, 1]))
        XCTAssertFalse(SSRFGuard.isFakeIPv4([198, 20, 1, 1]))
    }

    // ipv4Bytes/ipv6Bytes 改用 withUnsafeBytes 后的回归测试
    func testAddressBytes() {
        XCTAssertEqual(SSRFGuard.ipv4Bytes("1.2.3.4"), [1, 2, 3, 4])
        XCTAssertEqual(SSRFGuard.ipv4Bytes("192.168.1.10"), [192, 168, 1, 10])
        XCTAssertNil(SSRFGuard.ipv4Bytes("not-an-ip"))
        XCTAssertEqual(SSRFGuard.ipv6Bytes("::1")?.last, 1)
        XCTAssertEqual(SSRFGuard.ipv6Bytes("::1")?.count, 16)
        XCTAssertEqual(SSRFGuard.ipv6Bytes("2606:4700:4700::1111"),
                       [0x26, 0x06, 0x47, 0x00, 0x47, 0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0x11, 0x11])
        XCTAssertNil(SSRFGuard.ipv6Bytes("nope"))
    }
}

final class OtherSourcesParsingTests: XCTestCase {
    func testSourceHelpers() {
        XCTAssertTrue(OtherSources.isOther("xifan:src:123"))
        XCTAssertTrue(OtherSources.isOther("hema:456"))
        XCTAssertFalse(OtherSources.isOther("7720559262480485401"))
        XCTAssertEqual(OtherSources.sourceLabel(forSeriesID: "xifan:a:b"), "西饭")
        XCTAssertEqual(OtherSources.sourceLabel(forSeriesID: "xifan:src:123:ep"), "西饭")
        XCTAssertEqual(OtherSources.sourceLabel(forSeriesID: "hema:1:2"), "河马")
        XCTAssertNil(OtherSources.sourceLabel(forSeriesID: "123"))
    }

    func testXifanParse() throws {
        let noEpisode = try OtherSources.shared.xifanParse("xifan:abc:123")
        XCTAssertEqual(noEpisode.source, "abc")
        XCTAssertEqual(noEpisode.duanjuId, "123")
        XCTAssertNil(noEpisode.episodeId)
        let withEpisode = try OtherSources.shared.xifanParse("xifan:abc:123:e1")
        XCTAssertEqual(withEpisode.episodeId, "e1")
        XCTAssertThrowsError(try OtherSources.shared.xifanParse("xifan:abc"))
        XCTAssertThrowsError(try OtherSources.shared.xifanParse("hema:abc"))
        XCTAssertThrowsError(try OtherSources.shared.xifanParse("xifan:a b:123"))
        XCTAssertThrowsError(try OtherSources.shared.xifanParse("xifan:abc:123:bad id"))
        XCTAssertThrowsError(try OtherSources.shared.xifanParse("xifan:abc:123:e1:extra"))
    }

    func testHemaParse() throws {
        let book = try OtherSources.shared.hemaParse("hema:456")
        XCTAssertEqual(book.bookId, "456")
        XCTAssertNil(book.chapterId)
        let chapter = try OtherSources.shared.hemaParse("hema:456:789")
        XCTAssertEqual(chapter.chapterId, "789")
        XCTAssertThrowsError(try OtherSources.shared.hemaParse("hema:abc"))
        XCTAssertThrowsError(try OtherSources.shared.hemaParse("xifan:1"))
        XCTAssertThrowsError(try OtherSources.shared.hemaParse("hema:1:2:3"))
    }

    func testHemaPageDataExtraction() throws {
        let html = """
        <html><body><script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"bookInfoVo":{"bookId":"456"},"chapterList":[{"chapterId":"1"}]}}}</script></body></html>
        """
        let data = try OtherSources.shared.hemaPageData(html: html)
        let info = data["bookInfoVo"] as? [String: Any]
        XCTAssertEqual(info?["bookId"] as? String, "456")
        XCTAssertNotNil(data["chapterList"])
        XCTAssertThrowsError(try OtherSources.shared.hemaPageData(html: "<html></html>"))
    }
}

final class PendingSyncStoreTests: XCTestCase {
    private var dir: URL!

    override func setUp() {
        super.setUp()
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("reelmac-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    func testDedupeByKindSeriesAndAccount() {
        let store = PendingSyncStore(directory: dir)
        store.enqueue(kind: "favorite", seriesId: "s1", add: true, accountId: "a1")
        store.enqueue(kind: "favorite", seriesId: "s1", add: false, accountId: "a1")
        XCTAssertEqual(store.count, 1)
        XCTAssertEqual(store.all().first?.add, false)

        // 同剧不同操作类型 / 不同账号互不覆盖
        store.enqueue(kind: "progress", seriesId: "s1", accountId: "a1")
        store.enqueue(kind: "favorite", seriesId: "s1", add: true, accountId: "a2")
        XCTAssertEqual(store.count, 3)
    }

    func testAccountScopingAndLegacyOps() {
        let store = PendingSyncStore(directory: dir)
        store.enqueue(kind: "favorite", seriesId: "s1", add: true, accountId: "a1")
        store.enqueue(kind: "favorite", seriesId: "s2", add: true, accountId: "a2")
        store.enqueue(kind: "historyDelete", seriesId: "s3") // 未登录/旧版遗留

        XCTAssertEqual(store.all(for: "a1").count, 2)
        XCTAssertEqual(store.all(for: "a2").count, 2)
        XCTAssertEqual(store.count(for: "a1"), 2)
        XCTAssertTrue(store.hasOtherAccounts(than: "a1"))

        // 清空 a1 队列（含 nil 遗留项），保留其他账号
        store.replace(for: "a1", with: [])
        XCTAssertEqual(store.count, 1)
        XCTAssertEqual(store.all().map(\.seriesId), ["s2"])

        store.remove(kind: "favorite", seriesId: "s2", accountId: "a2")
        XCTAssertEqual(store.count, 0)
    }

    func testPersistenceRoundTrip() {
        let store = PendingSyncStore(directory: dir)
        store.enqueue(kind: "progress", seriesId: "s1", accountId: nil)
        let reloaded = PendingSyncStore(directory: dir)
        XCTAssertEqual(reloaded.all().map(\.kind), ["progress"])
        XCTAssertNil(reloaded.all().first?.accountId)

        reloaded.clear(for: "a1") // nil 遗留项视为当前账号队列
        XCTAssertEqual(reloaded.count, 0)
        XCTAssertEqual(PendingSyncStore(directory: dir).count, 0)
    }

    func testClearAllAndCapacity() {
        let store = PendingSyncStore(directory: dir)
        for i in 0..<510 {
            store.enqueue(kind: "favorite", seriesId: "s\(i)", add: true, accountId: "a1")
        }
        XCTAssertEqual(store.count, 500)
        XCTAssertEqual(store.all().first?.seriesId, "s10")
        store.clear()
        XCTAssertEqual(store.count, 0)
    }
}

final class PreferencesAndUpdateTests: XCTestCase {
    func testPreferencesDecodeOldJSON() throws {
        let old = Data(#"{"quality":"1080p","themeMode":2,"danmakuEnabled":false}"#.utf8)
        let prefs = try JSONDecoder().decode(AppPreferences.self, from: old)
        XCTAssertEqual(prefs.quality, "1080p")
        XCTAssertEqual(prefs.themeMode, 2)
        XCTAssertFalse(prefs.danmakuEnabled)
        // 新字段使用默认值
        XCTAssertEqual(prefs.ambientLevel, 0)
        XCTAssertTrue(prefs.gaplessPlayback)
        XCTAssertTrue(prefs.autoRestartOnCoreUpdate)
        XCTAssertFalse(prefs.usageConsent)
        XCTAssertTrue(prefs.skipBySeries.isEmpty)
        XCTAssertEqual(prefs.restStart, 23 * 60 + 30)
    }

    func testCoreUpdateRestartReady() {
        var st = CoreUpdateStatus()
        XCTAssertFalse(st.isRestartReady)
        st.stagedExists = true
        XCTAssertFalse(st.isRestartReady, "stagedExists 单独出现不能算就绪")
        st.stagedVersion = "1.5.3"
        st.currentVersion = "1.5.2"
        XCTAssertTrue(st.isRestartReady)
        XCTAssertEqual(st.readyVersion, "1.5.3")
        st.currentVersion = "1.5.3"
        XCTAssertFalse(st.isRestartReady)
        st.restartRequired = true
        XCTAssertTrue(st.isRestartReady)
    }
}

final class LocalDatabaseTests: XCTestCase {
    func testReadWriteDeleteAndPersistence() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("reelmac-db-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = LocalDatabase(directory: dir)
        XCTAssertEqual(db.journalMode(), "wal")
        XCTAssertNil(db.read("missing"))
        XCTAssertTrue(db.write("k", Data("v1".utf8)))
        XCTAssertTrue(db.write("k", Data("v2".utf8)))
        XCTAssertEqual(db.read("k"), Data("v2".utf8))
        db.delete("k")
        XCTAssertNil(db.read("k"))

        XCTAssertTrue(db.write("persist", Data([0, 1, 2, 255])))
        let reopened = LocalDatabase(directory: dir)
        XCTAssertEqual(reopened.read("persist"), Data([0, 1, 2, 255]))
    }
}

final class SourcePolicyTests: XCTestCase {
    func testBundledPolicyVerifiesAndTamperRejected() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "source-policy", withExtension: "json", subdirectory: "Resources"))
        let data = try Data(contentsOf: url)
        let payload = try SourcePolicyStore.verify(data)
        XCTAssertEqual(payload.schema, 1)
        XCTAssertEqual(payload.xifan.baseURL, "https://xifan-api-cn.youlishipin.com")

        var env = try JSONDecoder().decode(SignedSourcePolicyEnvelope.self, from: data)
        env.payload = Data(#"{"schema":1,"version":999,"xifan":{},"hema":{}}"#.utf8).base64EncodedString()
        let tampered = try JSONEncoder().encode(env)
        XCTAssertThrowsError(try SourcePolicyStore.verify(tampered)) { error in
            guard case SourcePolicyError.badSignature = error else {
                return XCTFail("expected badSignature, got \(error)")
            }
        }
    }

    func testInvalidEnvelopeRejected() {
        XCTAssertThrowsError(try SourcePolicyStore.verify(Data("{}".utf8)))
    }
}

final class OtherMediaResolutionTests: XCTestCase {
    private final class CallCounter: @unchecked Sendable {
        var value = 0
    }

    func testHeadFailureFallsBackToOriginal() async throws {
        let original = "https://1.1.1.1/video.mp4"
        let outcome = try await resolveOtherMediaURL(original) { _ in
            throw URLError(.timedOut)
        }
        XCTAssertEqual(outcome.url, original)
        XCTAssertNotNil(outcome.warning)
    }

    func testRedirectToPrivateAddressIsRejected() async {
        do {
            _ = try await resolveOtherMediaURL("https://1.1.1.1/a") { _ in
                (URL(string: "https://127.0.0.1/b"), 302)
            }
            XCTFail("expected blockedURL")
        } catch let error as OtherSourceError {
            guard case .blockedURL = error else {
                return XCTFail("expected blockedURL, got \(error)")
            }
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testMaxRedirectsFallsBackToOriginal() async throws {
        let original = "https://1.1.1.1/start"
        let counter = CallCounter()
        let outcome = try await resolveOtherMediaURL(original) { _ in
            counter.value += 1
            return (URL(string: "https://1.1.1.1/r\(counter.value)"), 302)
        }
        XCTAssertEqual(counter.value, 5)
        XCTAssertEqual(outcome.url, original)
        XCTAssertNotNil(outcome.warning)
    }
}

final class OtherSourcesP0Tests: XCTestCase {
    func testHemaBrowseValidation() {
        let source = OtherSources.shared
        XCTAssertNoThrow(try source.validateHemaBrowse(
            data: ["page": 2, "typeThreeId": "3"], requestedPage: 2, slug: "3"))
        XCTAssertNoThrow(try source.validateHemaBrowse(
            data: ["page": 1], requestedPage: 1, slug: "0"))
        XCTAssertThrowsError(try source.validateHemaBrowse(
            data: ["page": 1, "typeThreeId": "3"], requestedPage: 2, slug: "3"))
        XCTAssertThrowsError(try source.validateHemaBrowse(
            data: ["page": 2, "typeThreeId": "4"], requestedPage: 2, slug: "3"))
        XCTAssertThrowsError(try source.validateHemaBrowse(
            data: ["typeThreeId": "3"], requestedPage: 2, slug: "3"))
    }

    func testHemaHasNextPage() {
        let source = OtherSources.shared
        XCTAssertTrue(source.hemaHasNextPage(
            html: #"<a class="next" href="/browse/3/2">下一页</a>"#,
            browsePath: "/browse", slug: "3", page: 1))
        XCTAssertTrue(source.hemaHasNextPage(
            html: #"<a href='/browse/3/2'>下一页</a>"#,
            browsePath: "/browse", slug: "3", page: 1))
        XCTAssertFalse(source.hemaHasNextPage(
            html: #"<a href="/browse/3/2?from=next">下一页</a>"#,
            browsePath: "/browse", slug: "3", page: 1))
        XCTAssertFalse(source.hemaHasNextPage(
            html: #"<a href="/browse/3/2">下一页</a>"#,
            browsePath: "/browse", slug: "3", page: 2))
    }

    func testHemaDetailKeepsLockedEpisodesAndFiltersBadRows() throws {
        let pageProps: [String: Any] = [
            "bookInfoVo": ["bookId": "456", "bookName": "测试短剧"],
            "chapterList": [
                ["chapterId": "1", "chapterIndex": 1, "chapterName": "第一集",
                 "isCharge": "0", "bookId": "456", "chapterVideoVo": ["mp4720p": "https://cdn.example.com/1.mp4"]],
                ["chapterId": "1", "chapterIndex": 1, "chapterName": "重复分集",
                 "isCharge": "0", "bookId": "456"],
                ["chapterId": "2", "chapterIndex": 2, "chapterName": "错误剧集",
                 "isCharge": "0", "bookId": "999"],
                ["chapterId": "3", "chapterIndex": 3, "chapterName": "第三集",
                 "isCharge": "1", "bookId": "456"]
            ]
        ]
        let html = try makeHemaHTML(pageProps)
        let detail = try OtherSources.shared.parseHemaDetail(html: html, seriesId: "hema:456")
        XCTAssertEqual(detail.id, "hema:456")
        XCTAssertEqual(detail.count, 2)
        XCTAssertEqual(detail.episodes.map(\.index), [1, 3])
        XCTAssertEqual(detail.episodes.map(\.vid), ["hema:456:1", "hema:456:3"])
        XCTAssertEqual(detail.episodes.map(\.locked), [false, true])
    }

    func testHemaDetailRejectsMismatchedBookInfo() throws {
        let html = try makeHemaHTML(["bookInfoVo": ["bookId": "999"], "chapterList": []])
        XCTAssertThrowsError(try OtherSources.shared.parseHemaDetail(html: html, seriesId: "hema:456"))
    }

    func testXifanDetailNormalizesVidKeepsLockedAndFiltersConflict() throws {
        let result: [String: Any] = [
            "source": "jiuzhou",
            "duanjuId": "253",
            "title": "天龙战神",
            "playViewText": "1.2万",
            "coverImageUrl": "https://cdn.example.com/cover.jpg",
            "episodeList": [
                ["episodeId": "e1", "index": 1, "title": "爱归良辰", "unlock": true,
                 "playUrl": "https://cdn.example.com/1.mp4", "videoDuration": 120],
                ["episodeId": "e2", "index": 2, "title": "第二集", "unlock": false],
                ["episodeId": "bad id", "index": 3, "title": "无效分集", "unlock": true]
            ]
        ]
        let detail = try OtherSources.shared.parseXifanDetail(
            result: result, seriesId: "xifan:jiuzhou:253:ep4")
        XCTAssertEqual(detail.id, "xifan:jiuzhou:253")
        XCTAssertEqual(detail.count, 2)
        XCTAssertEqual(detail.episodes.map(\.vid), ["xifan:jiuzhou:253:e1", "xifan:jiuzhou:253:e2"])
        XCTAssertEqual(detail.episodes.map(\.title), ["", "第二集"])
        XCTAssertEqual(detail.episodes.map(\.locked), [false, true])
        XCTAssertEqual(detail.plays, 12000)
    }

    func testXifanEpisodeDisplayTitleUnchangedWhenNoConflict() {
        let title = OtherSources.shared.xifanEpisodeDisplayTitle(
            seriesId: "xifan:abc:1", seriesTitle: "普通剧", title: "第一集")
        XCTAssertEqual(title, "第一集")
    }

    func testDetailEpisodeDecodesLegacyWithoutLocked() throws {
        let ep = try JSONDecoder().decode(DetailEpisode.self,
                                          from: Data(#"{"index":1,"vid":"hema:1:2"}"#.utf8))
        XCTAssertNil(ep.locked)
    }

    private func makeHemaHTML(_ pageProps: [String: Any]) throws -> String {
        let root: [String: Any] = ["props": ["pageProps": pageProps]]
        let data = try JSONSerialization.data(withJSONObject: root)
        let json = String(decoding: data, as: UTF8.self)
        return "<script id=\"__NEXT_DATA__\" type=\"application/json\">\(json)</script>"
    }
}

final class OtherSourceNetworkingTests: XCTestCase {
    private actor Counter {
        private var value = 0
        func increment() { value += 1 }
        func count() -> Int { value }
    }

    func testErrorMapping() {
        XCTAssertNil(mapOtherHTTPStatus(200))
        XCTAssertEqual(mapOtherHTTPStatus(403), .unavailable("请求过于频繁或拒绝访问"))
        XCTAssertEqual(mapOtherHTTPStatus(429), .unavailable("请求过于频繁或拒绝访问"))
        XCTAssertEqual(mapOtherHTTPStatus(503), .unavailable("上游暂时不可用"))
        XCTAssertEqual(mapPublicHTTPError(URLError(.timedOut)), .timeout)
        XCTAssertEqual(mapPublicHTTPError(URLError(.notConnectedToInternet)),
                       .unavailable("网络请求失败，请检查网络后重试"))
        let already = OtherSourceError.locked("锁定")
        XCTAssertEqual(mapPublicHTTPError(already), already)
    }

    func testCacheKeyStableAndPageScoped() {
        let a = otherSourceCacheKey(source: "xifan", path: "/search",
                                    params: ["keyword": "测试", "pageIndex": "1"])
        let b = otherSourceCacheKey(source: "xifan", path: "/search",
                                    params: ["pageIndex": "1", "keyword": "测试"])
        let c = otherSourceCacheKey(source: "xifan", path: "/search",
                                    params: ["keyword": "测试", "pageIndex": "2"])
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
        XCTAssertNotEqual(a, otherSourceCacheKey(source: "hema", path: "/drama/1", params: [:]))
    }

    func testInFlightCoalescingAndCacheHit() async throws {
        let cache = OtherSourceCache()
        let counter = Counter()
        let key = "xifan|/detail|a=1"
        let first = try await withThrowingTaskGroup(of: Data.self) { group in
            for _ in 0..<4 {
                group.addTask {
                    try await cache.value(for: key, ttl: 60) {
                        await counter.increment()
                        try await Task.sleep(nanoseconds: 30_000_000)
                        return Data("payload".utf8)
                    }
                }
            }
            var output = Data()
            for try await data in group { output = data }
            return output
        }
        XCTAssertEqual(first, Data("payload".utf8))
        let firstCount = await counter.count()
        XCTAssertEqual(firstCount, 1)

        let cached = try await cache.value(for: key, ttl: 60) {
            await counter.increment()
            return Data("other".utf8)
        }
        XCTAssertEqual(cached, Data("payload".utf8))
        let finalCount = await counter.count()
        XCTAssertEqual(finalCount, 1)
    }

    func testHostCooldownMatrix() async {
        let cooldown = HostCooldown()
        let now = Date(timeIntervalSince1970: 1_000)
        let host = "xifan-api-cn.youlishipin.com"
        let idle = await cooldown.shouldSkip(host, now: now)
        XCTAssertFalse(idle)

        await cooldown.recordFailure(host, now: now)
        let one = await cooldown.shouldSkip(host, now: now)
        XCTAssertFalse(one)

        await cooldown.recordFailure(host, now: now)
        let cooling = await cooldown.shouldSkip(host, now: now.addingTimeInterval(59))
        XCTAssertTrue(cooling)
        let expired = await cooldown.shouldSkip(host, now: now.addingTimeInterval(61))
        XCTAssertFalse(expired)

        await cooldown.recordSuccess(host)
        let afterSuccess = await cooldown.shouldSkip(host, now: now.addingTimeInterval(1_000))
        XCTAssertFalse(afterSuccess)
    }
}

final class CoreUpdateCadenceTests: XCTestCase {
    func testCadence() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(CoreUpdateCadence.shouldCheck(lastCheckAt: nil, now: now))
        XCTAssertTrue(CoreUpdateCadence.shouldCheck(lastCheckAt: 0, now: now))
        XCTAssertFalse(CoreUpdateCadence.shouldCheck(lastCheckAt: 1_000_000 - 3_600, now: now))
        XCTAssertFalse(CoreUpdateCadence.shouldCheck(lastCheckAt: 1_000_000 - 21_599, now: now))
        XCTAssertTrue(CoreUpdateCadence.shouldCheck(lastCheckAt: 1_000_000 - 21_600, now: now))
        XCTAssertFalse(CoreUpdateCadence.shouldCheck(lastCheckAt: 1_000_050, now: now))
    }
}

final class OtherGeometryTests: XCTestCase {
    func testDeriveOtherDefinition() {
        XCTAssertEqual(deriveOtherDefinition(width: 1920, height: 1080), "1080p")
        XCTAssertEqual(deriveOtherDefinition(width: 720, height: 1280), "720p")
        XCTAssertEqual(deriveOtherDefinition(width: 480, height: 854), "480p")
        XCTAssertEqual(deriveOtherDefinition(width: 360, height: 640), "360p")
        XCTAssertEqual(deriveOtherDefinition(width: 0, height: 0), "自动")
        XCTAssertEqual(deriveOtherDefinition(width: 240, height: 426), "240p")
    }
}

final class SourcePolicyP2Tests: XCTestCase {
    func testExpiryHelpers() {
        let now = Date(timeIntervalSince1970: 1_800_000_000) // 2027-01-15
        var payload = SourcePolicyPayload(version: 1, expiresAt: nil)
        XCTAssertFalse(SourcePolicyStore.isExpired(payload, now: now))
        payload.expiresAt = "2026-12-31"
        XCTAssertTrue(SourcePolicyStore.isExpired(payload, now: now))
        payload.expiresAt = "2027-12-31"
        XCTAssertFalse(SourcePolicyStore.isExpired(payload, now: now))
        payload.expiresAt = "not-a-date"
        XCTAssertNil(SourcePolicyStore.expiryDate(payload.expiresAt))
    }

    func testLegacyPolicyDecodesMediaDefaultsAndConflictOverride() throws {
        let legacy = Data(#"{"xifan":{"userAgent":"API-UA"},"hema":{"accept":"text/html"}}"#.utf8)
        let policy = try JSONDecoder().decode(SourcePolicyPayload.self, from: legacy)
        XCTAssertEqual(policy.xifan.userAgent, "API-UA")
        XCTAssertEqual(policy.xifan.mediaUserAgent, "Mozilla/5.0")
        XCTAssertEqual(policy.xifan.mediaReferer, "")
        XCTAssertEqual(policy.hema.mediaUserAgent, "Mozilla/5.0")
        XCTAssertEqual(policy.hema.mediaReferer, "")
        XCTAssertNil(policy.xifanTitleConflicts)

        let customized = Data(#"{"xifan":{"mediaUserAgent":"CustomUA","mediaReferer":"https://ref.example/"},"xifanTitleConflicts":{"k":["bad"]}}"#.utf8)
        let p2 = try JSONDecoder().decode(SourcePolicyPayload.self, from: customized)
        XCTAssertEqual(p2.xifan.mediaUserAgent, "CustomUA")
        XCTAssertEqual(p2.xifan.mediaReferer, "https://ref.example/")
        XCTAssertEqual(p2.xifanTitleConflicts?["k"], ["bad"])
    }
}


final class OtherMediaProxyTests: XCTestCase {
    private final class HeaderBox: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [[String: String]] = []
        func append(_ headers: [String: String]) { lock.lock(); values.append(headers); lock.unlock() }
        func all() -> [[String: String]] { lock.lock(); defer { lock.unlock() }; return values }
    }

    private final class TestHTTPServer: @unchecked Sendable {
        typealias Handler = @Sendable (String, [String: String]) -> (Int, [String: String], Data)
        private let listener: NWListener
        private let queue = DispatchQueue(label: "reelmac.test.http")
        private let handler: Handler

        init(handler: @escaping Handler) throws {
            self.handler = handler
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            listener = try NWListener(using: params)
        }

        func start() throws -> UInt16 {
            let sem = DispatchSemaphore(value: 0)
            var bound: UInt16?
            listener.stateUpdateHandler = { state in
                if case .ready = state { bound = self.listener.port?.rawValue; sem.signal() }
                if case .failed = state { sem.signal() }
            }
            listener.newConnectionHandler = { [weak self] conn in
                guard let self else { return }
                conn.start(queue: self.queue)
                self.receive(conn, Data())
            }
            listener.start(queue: queue)
            _ = sem.wait(timeout: .now() + 2)
            guard let bound, bound > 0 else { throw NSError(domain: "test", code: 1) }
            return bound
        }

        func stop() { listener.cancel() }

        private func receive(_ conn: NWConnection, _ buffer: Data) {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, done, _ in
                guard let self else { return }
                var buf = buffer
                if let data { buf.append(data) }
                if let end = buf.range(of: Data("\r\n\r\n".utf8)) {
                    let head = String(decoding: buf[..<end.lowerBound], as: UTF8.self)
                    let lines = head.split(separator: "\r\n")
                    let parts = (lines.first.map(String.init) ?? "").split(separator: " ")
                    let path = parts.count > 1 ? String(parts[1]) : "/"
                    var headers: [String: String] = [:]
                    for line in lines.dropFirst() {
                        guard let colon = line.firstIndex(of: ":") else { continue }
                        headers[String(line[..<colon]).lowercased()] =
                            String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                    }
                    let (status, extra, body) = self.handler(path, headers)
                    var out = "HTTP/1.1 \(status) Test\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
                    for (k, v) in extra { out += "\(k): \(v)\r\n" }
                    out += "\r\n"
                    var payload = Data(out.utf8)
                    payload.append(body)
                    conn.send(content: payload, completion: .contentProcessed { _ in conn.cancel() })
                    return
                }
                if done { conn.cancel(); return }
                self.receive(conn, buf)
            }
        }
    }

    func testProxyRejectsPrivateTargetByDefault() async {
        let proxy = OtherMediaProxy()
        do {
            _ = try await proxy.register(target: URL(string: "https://127.0.0.1/video.mp4")!,
                                         userAgent: "UA", referer: nil)
            XCTFail("expected upstreamBlocked")
        } catch let error as OtherMediaProxy.ProxyError {
            XCTAssertEqual(error, .upstreamBlocked)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
        proxy.stop()
    }

    func testProxyPassesRangeAndHeaders() async throws {
        let box = HeaderBox()
        let server = try TestHTTPServer { path, headers in
            box.append(headers)
            if headers["range"] == "bytes=0-3" {
                return (206, ["Content-Type": "video/mp4", "Accept-Ranges": "bytes",
                              "Content-Range": "bytes 0-3/10", "Content-Length": "4"],
                        Data("0123".utf8))
            }
            return (200, ["Content-Type": "video/mp4", "Content-Length": "10"],
                    Data("0123456789".utf8))
        }
        let port = try server.start()
        defer { server.stop() }
        let proxy = OtherMediaProxy(validateTarget: { _ in true })
        defer { proxy.stop() }
        let target = URL(string: "http://127.0.0.1:\(port)/video.mp4")!
        let proxied = try await proxy.register(target: target, userAgent: "TestUA",
                                               referer: "https://ref.example/")
        XCTAssertTrue(proxied.hasPrefix("http://127.0.0.1:"))
        var req = URLRequest(url: URL(string: proxied)!)
        req.setValue("bytes=0-3", forHTTPHeaderField: "Range")
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: req)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 206)
        XCTAssertEqual(data, Data("0123".utf8))
        XCTAssertEqual(http.value(forHTTPHeaderField: "Content-Range"), "bytes 0-3/10")
        let seen = try XCTUnwrap(box.all().first)
        XCTAssertEqual(seen["user-agent"], "TestUA")
        XCTAssertEqual(seen["referer"], "https://ref.example/")
        XCTAssertEqual(seen["range"], "bytes=0-3")
    }

    func testProxyFollowsRedirectAndRetriesWithAlternateReferer() async throws {
        let box = HeaderBox()
        let server = try TestHTTPServer { path, headers in
            box.append(headers)
            if path == "/redirect" {
                return (302, ["Location": "/video.mp4"], Data())
            }
            if headers["referer"] == "https://alt.example/" {
                return (200, ["Content-Type": "video/mp4", "Content-Length": "2"], Data("ok".utf8))
            }
            return (403, ["Content-Type": "text/plain"], Data("forbidden".utf8))
        }
        let port = try server.start()
        defer { server.stop() }
        let proxy = OtherMediaProxy(validateTarget: { _ in true })
        defer { proxy.stop() }
        let target = URL(string: "http://127.0.0.1:\(port)/redirect")!
        let proxied = try await proxy.register(target: target, userAgent: "TestUA",
                                               referer: "https://bad.example/",
                                               alternateReferer: "https://alt.example/")
        let config = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(from: URL(string: proxied)!)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 200)
        XCTAssertEqual(data, Data("ok".utf8))
        let referers = box.all().compactMap { $0["referer"] }
        XCTAssertTrue(referers.contains("https://bad.example/"))
        XCTAssertTrue(referers.contains("https://alt.example/"))
    }
}

final class CrossSourceRecoveryTests: XCTestCase {
    private func series(_ id: String, _ title: String) -> Series {
        Series(id: id, title: title)
    }

    func testNormalizedTitle() {
        XCTAssertEqual(normalizedOtherTitle(" 天龙·战神！ "), "天龙战神")
        XCTAssertEqual(normalizedOtherTitle("ABC 123"), "abc123")
    }

    func testPickCrossSourceSeriesPrefersExactThenContains() {
        let items = [series("hema:1", "天龙战神番外"), series("hema:2", "天龙战神")]
        XCTAssertEqual(pickCrossSourceSeries(items, title: "天龙·战神")?.id, "hema:2")
        XCTAssertEqual(pickCrossSourceSeries([series("hema:3", "天龙战神 第二季")], title: "天龙战神")?.id, "hema:3")
        XCTAssertNil(pickCrossSourceSeries([series("hema:4", "别的剧")], title: "天龙战神"))
        XCTAssertNil(pickCrossSourceSeries(items, title: "  "))
    }

    func testPickCrossSourceEpisodeSkipsLockedAndMissing() {
        let detail = Detail(id: "hema:2", title: "天龙战神", cover: nil, intro: nil,
                            count: 3, serialStatus: nil, statusText: nil, rating: nil,
                            heat: nil, tag: nil, plays: nil, follows: nil,
                            multiSeason: false, seasonIndex: nil, relatedAlbumId: nil,
                            originalBook: nil, bookId: nil, actors: nil, cast: nil,
                            episodes: [
                                DetailEpisode(index: 1, title: "一", vid: "hema:2:1", locked: false),
                                DetailEpisode(index: 2, title: "二", vid: "hema:2:2", locked: true),
                                DetailEpisode(index: 3, title: "三", vid: "hema:2:3", locked: false)
                            ])
        XCTAssertEqual(pickCrossSourceEpisode(in: detail, episodeNo: 1), 0)
        XCTAssertNil(pickCrossSourceEpisode(in: detail, episodeNo: 2))
        XCTAssertEqual(pickCrossSourceEpisode(in: detail, episodeNo: 3), 2)
        XCTAssertNil(pickCrossSourceEpisode(in: detail, episodeNo: 9))
    }

    func testOtherSourceKind() {
        XCTAssertEqual(OtherSources.otherSourceKind(of: "xifan:a:b"), .xifan)
        XCTAssertEqual(OtherSources.otherSourceKind(of: "hema:123"), .hema)
        XCTAssertNil(OtherSources.otherSourceKind(of: "abc"))
    }
}


final class PlayerLayoutTests: XCTestCase {
    func testGlassMenuNarrowBreakpoint() {
        XCTAssertTrue(GlassMenu.isNarrow(width: 320))
        XCTAssertTrue(GlassMenu.isNarrow(width: 479))
        XCTAssertFalse(GlassMenu.isNarrow(width: 480))
        XCTAssertFalse(GlassMenu.isNarrow(width: 1024))
    }

    func testResponsiveControlBreakpoints() {
        XCTAssertEqual(PlayerView.controlLayout(forWidth: 320), .compact)
        XCTAssertEqual(PlayerView.controlLayout(forWidth: 370), .compact)
        XCTAssertEqual(PlayerView.controlLayout(forWidth: 429), .compact)
        XCTAssertEqual(PlayerView.controlLayout(forWidth: 430), .medium)
        XCTAssertEqual(PlayerView.controlLayout(forWidth: 679), .medium)
        XCTAssertEqual(PlayerView.controlLayout(forWidth: 680), .full)
        XCTAssertEqual(PlayerView.controlLayout(forWidth: 1280), .full)
    }
}

final class AdaptiveQualityTests: XCTestCase {
    private func gear(_ def: String, shortSide: Int) -> Gear {
        Gear(definition: def, codec: "h264", fps: nil,
             width: shortSide, height: Int(Double(shortSide) * 16.0 / 9.0),
             mainUrl: "http://127.0.0.1/\(def)")
    }

    func testAutoPickGearUsesBandwidthWhenMeasured() {
        let gears = [gear("1080p", shortSide: 1080), gear("720p", shortSide: 720),
                     gear("480p", shortSide: 480), gear("360p", shortSide: 360)]
        XCTAssertEqual(MediaService.autoPickGear(gears, bps: nil)?.definition, "1080p")
        XCTAssertEqual(MediaService.autoPickGear(gears, bps: 3_000_000)?.definition, "1080p")
        XCTAssertEqual(MediaService.autoPickGear(gears, bps: 1_500_000)?.definition, "720p")
        XCTAssertEqual(MediaService.autoPickGear(gears, bps: 1_400_000)?.definition, "720p")
        XCTAssertEqual(MediaService.autoPickGear(gears, bps: 1_300_000)?.definition, "480p")
        XCTAssertEqual(MediaService.autoPickGear(gears, bps: 900_000)?.definition, "360p")
        XCTAssertEqual(MediaService.autoPickGear(gears, bps: 1)?.definition, "360p")
    }

    func testAutoPickGearRespectsMaxShortSide() {
        let gears = [gear("1080p", shortSide: 1080), gear("720p", shortSide: 720)]
        XCTAssertEqual(MediaService.autoPickGear(gears, bps: 10_000_000, maxShortSide: 720)?.definition, "720p")
    }

}
