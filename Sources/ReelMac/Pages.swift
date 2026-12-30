import AppKit
import Combine
import GuoDuoKit
import SwiftUI

// MARK: - 通用卡片

struct PosterCard: View {
    @ObservedObject var state: AppState
    let series: Series
    var rank: Int? = nil
    var width: CGFloat? = nil
    @State private var hovering = false

    private var subtitle: String {
        if let c = series.category, !c.isEmpty { return c }
        if !series.playText.isEmpty { return series.playText }
        return series.epText
    }

    var body: some View {
        Button {
            Task { await state.openSeries(id: series.id) }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .bottomTrailing) {
                    // 固定 3:4 画幅：不同来源封面比例不一致，不能用图片自身尺寸撑开卡片。
                    Color.clear
                        .aspectRatio(3 / 4, contentMode: .fit)
                        .overlay(
                            RMCover(urlString: series.cover, title: series.title, cornerRadius: 10)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    if let previewPlayer = state.preview.player,
                       state.preview.activeSeriesId == series.id {
                        ShelfPreviewLayerView(player: previewPlayer)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else if hovering {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.black.opacity(0.28))
                            VStack(spacing: 5) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 13))
                                    .frame(width: 34, height: 34)
                                    .background(Color.white.opacity(0.2), in: Circle())
                                    .overlay(Circle().stroke(Color.white.opacity(0.65), lineWidth: 1))
                                Text("1.2s 静音预览").font(.system(size: 10))
                            }
                            .foregroundStyle(.white)
                        }
                    }

                    if !series.epText.isEmpty {
                        Text(series.epText)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 4))
                            .padding(7)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let rank {
                        Text("\(rank)")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(minWidth: 22, minHeight: 22)
                            .padding(.horizontal, 4)
                            .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 6))
                            .padding(7)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if let src = OtherSources.sourceLabel(forSeriesID: series.id) {
                        Text(src)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Color.rmAccent.opacity(0.92), in: RoundedRectangle(cornerRadius: 4))
                            .padding(7)
                    }
                }
                .shadow(color: Color.black.opacity(hovering ? 0.18 : 0.10),
                        radius: hovering ? 12 : 5, x: 0, y: hovering ? 7 : 3)
                .scaleEffect(hovering ? 1.012 : 1)
                .animation(.easeOut(duration: 0.14), value: hovering)

                Text(series.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.rmText)
                    .lineLimit(1)
                    .frame(height: 17, alignment: .leading)
                Text(subtitle.isEmpty ? " " : subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.rmSecondary)
                    .lineLimit(1)
                    .frame(height: 14, alignment: .leading)
                    .opacity(subtitle.isEmpty ? 0 : 1)
            }
            .frame(width: width, alignment: .leading)
        }
        .buttonStyle(.plain)
        .onHover { on in
            hovering = on
            if on {
                state.schedulePreview(for: series)
            } else {
                state.preview.cancelIfCurrentOrPending(series.id)
            }
        }
        .onDisappear {
            state.preview.cancelIfCurrentOrPending(series.id)
        }
    }
}

private struct RMVGRID {
    static let cards = Array(repeating: GridItem(.flexible(minimum: 120), spacing: 16), count: 5)
    static let adaptive = [GridItem(.adaptive(minimum: 148), spacing: 16)]
    static let episodes = Array(repeating: GridItem(.flexible(), spacing: 7), count: 14)
}

private struct ContinueCard: View {
    @ObservedObject var state: AppState
    let item: ContinueItem

    private var progress: Double {
        let idx = Double(item.episodeIndex ?? 0)
        let total = Double(item.episodeCount ?? 0)
        guard total > 0 else { return 0 }
        return max(0.04, min(1, idx / total))
    }

    var body: some View {
        Button { play() } label: {
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .bottomLeading) {
                    RMCover(urlString: item.cover, title: item.title ?? "继续观看", cornerRadius: 8)
                        .frame(width: 218, height: 124)
                    LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .center, endPoint: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .frame(width: 218, height: 124)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.25))
                            Rectangle().fill(Color.rmAccent).frame(width: geo.size.width * progress)
                        }
                    }
                    .frame(width: 218, height: 3)
                    .offset(y: 0)
                    if let idx = item.episodeIndex, idx > 0 {
                        Text("第 \(idx) 集")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 4))
                            .padding(7)
                    }
                }
                .frame(width: 218, height: 124)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: Color.black.opacity(0.10), radius: 5, y: 3)

                Text(item.title ?? "继续观看")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.rmText).lineLimit(1)
                Text("已看第 \(item.episodeIndex ?? 1) 集 · 共 \(item.episodeCount ?? 0) 集")
                    .font(.system(size: 10)).foregroundStyle(Color.rmSecondary)
            }
            .frame(width: 218, alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    private func play() {
        let id = item.seriesId
        let resumeAt = Int64(item.positionMs ?? 0)
        Task {
            await state.openSeries(id: id, resumeAtMs: resumeAt)
            guard state.detail?.id == id else { return }
            if let resume = state.store.resumePosition(id), resume.episodeIndex > 0 {
                state.playEpisode(resume.episodeIndex - 1, startAtMs: Int64(resume.positionMs))
            } else {
                state.playEpisode(0)
            }
        }
    }
}

private func pageHeader(_ title: String, subtitle: String? = nil) -> some View {
    HStack(alignment: .lastTextBaseline, spacing: 12) {
        Text(title).font(.system(size: 26, weight: .bold)).foregroundStyle(Color.rmText)
        if let subtitle {
            Text(subtitle).font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
        }
        Spacer()
    }
}

private func rowHeader(_ title: String, actionTitle: String = "查看全部 ›", action: @escaping () -> Void) -> some View {
    HStack {
        Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.rmText)
        Spacer()
        Button(actionTitle) { action() }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(Color.rmSecondary)
    }
}

// MARK: - 首页

public struct HomeShelfView: View {
    @ObservedObject public var state: AppState
    @State private var heroIndex = 0
    @State private var boardsLoading = true
    @State private var heroHovering = false
    @State private var heroMaxPixel = 1400
    @State private var recommendOffset = 0

    private var recommendItems: [Series] {
        if !state.homeDeck.shown.isEmpty { return state.homeDeck.shown }
        let items = state.home?.forYou.items ?? []
        return items.isEmpty ? state.rankItems : items
    }

    private var heroItems: [Series] {
        if !state.homeDeck.hero.isEmpty { return Array(state.homeDeck.hero.prefix(5)) }
        return Array(recommendItems.prefix(5))
    }

    private var hotItems: [Series] {
        state.homeDeck.hot.isEmpty ? state.rankItems : state.homeDeck.hot
    }
    private var newItems: [Series] { state.homeDeck.fresh }
    private var xifanItems: [Series] { state.homeDeck.xifan }
    private var hemaItems: [Series] { state.homeDeck.hema }
    private var upcomingItems: [Series] { state.homeDeck.upcoming }

    /// 继续观看首帧优先用本地历史（刚看过的剧立即出现），再补云端 continue。
    private var continueItems: [ContinueItem] {
        var out: [ContinueItem] = []
        var seen = Set<String>()
        let local = state.historyItems.compactMap { e -> ContinueItem? in
            // 已看完最后一集且进度接近结尾的剧不再出现在“继续观看”
            if e.episodeCount > 0 && e.episodeIndex >= e.episodeCount
                && (e.durationMs <= 0 || e.positionMs >= e.durationMs - 15000) { return nil }
            return ContinueItem(seriesId: e.seriesId, title: e.title,
                                cover: e.cover.isEmpty ? nil : e.cover,
                                episodeIndex: e.episodeIndex, episodeCount: e.episodeCount,
                                vid: e.vid.isEmpty ? nil : e.vid,
                                positionMs: Int64(e.positionMs), time: e.time)
        }
        for c in local + (state.home?.continueItems ?? []) where !c.seriesId.isEmpty && !seen.contains(c.seriesId) {
            out.append(c); seen.insert(c.seriesId)
        }
        return Array(out.prefix(12))
    }

    private var currentHero: Series? {
        guard !heroItems.isEmpty else { return nil }
        return heroItems[min(heroIndex, heroItems.count - 1)]
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                heroSection

                if !continueItems.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        rowHeader("继续观看") { state.selectTab(.history) }
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 16) {
                                ForEach(continueItems) { item in
                                    ContinueCard(state: state, item: item)
                                }
                            }
                            .padding(.horizontal, 2).padding(.vertical, 2)
                        }
                    }
                }

                recommendGrid
                cardRow("今日热播", items: hotItems,
                        loading: boardsLoading && hotItems.isEmpty,
                        showAll: { state.openRank(board: "ranklist_hot_play_sc") })
                cardRow("新剧上线", items: newItems,
                        loading: boardsLoading && newItems.isEmpty,
                        showAll: { state.openRank(board: "ranklist_new_rank_sc") })
                if !xifanItems.isEmpty || boardsLoading {
                    cardRow("西饭 · 都市热播", items: xifanItems,
                            loading: boardsLoading && xifanItems.isEmpty,
                            showAll: { state.openSourceBrowse("xifan") })
                }
                if !hemaItems.isEmpty || boardsLoading {
                    cardRow("河马 · 免费短剧", items: hemaItems,
                            loading: boardsLoading && hemaItems.isEmpty,
                            showAll: { state.openSourceBrowse("hema") })
                }
                if !upcomingItems.isEmpty || boardsLoading {
                    cardRow("即将上线", items: upcomingItems,
                            loading: boardsLoading && upcomingItems.isEmpty,
                            showAll: { state.selectTab(.appointments) })
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 34)
        }
        .background(Color.rmCanvas)
        .onAppear { StartupTrace.mark("homeAppear") }
        .task {
            let empty = state.homeDeck.hero.isEmpty && state.homeDeck.hot.isEmpty
                && state.homeDeck.fresh.isEmpty && state.homeDeck.xifan.isEmpty
                && state.homeDeck.hema.isEmpty
            boardsLoading = empty
            await state.refreshHomeBoardsIfNeeded()
            boardsLoading = false
            StartupTrace.mark("homeBoardsReady")
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if Task.isCancelled { return }
                guard !heroHovering, NSApp.isActive, heroItems.count > 1 else { continue }
                heroIndex = (heroIndex + 1) % heroItems.count
            }
        }
        .task(id: "\(heroMaxPixel)|\(heroItems.compactMap { $0.cover }.joined(separator: "|"))") {
            // 预加载 hero 全部轮播封面（按窗口宽度换算尺寸），切换时不再等图。
            for url in heroItems.compactMap({ $0.cover }).filter({ !$0.isEmpty }) {
                if Task.isCancelled { return }
                _ = await RMImageLoader.shared.load(urlString: url, maxPixel: heroMaxPixel)
            }
        }
        .onAppear { updateHeroPixel() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResizeNotification)) { _ in
            updateHeroPixel()
        }
        .onDisappear { state.preview.cancel() }
    }

    private func updateHeroPixel() {
        let width = NSApp.keyWindow?.contentView?.bounds.width
            ?? NSScreen.main?.visibleFrame.width ?? 1200
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let px = Int(max(800, min(1800, width * scale)))
        if px != heroMaxPixel { heroMaxPixel = px }
    }

    @ViewBuilder
    private var recommendGrid: some View {
        let pageItems: [Series] = {
            let all = recommendItems
            if all.count <= 12 { return all }
            let start = recommendOffset % all.count
            let slice = Array(all.dropFirst(start))
            let first = Array(slice.prefix(12))
            if first.count < 12 { return first + Array(all.prefix(12 - first.count)) }
            return first
        }()
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("为你推荐").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.rmText)
                Spacer()
                if recommendItems.count > 12 {
                    Button("换一批") {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            recommendOffset = (recommendOffset + 12) % recommendItems.count
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.rmSecondary)
                    .padding(.trailing, 14)
                }
                Button("查看全部") { state.openRank(board: "ranklist_hot_sc") }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.rmSecondary)
            }
            if pageItems.isEmpty {
                if boardsLoading {
                    RMCardRowSkeleton(count: 6)
                } else {
                    RoundedRectangle(cornerRadius: 10).fill(Color.rmSurface)
                        .frame(height: 120)
                        .overlay(Text("暂无内容").font(.system(size: 12)).foregroundStyle(Color.rmSecondary))
                }
            } else {
                LazyVGrid(columns: RMVGRID.adaptive, alignment: .leading, spacing: 18) {
                    ForEach(pageItems) { s in
                        PosterCard(state: state, series: s)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var heroSection: some View {
        if let s = currentHero {
            ZStack {
                RMHeroBackdrop(urlString: s.cover, title: s.title, maxPixel: heroMaxPixel)
                Color.black.opacity(0.28)
                LinearGradient(colors: [Color.black.opacity(0.82), Color.black.opacity(0.46), Color.black.opacity(0.12)],
                               startPoint: .leading, endPoint: .trailing)

                HStack(alignment: .center, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("推荐榜 TOP \(min(heroIndex + 1, 5))")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Color.rmAccent.opacity(0.92), in: RoundedRectangle(cornerRadius: 4))
                        Text(s.title)
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(heroMeta(s))
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.86))
                        Text(s.intro ?? "")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(3)
                            .frame(maxWidth: 520, alignment: .leading)
                        HStack(spacing: 10) {
                            Button {
                                Task {
                                    await state.openSeries(id: s.id)
                                    if state.detail?.id == s.id { state.playEpisode(0) }
                                }
                            } label: {
                                Label("播放", systemImage: "play.fill")
                            }
                            .buttonStyle(RMPrimaryButtonStyle())

                            Button("详情") {
                                Task { await state.openSeries(id: s.id) }
                            }
                            .buttonStyle(RMGhostButtonStyle(onDark: true))
                        }
                    }
                    .frame(maxWidth: 560, alignment: .leading)

                    Spacer(minLength: 0)

                    RMCover(urlString: s.cover, title: s.title, cornerRadius: 10)
                        .frame(width: 170, height: 266)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.18), lineWidth: 1))
                        .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
                        .padding(.trailing, 74)
                }
                .padding(.horizontal, 40)

                HStack {
                    Button { stepHero(-1) } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 44)
                            .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.25), lineWidth: 1))
                    }.buttonStyle(.plain).padding(.leading, 10)
                    Spacer()
                    Button { stepHero(1) } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 44)
                            .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.25), lineWidth: 1))
                    }.buttonStyle(.plain).padding(.trailing, 10)
                }

                VStack {
                    Spacer()
                    HStack(spacing: 6) {
                        ForEach(heroItems.indices, id: \.self) { i in
                            Capsule()
                                .fill(i == min(heroIndex, max(0, heroItems.count - 1)) ? Color.white : Color.white.opacity(0.4))
                                .frame(width: i == min(heroIndex, max(0, heroItems.count - 1)) ? 18 : 6, height: 6)
                                .onTapGesture { heroIndex = i }
                        }
                    }
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 40)
                }
            }
            .frame(height: 318)
            .frame(maxWidth: .infinity)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.14), radius: 14, y: 8)
            .onHover { heroHovering = $0 }
        } else {
            RMHeroSkeleton()
        }
    }

    private func heroMeta(_ s: Series) -> String {
        var parts: [String] = []
        if !s.epText.isEmpty { parts.append(s.epText) }
        if !s.playText.isEmpty { parts.append(s.playText) }
        if let c = s.category, !c.isEmpty { parts.append(c) }
        return parts.joined(separator: " · ")
    }

    private func stepHero(_ delta: Int) {
        guard heroItems.count > 1 else { return }
        heroIndex = (heroIndex + delta + heroItems.count) % heroItems.count
    }

    private func cardRow(_ title: String, items: [Series], loading: Bool = false,
                         showAll: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            rowHeader(title, action: showAll)
            if items.isEmpty {
                if loading {
                    RMCardRowSkeleton(count: 5)
                } else {
                    RoundedRectangle(cornerRadius: 10).fill(Color.rmSurface)
                        .frame(height: 120)
                        .overlay(Text("暂无内容").font(.system(size: 12)).foregroundStyle(Color.rmSecondary))
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(items) { s in
                            PosterCard(state: state, series: s, width: 168)
                        }
                    }
                    .padding(.horizontal, 2).padding(.vertical, 2)
                }
            }
        }
    }
}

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

// MARK: - 搜索

/// 搜索页输入条：局部状态保存输入，避免每敲一个字发布 AppState 触发整页重绘/失去焦点。
private struct SearchBar: View {
    let initialText: String
    let focusRequest: Int
    let onSubmit: (String) -> Void
    let onTextChange: (String) -> Void
    @State private var text = ""

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.rmMuted)
                RMPlainTextField(text: $text, placeholder: L10n.t("搜索剧名、演员或关键词…"),
                                 fontSize: 13, focusRequest: focusRequest) { value in onSubmit(value) }
                    .frame(maxWidth: .infinity)
                    .frame(height: 20)
            }
            .padding(.horizontal, 12).frame(height: 34)
            .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.rmBorder, lineWidth: 1))

            Button("搜索") { onSubmit(text) }
                .buttonStyle(RMPrimaryButtonStyle())
        }
        .onAppear { text = initialText }
        .onChange(of: initialText) { newValue in
            if newValue != text { text = newValue }
        }
        .onChange(of: text) { newValue in
            onTextChange(newValue)
        }
    }
}

public struct SearchPageView: View {
    @ObservedObject public var state: AppState
    public var focusRequest: Int = 0

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                pageHeader("搜索", subtitle: "三源合并：红果 · 西饭 · 河马")
                SearchBar(initialText: state.searchQuery, focusRequest: focusRequest,
                          onSubmit: { query in state.runSearch(query) },
                          onTextChange: { text in state.updateSearchSuggestions(for: text) })

                HStack(spacing: 8) {
                    Text("来源").font(.system(size: 11)).foregroundStyle(Color.rmMuted)
                    sourceChip("all", "全部")
                    sourceChip("xifan", "西饭")
                    sourceChip("hema", "河马")
                    Spacer(minLength: 0)
                }

                if let source = state.searchSourceFilter, !state.searchResults.isEmpty {
                    Text(source == "xifan" ? "西饭 · 都市热播" : "河马 · 免费短剧")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.rmSecondary)
                }

                if !state.searchSuggestions.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(state.searchSuggestions, id: \.self) { word in
                            Button { state.runSearch(word) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 11)).foregroundStyle(Color.rmMuted)
                                    Text(word).font(.system(size: 12)).foregroundStyle(Color.rmText)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.rmBorder, lineWidth: 1))
                }

                if state.searchLoading && state.searchResults.isEmpty {
                    ProgressView("搜索中…").frame(maxWidth: .infinity).padding(.vertical, 40)
                } else if state.searchResults.isEmpty {
                    discoverySection
                } else {
                    if state.searchLoading {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("搜索中…").font(.system(size: 11)).foregroundStyle(Color.rmSecondary)
                        }
                    }
                    LazyVGrid(columns: RMVGRID.adaptive, alignment: .leading, spacing: 18) {
                        ForEach(Array(state.searchResults.enumerated()), id: \.element.id) { idx, s in
                            PosterCard(state: state, series: s)
                                .onAppear {
                                    if idx >= state.searchResults.count - 3
                                        && state.searchMore && !state.searchLoading && !state.searchLoadingMore {
                                        state.loadMoreSearch()
                                    }
                                }
                        }
                    }
                    if state.searchLoadingMore {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 6)
                    } else if state.searchMore {
                        Button("加载更多（已加载 \(state.searchResults.count) 部）") { state.loadMoreSearch() }
                            .buttonStyle(RMGhostButtonStyle())
                            .frame(maxWidth: .infinity).padding(.top, 6)
                            .onAppear {
                                if state.searchMore && !state.searchLoading && !state.searchLoadingMore {
                                    state.loadMoreSearch()
                                }
                            }
                    } else {
                        Text("已显示全部 \(state.searchResults.count) 部")
                            .font(.system(size: 11)).foregroundStyle(Color.rmMuted)
                            .frame(maxWidth: .infinity).padding(.top, 6)
                    }
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 34)
        }
        .background(Color.rmCanvas)
        .task { await state.loadHotKeywordsIfNeeded() }
    }

    @ViewBuilder
    private var discoverySection: some View {
        VStack(alignment: .leading, spacing: 16) {
            if state.searchSourceFilter != nil {
                Text("该来源暂无可展示内容")
                    .font(.system(size: 12)).foregroundStyle(Color.rmSecondary).padding(.vertical, 30)
            } else {
                if !state.recentSearches.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("最近搜索").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.rmText)
                            Spacer()
                            Button("清空") { state.clearRecentSearches() }
                                .buttonStyle(.plain)
                                .font(.system(size: 11)).foregroundStyle(Color.rmSecondary)
                        }
                        FlowLayout(spacing: 8) {
                            ForEach(state.recentSearches, id: \.self) { word in
                                keywordChip(word) { state.runSearch(word) }
                            }
                        }
                    }
                }
                if !state.hotKeywords.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("热门搜索").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.rmText)
                        FlowLayout(spacing: 8) {
                            ForEach(state.hotKeywords.prefix(20), id: \.self) { word in
                                keywordChip(word) { state.runSearch(word) }
                            }
                        }
                    }
                }
                if state.recentSearches.isEmpty && state.hotKeywords.isEmpty {
                    Text("输入关键词开始搜索，或直接从首页选剧。")
                        .font(.system(size: 12)).foregroundStyle(Color.rmSecondary).padding(.vertical, 30)
                }
            }
        }
        .padding(.top, 2)
    }

    private func sourceChip(_ id: String, _ label: String) -> some View {
        let selected: Bool = id == "all" ? state.searchSourceFilter == nil : state.searchSourceFilter == id
        return Button {
            if id == "all" {
                if state.searchSourceFilter != nil { state.clearSourceBrowse() }
            } else {
                state.openSourceBrowse(id)
            }
        } label: {
            Text(label)
                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? .white : Color.rmSecondary)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(selected ? Color.rmAccent : Color.rmSurface2, in: Capsule())
                .overlay(Capsule().stroke(selected ? Color.clear : Color.rmBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func keywordChip(_ word: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(word)
                .font(.system(size: 11))
                .foregroundStyle(Color.rmText)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Color.rmSurface2, in: Capsule())
                .overlay(Capsule().stroke(Color.rmBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 我的预约

public struct ReservationsPageView: View {
    @ObservedObject public var state: AppState
    @State private var tab = 0   // 0 待上线 / 1 已上线

    private var items: [ReservationItem] {
        tab == 0 ? state.upcomingReservations : state.onlineReservations
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                pageHeader("预约", subtitle: "新季上线提醒 · 待上线 / 已上线")
                if !state.isLoggedIn {
                    VStack(spacing: 10) {
                        Image(systemName: "calendar.badge.clock")
                            .font(.system(size: 38, weight: .light)).foregroundStyle(Color.rmMuted)
                        Text("登录后可查看预约上线提醒")
                            .font(.system(size: 14, weight: .medium)).foregroundStyle(Color.rmText)
                        Button("登录") { state.path = [.login] }
                            .buttonStyle(RMPrimaryButtonStyle())
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 60)
                } else {
                    RMSegmentedControl(labels: ["待上线 \(state.upcomingReservations.count)",
                                                "已上线 \(state.onlineReservations.count)"],
                                       index: $tab)
                        .frame(maxWidth: 280, alignment: .leading)

                    if items.isEmpty {
                        Text(tab == 0 ? "还没有预约的待上线剧集" : "暂无已上线预约")
                            .font(.system(size: 13)).foregroundStyle(Color.rmSecondary)
                            .padding(.vertical, 40).frame(maxWidth: .infinity)
                    } else {
                        LazyVGrid(columns: RMVGRID.adaptive, alignment: .leading, spacing: 18) {
                            ForEach(items) { item in
                                Button {
                                    Task { await state.openSeries(id: item.seriesId) }
                                } label: {
                                    VStack(alignment: .leading, spacing: 7) {
                                        ZStack(alignment: .bottomTrailing) {
                                            RMCover(urlString: item.cover, title: item.title ?? "未上线剧集")
                                                .aspectRatio(3 / 4, contentMode: .fit)
                                            if let pub = item.publishText, !pub.isEmpty {
                                                Text(pub)
                                                    .font(.system(size: 10, weight: .medium))
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                                    .background(Color.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 4))
                                                    .padding(7)
                                            }
                                        }
                                        Text(item.title ?? "未命名")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(Color.rmText).lineLimit(1)
                                        if let cnt = item.episodeCount, cnt > 0 {
                                            Text("全 \(cnt) 集").font(.system(size: 10))
                                                .foregroundStyle(Color.rmSecondary)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 34)
        }
        .background(Color.rmCanvas)
        .task { state.loadReservations() }
    }
}

// MARK: - 收藏 / 历史

public enum LibraryKind {
    case favorites, history
}

public struct LibraryPageView: View {
    @ObservedObject public var state: AppState
    public let kind: LibraryKind

    private var items: [LibraryEntry] {
        kind == .favorites ? state.favorites : state.historyItems
    }

    private var title: String { kind == .favorites ? "收藏" : "历史" }
    private var subtitle: String {
        kind == .favorites ? "我的收藏 · 追剧列表" : "观看历史 · 继续上次进度"
    }
    private var emptyText: String {
        kind == .favorites ? "还没有收藏，在详情页点「收藏」即可加入" : "还没有观看记录"
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                pageHeader(title, subtitle: subtitle)
                if items.isEmpty {
                    Text(emptyText).font(.system(size: 13)).foregroundStyle(Color.rmSecondary)
                        .padding(.vertical, 50).frame(maxWidth: .infinity)
                } else {
                    LazyVGrid(columns: RMVGRID.adaptive, alignment: .leading, spacing: 18) {
                        ForEach(items) { e in
                            VStack(alignment: .leading, spacing: 7) {
                                ZStack(alignment: .topTrailing) {
                                    Button {
                                        Task {
                                            await state.openSeries(id: e.seriesId,
                                                                   resumeAtMs: Int64(e.positionMs))
                                        }
                                    } label: {
                                        ZStack(alignment: .bottomTrailing) {
                                            RMCover(urlString: e.cover.isEmpty ? nil : e.cover,
                                                    title: e.title.isEmpty ? "未命名" : e.title)
                                                .aspectRatio(3 / 4, contentMode: .fit)
                                            if e.episodeIndex > 0 {
                                                Text("看到第 \(e.episodeIndex) 集")
                                                    .font(.system(size: 10, weight: .medium))
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                                    .background(Color.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 4))
                                                    .padding(7)
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)

                                    if kind == .history {
                                        Button {
                                            state.deleteHistory(e.seriesId)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 16))
                                                .foregroundStyle(Color.white, Color.black.opacity(0.55))
                                        }
                                        .buttonStyle(.plain)
                                        .padding(6)
                                        .help("移除观看记录")
                                    }
                                }
                                Text(e.title.isEmpty ? "未命名" : e.title)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color.rmText).lineLimit(1)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 34)
        }
        .background(Color.rmCanvas)
    }
}

// MARK: - 离线下载（Phase 3）

public struct DownloadsPageView: View {
    @ObservedObject public var state: AppState
    @State private var confirmDeleteCompleted = false

    private var activeCount: Int {
        state.downloadTasks.filter { ["queued", "downloading", "paused", "failed"].contains($0.status ?? "") }.count
    }
    private var completedCount: Int {
        state.downloadTasks.filter { $0.status == "completed" }.count
    }

    private var mergeableSeries: [(id: String, title: String, count: Int)] {
        var map: [String: (String, Int)] = [:]
        for t in state.downloadTasks where t.status == "completed" {
            let id = t.seriesId ?? ""
            guard !id.isEmpty else { continue }
            let old = map[id] ?? (t.seriesTitle ?? id, 0)
            map[id] = (old.0, old.1 + 1)
        }
        return map.filter { $0.value.1 >= 2 }
            .map { (id: $0.key, title: $0.value.0, count: $0.value.1) }
            .sorted { $0.title < $1.title }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                pageHeader("下载", subtitle: "离线缓存 · 断点续传 · 多线程下载")
                if state.downloadTasks.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 40, weight: .light)).foregroundStyle(Color.rmMuted)
                        Text("还没有下载任务")
                            .font(.system(size: 14, weight: .medium)).foregroundStyle(Color.rmText)
                        Text("在详情页点「下载剧集」即可加入缓存队列")
                            .font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 60)
                } else {
                    HStack(spacing: 10) {
                        Text("进行中 \(activeCount) · 已完成 \(completedCount)")
                            .font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
                        Spacer()
                        if activeCount > 0 {
                            Button("全部暂停") { state.downloadAction(id: "", action: "pause_all") }
                                .buttonStyle(RMGhostButtonStyle())
                            Button("全部继续") { state.downloadAction(id: "", action: "resume_all") }
                                .buttonStyle(RMGhostButtonStyle())
                        }
                        if completedCount > 0 {
                            Button("清理已完成") { state.downloadAction(id: "", action: "clear_completed") }
                                .buttonStyle(RMGhostButtonStyle())
                            Button("删除已完成文件") { confirmDeleteCompleted = true }
                                .buttonStyle(RMGhostButtonStyle())
                        }
                    }
                    if !mergeableSeries.isEmpty {
                        HStack(spacing: 8) {
                            Text("整剧合并").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.rmSecondary)
                            ForEach(mergeableSeries, id: \.id) { item in
                                Button("合并 \(item.title)（\(item.count) 集）") {
                                    state.mergeDownloadSeries(seriesId: item.id, seriesTitle: item.title)
                                }
                                .buttonStyle(RMGhostButtonStyle())
                            }
                            Spacer()
                        }
                    }
                    if let progress = state.mergeProgressText {
                        Text(progress)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.rmSecondary)
                    }
                    VStack(spacing: 0) {
                        ForEach(state.downloadTasks) { task in
                            downloadRow(task)
                            if task.id != state.downloadTasks.last?.id {
                                Rectangle().fill(Color.rmBorder.opacity(0.6)).frame(height: 1)
                            }
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 4)
                    .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.rmBorder, lineWidth: 1))
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 34)
        }
        .background(Color.rmCanvas)
        .confirmationDialog("删除已完成的下载文件？", isPresented: $confirmDeleteCompleted,
                            titleVisibility: .visible) {
            Button("删除已完成文件和任务", role: .destructive) { state.deleteCompletedDownloads() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会从磁盘删除已完成分集文件，无法恢复。")
        }
        .task {
            state.refreshDownloads()
            while !Task.isCancelled {
                let delay: UInt64 = state.downloadTasks.isEmpty ? 3_000_000_000 : 1_000_000_000
                try? await Task.sleep(nanoseconds: delay)
                state.refreshDownloads()
            }
        }
    }

    private func downloadRow(_ task: DownloadTaskItem) -> some View {
        HStack(spacing: 12) {
            RMCover(urlString: task.cover, title: task.seriesTitle ?? "下载", cornerRadius: 6)
                .frame(width: 42, height: 56)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text("\(task.seriesTitle ?? "未命名") · 第 \(task.episodeIndex ?? 0) 集")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.rmText)
                        .lineLimit(1)
                    if let d = task.definition, !d.isEmpty {
                        Text(d.uppercased()).font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Color.rmSecondary)
                    }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.rmSurface2)
                        Capsule().fill(task.status == "failed" ? Color.red.opacity(0.7) : Color.rmAccent)
                            .frame(width: max(0, geo.size.width * task.progress))
                    }
                }
                .frame(height: 4)
                HStack(spacing: 8) {
                    Text(task.statusLabel)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(task.status == "failed" ? Color.red : Color.rmSecondary)
                    Text("\(fmt(task.downloadedBytes ?? 0)) / \(fmt(task.totalBytes ?? 0))")
                        .font(.system(size: 10).monospacedDigit()).foregroundStyle(Color.rmMuted)
                    if (task.status == "downloading" || task.status == "queued"), (task.speedBytesPerSec ?? 0) > 0 {
                        Text("\(fmt(task.speedBytesPerSec ?? 0))/s")
                            .font(.system(size: 10).monospacedDigit()).foregroundStyle(Color.rmSecondary)
                    }
                    if let err = task.error, !err.isEmpty {
                        Text(err).font(.system(size: 10)).foregroundStyle(Color.red).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                switch task.status ?? "" {
                case "queued", "downloading":
                    Button("暂停") { state.downloadAction(id: task.id, action: "pause") }
                        .buttonStyle(RMGhostButtonStyle())
                case "paused", "failed":
                    Button("继续") { state.downloadAction(id: task.id, action: "resume") }
                        .buttonStyle(RMGhostButtonStyle())
                case "completed":
                    Button("打开") { state.openDownloadFolder(id: task.id) }
                        .buttonStyle(RMGhostButtonStyle())
                default:
                    EmptyView()
                }
                Button("删除") { state.deleteDownload(id: task.id) }
                    .buttonStyle(RMGhostButtonStyle())
            }
        }
        .padding(.vertical, 8)
    }

    private func fmt(_ bytes: Int64) -> String {
        if bytes >= 1_073_741_824 { return String(format: "%.1f GB", Double(bytes) / 1_073_741_824) }
        if bytes >= 1_048_576 { return String(format: "%.1f MB", Double(bytes) / 1_048_576) }
        if bytes >= 1024 { return String(format: "%.0f KB", Double(bytes) / 1024) }
        return "\(bytes) B"
    }
}

// MARK: - 占位页（预约 / 下载）

public struct PlaceholderPageView: View {
    @ObservedObject public var state: AppState
    public let title: String
    public let subtitle: String
    public let detail: String
    public let symbol: String

    public var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(Color.rmMuted)
            Text(subtitle).font(.system(size: 18, weight: .semibold)).foregroundStyle(Color.rmText)
            Text(detail).font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
                .multilineTextAlignment(.center).frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
        .background(Color.rmCanvas)
    }
}

// MARK: - 详情与选集

public struct SeriesDetailView: View {
    @ObservedObject public var state: AppState
    public let seriesID: String
    @State private var commentDraft = ""
    @State private var showEmojiPicker = false
    @State private var showDownloadOptions = false
    @State private var showEpisodePicker = false

    private var loading: Bool { state.detail?.id != seriesID }

    private var episodeColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 7), count: 14)
    }

    private var resume: (episodeIndex: Int, positionMs: Int)? {
        state.store.resumePosition(seriesID)
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Button { state.goBack() } label: {                    Label("返回", systemImage: "chevron.left")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.rmText)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.rmBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)

                if let d = state.detail, d.id == seriesID {
                    detailContent(d)
                } else if loading {
                    ProgressView("正在加载详情…").frame(maxWidth: .infinity).padding(.vertical, 80)
                } else {
                    Text("没有找到详情").foregroundStyle(Color.rmSecondary).padding(.vertical, 40)
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 34)
        }
        .background(Color.rmCanvas)
        .task(id: seriesID) {
            if state.detail?.id != seriesID {
                await state.openSeries(id: seriesID)
            }
            if state.isLoggedIn { state.loadReservations() }
        }
        .sheet(isPresented: $showEpisodePicker) {
            if let d = state.detail, d.id == seriesID {
                EpisodeDownloadPickerView(detail: d) { eps in
                    state.addDownload(detail: d, episodes: eps)
                }
            }
        }
    }

    @ViewBuilder
    private func detailContent(_ d: Detail) -> some View {
        HStack(alignment: .top, spacing: 24) {
            RMCover(urlString: d.cover, title: d.title, cornerRadius: 12)
                .frame(width: 196, height: 268)
                .shadow(color: .black.opacity(0.17), radius: 13, y: 8)

            VStack(alignment: .leading, spacing: 10) {
                Text(d.title)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(Color.rmText)

                HStack(spacing: 8) {
                    Text("新剧")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.rmAccent)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color.rmAccentSoft, in: RoundedRectangle(cornerRadius: 4))
                    Text("全 \(d.episodeCount) 集")
                    if let plays = d.plays, plays > 0 { Text("· \(formatPlays(plays))") }
                    if let r = d.rating, !r.isEmpty { Text("· 评分 \(r)") }
                    if let tag = d.tag, !tag.isEmpty { Text("· \(tag)") }
                    if let reserved = state.upcomingReservations.first(where: { $0.seriesId == d.id }),
                       let pub = reserved.publishText, !pub.isEmpty {
                        Text("· \(pub)")
                    }
                }
                .font(.system(size: 12))
                .foregroundStyle(Color.rmSecondary)

                Text(d.intro ?? "")
                    .font(.system(size: 12))
                    .lineSpacing(4)
                    .foregroundStyle(Color.rmSecondary)
                    .lineLimit(4)
                    .frame(maxWidth: 700, alignment: .leading)

                if let actors = d.actors, !actors.isEmpty {
                    Text("主演：\(actors.prefix(4).joined(separator: " / "))")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.rmSecondary)
                } else if let cast = d.cast, !cast.isEmpty {
                    Text("主演：\(cast.prefix(4).compactMap { $0.name }.joined(separator: " / "))")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.rmSecondary)
                }

                if state.isPlayerDetached, state.playbackDetail?.id == d.id {
                    HStack(spacing: 10) {
                        Image(systemName: "play.rectangle.fill")
                        Text("独立播放器中正在播放 · 第 \(state.nowPlayingEpisodeNo) 集")
                            .font(.system(size: 12, weight: .semibold))
                        Button("显示播放器") { state.focusPlayerWindow() }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Color.rmSurface, in: Capsule())
                            .overlay(Capsule().stroke(Color.rmAccent.opacity(0.35), lineWidth: 1))
                    }
                    .foregroundStyle(Color.rmAccentStrong)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Color.rmAccentSoft, in: RoundedRectangle(cornerRadius: 8))
                }

                HStack(spacing: 9) {
                    if let firstPlayable = d.episodes.firstIndex(where: { $0.locked != true }) {
                        Button {
                            state.playEpisode(firstPlayable, startAtMs: 0)
                        } label: {
                            Label("播放第 \(d.episodes[firstPlayable].index) 集", systemImage: "play.fill")
                        }
                        .buttonStyle(RMPrimaryButtonStyle())

                        if let resume, resume.episodeIndex > 0,
                           let resumeIndex = d.episodes.firstIndex(where: {
                               $0.index == resume.episodeIndex && $0.locked != true
                           }) {
                            Button {
                                state.playEpisode(resumeIndex, startAtMs: Int64(resume.positionMs))
                            } label: {
                                Label("续播第 \(resume.episodeIndex) 集", systemImage: "clock.arrow.circlepath")
                            }
                            .buttonStyle(RMGhostButtonStyle())
                        }
                    } else if OtherSources.isOther(d.id) || !d.episodes.isEmpty {
                        Text("暂无可免费播放的分集")
                            .font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
                    } else if state.isReserved(d.id) {
                        Button {
                            state.setReservation(seriesId: d.id, add: false)
                        } label: {
                            Label("已预约", systemImage: "checkmark.circle.fill")
                        }
                        .buttonStyle(RMGhostButtonStyle())
                    } else {
                        Button {
                            state.setReservation(seriesId: d.id, add: true)
                        } label: {
                            Label("预约上线", systemImage: "calendar.badge.plus")
                        }
                        .buttonStyle(RMPrimaryButtonStyle())
                    }

                    Button {
                        state.toggleFavorite(d.id)
                    } label: {
                        Label(state.store.isFavorite(d.id) ? "已收藏" : "收藏",
                              systemImage: state.store.isFavorite(d.id) ? "heart.fill" : "heart")
                    }
                    .buttonStyle(RMGhostButtonStyle())

                    if !OtherSources.isOther(d.id) && !d.episodes.isEmpty {
                        Button {
                            showDownloadOptions = true
                        } label: {
                            Label("下载剧集", systemImage: "arrow.down.circle")
                        }
                        .buttonStyle(RMGhostButtonStyle())
                        .confirmationDialog("下载剧集", isPresented: $showDownloadOptions, titleVisibility: .visible) {
                            Button("下载整部剧（\(d.episodes.count) 集）") {
                                state.addDownload(detail: d, episodes: d.episodes)
                            }
                            if d.episodes.count > 10 {
                                Button("下载前 10 集") {
                                    state.addDownload(detail: d, episodes: Array(d.episodes.prefix(10)))
                                }
                            }
                            Button("选择集数…") {
                                showEpisodePicker = true
                            }
                            Button("取消", role: .cancel) {}
                        }
                    }
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        if !state.seasons.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("选集")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.rmText)
                HStack(spacing: 7) {
                    ForEach(state.seasons) { s in
                        let isOn = s.id == d.id || (s.current == true && d.id == state.detail?.id && state.seasons.count == 1)
                        Button {
                            Task { await state.openSeries(id: s.id) }
                        } label: {
                            Text("第 \(s.number ?? 1) 季\(s.title.map { " · \($0)" } ?? "")")
                                .font(.system(size: 11, weight: isOn ? .semibold : .regular))
                                .foregroundStyle(isOn ? Color.rmAccentStrong : Color.rmSecondary)
                                .padding(.horizontal, 11).padding(.vertical, 5)
                                .background(isOn ? Color.rmAccentSoft : Color.rmSurface, in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6)
                                    .stroke(isOn ? Color.rmAccent : Color.rmBorder, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }

        if !d.episodes.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("选集 \(d.episodeCount) 集")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.rmText)
                LazyVGrid(columns: episodeColumns, spacing: 7) {
                    ForEach(d.episodes) { ep in
                        let locked = ep.locked == true
                        let position = d.episodes.firstIndex(where: { $0.vid == ep.vid }) ?? (ep.index - 1)
                        let current = !locked && state.detail?.id == d.id && state.engine.meta.episodeIndex == position
                        let watched = (state.store.watched(d.id)?.episodeIndex ?? 0) >= ep.index
                        Button {
                            if locked {
                                state.showNotice("第 \(ep.index) 集当前锁定，请前往官方平台观看")
                            } else {
                                state.playEpisode(position)
                            }
                        } label: {
                            HStack(spacing: 2) {
                                if locked {
                                    Image(systemName: "lock.fill")
                                        .font(.system(size: 8, weight: .semibold))
                                }
                                Text("\(ep.index)")
                            }
                            .font(.system(size: 11, weight: current ? .semibold : .regular))
                            .foregroundStyle(current ? .white : ((watched || locked) ? Color.rmMuted : Color.rmText))
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .background(current ? Color.rmAccent : (watched ? Color.rmSurface2 : Color.rmSurface),
                                        in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6)
                                .stroke(current ? Color.clear : Color.rmBorder, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            Text("热门评论 \(state.comments.count) 条")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.rmText)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(state.comments.prefix(3))) { c in
                    HStack(alignment: .top, spacing: 10) {
                        Text(String((c.user ?? "观").prefix(1)))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.rmMuted)
                            .frame(width: 24, height: 24)
                            .background(Color.rmSurface2, in: Circle())
                            .overlay(Circle().stroke(Color.rmBorder, lineWidth: 1))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.user ?? "观众").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.rmText)
                            Text(CommentEmoji.render(c.text ?? "")).font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 8)
                    if c.id != state.comments.prefix(3).last?.id {
                        Rectangle().fill(Color.rmBorder).frame(height: 1)
                    }
                }
                let commentsDisabled = !state.isLoggedIn || OtherSources.isOther(d.id)
                HStack(spacing: 8) {
                    Button {
                        showEmojiPicker.toggle()
                    } label: {
                        Text("😀").font(.system(size: 17))
                            .frame(width: 30, height: 30)
                            .background(Color.rmSurface2, in: RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.rmBorder, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(commentsDisabled)
                    .help("插入表情")
                    .popover(isPresented: $showEmojiPicker) {
                        EmojiPickerView { token in
                            commentDraft += token
                            showEmojiPicker = false
                        }
                    }

                    TextField(OtherSources.isOther(d.id) ? "当前片源暂不支持评论"
                              : (state.isLoggedIn ? "写评论…" : "登录后可发表评论"),
                              text: $commentDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.rmText)
                        .padding(.horizontal, 10).frame(height: 32)
                        .background(Color.rmSurface2, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.rmBorder, lineWidth: 1))
                        .disabled(commentsDisabled)
                    Button("发送") {
                        let text = commentDraft
                        commentDraft = ""
                        showEmojiPicker = false
                        state.sendComment(text)
                    }
                    .buttonStyle(RMPrimaryButtonStyle())
                    .disabled(commentsDisabled)
                }
                .padding(.top, 10)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .frame(maxWidth: 760, alignment: .leading)
            .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.rmBorder, lineWidth: 1))
        }
    }

    private func formatPlays(_ p: Int64) -> String {
        if p >= 100_000_000 { return String(format: "%.1f亿次播放", Double(p) / 100_000_000) }
        if p >= 10_000 { return String(format: "%.1f万次播放", Double(p) / 10_000) }
        return "\(p)次播放"
    }
}

// MARK: - 播放容器（玻璃菜单 + 关怀提示）

public struct DetachedPlayerPlaceholder: View {
    @ObservedObject public var state: AppState

    public init(state: AppState) { self.state = state }

    public var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "rectangle.on.rectangle.angled")
                .font(.system(size: 42, weight: .regular))
                .foregroundStyle(Color.rmAccent)
            Text("正在独立播放器中播放")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.rmText)
            if let d = state.detail {
                Text("\(d.title) · 第 \(state.currentEpisodeLabel) 集")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.rmSecondary)
            }
            HStack(spacing: 10) {
                Button("收回播放器") { state.attachPlayer() }
                    .buttonStyle(RMPrimaryButtonStyle())
                Button("返回详情") { state.goBack() }
                    .buttonStyle(RMGhostButtonStyle())
            }
            .padding(.top, 4)
            Text("关闭主窗口不会中断独立播放器；⌘Q 退出应用会结束播放。")
                .font(.system(size: 10))
                .foregroundStyle(Color.rmMuted)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.rmCanvas)
    }
}

public struct PlayerContainerView: View {
    @ObservedObject public var state: AppState
    public var inIndependentWindow: Bool = false
    @Environment(\.openWindow) private var openWindow
    @State private var glassShowing = false
    @State private var showDiagnostics = false

    public init(state: AppState, inIndependentWindow: Bool = false) {
        self.state = state
        self.inIndependentWindow = inIndependentWindow
    }

    private func detachPlayer() {
        guard !inIndependentWindow, !state.isPlayerDetached else { return }
        let seriesId = state.playbackDetail?.id ?? state.detail?.id ?? state.engine.meta.seriesId
        state.syncMenuConfig()
        state.autoDetachedCompact = false
        state.isPlayerDetached = true
        state.path = seriesId.isEmpty ? [] : [.detail(seriesId)]
        openWindow(id: "player")
    }

    private var playerTitle: String {
        let name = state.playbackDetail?.title ?? state.detail?.title ?? ""
        let epText = L10n.format("第 %@ 集", state.currentEpisodeLabel)
        if state.prefs.mergeEpisodes, let plan = state.mergedPlan, plan.totalDuration > 0 {
            return "\(name) · " + L10n.format("合集 %d 集", plan.episodeNumbers.count) + " · " + epText
        }
        return "\(name) · " + epText
    }

    private var mergedUIEnabled: Bool {
        guard state.prefs.mergeEpisodes, let plan = state.mergedPlan, plan.totalDuration > 0 else { return false }
        let id = state.playbackDetail?.id ?? state.detail?.id ?? ""
        return plan.seriesId == id
    }

    public var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            PlayerView(
                engine: state.engine,
                title: playerTitle,
                coverURL: state.playbackDetail?.cover ?? state.detail?.cover,
                danmakuItems: state.danmaku,
                gears: state.gears,
                ambientLevel: state.prefs.ambientLevel,
                danmakuSettings: state.danmakuSettings,
                onSelectGear: { state.selectGear($0) },
                onSelectSpeed: { state.setSpeed($0) },
                onPrev: state.engine.meta.episodeIndex > 0
                    ? { state.playEpisode(state.engine.meta.episodeIndex - 1, usePlaybackContext: true) } : nil,
                onNext: state.engine.meta.episodeIndex + 1 < ((state.playbackDetail ?? state.detail)?.episodes.count ?? 0)
                    ? { state.playEpisode(state.engine.meta.episodeIndex + 1, usePlaybackContext: true) } : nil,
                onBack: { state.goBack() },
                onRevealMenu: {
                    if glassShowing {
                        glassShowing = false
                    } else {
                        glassShowing = true
                        state.syncMenuConfig()
                    }
                },
                onShowDiagnostics: { showDiagnostics = true },
                onRetry: { state.retryCurrentPlayback() },
                onDetach: inIndependentWindow ? nil : { detachPlayer() },
                onAttach: inIndependentWindow ? { state.attachPlayer() } : nil,
                isAlwaysOnTop: state.playerWindowAlwaysOnTop,
                onToggleAlwaysOnTop: inIndependentWindow
                    ? { state.playerWindowAlwaysOnTop.toggle() } : nil,
                videoFitMode: state.prefs.videoFitMode,
                videoRotation: state.prefs.videoRotation,
                onSelectFit: { v in
                    state.updatePrefs { $0.videoFitMode = v }
                    state.syncMenuConfig()
                },
                onRotate: { v in
                    state.updatePrefs { $0.videoRotation = v }
                    state.syncMenuConfig()
                },
                onScreenshot: { state.captureScreenshot() },
                mergedEnabled: mergedUIEnabled,
                mergedTotalDuration: state.mergedTotalDuration,
                mergedCurrentTime: state.mergedCurrentTime,
                mergedEpisodeCount: state.mergedEpisodeCount,
                onSeekMerged: { state.seekMerged(to: $0) },
                compactControls: state.autoDetachedCompact
            )
            .onReceive(NotificationCenter.default.publisher(for: .guoduoRequestDetachPlayer)) { _ in
                if !inIndependentWindow { detachPlayer() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .guoduoToggleAutoplay)) { _ in
                let next = !state.prefs.autoplayNext
                state.updatePrefs { $0.autoplayNext = next }
                state.syncMenuConfig()
                state.showNotice(next ? "已开启自动连播" : "已关闭自动连播", seconds: 1.5)
            }

            GlassMenu(isShowing: $glassShowing, config: $state.menuConfig)
                .onSelectEpisode { state.playEpisode($0, usePlaybackContext: true) }
                .onSelectSpeed { state.setSpeed($0) }
                .onSpeedLock { on in state.updatePrefs { $0.speedLocked = on } }
                .onSelectGear { state.selectGear($0) }
                .onDanmakuSettings { state.updateDanmakuSettings($0) }
                .onToggleFavorite {
                    if let id = state.playbackDetail?.id ?? state.detail?.id { state.toggleFavorite(id) }
                    state.syncMenuConfig()
                }
                .onToggleAutoplay { on in state.updatePrefs { $0.autoplayNext = on } }
                .onAmbientLevel { v in state.updatePrefs { $0.ambientLevel = v } }
                .onClockMode { v in state.updatePrefs { $0.clockMode = v } }
                .onSendComment { state.sendComment($0) }
                .onShowRemoteQR {
                    RemoteQRWindowController.shared.show(state: state)
                }
                .onShowDetail {
                    state.engine.pause()
                    state.isPlayerDetached = false
                    let id = state.playbackDetail?.id ?? state.detail?.id ?? ""
                    state.path = [.detail(id)]
                }
                .onSkipSettings { intro, outro in state.updateSkipSettings(intro: intro, outro: outro) }
                .onVideoFitMode { v in
                    state.updatePrefs { $0.videoFitMode = v }
                    state.syncMenuConfig()
                }
                .onVideoRotation { v in
                    state.updatePrefs { $0.videoRotation = v }
                    state.syncMenuConfig()
                }
                .onToggleMergeEpisodes { on in state.setMergeEpisodes(on) }
                .padding(.top, 46)
                .onChange(of: glassShowing) { showing in state.glassMenuOpen = showing }
                .onDisappear { state.glassMenuOpen = false }

            VStack(spacing: 8) {
                if let msg = state.careMessage {
                    Text(msg).font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.top, 56)
                } else if state.prefs.clockMode == 1 {
                    Text(WatchCare.clockText()).font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(.black.opacity(0.35), in: Capsule())
                        .padding(.top, 56)
                } else if let clock = state.clockOverlay {
                    Text(clock).font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(.black.opacity(0.35), in: Capsule())
                        .padding(.top, 56)
                }
                if let left = state.restSecondsLeft, left <= state.prefs.restWarnSeconds {
                    Text("\(left) 秒后进入休息时段").font(.caption)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 4)
                        .background(Color.orange.opacity(0.8), in: Capsule())
                }
                Spacer()
            }
            .allowsHitTesting(false)
        }
        .onAppear { state.syncMenuConfig() }
        .sheet(isPresented: $showDiagnostics) {
            PlaybackDiagnosticsView(state: state)
        }
    }
}

private extension AppState {
    var currentEpisodeLabel: String {
        guard let d = playbackDetail ?? detail, engine.meta.episodeIndex < d.episodes.count else { return "1" }
        return "\(d.episodes[engine.meta.episodeIndex].index)"
    }
}

// MARK: - 手机遥控二维码

public struct RemoteQRView: View {
    @ObservedObject public var state: AppState
    public var onBack: (() -> Void)?
    @State private var copied = false

    public init(state: AppState, onBack: (() -> Void)? = nil) {
        self.state = state
        self.onBack = onBack
    }

    public var body: some View {
        VStack(spacing: 20) {
            HStack {
                Button {
                    if let onBack { onBack() } else { state.goBack() }
                } label: {
                    Label("返回", systemImage: "chevron.left")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.rmText)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.rmBorder, lineWidth: 1))
                }.buttonStyle(.plain)
                Spacer()
            }
            Text("手机遥控").font(.system(size: 22, weight: .bold)).foregroundStyle(Color.rmText)
            if let url = state.remoteURL {
                let qrText = Self.qrAddress(base: url.absoluteString)
                if let qr = Self.qrImage(for: qrText) {
                    Image(nsImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 240, height: 240)
                        .padding(16)
                        .background(.white, in: RoundedRectangle(cornerRadius: 16))
                }
                Text("手机与 Mac 在同一 Wi‑Fi 下，扫码即可遥控播放、选剧与打字。")
                    .font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
                HStack {
                    Text(url.absoluteString).font(.system(size: 11)).textSelection(.enabled)
                        .foregroundStyle(Color.rmText)
                    Button(copied ? "已复制" : "复制") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(qrText, forType: .string)
                        copied = true
                    }.buttonStyle(RMGhostButtonStyle())
                }
            } else {
                Text("局域网地址不可用，请检查网络连接。").foregroundStyle(Color.rmSecondary)
            }
            Spacer()
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// 拼接遥控页地址的 hash，不能用 appendingPathComponent（会把 # 编码成 %23 导致手机 404）。
    static func qrAddress(base: String) -> String {
        if base.contains("#") { return base }
        return base + "#remote"
    }

    static func qrImage(for text: String) -> NSImage? {
        guard let data = text.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let ci = filter.outputImage else { return nil }
        let scaled = ci.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let rep = NSCIImageRep(ciImage: scaled)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

// MARK: - 手机遥控二维码（弹出小窗）

public struct RemoteQRPopupView: View {
    @ObservedObject public var state: AppState
    @State private var copied = false

    public init(state: AppState) { self.state = state }

    public var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.72)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: "qrcode").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("手机遥控").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.rmText)
                    Text("手机与 Mac 同一 Wi-Fi，扫码即可遥控").font(.system(size: 11)).foregroundStyle(Color.rmSecondary)
                }
                Spacer()
                Button {
                    NSApp.keyWindow?.performClose(nil)
                } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.rmSecondary)
                        .frame(width: 26, height: 26)
                        .background(Color.rmSurface, in: Circle())
                        .overlay(Circle().stroke(Color.rmBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("关闭")
            }
            if let url = state.remoteURL {
                let qrText = RemoteQRView.qrAddress(base: url.absoluteString)
                if let qr = RemoteQRView.qrImage(for: qrText) {
                    Image(nsImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 226, height: 226)
                        .padding(12)
                        .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.rmBorder, lineWidth: 1))
                }
                Text("手机与 Mac 在同一 Wi‑Fi 下，扫码即可遥控播放、选剧与打字。")
                    .font(.system(size: 11.5)).foregroundStyle(Color.rmSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Text(url.absoluteString)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.rmText)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 10).frame(height: 30)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.rmBorder, lineWidth: 1))
                    Button(copied ? "已复制 ✓" : "复制") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(qrText, forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    }
                    .buttonStyle(RMGhostButtonStyle())
                    Button {
                        if let u = URL(string: qrText) { NSWorkspace.shared.open(u) }
                    } label: {
                        Label("打开", systemImage: "arrow.up.right.square")
                    }
                    .buttonStyle(RMGhostButtonStyle())
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "wifi.exclamationmark").font(.system(size: 26)).foregroundStyle(Color.rmSecondary)
                    Text("局域网地址不可用，请检查网络连接。").font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 24)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(width: 360, height: 470)
        .background(Color.rmCanvas)
    }
}

@MainActor
public final class RemoteQRWindowController: NSObject, NSWindowDelegate {
    public static let shared = RemoteQRWindowController()
    private var panel: NSPanel?

    public func show(state: AppState) {
        if let panel {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 470),
                        styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        p.title = "手机遥控"
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isMovableByWindowBackground = true
        p.isReleasedWhenClosed = false
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.level = .floating
        p.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        p.contentViewController = NSHostingController(rootView: RemoteQRPopupView(state: state))
        p.setContentSize(NSSize(width: 360, height: 470))
        p.center()
        panel = p
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    public func close() {
        panel?.orderOut(nil)
    }
}

/// 详情页「选择集数下载」弹窗。
private struct EpisodeDownloadPickerView: View {
    let detail: Detail
    let onAdd: ([DetailEpisode]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<Int>

    init(detail: Detail, onAdd: @escaping ([DetailEpisode]) -> Void) {
        self.detail = detail
        self.onAdd = onAdd
        _selected = State(initialValue: Set(detail.episodes.prefix(10).map { $0.index }))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("选择下载集数").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.rmText)
                Spacer()
                Button("全选") { selected = Set(detail.episodes.map { $0.index }) }
                    .buttonStyle(RMGhostButtonStyle())
                Button("前 10 集") { selected = Set(detail.episodes.prefix(10).map { $0.index }) }
                    .buttonStyle(RMGhostButtonStyle())
                Button("清空") { selected.removeAll() }
                    .buttonStyle(RMGhostButtonStyle())
            }
            Text("共 \(detail.episodes.count) 集 · 已选 \(selected.count) 集")
                .font(.system(size: 11)).foregroundStyle(Color.rmSecondary)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(detail.episodes) { ep in
                        Button {
                            if selected.contains(ep.index) { selected.remove(ep.index) }
                            else { selected.insert(ep.index) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selected.contains(ep.index) ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(selected.contains(ep.index) ? Color.rmAccent : Color.rmSecondary)
                                Text("第 \(ep.index) 集")
                                    .font(.system(size: 13)).foregroundStyle(Color.rmText)
                                if let d = ep.duration, d > 0 {
                                    Text("\(d / 60) 分钟")
                                        .font(.system(size: 11)).foregroundStyle(Color.rmMuted)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 7).padding(.horizontal, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider().opacity(0.4)
                    }
                }
            }
            .frame(maxHeight: 360)
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(RMGhostButtonStyle())
                Button("加入下载（\(selected.count) 集）") {
                    let eps = detail.episodes.filter { selected.contains($0.index) }
                    guard !eps.isEmpty else { return }
                    onAdd(eps)
                    dismiss()
                }
                .buttonStyle(RMPrimaryButtonStyle())
                .disabled(selected.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460, height: 520)
        .background(Color.rmCanvas)
    }
}
