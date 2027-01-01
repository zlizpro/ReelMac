import AppKit
import Combine
import GuoDuoKit
import SwiftUI

// MARK: - 首页

public struct HomeShelfView: View {
    @ObservedObject public var state: AppState
    @State private var heroIndex = 0
    @State private var boardsLoading = true
    @State private var heroHovering = false
    @State private var heroMaxPixel = 1400
    @State private var recommendOffset = 0
    @State private var recommendGridWidth: CGFloat = 0

    private var recommendItems: [Series] {
        if !state.homeDeck.shown.isEmpty { return state.homeDeck.shown }
        let items = state.home?.forYou.items ?? []
        return items.isEmpty ? state.rankItems : items
    }

    private var recommendColumnCount: Int {
        let w = recommendGridWidth > 0 ? recommendGridWidth : 1200
        return max(2, min(8, Int((w + 16) / (148 + 16))))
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
            // 停留在首页时每分钟检查一次 TTL（5 分钟）；应用在后台或失焦时不刷新
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                if Task.isCancelled { return }
                guard NSApp.isActive else { continue }
                await state.refreshHomeBoardsIfNeeded()
            }
        }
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
        let pageCount = recommendColumnCount * 2
        let pageItems: [Series] = {
            let all = recommendItems
            if all.count <= pageCount { return all }
            let start = recommendOffset % all.count
            let slice = Array(all.dropFirst(start))
            let first = Array(slice.prefix(pageCount))
            if first.count < pageCount { return first + Array(all.prefix(pageCount - first.count)) }
            return first
        }()
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("为你推荐").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.rmText)
                Spacer()
                if recommendItems.count > pageCount {
                    Button("换一批") {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            recommendOffset = (recommendOffset + pageCount) % recommendItems.count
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
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: recommendColumnCount),
                          alignment: .leading, spacing: 18) {
                    ForEach(pageItems) { s in
                        PosterCard(state: state, series: s)
                    }
                }
                .background(GeometryReader { geo in
                    Color.clear
                        .onAppear { recommendGridWidth = geo.size.width }
                        .onChange(of: geo.size.width) { w in
                            if abs(w - recommendGridWidth) > 1 { recommendGridWidth = w }
                        }
                })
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
