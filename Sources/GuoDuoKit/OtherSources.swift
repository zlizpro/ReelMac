import Darwin
import Foundation

// MARK: - 其它片源（西饭 / 河马）与 SSRF 守卫

public enum OtherSourceKind: String, Sendable {
    case xifan, hema

    public var label: String {
        switch self {
        case .xifan: return "西饭"
        case .hema: return "河马"
        }
    }
}

public enum OtherSourceError: LocalizedError, Equatable, Sendable {
    case blockedURL
    case invalidID(String)
    case upstream(String)
    case locked(String)
    case unavailable(String)
    case timeout

    public var errorDescription: String? {
        switch self {
        case .blockedURL: return "片源及其跳转必须指向公网 HTTPS"
        case .invalidID(let m): return m
        case .upstream(let m): return m
        case .locked(let m): return m
        case .unavailable(let m): return m
        case .timeout: return "请求超时，请检查网络后重试"
        }
    }
}

/// 对齐 hongguo-drama `web-media-guard.js`：HTTPS-only、无 userinfo、禁止内网/环回/链路本地/组播地址，
/// 并在真正发请求前解析 DNS，要求所有解析结果都是公网地址。
public enum SSRFGuard {
    static func ipv4Bytes(_ host: String) -> [UInt8]? {
        var addr = in_addr()
        return host.withCString { inet_pton(AF_INET, $0, &addr) == 1 }
            ? Array(UnsafeBufferPointer(start: UnsafeRawPointer(&addr).assumingMemoryBound(to: UInt8.self), count: 4))
            : nil
    }

    static func ipv6Bytes(_ host: String) -> [UInt8]? {
        var addr = in6_addr()
        return host.withCString { inet_pton(AF_INET6, $0, &addr) == 1 }
            ? Array(UnsafeBufferPointer(start: UnsafeRawPointer(&addr).assumingMemoryBound(to: UInt8.self), count: 16))
            : nil
    }

    static func isPublicIPv4(_ b: [UInt8]) -> Bool {
        guard b.count == 4 else { return false }
        switch (b[0], b[1]) {
        case (0, _), (10, _), (127, _): return false
        case (100, 64...127): return false
        case (169, 254): return false
        case (172, 16...31): return false
        case (192, 168): return false
        case (192, 0...2): return false   // 192.0.0.0/24, 192.0.2.0/24 + 192.0.0.0/16 保守
        case (198, 18...19): return false
        case (198, 51): return false
        case (203, 113): return false
        case (224...255, _): return false
        default: return true
        }
    }

    static func isPublicIPv6(_ b: [UInt8]) -> Bool {
        guard b.count == 16 else { return false }
        // 仅允许 2000::/3 全球单播，排除 2001:db8::/32 文档段
        guard (b[0] & 0xE0) == 0x20 else { return false }
        if b[0] == 0x20, b[1] == 0x01, b[2] == 0x0D, b[3] == 0xB8 { return false }
        return true
    }

    static func isPublicAddress(_ host: String) -> Bool? {
        if let v4 = ipv4Bytes(host) { return isPublicIPv4(v4) }
        if let v6 = ipv6Bytes(host) { return isPublicIPv6(v6) }
        return nil
    }

    /// 语法层校验（不发 DNS，用于封面/媒体 URL 与跳转地址）。
    public static func isPublicURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https" else { return false }
        guard url.user == nil, url.password == nil else { return false }
        guard let rawHost = url.host, !rawHost.isEmpty else { return false }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            .lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if let ok = isPublicAddress(host) { return ok }
        if !host.contains(".") { return false }
        let suffixes = ["localhost", "local", "internal", "lan", "home"]
        if suffixes.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return false }
        return true
    }

    public static func isPublicURLString(_ value: String) -> Bool {
        guard let url = URL(string: value) else { return false }
        return isPublicURL(url)
    }

    static func isFakeIPv4(_ b: [UInt8]) -> Bool {
        b.count == 4 && b[0] == 198 && (b[1] == 18 || b[1] == 19)
    }

    private static func systemAddresses(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(host, nil, &hints, &res)
        guard status == 0, let first = res else { return [] }
        defer { freeaddrinfo(first) }
        var out: [String] = []
        var ptr: UnsafeMutablePointer<addrinfo>? = first
        while let ai = ptr {
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(ai.pointee.ai_addr, ai.pointee.ai_addrlen, &buf, socklen_t(buf.count),
                           nil, 0, NI_NUMERICHOST) == 0 {
                out.append(String(cString: buf))
            }
            ptr = ai.pointee.ai_next
        }
        return out
    }

    /// Clash 等本地 VPN 的 Fake-IP 走公共 DNS-over-HTTPS 复核（对齐 web-media-guard 的 Fake-IP 回退）。
    private static func dohAllPublic(_ host: String) async -> Bool {
        let endpoints = [
            "https://1.1.1.1/dns-query?name=\(host)&type=A",
            "https://223.5.5.5/resolve?name=\(host)&type=A"
        ]
        for endpoint in endpoints {
            guard let url = URL(string: endpoint) else { continue }
            var req = URLRequest(url: url)
            req.timeoutInterval = 4
            req.setValue("application/dns-json", forHTTPHeaderField: "Accept")
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 4
            config.timeoutIntervalForResource = 4
            let session = URLSession(configuration: config)
            defer { session.finishTasksAndInvalidate() }
            guard let (data, response) = try? await session.data(for: req),
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let answers = obj["Answer"] as? [[String: Any]] else { continue }
            let rows = answers.filter { (($0["type"] as? Int) ?? 0) == 1 }
            guard !rows.isEmpty else { continue }
            var allPublic = true
            for row in rows {
                let ip = (row["data"] as? String) ?? ""
                guard let ok = isPublicAddress(ip), ok else { allPublic = false; break }
            }
            if allPublic { return true }
        }
        return false
    }

    /// DNS 解析校验：所有返回地址都必须是公网；若系统解析全是 Fake-IP（198.18.0.0/15），
    /// 则回退公共 DoH 校验主机名。任一私网地址即拒绝（防 DNS rebinding / 内网探测）。
    static func resolveAllPublic(_ host: String) async -> Bool {
        if let ok = isPublicAddress(host) { return ok }
        let addresses = systemAddresses(host)
        guard !addresses.isEmpty else { return false }
        let parsed = addresses.compactMap { isPublicAddress($0) }
        if parsed.count == addresses.count, parsed.allSatisfy({ $0 }) { return true }
        // 允许 Fake-IP（本地代理）混入，但所有系统结果必须是 Fake-IP 或公网地址
        let allFakeOrPublic = addresses.allSatisfy { addr in
            if let b = ipv4Bytes(addr), isFakeIPv4(b) { return true }
            if let b = ipv6Bytes(addr) {
                // fc00::/18 fake-ip 段
                if b[0] & 0xFE == 0xFC { return true }
            }
            return isPublicAddress(addr) == true
        }
        guard allFakeOrPublic else { return false }
        let anyFake = addresses.contains { addr in
            if let b = ipv4Bytes(addr), isFakeIPv4(b) { return true }
            if let b = ipv6Bytes(addr), b[0] & 0xFE == 0xFC { return true }
            return false
        }
        if !anyFake { return false }
        return await dohAllPublic(host)
    }
}

public func normalizedOtherTitle(_ raw: String) -> String {
    raw.lowercased().filter { $0.isLetter || $0.isNumber }
}

public func pickCrossSourceSeries(_ items: [Series], title: String) -> Series? {
    let target = normalizedOtherTitle(title)
    guard !target.isEmpty else { return nil }
    if let exact = items.first(where: { normalizedOtherTitle($0.title) == target }) {
        return exact
    }
    return items.first { item in
        let candidate = normalizedOtherTitle(item.title)
        guard !candidate.isEmpty else { return false }
        return candidate.contains(target) || target.contains(candidate)
    }
}

public func pickCrossSourceEpisode(in detail: Detail, episodeNo: Int) -> Int? {
    detail.episodes.firstIndex { $0.index == episodeNo && $0.locked != true }
}

func deriveOtherDefinition(width: Int, height: Int) -> String {
    let short = min(width, height)
    guard short > 0 else { return "自动" }
    if short >= 1000 { return "1080p" }
    if short >= 680 { return "720p" }
    if short >= 450 { return "480p" }
    if short >= 300 { return "360p" }
    return "\(short)p"
}

struct OtherMediaResolution: Equatable, Sendable {
    let url: String
    let warning: String?
}

/// HEAD 只用来发现播放地址跳转，不能阻塞起播；跳转后的每一跳都必须通过 SSRF 校验。
func resolveOtherMediaURL(_ raw: String, maxRedirects: Int = 5,
                          head: (URL) async throws -> (URL?, Int)) async throws -> OtherMediaResolution {
    guard let original = URL(string: raw), SSRFGuard.isPublicURL(original),
          let originalHost = original.host,
          await SSRFGuard.resolveAllPublic(originalHost) else {
        throw OtherSourceError.blockedURL
    }
    var current = original
    var hops = 0
    while hops < maxRedirects {
        guard SSRFGuard.isPublicURL(current), let host = current.host,
              await SSRFGuard.resolveAllPublic(host) else { throw OtherSourceError.blockedURL }
        do {
            let (next, status) = try await head(current)
            guard (300..<400).contains(status), let next else {
                return OtherMediaResolution(url: current.absoluteString, warning: nil)
            }
            guard SSRFGuard.isPublicURL(next), let nextHost = next.host,
                  await SSRFGuard.resolveAllPublic(nextHost) else {
                throw OtherSourceError.blockedURL
            }
            current = next
            hops += 1
        } catch let error as OtherSourceError {
            if case .blockedURL = error { throw error }
            return OtherMediaResolution(url: original.absoluteString, warning: "解析播放跳转失败，已使用原始地址")
        } catch {
            return OtherMediaResolution(url: original.absoluteString, warning: "解析播放跳转失败，已使用原始地址")
        }
    }
    return OtherMediaResolution(url: original.absoluteString, warning: "播放地址跳转次数过多，已使用原始地址")
}

// MARK: - 西饭 / 河马

public final class OtherSources {
    public static let shared = OtherSources()

    private static let idPattern = "^[a-zA-Z0-9_-]{1,200}$"
    private static let hemaIDPattern = "^\\d{1,30}$"

    private let lock = NSLock()
    private var genreCache: [String: (expires: Date, items: [Genre])] = [:]
    private let responseCache = OtherSourceCache()
    private let hostCooldown = HostCooldown()

    public struct Genre: Sendable, Equatable {
        public let slug: String
        public let label: String
        public let categoryId: Int
        public let version: Int
    }

    public struct OtherPage: Sendable {
        public let items: [Series]
        public let hasMore: Bool
    }

    private init() {}

    // MARK: source helpers

    public static func isOther(_ id: String) -> Bool {
        id.hasPrefix("xifan:") || id.hasPrefix("hema:")
    }

    public static func sourceLabel(forSeriesID id: String) -> String? {
        if id.hasPrefix("xifan:") { return "西饭" }
        if id.hasPrefix("hema:") { return "河马" }
        return nil
    }

    public static func otherSourceKind(of id: String) -> OtherSourceKind? {
        if id.hasPrefix("xifan:") { return .xifan }
        if id.hasPrefix("hema:") { return .hema }
        return nil
    }

    private func isID(_ s: String) -> Bool {
        s.range(of: Self.idPattern, options: .regularExpression) != nil
    }

    private func isHemaID(_ s: String) -> Bool {
        s.range(of: Self.hemaIDPattern, options: .regularExpression) != nil
    }

    private func plain(_ value: Any?) -> String {
        guard let s = value as? String else { return "" }
        return s.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func str(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return ""
    }

    private func int(_ value: Any?) -> Int? {
        if let v = value as? Int { return v }
        if let v = value as? NSNumber { return v.intValue }
        if let v = value as? String { return Int(v) }
        return nil
    }

    private func double(_ value: Any?) -> Double? {
        if let v = value as? Double { return v }
        if let v = value as? NSNumber { return v.doubleValue }
        if let v = value as? String { return Double(v) }
        return nil
    }

    private func httpsURL(_ value: Any?) -> String {
        let raw = str(value).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, let url = URL(string: raw), SSRFGuard.isPublicURL(url) else { return "" }
        return url.absoluteString
    }

    private func heat(_ value: Any?) -> Int64 {
        let t = str(value)
        guard !t.isEmpty else { return 0 }
        let cleaned = t.replacingOccurrences(of: "[^0-9.]", with: "", options: .regularExpression)
        guard let v = Double(cleaned) else { return 0 }
        if t.contains("亿") { return Int64(v * 100_000_000) }
        if t.contains("万") { return Int64(v * 10_000) }
        return Int64(v)
    }

    private func jsonObject(_ data: Data) throws -> [String: Any] {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw OtherSourceError.unavailable("数据格式异常")
        }
        return obj
    }

    // MARK: genres

    public func genres(source: String, forceRefresh: Bool = false) async throws -> [Genre] {
        lock.lock()
        if !forceRefresh, let hit = genreCache[source], hit.expires > Date() {
            lock.unlock()
            return hit.items
        }
        lock.unlock()
        let items: [Genre]
        if source == OtherSourceKind.xifan.rawValue {
            let result = try await xifanGet(SourcePolicyStore.shared.snapshot().xifan.portalPath, params: ["reqType": "duanjuCategory"])
            var seen = Set<String>()
            var out: [Genre] = []
            for item in contents(result) {
                guard let c = item["categoryItemVo"] as? [String: Any] else { continue }
                let subs = (c["subCategories"] as? [[String: Any]]) ?? [c]
                for s in subs {
                    guard let id = int(s["categoryId"]), id > 0 else { continue }
                    let label = plain(s["oppoCategory"])
                    guard !label.isEmpty else { continue }
                    let slug = "\(id)-\(label)"
                    guard seen.insert(slug).inserted else { continue }
                    out.append(Genre(slug: slug, label: label, categoryId: id,
                                     version: max(1, int(s["version"]) ?? 1)))
                }
            }
            guard !out.isEmpty else { throw OtherSourceError.unavailable("西饭没有返回可用分类") }
            items = out
        } else {
            let html = try await hemaGet(SourcePolicyStore.shared.snapshot().hema.browsePath)
            let data = try hemaPageData(html: html)
            guard let list = data["typeThreeList"] as? [[String: Any]] else {
                throw OtherSourceError.unavailable("河马没有返回可用题材")
            }
            var seen = Set<String>()
            var out: [Genre] = []
            for x in list {
                let ids = (x["typeThreeIds"] as? [Any])?.map { str($0) } ?? []
                let label = plain(x["name"])
                guard !ids.isEmpty, ids.count <= 16, ids.allSatisfy({ isHemaID($0) }), !label.isEmpty else { continue }
                let slug = ids.joined(separator: "-")
                guard slug != "0", seen.insert(slug).inserted else { continue }
                out.append(Genre(slug: slug, label: label, categoryId: 0, version: 0))
            }
            guard !out.isEmpty else { throw OtherSourceError.unavailable("河马没有返回可用题材") }
            items = out
        }
        lock.lock()
        genreCache[source] = (Date().addingTimeInterval(300), items)
        lock.unlock()
        return items
    }

    // MARK: browse

    public func browse(source: String, genre: String = "", page: Int = 1) async throws -> OtherPage {
        let pg = max(1, page)
        if source == OtherSourceKind.xifan.rawValue {
            let all = try await genres(source: source)
            let selected: Genre? = {
                if !genre.isEmpty { return all.first { $0.slug == genre } }
                return all.first { $0.label == "都市" } ?? all.first
            }()
            guard let g = selected else { throw OtherSourceError.invalidID("西饭题材无效") }
            let result = try await xifanGet(SourcePolicyStore.shared.snapshot().xifan.portalPath, params: [
                "reqType": "aggregationPage",
                "offset": String((pg - 1) * 30),
                "categoryId": String(g.categoryId),
                "categoryNames": g.label,
                "categoryVersion": String(g.version)
            ], cacheTTL: 20, timeout: 8)
            let items = contents(result).compactMap { c -> Series? in
                guard let v = c["duanjuVo"] as? [String: Any] else { return nil }
                return xifanSeries(v)
            }
            let more = (result["hasMore"] as? Bool) == true && !items.isEmpty
            return OtherPage(items: items, hasMore: more)
        } else {
            let slug = genre.isEmpty ? "0" : genre
            let validSlug = slug.range(of: "^\\d{1,30}(?:-\\d{1,30}){0,15}$", options: .regularExpression) != nil
            guard validSlug else { throw OtherSourceError.invalidID("河马题材无效") }
            if !genre.isEmpty {
                let all = try await genres(source: source)
                guard all.contains(where: { $0.slug == slug }) else {
                    throw OtherSourceError.invalidID("河马题材无效")
                }
            }
            let bp = SourcePolicyStore.shared.snapshot().hema.browsePath
            let path: String
            if slug == "0" && pg == 1 { path = bp }
            else { path = bp + "/\(slug)" + (pg > 1 ? "/\(pg)" : "") }
            let html = try await hemaGet(path, cacheTTL: 20, timeout: 8)
            let data = try hemaPageData(html: html)
            try validateHemaBrowse(data: data, requestedPage: pg, slug: slug)
            let books = (data["bookList"] as? [[String: Any]]) ?? []
            let items = books.compactMap { hemaSeries($0) }
            let more = !items.isEmpty && hemaHasNextPage(html: html, browsePath: bp, slug: slug, page: pg)
            return OtherPage(items: items, hasMore: more)
        }
    }

    // MARK: search

    public func search(source: String, keyword: String, page: Int = 1) async throws -> OtherPage {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { throw OtherSourceError.invalidID("请输入搜索关键词") }
        let pg = max(1, page)
        if source == OtherSourceKind.xifan.rawValue {
            let result = try await xifanGet(SourcePolicyStore.shared.snapshot().xifan.searchPath, params: [
                "keyword": kw, "pageIndex": String(pg)
            ], cacheTTL: 20, timeout: 8)
            let items = contents(result).compactMap { c -> Series? in
                guard let v = c["duanjuVo"] as? [String: Any] else { return nil }
                return xifanSeries(v)
            }
            let more = (result["hasMore"] as? Bool) == true && !items.isEmpty
            return OtherPage(items: items, hasMore: more)
        } else {
            let body: [String: Any] = ["sourceType": 1, "keyword": kw, "index": pg]
            let data = try JSONSerialization.data(withJSONObject: body)
            let hp = SourcePolicyStore.shared.snapshot().hema
            guard let searchURL = URL(string: hp.baseURL + hp.searchPath) else {
                throw OtherSourceError.unavailable("河马搜索地址无效")
            }
            let host = searchURL.host ?? ""
            if await hostCooldown.shouldSkip(host) {
                throw OtherSourceError.unavailable("河马来源暂时不可用，请稍后重试")
            }
            let headers = ["User-Agent": hp.searchUserAgent, "Content-Type": "application/json",
                           "Accept": "application/json", "pname": hp.pname,
                           "Origin": hp.baseURL, "Referer": hp.baseURL + "/"]
            let key = otherSourceCacheKey(source: "hema", path: hp.searchPath,
                                          params: ["keyword": kw, "index": String(pg)])
            do {
                let respData = try await responseCache.value(for: key, ttl: 20) {
                    try await PublicHTTP.request(url: searchURL, method: "POST", headers: headers,
                                                body: data, timeout: 8).0
                }
                let obj = try jsonObject(respData)
                guard let d = obj["data"] as? [String: Any],
                      let books = d["bookList"] as? [[String: Any]] else {
                    throw OtherSourceError.unavailable("河马搜索数据异常，请稍后重试")
                }
                await hostCooldown.recordSuccess(host)
                let items = books.compactMap { hemaSeries($0) }
                let more = (int(d["isMore"]) == 1) && !items.isEmpty
                return OtherPage(items: items, hasMore: more)
            } catch let e as OtherSourceError {
                if case .blockedURL = e { throw e }
                if !host.isEmpty { await hostCooldown.recordFailure(host) }
                throw e
            } catch {
                if !host.isEmpty { await hostCooldown.recordFailure(host) }
                throw OtherSourceError.unavailable("河马搜索数据异常，请稍后重试")
            }
        }
    }

    /// 三源搜索合并：红果由 CatalogService 负责；这里并行请求西饭 + 河马并合并（某源失败静默忽略）。
    public func searchOtherSources(keyword: String, page: Int = 1) async -> [Series] {
        async let x: OtherPage? = try? search(source: OtherSourceKind.xifan.rawValue, keyword: keyword, page: page)
        async let h: OtherPage? = try? search(source: OtherSourceKind.hema.rawValue, keyword: keyword, page: page)
        let (xf, hm) = await (x, h)
        return (xf?.items ?? []) + (hm?.items ?? [])
    }

    // MARK: parsers

    private func xifanSeries(_ v: [String: Any]) -> Series? {
        let source = str(v["source"])
        let id = str(v["duanjuId"])
        let title = plain(v["title"])
        guard isID(source), isID(id), !title.isEmpty else { return nil }
        let seriesID = "xifan:\(source):\(id)"
        let cats = (v["categories"] as? [Any])?.map { plain($0) }
            .filter { !$0.isEmpty && !$0.contains("集") } ?? []
        let firstVid: String? = {
            guard let cur = v["currentEpisode"] as? [String: Any],
                  let eid = cur["episodeId"], !str(eid).isEmpty else { return nil }
            return "\(seriesID):\(str(eid))"
        }()
        return Series(id: seriesID, title: title, cover: httpsURL(v["coverImageUrl"]),
                      intro: plain(v["desc"]), episodes: int(v["total"]),
                      plays: heat(v["playViewText"]), category: cats.prefix(4).joined(separator: ","),
                      firstVid: firstVid, tag: "西饭")
    }

    private func hemaSeries(_ b: [String: Any]) -> Series? {
        let id = str(b["bookId"])
        let title = plain(b["bookName"])
        guard isHemaID(id), !title.isEmpty else { return nil }
        let tags = (b["bookTypeThree"] as? [[String: Any]])?.compactMap { t -> String? in
            let n = plain(t["name"]); return n.isEmpty ? nil : n
        } ?? []
        return Series(id: "hema:\(id)", title: title, cover: httpsURL(b["coverWap"]),
                      intro: plain(b["introduction"]), episodes: int(b["totalChapterNum"]),
                      category: tags.prefix(4).joined(separator: ","), tag: "河马")
    }

    // MARK: detail / play

    public func detail(seriesId: String) async throws -> Detail {
        if seriesId.hasPrefix("xifan:") {
            return try await xifanDetail(seriesId: seriesId)
        } else if seriesId.hasPrefix("hema:") {
            return try await hemaDetail(seriesId: seriesId)
        }
        throw OtherSourceError.invalidID("不是其它片源")
    }

    func xifanParse(_ seriesId: String) throws -> (source: String, duanjuId: String, episodeId: String?) {
        let p = seriesId.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard p.count == 3 || p.count == 4, p[0] == "xifan",
              isID(p[1]), isID(p[2]), (p.count < 4 || isID(p[3])) else {
            throw OtherSourceError.invalidID("西饭剧集编号无效")
        }
        return (p[1], p[2], p.count == 4 ? p[3] : nil)
    }

    // 只列出经过上游明确核实、会误导用户的标题冲突，不做标题相似推断。
    private static let xifanTitleConflicts: [String: Set<String>] = [
        "xifan:jiuzhou:253\u{0}天龙战神": ["爱归良辰"]
    ]

    func xifanEpisodeDisplayTitle(seriesId: String, seriesTitle: String, title: String) -> String {
        let key = "\(seriesId)\u{0}\(seriesTitle)"
        let policyBlocked = SourcePolicyStore.shared.snapshot().xifanTitleConflicts?[key]
        let blocked: Set<String> = policyBlocked.map(Set.init) ?? Self.xifanTitleConflicts[key] ?? []
        return blocked.contains(title) ? "" : title
    }

    private func clearGenreCache() {
        lock.lock()
        genreCache.removeAll()
        lock.unlock()
    }

    public func clearCaches() async {
        await responseCache.removeAll()
        clearGenreCache()
    }

    func parseXifanDetail(result: [String: Any], seriesId: String) throws -> Detail {
        let (source, duanjuId, _) = try xifanParse(seriesId)
        guard str(result["source"]) == source, str(result["duanjuId"]) == duanjuId,
              let rawList = result["episodeList"] as? [[String: Any]] else {
            throw OtherSourceError.unavailable("西饭返回的剧集与请求不一致")
        }
        let canonicalID = "xifan:\(source):\(duanjuId)"
        let rawTitle = plain(result["title"])
        let title = rawTitle.isEmpty ? "未命名短剧" : rawTitle
        var episodes: [DetailEpisode] = []
        var seen = Set<String>()
        for (i, e) in rawList.enumerated() {
            let eid = str(e["episodeId"])
            guard isID(eid), seen.insert(eid).inserted else { continue }
            let locked = (e["unlock"] as? Bool) != true
            episodes.append(DetailEpisode(
                index: int(e["index"]) ?? i + 1,
                title: xifanEpisodeDisplayTitle(seriesId: canonicalID, seriesTitle: title,
                                                title: plain(e["title"])),
                vid: "\(canonicalID):\(eid)",
                duration: int(e["videoDuration"]),
                cover: httpsURL(e["coverImageUrl"]),
                likes: nil, comments: nil,
                locked: locked))
        }
        episodes.sort { $0.index < $1.index }
        guard !episodes.isEmpty else { throw OtherSourceError.unavailable("西饭分集列表为空") }
        return Detail(id: canonicalID, title: title,
                      cover: httpsURL(result["coverImageUrl"]), intro: plain(result["desc"]),
                      count: episodes.count, serialStatus: nil, statusText: nil,
                      rating: nil, heat: nil, tag: "西饭", plays: heat(result["playViewText"]),
                      follows: nil, multiSeason: false, seasonIndex: nil,
                      relatedAlbumId: nil, originalBook: nil, bookId: nil,
                      actors: nil, cast: nil, episodes: episodes)
    }

    private func xifanDetail(seriesId: String) async throws -> Detail {
        let (source, duanjuId, _) = try xifanParse(seriesId)
        let result = try await xifanGet(SourcePolicyStore.shared.snapshot().xifan.detailPath, params: [
            "source": source, "duanjuId": duanjuId
        ], cacheTTL: 30, timeout: 10)
        return try parseXifanDetail(result: result, seriesId: seriesId)
    }

    func hemaParse(_ seriesId: String) throws -> (bookId: String, chapterId: String?) {
        let p = seriesId.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard p.count == 2 || p.count == 3, p[0] == "hema", isHemaID(p[1]),
              (p.count < 3 || isHemaID(p[2])) else {
            throw OtherSourceError.invalidID("河马剧集编号无效")
        }
        return (p[1], p.count == 3 ? p[2] : nil)
    }

    func hemaPageData(html: String) throws -> [String: Any] {
        let pattern = "<script[^>]*id=[\"']__NEXT_DATA__[\"'][^>]*>([\\s\\S]*?)</script>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = regex.firstMatch(in: html, range: NSRange(location: 0, length: (html as NSString).length)),
              let r = Range(m.range(at: 1), in: html),
              let json = try? JSONSerialization.jsonObject(with: Data(html[r].utf8)) as? [String: Any],
              let props = json["props"] as? [String: Any],
              let pageProps = props["pageProps"] as? [String: Any] else {
            throw OtherSourceError.unavailable("河马目录数据异常，请稍后重试")
        }
        return pageProps
    }

    func validateHemaBrowse(data: [String: Any], requestedPage: Int, slug: String) throws {
        guard int(data["page"]) == requestedPage else {
            throw OtherSourceError.unavailable("河马返回的目录与请求不一致")
        }
        let rawTid = str(data["typeThreeId"])
        let tid = rawTid.isEmpty ? "0" : rawTid
        guard tid == slug else {
            throw OtherSourceError.unavailable("河马返回的目录与请求不一致")
        }
    }

    func hemaHasNextPage(html: String, browsePath: String, slug: String, page: Int) -> Bool {
        let target = "\(browsePath)/\(slug)/\(page + 1)"
        let escaped = NSRegularExpression.escapedPattern(for: target)
        let pattern = "<a\\b[^>]*\\shref=[\"']\(escaped)[\"']"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return false
        }
        let range = NSRange(location: 0, length: (html as NSString).length)
        return regex.firstMatch(in: html, range: range) != nil
    }

    func parseHemaDetail(html: String, seriesId: String) throws -> Detail {
        let (bookId, _) = try hemaParse(seriesId)
        let data = try hemaPageData(html: html)
        guard let info = data["bookInfoVo"] as? [String: Any],
              str(info["bookId"]) == bookId,
              let chapters = data["chapterList"] as? [[String: Any]] else {
            throw OtherSourceError.unavailable("河马返回的剧集与请求不一致")
        }
        var episodes: [DetailEpisode] = []
        var seen = Set<String>()
        for (i, e) in chapters.enumerated() {
            if let rawBook = e["bookId"], !str(rawBook).isEmpty, str(rawBook) != bookId { continue }
            let cid = str(e["chapterId"])
            guard isHemaID(cid), seen.insert(cid).inserted else { continue }
            episodes.append(DetailEpisode(
                index: int(e["chapterIndex"]) ?? i + 1,
                title: plain(e["chapterName"]),
                vid: "hema:\(bookId):\(cid)",
                duration: nil, cover: nil, likes: nil, comments: nil,
                locked: str(e["isCharge"]) != "0"))
        }
        episodes.sort { $0.index < $1.index }
        guard !episodes.isEmpty else { throw OtherSourceError.unavailable("河马分集列表为空") }
        let title = plain(info["bookName"])
        return Detail(id: "hema:\(bookId)", title: title.isEmpty ? "未命名短剧" : title,
                      cover: httpsURL(info["coverWap"]), intro: plain(info["introduction"]),
                      count: episodes.count, serialStatus: nil, statusText: nil,
                      rating: nil, heat: nil, tag: "河马", plays: nil,
                      follows: nil, multiSeason: false, seasonIndex: nil,
                      relatedAlbumId: nil, originalBook: nil, bookId: nil,
                      actors: nil, cast: nil, episodes: episodes)
    }

    private func hemaDetail(seriesId: String) async throws -> Detail {
        let (bookId, _) = try hemaParse(seriesId)
        let html = try await hemaGet(SourcePolicyStore.shared.snapshot().hema.dramaPathPrefix + bookId,
                                     cacheTTL: 30, timeout: 10)
        return try parseHemaDetail(html: html, seriesId: seriesId)
    }

    /// 播放前重新拉取上游详情并确认分集仍免费/解锁，绝不信任缓存里的锁定状态。
    public func play(seriesId: String, vid: String) async throws -> [Gear] {
        if seriesId.hasPrefix("xifan:") {
            let (source, duanjuId, _) = try xifanParse(seriesId)
            let vidParts = vid.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            guard vidParts.count == 4, vidParts[0] == "xifan",
                  vidParts[1] == source, vidParts[2] == duanjuId, isID(vidParts[3]) else {
                throw OtherSourceError.invalidID("西饭剧集编号无效")
            }
            let episodeId = vidParts[3]
            let result = try await xifanGet(SourcePolicyStore.shared.snapshot().xifan.detailPath, params: [
                "source": source, "duanjuId": duanjuId
            ])
            guard let list = result["episodeList"] as? [[String: Any]],
                  let episode = list.first(where: { str($0["episodeId"]) == episodeId }) else {
                throw OtherSourceError.unavailable("西饭未找到该分集")
            }
            guard (episode["unlock"] as? Bool) == true else {
                throw OtherSourceError.locked("第 \(int(episode["index"]) ?? 0) 集当前锁定，请在西饭官方 App 确认可看范围")
            }
            let rawURL = httpsURL(episode["playUrl"])
            guard !rawURL.isEmpty, let start = URL(string: rawURL) else {
                throw OtherSourceError.upstream("西饭未提供有效 HTTPS 播放地址")
            }
            let xp = SourcePolicyStore.shared.snapshot().xifan
            let mediaReferer = xp.mediaReferer.trimmingCharacters(in: .whitespacesAndNewlines)
            let referer = mediaReferer.isEmpty ? nil : mediaReferer
            let alternate = xp.baseURL.hasSuffix("/") ? xp.baseURL : xp.baseURL + "/"
            let final = try await resolveMediaURL(start, userAgent: xp.mediaUserAgent, referer: referer)
            let proxied = try await registerProxy(final, userAgent: xp.mediaUserAgent,
                                                  referer: referer, alternateReferer: alternate)
            let rawWidth = max(0, int(episode["videoWidth"]) ?? 0)
            let rawHeight = max(0, int(episode["videoHeight"]) ?? 0)
            let g = Gear(definition: deriveOtherDefinition(width: rawWidth, height: rawHeight),
                         codec: "h264", fps: nil,
                         width: rawWidth > 0 ? rawWidth : 720,
                         height: rawHeight > 0 ? rawHeight : 1280,
                         size: Int64(int(episode["videoSize"]) ?? 0),
                         mainUrl: proxied, backupUrl: nil, backupUrls: nil,
                         expiresAtMillis: nil, encrypted: false, spadeA: nil, kid: nil)
            return [g]
        } else if seriesId.hasPrefix("hema:") {
            let (bookId, _) = try hemaParse(seriesId)
            let vidParts = vid.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            guard vidParts.count == 3, vidParts[0] == "hema", vidParts[1] == bookId, isHemaID(vidParts[2]) else {
                throw OtherSourceError.invalidID("河马剧集编号无效")
            }
            let chapterId = vidParts[2]
            let data = try hemaPageData(html: try await hemaGet(SourcePolicyStore.shared.snapshot().hema.dramaPathPrefix + bookId))
            guard let chapters = data["chapterList"] as? [[String: Any]],
                  let episode = chapters.first(where: { str($0["chapterId"]) == chapterId }) else {
                throw OtherSourceError.unavailable("河马未找到该分集")
            }
            guard str(episode["isCharge"]) == "0" else {
                throw OtherSourceError.locked("第 \(int(episode["chapterIndex"]) ?? 0) 集当前锁定，请在河马官方平台确认可看范围")
            }
            let video = episode["chapterVideoVo"] as? [String: Any]
            let highURL = httpsURL(video?["mp4720p"])
            let lowURL = httpsURL(video?["mp4"])
            let rawURL = highURL.isEmpty ? lowURL : highURL
            let backupRaw = lowURL.isEmpty || lowURL == rawURL ? nil : lowURL
            guard !rawURL.isEmpty, let start = URL(string: rawURL) else {
                throw OtherSourceError.upstream("河马未提供有效 HTTPS 播放地址")
            }
            let hp = SourcePolicyStore.shared.snapshot().hema
            let siteReferer = hp.baseURL.hasSuffix("/") ? hp.baseURL : hp.baseURL + "/"
            let mediaReferer = hp.mediaReferer.trimmingCharacters(in: .whitespacesAndNewlines)
            let referer = mediaReferer.isEmpty ? siteReferer : mediaReferer
            let alternate = referer == siteReferer ? nil : siteReferer
            let final = try await resolveMediaURL(start, userAgent: hp.mediaUserAgent, referer: referer)
            let proxied = try await registerProxy(final, userAgent: hp.mediaUserAgent,
                                                  referer: referer, alternateReferer: alternate)
            var backup: String?
            if let backupRaw, let backupStart = URL(string: backupRaw) {
                if let raw = try? await resolveMediaURL(backupStart, userAgent: hp.mediaUserAgent, referer: referer) {
                    backup = try? await registerProxy(raw, userAgent: hp.mediaUserAgent,
                                                      referer: referer, alternateReferer: alternate)
                }
            }
            let rawWidth = max(0, int(video?["videoWidth"]) ?? 0)
            let rawHeight = max(0, int(video?["videoHeight"]) ?? 0)
            let g = Gear(definition: deriveOtherDefinition(width: rawWidth, height: rawHeight),
                         codec: "h264", fps: nil,
                         width: rawWidth > 0 ? rawWidth : 720,
                         height: rawHeight > 0 ? rawHeight : 1280, size: nil,
                         mainUrl: proxied, backupUrl: backup, backupUrls: nil,
                         expiresAtMillis: nil, encrypted: false, spadeA: nil, kid: nil)
            return [g]
        }
        throw OtherSourceError.invalidID("不是其它片源")
    }

    private func registerProxy(_ raw: String, userAgent: String, referer: String?,
                               alternateReferer: String?) async throws -> String {
        guard let url = URL(string: raw) else {
            throw OtherSourceError.upstream("播放地址无效")
        }
        do {
            return try await OtherMediaProxy.shared.register(
                target: url, userAgent: userAgent, referer: referer,
                alternateReferer: alternateReferer)
        } catch OtherMediaProxy.ProxyError.upstreamBlocked {
            throw OtherSourceError.blockedURL
        } catch {
            throw OtherSourceError.unavailable("本地播放代理启动失败，请稍后重试")
        }
    }

    private func resolveMediaURL(_ url: URL, userAgent: String, referer: String?) async throws -> String {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 8
        let session = URLSession(configuration: configuration, delegate: NoRedirectDelegate(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let outcome = try await resolveOtherMediaURL(url.absoluteString) { current in
            var req = URLRequest(url: current)
            req.httpMethod = "HEAD"
            req.timeoutInterval = 8
            req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            if let referer, !referer.isEmpty { req.setValue(referer, forHTTPHeaderField: "Referer") }
            let (_, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else { return (nil, 200) }
            if (300..<400).contains(http.statusCode),
               let location = http.value(forHTTPHeaderField: "Location"),
               let next = URL(string: location, relativeTo: current) {
                return (next, http.statusCode)
            }
            return (nil, http.statusCode)
        }
        return outcome.url
    }

    // MARK: network helpers

    private func xifanGet(_ path: String, params: [String: String],
                          cacheTTL: TimeInterval? = nil,
                          timeout: TimeInterval = 10) async throws -> [String: Any] {
        let xp = SourcePolicyStore.shared.snapshot().xifan
        guard var components = URLComponents(string: xp.baseURL + path) else {
            throw OtherSourceError.unavailable("西饭地址无效")
        }
        var items = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        items.append(URLQueryItem(name: "version", value: xp.versionParam))
        items.append(URLQueryItem(name: "androidVersionCode", value: xp.androidVersionCode))
        components.queryItems = items
        guard let url = components.url else { throw OtherSourceError.unavailable("西饭地址无效") }
        let host = url.host ?? ""
        if await hostCooldown.shouldSkip(host) {
            throw OtherSourceError.unavailable("西饭来源暂时不可用，请稍后重试")
        }
        let headers = ["User-Agent": xp.userAgent, "Accept": xp.accept]
        do {
            let data: Data
            if let ttl = cacheTTL, ttl > 0 {
                var cacheParams = params
                cacheParams["version"] = xp.versionParam
                cacheParams["androidVersionCode"] = xp.androidVersionCode
                let key = otherSourceCacheKey(source: "xifan", path: path, params: cacheParams)
                data = try await responseCache.value(for: key, ttl: ttl) {
                    try await PublicHTTP.request(url: url, headers: headers, timeout: timeout).0
                }
            } else {
                data = try await PublicHTTP.request(url: url, headers: headers, timeout: timeout).0
            }
            let obj = try jsonObject(data)
            guard int(obj["ret"]) == 0, let result = obj["result"] as? [String: Any] else {
                throw OtherSourceError.unavailable("西饭来源暂不可用，请稍后重试")
            }
            await hostCooldown.recordSuccess(host)
            return result
        } catch let e as OtherSourceError {
            if case .blockedURL = e { throw e }
            if !host.isEmpty { await hostCooldown.recordFailure(host) }
            throw e
        } catch {
            if !host.isEmpty { await hostCooldown.recordFailure(host) }
            throw OtherSourceError.unavailable("西饭来源暂不可用，请稍后重试")
        }
    }

    private func contents(_ result: [String: Any]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        for e in (result["elements"] as? [[String: Any]]) ?? [] {
            out.append(contentsOf: (e["contents"] as? [[String: Any]]) ?? [])
        }
        return out
    }

    private func hemaGet(_ path: String, cacheTTL: TimeInterval? = nil,
                         timeout: TimeInterval = 10) async throws -> String {
        let hp = SourcePolicyStore.shared.snapshot().hema
        guard let url = URL(string: hp.baseURL + path) else {
            throw OtherSourceError.unavailable("河马地址无效")
        }
        let host = url.host ?? ""
        if await hostCooldown.shouldSkip(host) {
            throw OtherSourceError.unavailable("河马来源暂时不可用，请稍后重试")
        }
        let headers = ["User-Agent": hp.userAgent,
                       "Accept": hp.accept, "pname": hp.pname, "Referer": hp.baseURL + "/"]
        do {
            let data: Data
            if let ttl = cacheTTL, ttl > 0 {
                let key = otherSourceCacheKey(source: "hema", path: path, params: [:])
                data = try await responseCache.value(for: key, ttl: ttl) {
                    try await PublicHTTP.request(url: url, headers: headers, timeout: timeout).0
                }
            } else {
                data = try await PublicHTTP.request(url: url, headers: headers, timeout: timeout).0
            }
            await hostCooldown.recordSuccess(host)
            return String(data: data, encoding: .utf8) ?? ""
        } catch let e as OtherSourceError {
            if case .blockedURL = e { throw e }
            if !host.isEmpty { await hostCooldown.recordFailure(host) }
            throw e
        } catch {
            if !host.isEmpty { await hostCooldown.recordFailure(host) }
            throw mapPublicHTTPError(error)
        }
    }
}
