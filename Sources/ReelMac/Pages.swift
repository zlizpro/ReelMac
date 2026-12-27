import AppKit
import GuoDuoKit
import SwiftUI

// MARK: - 通用卡片

private struct PosterCard: View {
    let series: Series
    let isFocused: Bool
    let rank: Int?
    var preview: ShelfPreviewPlayer? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.secondary.opacity(0.14))
                    .aspectRatio(3 / 4, contentMode: .fit)
                if let cover = series.cover, let url = URL(string: cover) {
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFill()
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                if let preview, preview.activeSeriesId == series.id, let p = preview.player {
                    ShelfPreviewLayerView(player: p)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .transition(.opacity)
                }
                if let rank {
                    Text("\(rank)")
                        .font(.title2.bold())
                        .foregroundStyle(.white)
                        .shadow(radius: 4)
                        .padding(8)
                }
                if !series.epText.isEmpty {
                    Text(series.epText)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.black.opacity(0.6), in: Capsule())
                        .padding(6)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isFocused ? Color.accentColor : .clear, lineWidth: isFocused ? 3 : 0)
            )
            .shadow(color: isFocused ? Color.accentColor.opacity(0.35) : .clear, radius: isFocused ? 12 : 0)

            Text(series.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
                .foregroundStyle(.primary)
            if !series.playText.isEmpty {
                Text(series.playText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ChannelChip: View {
    let label: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label).font(.subheadline)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(selected ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.1),
                            in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

private func gridColumns(_ count: Int) -> [GridItem] {
    Array(repeating: GridItem(.flexible(), spacing: 16), count: max(2, count))
}

private struct ContinueEpisodeLabel: View {
    let index: Int?
    var body: some View {
        if let index {
            Text("第 \(index) 集").font(.caption2).foregroundStyle(.secondary)
        } else {
            Text("上次观看").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

// MARK: - 首页专辑架

public struct HomeShelfView: View {
    @ObservedObject public var state: AppState
    public var focusedCard: FocusState<String?>.Binding
    public let columns: Int
    @State private var selectedChannel: String = "全部"
    @State private var channelItems: [Series] = []

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("首页 · 专辑架").font(.title2.bold())
                    Spacer()
                    if let channels = state.home?.channels {
                        ForEach(channels, id: \.id) { ch in
                            ChannelChip(label: ch.label, selected: selectedChannel == ch.label) {
                                selectedChannel = ch.label
                                Task { await loadChannel(ch.id) }
                            }
                        }
                    }
                }

                if let cont = state.home?.continueItems, !cont.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("继续观看").font(.headline)
                        ScrollView(.horizontal) {
                            HStack(spacing: 12) {
                                ForEach(cont) { item in
                                    Button {
                                        Task { await state.openSeries(id: item.seriesId,
                                                                      resumeAtMs: item.positionMs) }
                                    } label: {
                                        HStack(spacing: 10) {
                                            AsyncImage(url: item.cover.flatMap { URL(string: $0) }) { p in
                                                if case .success(let img) = p { img.resizable().scaledToFill() }
                                            }
                                            .frame(width: 46, height: 62).clipShape(RoundedRectangle(cornerRadius: 6))
                                            VStack(alignment: .leading) {
                                                Text(item.title ?? "继续观看").font(.subheadline).lineLimit(1)
                                                ContinueEpisodeLabel(index: item.episodeIndex)
                                            }
                                        }
                                        .padding(8)
                                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                LazyVGrid(columns: gridColumns(columns), spacing: 18) {
                    ForEach(channelItems.isEmpty ? (state.home?.forYou.items ?? []) : channelItems) { s in
                        let id = "series:\(s.id)"
                        Button {
                            Task { await state.openSeries(id: s.id) }
                        } label: {
                            PosterCard(series: s, isFocused: focusedCard.wrappedValue == id,
                                       rank: nil, preview: state.preview)
                        }
                        .buttonStyle(.plain)
                        .focused(focusedCard, equals: id)
                        .onChange(of: focusedCard.wrappedValue == id) { focused in
                            if focused { state.schedulePreview(for: s) }
                            else if state.preview.activeSeriesId == s.id { state.preview.cancel() }
                        }
                    }
                }
            }
            .padding(24)
        }
        .onDisappear { state.preview.cancel() }
    }

    private func loadChannel(_ channel: String) async {
        guard channel != "全部" && !channel.isEmpty else { channelItems = []; return }
        do {
            let c = state.catalog
            let page = try await Task.detached { try c.forYou(channel: channel) }.value
            channelItems = page.items
        } catch { channelItems = [] }
    }
}

// MARK: - 推荐

public struct FeedView: View {
    @ObservedObject public var state: AppState
    public var focusedCard: FocusState<String?>.Binding

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("推荐 · 为你精选").font(.title2.bold())
                LazyVGrid(columns: gridColumns(5), spacing: 18) {
                    ForEach(state.feedItems) { s in
                        let id = "series:\(s.id)"
                        Button { Task { await state.openSeries(id: s.id) } } label: {
                            PosterCard(series: s, isFocused: focusedCard.wrappedValue == id,
                                       rank: nil, preview: state.preview)
                        }
                        .buttonStyle(.plain)
                        .focused(focusedCard, equals: id)
                        .onChange(of: focusedCard.wrappedValue == id) { focused in
                            if focused { state.schedulePreview(for: s) }
                            else if state.preview.activeSeriesId == s.id { state.preview.cancel() }
                        }
                    }
                }
            }
            .padding(24)
        }
        .onDisappear { state.preview.cancel() }
    }
}

// MARK: - 发现 / 搜索

public struct DiscoverView: View {
    @ObservedObject public var state: AppState
    public var focusedCard: FocusState<String?>.Binding
    public let columns: Int
    @State private var suggestions: [String] = []

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("发现").font(.title2.bold())
                HStack(spacing: 10) {
                    TextField("搜索剧名或拼音首字母…", text: $state.searchQuery)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { state.runSearch(state.searchQuery) }
                    Button("搜索") { state.runSearch(state.searchQuery) }
                        .buttonStyle(.borderedProminent)
                }
                if !suggestions.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(suggestions, id: \.self) { w in
                            Button(w) { state.runSearch(w) }
                                .buttonStyle(.plain)
                                .font(.caption)
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .background(Color.secondary.opacity(0.12), in: Capsule())
                        }
                    }
                }
                if state.searchResults.isEmpty {
                    Text("输入关键词开始搜索，或直接从首页选剧。")
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 40)
                } else {
                    LazyVGrid(columns: gridColumns(columns), spacing: 18) {
                        ForEach(state.searchResults) { s in
                            let id = "series:\(s.id)"
                            Button { Task { await state.openSeries(id: s.id) } } label: {
                                PosterCard(series: s, isFocused: focusedCard.wrappedValue == id, rank: nil)
                            }
                            .buttonStyle(.plain)
                            .focused(focusedCard, equals: id)
                        }
                    }
                }
            }
            .padding(24)
        }
        .task {
            if let sg = try? state.catalog.suggest(q: "") { suggestions = Array((sg.items ?? []).prefix(10)) }
        }
    }
}

// MARK: - 榜单

public struct RankView: View {
    @ObservedObject public var state: AppState
    public var focusedCard: FocusState<String?>.Binding

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("榜单").font(.title2.bold())
                LazyVGrid(columns: gridColumns(5), spacing: 18) {
                    ForEach(Array(state.rankItems.enumerated()), id: \.element.id) { idx, s in
                        let id = "series:\(s.id)"
                        Button { Task { await state.openSeries(id: s.id) } } label: {
                            PosterCard(series: s, isFocused: focusedCard.wrappedValue == id, rank: idx + 1)
                        }
                        .buttonStyle(.plain)
                        .focused(focusedCard, equals: id)
                    }
                }
            }
            .padding(24)
        }
    }
}

// MARK: - 我的（登录 / 收藏 / 历史）

public struct MineView: View {
    @ObservedObject public var state: AppState
    @State private var section = 0

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("我的").font(.title2.bold())
                HStack(spacing: 16) {
                    Image(systemName: state.isLoggedIn ? "person.circle.fill" : "person.crop.circle")
                        .font(.system(size: 52)).foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.isLoggedIn ? "已登录" : "未登录").font(.title3.weight(.semibold))
                        Text(state.isLoggedIn
                             ? "账号 \(state.meInfo?.accountId ?? "") · 收藏与进度可与手机同步"
                             : "扫码或手机号登录后可同步收藏与观看进度")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(state.isLoggedIn ? "退出登录" : "登录") {
                        if state.isLoggedIn { state.logout() }
                        else { state.path = [.login] }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))

                HStack(spacing: 12) {
                    Button { state.path = [.remoteQR] } label: { Label("手机遥控二维码", systemImage: "qrcode") }
                    Button { state.path = [.settings] } label: { Label("设置", systemImage: "gearshape") }
                    Button { Task { await state.refresh() } } label: { Label("刷新数据", systemImage: "arrow.clockwise") }
                }
                .buttonStyle(.bordered)

                Picker("内容", selection: $section) {
                    Text("我的收藏 \(state.favorites.count)").tag(0)
                    Text("观看历史 \(state.historyItems.count)").tag(1)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)

                if section == 0 {
                    libraryGrid(state.favorites, empty: "还没有收藏，在详情页点「追剧」即可加入")
                } else {
                    libraryGrid(state.historyItems, empty: "还没有观看记录", showDelete: true)
                }
            }
            .padding(24)
        }
    }

    @ViewBuilder
    private func libraryGrid(_ items: [LibraryEntry], empty: String, showDelete: Bool = false) -> some View {
        if items.isEmpty {
            Text(empty).foregroundStyle(.secondary).padding(.vertical, 24)
        } else {
            LazyVGrid(columns: gridColumns(6), spacing: 14) {
                ForEach(items) { e in
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            Task { await state.openSeries(id: e.seriesId,
                                                          resumeAtMs: Int64(e.positionMs)) }
                        } label: {
                            ZStack(alignment: .bottomLeading) {
                                RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.14))
                                    .aspectRatio(3 / 4, contentMode: .fit)
                                if !e.cover.isEmpty, let url = URL(string: e.cover) {
                                    AsyncImage(url: url) { p in
                                        if case .success(let img) = p { img.resizable().scaledToFill() }
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                                if e.episodeIndex > 0 {
                                    Text("看到第 \(e.episodeIndex) 集")
                                        .font(.caption2).foregroundStyle(.white)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(.black.opacity(0.65), in: Capsule())
                                        .padding(5)
                                }
                            }
                        }.buttonStyle(.plain)
                        HStack {
                            Text(e.title).font(.caption).lineLimit(1)
                            Spacer()
                            if showDelete {
                                Button { state.deleteHistory(e.seriesId) } label: {
                                    Image(systemName: "xmark.circle.fill").font(.caption)
                                        .foregroundStyle(.secondary)
                                }.buttonStyle(.plain).help("移除观看记录")
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 详情与选集

public struct SeriesDetailView: View {
    @ObservedObject public var state: AppState
    public let seriesID: String
    public var focusedCard: FocusState<String?>.Binding
    public let columns: Int
    @State private var showComments = false
    @State private var commentDraft = ""

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Button { state.goBack() } label: { Label("返回", systemImage: "chevron.left") }
                        .buttonStyle(.plain)
                    Spacer()
                    if let id = state.detail?.id {
                        let fav = state.store.isFavorite(id)
                        Button { state.toggleFavorite(id) } label: {
                            Label(fav ? "已追剧" : "追剧", systemImage: fav ? "heart.fill" : "heart")
                        }.buttonStyle(.bordered)
                    }
                }

                if let d = state.detail {
                    HStack(alignment: .top, spacing: 20) {
                        AsyncImage(url: d.cover.flatMap { URL(string: $0) }) { phase in
                            if case .success(let img) = phase { img.resizable().scaledToFit() }
                        }
                        .frame(width: 180, height: 240)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        VStack(alignment: .leading, spacing: 10) {
                            Text(d.title).font(.title.bold())
                            HStack(spacing: 12) {
                                if let r = d.rating, !r.isEmpty { Text("评分 \(r)") }
                                if let h = d.heat, !h.isEmpty { Text(h) }
                                Text("全 \(d.episodeCount) 集")
                            }
                            .font(.subheadline).foregroundStyle(.secondary)
                            Text(d.intro ?? "")
                                .font(.body).foregroundStyle(.secondary)
                                .lineLimit(4)
                            HStack(spacing: 10) {
                                Button { state.playEpisode(0) } label: {
                                    Label("立即播放", systemImage: "play.fill").font(.headline)
                                }
                                .buttonStyle(.borderedProminent)
                                if let resume = state.store.resumePosition(d.id), resume.episodeIndex > 0 {
                                    Button { state.playEpisode(resume.episodeIndex - 1, startAtMs: Int64(resume.positionMs)) } label: {
                                        Label("续播第 \(resume.episodeIndex) 集", systemImage: "clock.arrow.circlepath")
                                    }
                                    .buttonStyle(.bordered)
                                }
                                if state.seasons.count > 1 {
                                    Menu {
                                        ForEach(state.seasons) { s in
                                            Button("\(s.number ?? 0). \(s.title ?? "")") {
                                                Task { await state.openSeries(id: s.id) }
                                            }
                                        }
                                    } label: {
                                        Label("选季", systemImage: "square.stack.3d.up")
                                    }
                                    .buttonStyle(.bordered)
                                }
                                Button { showComments.toggle() } label: {
                                    Label("评论 \(state.comments.count)", systemImage: "bubble.left")
                                }.buttonStyle(.bordered)
                            }
                        }
                    }

                    if showComments {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("热门评论").font(.headline)
                            ForEach(state.comments.prefix(20)) { c in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c.user ?? "观众").font(.caption).foregroundStyle(.secondary)
                                    Text(c.text ?? "").font(.subheadline)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                            }
                            HStack {
                                TextField(state.isLoggedIn ? "写评论…" : "登录后可发表评论", text: $commentDraft)
                                    .textFieldStyle(.roundedBorder).disabled(!state.isLoggedIn)
                                Button("发送") { state.sendComment(commentDraft); commentDraft = "" }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(!state.isLoggedIn)
                            }
                        }
                    }

                    Text("选集").font(.headline)
                    LazyVGrid(columns: gridColumns(min(10, columns + 4)), spacing: 10) {
                        ForEach(d.episodes) { ep in
                            let id = "ep:\(ep.index)"
                            Button {
                                state.playEpisode(ep.index - 1)
                            } label: {
                                Text("\(ep.index)")
                                    .frame(maxWidth: .infinity, minHeight: 38)
                                    .background(focusedCard.wrappedValue == id ? Color.accentColor.opacity(0.3)
                                                : Color.secondary.opacity(0.1),
                                                in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .focused(focusedCard, equals: id)
                        }
                    }
                } else {
                    ProgressView("正在加载详情…")
                }
            }
            .padding(24)
        }
        .task { if state.detail?.id != seriesID { await state.openSeries(id: seriesID) } }
    }
}

// MARK: - 播放容器（玻璃菜单 + 关怀提示）

public struct PlayerContainerView: View {
    @ObservedObject public var state: AppState
    @State private var glassShowing = false

    public var body: some View {
        ZStack(alignment: .top) {
            PlayerView(
                engine: state.engine,
                title: "\(state.detail?.title ?? "") · 第 \(state.currentEpisodeLabel)",
                coverURL: state.detail?.cover,
                danmakuItems: state.danmaku,
                gears: state.gears,
                ambientLevel: state.prefs.ambientLevel,
                danmakuSettings: state.danmakuSettings,
                onSelectGear: { state.selectGear($0) },
                onPrev: { state.playEpisode(state.engine.meta.episodeIndex - 1) },
                onNext: { state.playEpisode(state.engine.meta.episodeIndex + 1) },
                onBack: { state.goBack() },
                onRevealMenu: { glassShowing = true; state.syncMenuConfig() }
            )

            GlassMenu(isShowing: $glassShowing, config: $state.menuConfig)
                .onSelectEpisode { state.playEpisode($0) }
                .onSelectSpeed { state.setSpeed($0) }
                .onSpeedLock { on in state.updatePrefs { $0.speedLocked = on } }
                .onSelectGear { state.selectGear($0) }
                .onDanmakuSettings { state.updateDanmakuSettings($0) }
                .onToggleFavorite {
                    if let id = state.detail?.id { state.toggleFavorite(id) }
                    state.syncMenuConfig()
                }
                .onToggleAutoplay { on in state.updatePrefs { $0.autoplayNext = on } }
                .onAmbientLevel { v in state.updatePrefs { $0.ambientLevel = v } }
                .onClockMode { v in state.updatePrefs { $0.clockMode = v } }
                .onSendComment { state.sendComment($0) }
                .onShowRemoteQR { state.path = [.remoteQR] }
                .onShowDetail { state.path = [.detail(state.detail?.id ?? "")] }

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
    }

    private var glassCallbacks: some View {
        EmptyView()
    }
}

private extension AppState {
    var currentEpisodeLabel: String {
        guard let d = detail, engine.meta.episodeIndex < d.episodes.count else { return "1" }
        return "\(d.episodes[engine.meta.episodeIndex].index)"
    }
}

// MARK: - 手机遥控二维码

public struct RemoteQRView: View {
    @ObservedObject public var state: AppState
    @State private var copied = false

    public var body: some View {
        VStack(spacing: 20) {
            HStack {
                Button { state.goBack() } label: { Label("返回", systemImage: "chevron.left") }
                    .buttonStyle(.plain)
                Spacer()
            }
            Text("手机遥控").font(.title2.bold())
            if let url = state.remoteURL {
                if let qr = Self.qrImage(for: url.appendingPathComponent("#remote").absoluteString) {
                    Image(nsImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 240, height: 240)
                        .padding(16)
                        .background(.white, in: RoundedRectangle(cornerRadius: 16))
                }
                Text("手机与 Mac 在同一 Wi‑Fi 下，扫码即可遥控播放、选剧与打字。")
                    .font(.subheadline).foregroundStyle(.secondary)
                HStack {
                    Text(url.absoluteString).font(.caption).textSelection(.enabled)
                    Button(copied ? "已复制" : "复制") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(url.absoluteString, forType: .string)
                        copied = true
                    }.buttonStyle(.bordered)
                }
            } else {
                Text("局域网地址不可用，请检查网络连接。").foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private static func qrImage(for text: String) -> NSImage? {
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
