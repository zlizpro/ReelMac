import XCTest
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
