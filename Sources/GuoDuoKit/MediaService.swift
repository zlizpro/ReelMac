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
        // 已下载完成的本地文件优先直接播放；在线恢复(online=true)和强制 fresh 仍走远端。
        if !online, !fresh, let local = resp.localFile, !local.isEmpty,
           FileManager.default.fileExists(atPath: local) {
            let url = URL(fileURLWithPath: local).absoluteString
            let gear = Gear(definition: resp.definition ?? "本地", codec: "h264",
                            width: resp.width ?? 0, height: resp.height ?? 0,
                            mainUrl: url)
            if !fresh && !online {
                lock.lock(); cache[vid] = ([gear], Date()); trimCacheLocked(); lock.unlock()
            }
            return [gear]
        }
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

    private func trimCacheLocked() {
        let maxEntries = 40
        guard cache.count > maxEntries else { return }
        let oldest = cache.sorted { $0.value.at < $1.value.at }.prefix(cache.count - maxEntries)
        for (k, _) in oldest { cache.removeValue(forKey: k) }
    }

    public func invalidate(_ vid: String) {
        lock.lock(); cache.removeValue(forKey: vid); lock.unlock()
    }

    public static func estimatedBitrate(shortSide: Int) -> Double {
        switch shortSide {
        case 1000...: return 600_000
        case 700...: return 350_000
        case 500...: return 300_000
        case 400...: return 270_000
        default: return 200_000
        }
    }

    /// 自动清晰度：码率 × 4 ≤ 实测网速时选最高档，测不到网速时选最高档，最低兜底。
    public static func autoPickGear(_ gears: [Gear], bps: Double?, maxShortSide: Int = 1080) -> Gear? {
        guard !gears.isEmpty else { return nil }
        let allowed = gears.filter { $0.shortSide <= maxShortSide }
        let pool = allowed.isEmpty ? gears : allowed
        let bySize = Dictionary(grouping: pool, by: { $0.shortSide })
            .compactMapValues { $0.min { $0.codecRank < $1.codecRank } }
        let sizes = bySize.keys.sorted(by: >)
        guard let top = sizes.first, let topGear = bySize[top] else { return nil }
        guard let bps, bps > 0 else { return topGear }
        let chosen = sizes.first { Self.estimatedBitrate(shortSide: $0) * 4 <= bps } ?? sizes.last!
        return bySize[chosen] ?? topGear
    }

    /// 与 Android 版 Repo.pickGear 一致：优先精确匹配 prefer，否则取短边最大且编码最优者。
    public func pickGear(_ gears: [Gear], prefer: String? = nil, maxShortSide: Int = 1080) -> Gear? {
        guard !gears.isEmpty else { return nil }
        if let prefer, prefer.lowercased() == "auto" || prefer == "自动" {
            return Self.autoPickGear(gears, bps: PlaybackNetMeter.shared.bps, maxShortSide: maxShortSide)
        }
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

    /// 让核心预取某集数据；调用方已确定清晰度时传 definition，否则传用户偏好。
    public func prefetch(vid: String, quality: String) {
        guard !vid.isEmpty else { return }
        catalog.prefetch(vid: vid, quality: quality)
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
