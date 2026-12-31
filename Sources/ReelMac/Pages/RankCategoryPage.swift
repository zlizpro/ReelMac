import AppKit
import Combine
import GuoDuoKit
import SwiftUI

// MARK: - 榜单

public struct RankView: View {
    @ObservedObject public var state: AppState
    @State private var selectedType = "all"
    @State private var items: [Series] = []
    @State private var loading = false
    @State private var loadingMore = false
    @State private var nextOffset: Int?
    @State private var more = false
    @State private var session = ""
    @State private var didLoadMore = false
    @State private var requestToken = 0

    private var selectedBoard: String { state.rankBoard }

    private let boards: [(id: String, label: String)] = [
        ("ranklist_hot_sc", "推荐榜"),
        ("ranklist_hot_play_sc", "热播榜"),
        ("ranklist_prestige", "臻果榜"),
        ("ranklist_new_rank_sc", "新剧榜"),
        ("ranklist_hot_search_sc", "热搜榜"),
        ("ranklist_chase_update", "追更榜"),
        ("ranklist_must_watch", "必看榜"),
        ("ranklist_followed", "收藏榜")
    ]

    private let channels: [(id: String, label: String)] = [
        ("all", "全部"),
        ("comic_series_rank", "漫剧"),
        ("human", "真人剧"),
        ("ai_playlet", "AI剧")
    ]

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                pageHeader("榜单", subtitle: "多维度榜单 · 频道筛选")

                HStack(spacing: 12) {
                    HStack(spacing: 2) {
                        ForEach(boards, id: \.id) { b in
                            Button {
                                state.rankBoard = b.id
                            } label: {
                                Text(b.label)
                                    .font(.system(size: 13, weight: selectedBoard == b.id ? .semibold : .regular))
                                    .foregroundStyle(selectedBoard == b.id ? Color.rmAccentStrong : Color.rmSecondary)
                                    .padding(.horizontal, 9).padding(.vertical, 6)
                                    .overlay(alignment: .bottom) {
                                        Rectangle().fill(selectedBoard == b.id ? Color.rmAccent : Color.clear).frame(height: 2)
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Spacer(minLength: 6)
                    HStack(spacing: 7) {
                        ForEach(channels, id: \.id) { c in
                            Button {
                                selectedType = c.id
                            } label: {
                                Text(c.label)
                                    .font(.system(size: 11, weight: selectedType == c.id ? .semibold : .regular))
                                    .foregroundStyle(selectedType == c.id ? .white : Color.rmSecondary)
                                    .padding(.horizontal, 11).padding(.vertical, 5)
                                    .background(selectedType == c.id ? Color.rmAccent : Color.rmSurface, in: Capsule())
                                    .overlay(Capsule().stroke(Color.rmBorder, lineWidth: selectedType == c.id ? 0 : 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if loading && items.isEmpty {
                    ProgressView("加载榜单…").frame(maxWidth: .infinity).padding(.vertical, 60)
                } else if items.isEmpty {
                    Text("暂无榜单内容").font(.system(size: 12)).foregroundStyle(Color.rmSecondary).padding(.vertical, 40)
                } else {
                    LazyVGrid(columns: RMVGRID.adaptive, alignment: .leading, spacing: 18) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, s in
                            PosterCard(state: state, series: s, rank: idx + 1)
                                .onAppear {
                                    if idx >= items.count - 4 && more && !loading && !loadingMore {
                                        Task { await loadMore() }
                                    }
                                }
                        }
                    }
                    if loadingMore {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 6)
                    } else if more {
                        Button("加载更多") { Task { await loadMore() } }
                            .buttonStyle(RMGhostButtonStyle())
                            .frame(maxWidth: .infinity).padding(.top, 6)
                            .onAppear {
                                if more && !loading && !loadingMore { Task { await loadMore() } }
                            }
                    } else if !items.isEmpty {
                        Text("已显示全部 \(items.count) 部")
                            .font(.system(size: 11)).foregroundStyle(Color.rmMuted)
                            .frame(maxWidth: .infinity).padding(.top, 6)
                    }
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 34)
        }
        .background(Color.rmCanvas)
        .task(id: "\(selectedBoard)|\(selectedType)") { await load() }
    }

    private func load() async {
        requestToken += 1
        let token = requestToken
        loadingMore = false
        didLoadMore = false
        let board = selectedBoard
        let type = selectedType
        let key = "rank:\(board):\(type)"
        let cached = PageCache.read(CachedItemPage.self, key: key)
        let cachedCount = cached?.items.count ?? 0
        if let cached, !cached.items.isEmpty {
            items = cached.items
            nextOffset = cached.next
            more = cached.more ?? false
            session = cached.session ?? ""
            loading = false
        } else {
            items = []
            nextOffset = nil
            more = false
            session = ""
            loading = true
        }
        let c = state.catalog
        let page = await Task.detached { () -> ItemPage? in
            if type == "all" {
                return try? c.rank(board: board, offset: 0)
            }
            return try? c.categoryList(type: type, board: board, offset: 0)
        }.value
        guard token == requestToken else { return }
        loading = false
        guard let page else { return }
        if didLoadMore || cachedCount > page.items.count {
            // 保留已翻页加载的后续页，只补充首页新增项；避免缓存里的完整榜单被第一页覆盖
            var seen = Set(items.map(\.id))
            for s in page.items where !seen.contains(s.id) {
                items.append(s)
                seen.insert(s.id)
            }
        } else {
            items = page.items
            nextOffset = page.next
            more = page.more ?? false
            session = page.session ?? ""
        }
        PageCache.write(CachedItemPage(items: items, next: nextOffset, more: more,
                                       session: session, savedAt: Date().timeIntervalSince1970),
                        key: key)
    }

    private func loadMore() async {
        guard !loading, !loadingMore, more, let next = nextOffset, !items.isEmpty else { return }
        loadingMore = true
        let token = requestToken
        let board = selectedBoard
        let type = selectedType
        let sess = session
        let key = "rank:\(board):\(type)"
        let c = state.catalog
        let page = await Task.detached { () -> ItemPage? in
            if type == "all" {
                return try? c.rank(board: board, offset: next, session: sess)
            }
            return try? c.categoryList(type: type, board: board, offset: next, session: sess)
        }.value
        guard token == requestToken else { return }
        loadingMore = false
        guard let page, !page.items.isEmpty else {
            more = false
            return
        }
        didLoadMore = true
        var seen = Set(items.map(\.id))
        for s in page.items where !seen.contains(s.id) {
            items.append(s)
            seen.insert(s.id)
        }
        nextOffset = page.next
        more = page.more ?? false
        session = page.session ?? sess
        PageCache.write(CachedItemPage(items: items, next: nextOffset, more: more,
                                       session: session, savedAt: Date().timeIntervalSince1970),
                        key: key)
    }
}

// MARK: - 分类

struct CategoryOptionModel: Identifiable, Codable {
    let id: String
    let label: String
}

struct CategoryGroupModel: Identifiable, Codable {
    let id: String
    let name: String
    let items: [CategoryOptionModel]
}

public struct CategoryView: View {
    @ObservedObject public var state: AppState
    @State private var groups: [CategoryGroupModel] = []
    @State private var boardID = ""
    @State private var selected: [String: String] = [:]
    @State private var items: [Series] = []
    @State private var loadingOptions = true
    @State private var loadingItems = false
    @State private var loadingMore = false
    @State private var nextOffset: Int?
    @State private var more = false
    @State private var session = ""
    @State private var didLoadMore = false
    @State private var itemsToken = 0
    @State private var loadError: String?

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                pageHeader("分类", subtitle: "多标签组合筛选 · 全部即重置")

                if loadingOptions {
                    ProgressView("加载筛选项…").frame(maxWidth: .infinity).padding(.vertical, 50)
                } else if groups.isEmpty {
                    Text(loadError ?? "分类筛选项暂不可用").font(.system(size: 12))
                        .foregroundStyle(Color.rmSecondary).padding(.vertical, 40)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(groups) { group in
                            HStack(alignment: .top, spacing: 12) {
                                Text(group.name)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.rmSecondary)
                                    .frame(width: 48, alignment: .leading)
                                    .padding(.top, 4)
                                FlowLayout(spacing: 6) {
                                    chip("全部", selected: (selected[group.name] ?? "").isEmpty) {
                                        selected.removeValue(forKey: group.name)
                                        Task { await loadItems() }
                                    }
                                    ForEach(group.items.filter { $0.label != "全部" }) { opt in
                                        chip(opt.label, selected: selected[group.name] == opt.id) {
                                            selected[group.name] = opt.id
                                            Task { await loadItems() }
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 6)
                            if group.id != groups.last?.id {
                                Rectangle().fill(Color.rmBorder.opacity(0.7)).frame(height: 1)
                            }
                        }
                    }
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.rmBorder, lineWidth: 1))

                    HStack(spacing: 6) {
                        Text(more ? "已加载 \(items.count) 部 · 已选条件：" : "共 \(items.count) 部 · 已选条件：")
                        Text(selectedSummary).foregroundStyle(Color.rmText)
                        Spacer()
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(Color.rmSecondary)
                    .padding(.top, 2)

                    if loadingItems && items.isEmpty {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
                    } else if items.isEmpty {
                        Text("没有符合条件的内容").font(.system(size: 12))
                            .foregroundStyle(Color.rmSecondary).padding(.vertical, 30)
                    } else {
                        LazyVGrid(columns: RMVGRID.adaptive, alignment: .leading, spacing: 18) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { idx, s in
                                PosterCard(state: state, series: s)
                                    .onAppear {
                                        if idx >= items.count - 4 && more && !loadingItems && !loadingMore {
                                            Task { await loadMore() }
                                        }
                                    }
                            }
                        }
                        if loadingMore {
                            ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 6)
                        } else if more {
                            Button("加载更多") { Task { await loadMore() } }
                                .buttonStyle(RMGhostButtonStyle())
                                .frame(maxWidth: .infinity).padding(.top, 6)
                                .onAppear {
                                    if more && !loadingItems && !loadingMore { Task { await loadMore() } }
                                }
                        } else {
                            Text("已显示全部 \(items.count) 部")
                                .font(.system(size: 11)).foregroundStyle(Color.rmMuted)
                                .frame(maxWidth: .infinity).padding(.top, 6)
                        }
                    }
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 34)
        }
        .background(Color.rmCanvas)
        .task { await loadOptions() }
    }

    private var selectedSummary: String {
        let vals = groups.compactMap { g -> String? in
            guard let id = selected[g.name], !id.isEmpty,
                  let opt = g.items.first(where: { $0.id == id }) else { return nil }
            return opt.label
        }
        return vals.isEmpty ? "全部" : vals.joined(separator: " / ")
    }

    private func chip(_ label: String, selected isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: isOn ? .semibold : .regular))
                .foregroundStyle(isOn ? .white : Color.rmSecondary)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(isOn ? Color.rmAccent : Color.rmSurface2, in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(isOn ? Color.clear : Color.rmBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func itemsKey(board: String, sel: [String: String]) -> String {
        let joined = sel.keys.sorted().map { "\($0)=\(sel[$0] ?? "")" }.joined(separator: "&")
        return "category:all:\(board):\(joined)"
    }

    private func loadOptions() async {
        let c = state.catalog
        let optionsKey = "category:options:all"
        var hadCached = false
        if let cached = PageCache.read(CachedCategoryOptions.self, key: optionsKey), !cached.groups.isEmpty {
            hadCached = true
            boardID = cached.boardID
            groups = cached.groups
            loadingOptions = false
            await loadItems()
            if PageCache.isFresh(cached.savedAt, maxAge: 6 * 3600) { return }
        } else {
            loadingOptions = true
            groups = []
        }
        do {
            let res = try await Task.detached { try c.raw("category.options", params: ["type": "all"]) }.value
            let boards = (res["boards"] as? [[String: Any]]) ?? []
            let first = boards.first
            let newBoard = (first?["id"] as? String) ?? (first?["board"] as? String) ?? ""
            let rawGroups = (first?["groups"] as? [[String: Any]]) ?? []
            let newGroups = rawGroups.compactMap { g -> CategoryGroupModel? in
                let name = (g["name"] as? String) ?? (g["label"] as? String) ?? ""
                guard !name.isEmpty else { return nil }
                let opts = (g["items"] as? [[String: Any]] ?? []).compactMap { o -> CategoryOptionModel? in
                    let id = (o["id"] as? String) ?? ""
                    let label = (o["label"] as? String) ?? (o["name"] as? String) ?? ""
                    guard !id.isEmpty, !label.isEmpty else { return nil }
                    return CategoryOptionModel(id: id, label: label)
                }
                return CategoryGroupModel(id: name, name: name, items: opts)
            }
            guard !newGroups.isEmpty else { throw NSError(domain: "category", code: 1,
                                                          userInfo: [NSLocalizedDescriptionKey: "筛选项为空"]) }
            let boardChanged = newBoard != boardID
            boardID = newBoard
            groups = newGroups
            loadingOptions = false
            PageCache.write(CachedCategoryOptions(boardID: newBoard, groups: newGroups,
                                                  savedAt: Date().timeIntervalSince1970),
                            key: optionsKey)
            if !hadCached || boardChanged { await loadItems() }
        } catch {
            loadingOptions = false
            if !hadCached { loadError = "分类筛选项加载失败：\(error.localizedDescription)" }
        }
    }

    private func loadItems() async {
        itemsToken += 1
        let token = itemsToken
        loadingMore = false
        didLoadMore = false
        let board = boardID
        let sel = selected
        let key = itemsKey(board: board, sel: sel)
        let cached = PageCache.read(CachedItemPage.self, key: key)
        let cachedCount = cached?.items.count ?? 0
        if let cached, !cached.items.isEmpty {
            items = cached.items
            nextOffset = cached.next
            more = cached.more ?? false
            session = cached.session ?? ""
            loadingItems = false
            if PageCache.isFresh(cached.savedAt, maxAge: 30 * 60) { return }
        } else {
            items = []
            nextOffset = nil
            more = false
            session = ""
            loadingItems = true
        }
        let c = state.catalog
        let page = await Task.detached { () -> ItemPage? in
            try? c.categoryList(type: "all", board: board, selected: sel, offset: 0)
        }.value
        guard token == itemsToken else { return }
        loadingItems = false
        guard let page else { return }
        if didLoadMore || cachedCount > page.items.count {
            var seen = Set(items.map(\.id))
            for s in page.items where !seen.contains(s.id) {
                items.append(s)
                seen.insert(s.id)
            }
        } else {
            items = page.items
            nextOffset = page.next
            more = page.more ?? false
            session = page.session ?? ""
        }
        PageCache.write(CachedItemPage(items: items, next: nextOffset, more: more,
                                       session: session, savedAt: Date().timeIntervalSince1970),
                        key: key)
    }

    private func loadMore() async {
        guard !loadingItems, !loadingMore, more, let next = nextOffset, !items.isEmpty else { return }
        loadingMore = true
        let token = itemsToken
        let board = boardID
        let sel = selected
        let sess = session
        let key = itemsKey(board: board, sel: sel)
        let c = state.catalog
        let page = await Task.detached { () -> ItemPage? in
            try? c.categoryList(type: "all", board: board, selected: sel, offset: next, session: sess)
        }.value
        guard token == itemsToken else { return }
        loadingMore = false
        guard let page, !page.items.isEmpty else {
            more = false
            return
        }
        didLoadMore = true
        var seen = Set(items.map(\.id))
        for s in page.items where !seen.contains(s.id) {
            items.append(s)
            seen.insert(s.id)
        }
        nextOffset = page.next
        more = page.more ?? false
        session = page.session ?? sess
        PageCache.write(CachedItemPage(items: items, next: nextOffset, more: more,
                                       session: session, savedAt: Date().timeIntervalSince1970),
                        key: key)
    }
}
