import Foundation

// MARK: - 通用

/// 核心返回的分页结果（home.forYou / foryou.page / rank / category.list 共用）。
public struct ItemPage: Codable, Sendable {
    public var items: [Series]
    public var more: Bool?
    public var next: Int?
    public var session: String?

    public init(items: [Series] = [], more: Bool? = nil, next: Int? = nil, session: String? = nil) {
        self.items = items; self.more = more; self.next = next; self.session = session
    }
}

public struct Channel: Codable, Identifiable, Sendable {
    public var id: String
    public var label: String
}

public struct HomeResponse: Codable, Sendable {
    public var cell: String?
    public var channels: [Channel]
    public var continueItems: [ContinueItem]
    public var forYou: ItemPage
    public var session: String?

    enum CodingKeys: String, CodingKey {
        case cell, channels, forYou, session
        case continueItems = "continue"
    }
}

public struct ContinueItem: Codable, Identifiable, Sendable {
    public var seriesId: String
    public var title: String?
    public var cover: String?
    public var episodeIndex: Int?
    public var episodeCount: Int?
    public var vid: String?
    public var positionMs: Int64?
    public var time: Int64?

    public var id: String { seriesId }

    public init(seriesId: String, title: String? = nil, cover: String? = nil,
                episodeIndex: Int? = nil, episodeCount: Int? = nil,
                vid: String? = nil, positionMs: Int64? = nil, time: Int64? = nil) {
        self.seriesId = seriesId
        self.title = title
        self.cover = cover
        self.episodeIndex = episodeIndex
        self.episodeCount = episodeCount
        self.vid = vid
        self.positionMs = positionMs
        self.time = time
    }
}

/// 剧集卡片（首页 / 推荐 / 榜单 / 搜索 / 分类共用）。
public struct Series: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var cover: String?
    public var intro: String?
    public var episodes: Int?
    public var plays: Int64?
    public var category: String?
    public var rank: Int?
    public var firstVid: String?
    public var duration: Int?
    public var actors: String?
    public var tag: String?
    public var rating: String?
    public var heat: String?

    public init(id: String, title: String, cover: String? = nil, intro: String? = nil,
                episodes: Int? = nil, plays: Int64? = nil, category: String? = nil,
                rank: Int? = nil, firstVid: String? = nil, duration: Int? = nil,
                actors: String? = nil, tag: String? = nil, rating: String? = nil, heat: String? = nil) {
        self.id = id; self.title = title; self.cover = cover; self.intro = intro
        self.episodes = episodes; self.plays = plays; self.category = category
        self.rank = rank; self.firstVid = firstVid; self.duration = duration
        self.actors = actors; self.tag = tag; self.rating = rating; self.heat = heat
    }

    public var playText: String {
        guard let p = plays, p > 0 else { return "" }
        if p >= 100_000_000 { return String(format: "%.1f亿次播放", Double(p) / 100_000_000.0) }
        if p >= 10_000 { return String(format: "%.1f万次播放", Double(p) / 10_000.0) }
        return "\(p)次播放"
    }

    public var epText: String {
        guard let e = episodes, e > 0 else { return "" }
        return "全\(e)集"
    }
}

// MARK: - 详情 / 选集

public struct DetailResponse: Codable, Sendable {
    public var detail: Detail
}

public struct Detail: Codable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var cover: String?
    public var intro: String?
    public var count: Int?
    public var serialStatus: String?
    public var statusText: String?
    public var rating: String?
    public var heat: String?
    public var tag: String?
    public var plays: Int64?
    public var follows: Int64?
    public var multiSeason: Bool?
    public var seasonIndex: Int?
    public var relatedAlbumId: String?
    public var originalBook: String?
    public var bookId: String?
    public var actors: [String]?
    public var cast: [CastMember]?
    public var episodes: [DetailEpisode]

    public var episodeCount: Int { count ?? episodes.count }
}

public struct CastMember: Codable, Identifiable, Sendable {
    public var id: String
    public var name: String?
    public var role: String?
    public var avatar: String?
}

public struct DetailEpisode: Codable, Identifiable, Sendable {
    public var index: Int
    public var title: String?
    public var vid: String
    public var duration: Int?
    public var cover: String?
    public var likes: Int64?
    public var comments: Int64?
    public var locked: Bool? = nil

    public var id: String { vid }
}

public struct SeasonsResponse: Codable, Sendable {
    public var items: [Season]
}

public struct Season: Codable, Identifiable, Sendable {
    public var id: String
    public var title: String?
    public var cover: String?
    public var number: Int?
    public var episodes: Int?
    public var current: Bool?
}

// MARK: - 取流 / 清晰度

public struct PlayResponse: Codable, Sendable {
    public var definition: String?
    public var width: Int?
    public var height: Int?
    public var gears: [Gear]
    public var mediaUrl: String?
    public var localFile: String?
}

public struct Gear: Codable, Identifiable, Hashable, Sendable {
    public var definition: String
    public var codec: String?
    public var fps: Float?
    public var width: Int?
    public var height: Int?
    public var size: Int64?
    public var mainUrl: String?
    public var backupUrl: String?
    public var backupUrls: [String]?
    public var expiresAtMillis: Int64?
    public var encrypted: Bool?
    public var spadeA: String?
    public var kid: String?

    public var id: String { "\(definition)_\(codec ?? "")_\(mainUrl ?? "")" }

    /// 短剧是竖屏，取短边做清晰度度量。
    public var shortSide: Int {
        if let w = width, let h = height, w > 0, h > 0 { return min(w, h) }
        let def = definition
        if let m = try? NSRegularExpression(pattern: "(\\d{3,4})").firstMatch(
            in: def, range: NSRange(def.startIndex..., in: def)),
           let r = Range(m.range(at: 1), in: def) {
            return Int(def[r]) ?? 0
        }
        return 0
    }

    public var isH264: Bool {
        let c = (codec ?? "").lowercased().trimmingCharacters(in: .whitespaces)
        return c == "h264" || c == "avc" || c == "avc1" || c.contains("h.264")
    }

    public var isH265: Bool {
        let c = (codec ?? "").lowercased().trimmingCharacters(in: .whitespaces)
        return c == "h265" || c == "hevc" || c.contains("h.265")
    }

    /// ByteVC1/ByteVC2/VVC 需要厂商专有解码器，AVPlayer 放不了。
    public var isProprietary: Bool {
        let c = (codec ?? "").lowercased()
        return c.contains("bytevc") || c.contains("bvc") || c.contains("vvc")
    }

    /// 数字越小越优先：H.264 最稳，H.265 次之，未知再次，ByteVC 最后。
    public var codecRank: Int {
        if isH264 { return 0 }
        if isH265 { return 1 }
        if isProprietary { return 3 }
        return 2
    }

    public var label: String {
        [definition, codec.map { $0.uppercased() }].compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: - 弹幕 / 评论

public struct DanmakuResponse: Codable, Sendable {
    public var items: [DanmakuItem]
    public var cursor: String?
    public var hasMore: Bool?
    public var startMs: Int64?
    public var endMs: Int64?
    public var nextMs: Int64?
    public var total: Int?
}

public struct DanmakuItem: Codable, Identifiable, Sendable {
    public var id: String
    public var text: String
    public var offsetMs: Int64
    public var color: String?
    public var mode: String?
    public var likes: Int?
    public var plusOnes: Int?
    public var createdAt: Int64?
    public var isMine: Bool?
    public var liked: Bool?

    public init(id: String, text: String, offsetMs: Int64, color: String? = nil, mode: String? = nil,
                likes: Int? = nil, plusOnes: Int? = nil, createdAt: Int64? = nil,
                isMine: Bool? = nil, liked: Bool? = nil) {
        self.id = id; self.text = text; self.offsetMs = offsetMs; self.color = color; self.mode = mode
        self.likes = likes; self.plusOnes = plusOnes; self.createdAt = createdAt; self.isMine = isMine; self.liked = liked
    }
}

public struct CommentResponse: Codable, Sendable {
    public var items: [CommentItem]
    public var cursor: String?
    public var hasMore: Bool?
    public var total: Int?

    enum CodingKeys: String, CodingKey {
        case items, cursor, total
        case hasMore = "has_more"
    }
}

public struct CommentItem: Codable, Identifiable, Sendable {
    public var id: String
    public var text: String?
    public var score: String?
    public var likes: Int64?
    public var diggCount: Int64?
    public var createdAt: Int64?
    public var user: String?
    public var liked: Bool?
    public var isMine: Bool?
    public var replyCount: Int?

    enum CodingKeys: String, CodingKey {
        case id, text, score, likes, createdAt, user, liked, isMine, replyCount
        case diggCount = "digg_count"
    }
}

// MARK: - 账号 / 其它

public struct MeProfile: Codable, Sendable, Equatable {
    public var uid: String?
    public var name: String?
    public var avatar: String?
    public var cover: String?
    public var signature: String?
    public var vip: Bool?
    public var watchMs: Int64?
    public var activeDays: Int?
}

public struct MeInfo: Codable, Sendable {
    public var loggedIn: Bool?
    public var accountId: String?
    public var accountsCount: Int?
    public var profile: MeProfile?
    public var daysLeft: Int?
}

/// 已保存的红果账号（core accounts.list 项）。
public struct AccountSummary: Codable, Identifiable, Sendable, Equatable {
    public var id: String
    public var uid: String?
    public var name: String?
    public var avatar: String?
    public var vip: Bool?
    public var loggedIn: Bool?
    public var daysLeft: Int?
    public var active: Bool?
    public var lastUsedAt: Int64?

    public init(id: String, uid: String? = nil, name: String? = nil, avatar: String? = nil,
                vip: Bool? = nil, loggedIn: Bool? = nil, daysLeft: Int? = nil,
                active: Bool? = nil, lastUsedAt: Int64? = nil) {
        self.id = id; self.uid = uid; self.name = name; self.avatar = avatar; self.vip = vip
        self.loggedIn = loggedIn; self.daysLeft = daysLeft; self.active = active
        self.lastUsedAt = lastUsedAt
    }
}

public struct AccountsListResult: Codable, Sendable {
    public var activeId: String?
    public var accounts: [AccountSummary]?
}

public struct AccountsActionResult: Codable, Sendable {
    public var ok: Bool?
    public var activeId: String?
    public var me: MeInfo?
    public var accounts: [AccountSummary]?
    public var removed: Bool?
}

public struct SuggestResponse: Codable, Sendable {
    public var items: [String]?
    public var series: [Series]?
}

public struct SearchResponse: Codable, Sendable {
    public var items: [Series]
    public var page: Int?
    public var total: Int?
    public var more: Bool?

    public init(items: [Series], page: Int? = nil, total: Int? = nil, more: Bool? = nil) {
        self.items = items
        self.page = page
        self.total = total
        self.more = more
    }
}

// MARK: - 登录

public struct QRLoginStart: Codable, Sendable {
    public var token: String
    public var qr: String?
    public var expiresAt: Int64?
    public var open: String?
}

public struct QRLoginPoll: Codable, Sendable {
    public var state: String?
    public var accountId: String?
}

public struct PhoneSession: Codable, Sendable {
    public var sessionId: String?
    public var captcha: String?
    public var message: String?
}
