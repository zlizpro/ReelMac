import AVFoundation
import Foundation
import GuoDuoKit

let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
let dataDir = support.appendingPathComponent("GuoDuoMac", isDirectory: true).path
try FileManager.default.createDirectory(atPath: dataDir, withIntermediateDirectories: true)

let done = DispatchSemaphore(value: 0)
Task { @MainActor in
    do {
        let catalog = try CatalogService(dataDir: dataDir)
        let media = MediaService(catalog: catalog)
        print("Core=\(catalog.coreVersion) target=\(catalog.target) mediaBase=\(catalog.mediaBaseURL)")

        let home = try catalog.home()
        print("home: channels=\(home.channels.map(\.label)), forYou=\(home.forYou.items.count), continue=\(home.continueItems.count), cell=\(home.cell ?? "")")
        let s = home.forYou.items[0]
        print("  card: \(s.title) | \(s.epText) | \(s.playText)")

        let fy = try catalog.forYou(cell: home.cell ?? "", session: home.session ?? "")
        print("foryou: items=\(fy.items.count), more=\(fy.more ?? false)")

        let rank = try catalog.rank()
        print("rank: items=\(rank.items.count), top=\(rank.items.first?.title ?? "-")")

        let suggest = try catalog.suggest(q: "短剧")
        print("suggest: words=\(suggest.items?.count ?? 0), series=\(suggest.series?.count ?? 0)")

        for q in ["短剧", "废土", "剑圣", "tqsy"] {
            do {
                let search = try catalog.searchWithFallback(q: q)
                print("search[\(q)]: items=\(search.items.count), total=\(search.total ?? 0), more=\(search.more ?? false)")
            } catch {
                print("search[\(q)]: UNAVAILABLE -> \(error)")
            }
        }

        let me = try catalog.me()
        print("me: loggedIn=\(me.loggedIn ?? false), accounts=\(me.accountsCount ?? 0)")

        let sid = rank.items.first?.id ?? "7722558818290256921"
        let detail = try catalog.detail(id: sid)
        print("detail: \(detail.title) | 集数=\(detail.episodeCount) | 演员=\(detail.actors?.count ?? 0)")
        guard let ep = detail.episodes.first else { throw NSError(domain: "probe", code: 1, userInfo: [NSLocalizedDescriptionKey: "无分集"]) }
        print("  ep1: index=\(ep.index) duration=\(ep.duration ?? 0)s vid=\(ep.vid)")

        let seasons = try catalog.seasons(id: sid, quick: true)
        print("seasons: \(seasons.count)")

        let gears = try media.gears(for: ep.vid)
        print("gears: \(gears.count) -> \(gears.map { "\($0.definition)/\($0.codec ?? "?")/\($0.shortSide)" })")
        guard let gear = media.pickGear(gears, prefer: "720p") else {
            throw NSError(domain: "probe", code: 2, userInfo: [NSLocalizedDescriptionKey: "无可用清晰度"])
        }
        print("picked: \(gear.label) url=\(gear.mainUrl ?? "-")")

        let danmaku = try catalog.danmaku(id: sid, vid: ep.vid, durationSec: ep.duration ?? 0)
        print("danmaku: items=\(danmaku.items.count), total=\(danmaku.total ?? 0)")

        let comments = try catalog.comments(id: sid, vid: ep.vid)
        print("comments: items=\(comments.items.count), total=\(comments.total ?? 0)")

        // Step 3：真实起播验证
        let engine = PlaybackEngine()
        engine.fallbackGearProvider = { side in media.pickGear(gears, maxShortSide: media.nextLowerQuality(currentShortSide: side)) }
        engine.load(gear: gear, startAt: 0, autoPlay: true,
                    meta: PlaybackMeta(seriesId: sid, title: detail.title,
                                       cover: detail.cover ?? "",
                                       episodeIndex: ep.index - 1, episodeNo: ep.index),
                    gears: gears)
        for _ in 0..<100 {
            if (engine.state == .playing || engine.state == .paused) && engine.duration > 0 && engine.currentTime > 1.5 { break }
            if engine.state == .failed { break }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        print("playback: state=\(engine.state) time=\(String(format: "%.2f", engine.currentTime))s duration=\(String(format: "%.2f", engine.duration))s buffered=\(String(format: "%.2f", engine.buffered))s error=\(engine.errorMessage ?? "none")")
        if let item = engine.avPlayer.currentItem,
           let tracks = try? await item.asset.loadTracks(withMediaType: .video),
           let size = try? await tracks.first?.load(.naturalSize) {
            print("  video: \(Int(size.width))x\(Int(size.height))")
        }
        guard (engine.state == .playing || engine.state == .paused), engine.currentTime > 1.0 else {
            throw NSError(domain: "probe", code: 3, userInfo: [NSLocalizedDescriptionKey: "播放未就绪: \(engine.state) \(engine.errorMessage ?? "")"])
        }
        // Step 4：手机遥控服务自检
        let remote = RemoteService.shared
        remote.catalog = catalog
        let bridge = PlaybackRemoteBridge(engine: engine, catalog: catalog)
        bridge.preferredQuality = "720p"
        remote.delegate = bridge
        remote.start()
        print("remote: port=\(remote.port) lan=\(remote.lanBaseURL?.absoluteString ?? "-")")
        guard let base = URL(string: "http://127.0.0.1:\(remote.port)/") else {
            throw NSError(domain: "probe", code: 4, userInfo: [NSLocalizedDescriptionKey: "遥控地址无效"])
        }
        func req(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> (Int, [String: Any]) {
            var r = URLRequest(url: URL(string: "http://127.0.0.1:\(remote.port)/\(path)")!)
            r.httpMethod = method
            if let body {
                r.setValue("application/json", forHTTPHeaderField: "Content-Type")
                r.httpBody = try JSONSerialization.data(withJSONObject: body)
            }
            let (data, resp) = try await URLSession.shared.data(for: r)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            return (code, obj)
        }
        let (page, _) = try await URLSession.shared.data(for: URLRequest(url: base))
        print("  companion.html: \(page.count) bytes, placeholder replaced=\(!String(decoding: page, as: UTF8.self).contains("__TV_SESSION__"))")
        let state = try await req("api/remote/state")
        let pair = try await req("api/pair/info")
        let status = try await req("api/status")
        let key = try await req("api/remote/key", method: "POST", body: ["key": "playpause", "phase": "tap"])
        let ctrl = try await req("api/control", method: "POST", body: ["action": "pause"])
        let homeAPI = try await req("api/home")
        let searchAPI = try await req("api/search?q=\("废土".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")")
        let detailAPI = try await req("api/detail?id=\(sid)")
        let volume = try await req("api/remote/volume")
        print("  state: on=\(state.1["on"] ?? "?") needPassword=\(state.1["needPassword"] ?? "?")")
        print("  pair: app=\(pair.1["app"] ?? "?") api=\(pair.1["api"] ?? "?") id=\(pair.1["id"] ?? "?")")
        print("  status: title=\(status.1["title"] ?? "?") episode=\(status.1["episode"] ?? "?") playing=\(status.1["playing"] ?? "?")")
        print("  key: \(key.0) ok=\(key.1["ok"] ?? "?")  control: \(ctrl.0)\(ctrl.1["error"] ?? "")")
        print("  home: \(homeAPI.0) items=\((homeAPI.1["items"] as? [[String: Any]])?.count ?? 0)")
        print("  search: \(searchAPI.0) items=\((searchAPI.1["items"] as? [[String: Any]])?.count ?? 0)")
        print("  detail: \(detailAPI.0) title=\(detailAPI.1["title"] ?? "?")")
        print("  volume: \(volume.0) volume=\(volume.1["volume"] ?? "?") max=\(volume.1["max"] ?? "?")")
        guard state.0 == 200, pair.0 == 200, status.0 == 200,
              key.0 == 200, ctrl.0 == 200, homeAPI.0 == 200,
              searchAPI.0 == 200, detailAPI.0 == 200, volume.0 == 200,
              page.count > 100_000 else {
            throw NSError(domain: "probe", code: 5, userInfo: [NSLocalizedDescriptionKey: "遥控接口自检失败"])
        }
        remote.stop()

        // Step 6：本地 Store 持久化 / 关怀计时 / 预告 1.2 秒 / 登录二维码
        let tmpStore = LocalStore(dataDir: "/tmp/gd_probe_store")
        let e = LibraryEntry(seriesId: "probe_series", title: "探针剧", cover: "",
                             vid: "probe_vid", episodeIndex: 3, episodeCount: 12,
                             positionMs: 45_000, durationMs: 100_000)
        tmpStore.setFavorite("probe_series", enabled: true, entry: e)
        tmpStore.recordProgress(e)
        tmpStore.updatePrefs { $0.homePreview = false; $0.restStart = 23 * 60 + 30 }
        let reopened = LocalStore(dataDir: "/tmp/gd_probe_store")
        print("store: fav=\(reopened.favorites().count) hist=\(reopened.history().count) preview=\(reopened.prefs.homePreview) resume=\(reopened.resumePosition("probe_series") ?? (-1, -1))")
        guard reopened.isFavorite("probe_series"), reopened.history().count == 1,
              !reopened.prefs.homePreview else {
            throw NSError(domain: "probe", code: 6, userInfo: [NSLocalizedDescriptionKey: "本地库持久化失败"])
        }
        try? FileManager.default.removeItem(atPath: "/tmp/gd_probe_store/library.json")

        let care = WatchCare.shared
        let crossMidnight = WatchCare.inWindow(minute: 2 * 60, start: 23 * 60 + 30, end: 7 * 60)
        let outside = WatchCare.inWindow(minute: 12 * 60, start: 23 * 60 + 30, end: 7 * 60)
        print("care: crossMidnight=\(crossMidnight) outside=\(outside) window=\(WatchCare.rangeLabel(start: 1410, end: 420))")
        guard crossMidnight, !outside else {
            throw NSError(domain: "probe", code: 7, userInfo: [NSLocalizedDescriptionKey: "休息时段判定失败"])
        }

        let qr = try catalog.qrStart()
        print("login.qr.start: token=\(qr.token.prefix(8))… qrDataURL=\((qr.qr ?? "").hasPrefix("data:image"))")
        guard !qr.token.isEmpty, (qr.qr ?? "").hasPrefix("data:image") else {
            throw NSError(domain: "probe", code: 8, userInfo: [NSLocalizedDescriptionKey: "扫码登录二维码生成失败"])
        }

        let preview = ShelfPreviewPlayer()
        let previewGear = media.pickGear(gears, prefer: "540p") ?? gear
        preview.schedule(seriesId: sid, resumeAtMs: 0) { previewGear }
        try await Task.sleep(nanoseconds: 600_000_000)
        let earlyPreview = preview.player != nil
        try await Task.sleep(nanoseconds: 900_000_000)
        let latePreview = preview.player != nil
        print("preview: before1.2s=\(earlyPreview) after1.2s=\(latePreview) active=\(preview.activeSeriesId ?? "-")")
        guard !earlyPreview, latePreview else {
            throw NSError(domain: "probe", code: 9, userInfo: [NSLocalizedDescriptionKey: "1.2s 静音预告调度失败"])
        }
        preview.cancel()

        catalog.shutdown()
        print("ALL OK")
    } catch {
        print("ERROR: \(error)")
        done.signal()
        exit(1)
    }
    done.signal()
}
DispatchQueue.global().async {
    done.wait()
    exit(0)
}
RunLoop.main.run()
