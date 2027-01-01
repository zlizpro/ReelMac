import Foundation

/// 遥控内容接口（RemoteContentAPI）用的核心能力缝隙：线上由 CatalogService 实现，测试可注入桩。
public protocol CatalogProviding {
    func rank(board: String, offset: Int, session: String) throws -> ItemPage
    func categoryList(type: String, board: String, selected: [String: String],
                      offset: Int, session: String) throws -> ItemPage
    func suggest(q: String) throws -> SuggestResponse
    func searchWithFallback(q: String, page: Int) throws -> SearchResponse
    func detail(id: String, lite: Bool) throws -> Detail
    func seasons(id: String, quick: Bool) throws -> [Season]
    func raw(_ action: String, params: [String: Any]) throws -> [String: Any]
    func invalidateFeedCache()
    func rankFresh(board: String, offset: Int, session: String) throws -> ItemPage
}

public extension CatalogProviding {
    func invalidateFeedCache() {}
    func rankFresh(board: String, offset: Int, session: String) throws -> ItemPage {
        try rank(board: board, offset: offset, session: session)
    }
}

extension CatalogService: CatalogProviding {}
