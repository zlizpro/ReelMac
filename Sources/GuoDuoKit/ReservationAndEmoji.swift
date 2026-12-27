import Foundation

// MARK: - 预约（lvguo-core 1.5.2 reservations.list / reservation.set）

public struct ReservationItem: Codable, Identifiable, Sendable {
    public var seriesId: String
    public var title: String?
    public var cover: String?
    public var online: Bool?
    public var desc: String?
    public var episodeCount: Int?
    public var publishText: String?
    public var time: Int64?

    public var id: String { seriesId }

    public init(seriesId: String, title: String? = nil, cover: String? = nil,
                online: Bool? = nil, desc: String? = nil, episodeCount: Int? = nil,
                publishText: String? = nil, time: Int64? = nil) {
        self.seriesId = seriesId; self.title = title; self.cover = cover
        self.online = online; self.desc = desc; self.episodeCount = episodeCount
        self.publishText = publishText; self.time = time
    }

    enum CodingKeys: String, CodingKey {
        case seriesId, title, cover, online, desc, episodeCount, publishText, time
    }
}

private struct ReservationListResponse: Codable {
    var items: [ReservationItem]
}

// MARK: - 评论表情（静态 53 表情 = 果多TV 同源 HONGGUO_EMOJI 映射；可叠加 ugc.emoticons）

public struct CommentEmoticon: Identifiable, Hashable, Sendable {
    public let id: String       // token 名（发送时写入 [name]）
    public let emoji: String
    public let imageURL: String?

    public init(id: String, emoji: String, imageURL: String? = nil) {
        self.id = id; self.emoji = emoji; self.imageURL = imageURL
    }
}

public enum CommentEmoji {
    /// 53 个官方表情（顺序与果多TV/红果官网表情编号一致）。
    public static let items: [CommentEmoticon] = [
        .init(id: "微笑", emoji: "🙂"), .init(id: "偷笑", emoji: "🤭"), .init(id: "笑", emoji: "😄"),
        .init(id: "什么", emoji: "❓"), .init(id: "害羞", emoji: "😊"), .init(id: "爱慕", emoji: "😍"),
        .init(id: "飞吻", emoji: "😘"), .init(id: "奸笑", emoji: "😏"), .init(id: "尬笑", emoji: "😅"),
        .init(id: "思考", emoji: "🤔"), .init(id: "撇嘴", emoji: "😕"), .init(id: "做鬼脸", emoji: "😜"),
        .init(id: "酷", emoji: "😎"), .init(id: "翻白眼", emoji: "🙄"), .init(id: "惊呆", emoji: "😮"),
        .init(id: "震惊", emoji: "😱"), .init(id: "送心", emoji: "💗"), .init(id: "委屈", emoji: "🥺"),
        .init(id: "快哭了", emoji: "🥹"), .init(id: "笑哭", emoji: "😂"), .init(id: "哭", emoji: "😭"),
        .init(id: "大笑", emoji: "😄"), .init(id: "舔屏", emoji: "🤤"), .init(id: "怒", emoji: "😠"),
        .init(id: "捂脸", emoji: "🤦"), .init(id: "吐", emoji: "🤮"), .init(id: "恐惧", emoji: "😨"),
        .init(id: "抓狂", emoji: "😫"), .init(id: "敬礼", emoji: "🫡"), .init(id: "石化", emoji: "🗿"),
        .init(id: "ok", emoji: "👌"), .init(id: "赞", emoji: "👍"), .init(id: "爱心", emoji: "❤️"),
        .init(id: "伤心", emoji: "💔"), .init(id: "kiss", emoji: "💋"), .init(id: "懂了", emoji: "💡"),
        .init(id: "探究", emoji: "🧐"), .init(id: "重拳出击", emoji: "👊"), .init(id: "吃瓜", emoji: "🍉"),
        .init(id: "盯", emoji: "👀"), .init(id: "你细品", emoji: "🧐"), .init(id: "赶稿中", emoji: "✍️"),
        .init(id: "注意", emoji: "⚠️"), .init(id: "饱了", emoji: "😋"), .init(id: "码住", emoji: "📌"),
        .init(id: "学会了", emoji: "📚"), .init(id: "顶帖", emoji: "🔝"), .init(id: "求爆更", emoji: "📣"),
        .init(id: "求关注", emoji: "🙏"), .init(id: "爽", emoji: "😆"), .init(id: "鼓掌", emoji: "👏"),
        .init(id: "没看够", emoji: "🥺"), .init(id: "送花", emoji: "🌹")
    ]

    private static let map: [String: String] = {
        Dictionary(uniqueKeysWithValues: items.map { ($0.id.lowercased(), $0.emoji) })
    }()

    /// 把评论正文里的 `[表情名]` 转成 emoji；未知 token 保持原样。
    public static func render(_ text: String) -> String {
        guard text.contains("["), let regex = try? NSRegularExpression(
            pattern: "\\[([^\\[\\]\\r\\n]{1,16})\\]"
        ) else { return text }
        let ns = text as NSString
        var result = ""
        var last = 0
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let tokenRange = m.range(at: 0)
            let nameRange = m.range(at: 1)
            result += ns.substring(with: NSRange(location: last, length: tokenRange.location - last))
            let name = ns.substring(with: nameRange).lowercased()
            if let emoji = map[name] { result += emoji }
            else { result += ns.substring(with: tokenRange) }
            last = tokenRange.location + tokenRange.length
        }
        result += ns.substring(from: last)
        return result
    }

    public static func symbol(for name: String) -> String? { map[name.lowercased()] }
}

// MARK: - CatalogService Phase 2 additions

public extension CatalogService {
    func reservations(online: Bool) throws -> [ReservationItem] {
        let obj = try raw("reservations.list", params: ["online": online])
        let data = try JSONSerialization.data(withJSONObject: obj)
        return (try? JSONDecoder().decode(ReservationListResponse.self, from: data))?.items ?? []
    }

    func setReservation(seriesId: String, add: Bool) throws {
        _ = try raw("reservation.set", params: ["seriesId": seriesId, "add": add])
    }

    /// 原始 ugc.emoticons 响应（未登录时核心返回空 items；UI 用静态 53 表情兜底）。
    func emoticonsRaw(keyword: String = "", offset: Int = 0, count: Int = 30) throws -> [String: Any] {
        try raw("ugc.emoticons", params: ["keyword": keyword, "offset": offset, "count": count])
    }
}
