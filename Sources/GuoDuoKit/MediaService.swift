import Foundation

///取流与清晰度选择：对接核心的 CENC 本地解密代理，AVPlayer 直接吃本地 HTTP 流。
public final class MediaService {
    private let catalog: CatalogService
    private let lock = NSLock()
    private var cache: [String: (gears: [Gear], at: Date)] = [:]
    private let ttl: TimeInterval = 5 * 60

    public init(catalog: CatalogService) {
        self.catalog = catalog
    }

    /// 获取某集可用清晰度；URL 指向核心 media_server（边下边解 + Range 直通）。
    /// fresh=true 会强制核心刷新播放模型并失效 media_server 缓存；online=true 强制绕过本地离线缓存。
    public func gears(for vid: String, fresh: Bool = false, online: Bool = false) throws -> [Gear] {
        guard !vid.isEmpty else { return [] }
        if !fresh && !online {
            lock.lock()
            if let hit = cache[vid], Date().timeIntervalSince(hit.at) < ttl {
                lock.unlock()
                return hit.gears
            }
            lock.unlock()
        }

        let resp = try catalog.play(vid: vid, fresh: fresh)
        var out: [Gear] = resp.gears.map { g in
            var copy = g
            copy.mainUrl = Self.buildMediaURL(base: catalog.mediaBaseURL, vid: vid, definition: g.definition, online: online)
            if copy.mainUrl == nil || copy.mainUrl?.isEmpty == true {
                copy.mainUrl = Self.buildMediaURL(base: catalog.mediaBaseURL, vid: vid, definition: g.definition, online: online)
            }
            return copy
        }
        if out.isEmpty, let fallback = resp.mediaUrl, !fallback.isEmpty {
            out.append(Gear(definition: resp.definition ?? "720p", codec: "h264",
                            width: resp.width ?? 720, height: resp.height ?? 1280,
                            mainUrl: fallback))
        }
        // ByteVC 系编码 AVPlayer 无法硬解，排在最后但不剔除（由 pickGear 兜底）
        out.sort { a, b in
            if a.codecRank != b.codecRank { return a.codecRank < b.codecRank }
            return a.shortSide > b.shortSide
        }
        if !online {
            lock.lock()
            cache[vid] = (out, Date())
            lock.unlock()
        }
        return out
    }

    public func invalidate(_ vid: String) {
        lock.lock(); cache.removeValue(forKey: vid); lock.unlock()
    }

    /// 与 Android 版 Repo.pickGear 一致：优先精确匹配 prefer，否则取短边最大且编码最优者。
    public func pickGear(_ gears: [Gear], prefer: String? = nil, maxShortSide: Int = 1080) -> Gear? {
        guard !gears.isEmpty else { return nil }
        let allowed = gears.filter { $0.shortSide <= maxShortSide }
        let pool = allowed.isEmpty ? gears : allowed
        if let prefer, !prefer.isEmpty {
            let exact = pool.filter { $0.definition == prefer }.min { $0.codecRank < $1.codecRank }
            if let exact { return exact }
        }
        return pool.min {
            if $0.shortSide != $1.shortSide { return $0.shortSide > $1.shortSide }
            return $0.codecRank < $1.codecRank
        }
    }

    /// 解码/源失败时逐级降档：1080 → 720 → 540 → 480 → 360。
    public func nextLowerQuality(currentShortSide: Int) -> Int {
        if currentShortSide > 720 { return 720 }
        if currentShortSide > 540 { return 540 }
        if currentShortSide > 480 { return 480 }
        if currentShortSide > 360 { return 360 }
        return 0
    }

    public static func buildMediaURL(base: String, vid: String, definition: String, online: Bool = false) -> String? {
        guard !base.isEmpty else { return nil }
        let q = definition.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? definition
        return "\(base)/media/\(vid).mp4?q=\(q)\(online ? "&online=1" : "")"
    }
}
