import GuoDuoKit
import SwiftUI

public struct RootView: View {
    @ObservedObject public var state: AppState
    @FocusState private var focusedTab: MainTab?
    @FocusState private var focusedCard: String?
    @State private var columns = 5

    public init(state: AppState) {
        self.state = state
    }

    public var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            ZStack(alignment: .bottom) {
                mainContent
                if let err = state.errorMessage {
                    Text(err)
                        .font(.caption)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 16)
                        .transition(.opacity)
                }
            }
        }
        .preferredColorScheme(state.isDark ? .dark : .light)
        .background(ambientBackdrop.ignoresSafeArea())
        .onMoveCommand { dir in handleMove(dir) }
        .onReceive(NotificationCenter.default.publisher(for: .guoduoRemoteKey)) { note in
            guard let key = note.userInfo?["key"] as? String,
                  let phase = note.userInfo?["phase"] as? String else { return }
            handleRemoteKey(key, phase: phase)
        }
        .task { await state.start() }
    }

    // MARK: - 顶部导航

    private var topBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "tv.and.mediabox")
                .font(.title3)
                .foregroundStyle(.tint)
                .padding(.trailing, 4)

            ForEach(MainTab.allCases) { tab in
                Button {
                    state.selectTab(tab)
                    focusedTab = tab
                } label: {
                    Label(tab.rawValue, systemImage: tab.symbol)
                        .font(.subheadline.weight(focusedTab == tab || state.activeTab == tab ? .semibold : .regular))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(
                            (focusedTab == tab || state.activeTab == tab)
                                ? Color.accentColor.opacity(0.18) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                }
                .buttonStyle(.plain)
                .focused($focusedTab, equals: tab)
            }

            Spacer()

            if let url = state.remoteURL {
                Text(url.absoluteString)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Button {
                state.path = [.remoteQR]
            } label: {
                Label("手机遥控", systemImage: "qrcode")
                    .font(.subheadline)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
            .help("扫码打开手机遥控页")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    // MARK: - 内容区

    @ViewBuilder
    private var mainContent: some View {
        Group {
            if let route = state.path.last {
                switch route {
                case .detail(let id):
                    SeriesDetailView(state: state, seriesID: id,
                                     focusedCard: $focusedCard, columns: columns)
                case .player:
                    PlayerContainerView(state: state)
                case .settings:
                    SettingsView(state: state)
                case .remoteQR:
                    RemoteQRView(state: state)
                case .login:
                    LoginView(state: state)
                }
            } else {
                switch state.activeTab {
                case .home:
                    HomeShelfView(state: state, focusedCard: $focusedCard, columns: columns)
                case .feed:
                    FeedView(state: state, focusedCard: $focusedCard)
                case .discover:
                    DiscoverView(state: state, focusedCard: $focusedCard, columns: columns)
                case .rank:
                    RankView(state: state, focusedCard: $focusedCard)
                case .mine:
                    MineView(state: state)
                }
            }
        }
        .animation(.easeOut(duration: 0.18), value: state.path.count)
        .animation(.easeOut(duration: 0.18), value: state.activeTab)
    }

    private var ambientBackdrop: some View {
        ZStack {
            Rectangle().fill(state.isDark ? Color.black.opacity(0.92) : Color.white.opacity(0.96))
            if let cover = state.detail?.cover ?? state.home?.forYou.items.first?.cover,
               let url = URL(string: cover) {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                            .blur(radius: 60)
                            .opacity(state.isDark ? 0.18 : 0.08)
                    }
                }
            }
        }
    }

    // MARK: - 焦点与键盘路由

    private func handleMove(_ dir: MoveCommandDirection) {
        if focusedTab != nil {
            switch dir {
            case .left, .right:
                let tabs = MainTab.allCases
                if let cur = focusedTab, let idx = tabs.firstIndex(of: cur) {
                    let next = max(0, min(tabs.count - 1, idx + (dir == .right ? 1 : -1)))
                    focusedTab = tabs[next]
                    state.selectTab(tabs[next])
                }
            case .down:
                focusedTab = nil
                focusedCard = firstCardID()
            default: break
            }
            return
        }
        guard let cur = focusedCard else {
            if dir == .up { focusedTab = state.activeTab }
            else { focusedCard = firstCardID() }
            return
        }
        let ids = visibleCardIDs()
        guard let idx = ids.firstIndex(of: cur) else { focusedCard = ids.first; return }
        let step: Int
        switch dir {
        case .left: step = -1
        case .right: step = 1
        case .up: step = -columns
        case .down: step = columns
        @unknown default: step = 0
        }
        let next = max(0, min(ids.count - 1, idx + step))
        if dir == .up && idx < columns { focusedTab = state.activeTab; focusedCard = nil }
        else { focusedCard = ids[next] }
    }

    private func handleRemoteKey(_ key: String, phase: String) {
        if key == "ok", (phase == "down" || phase == "up") { return }
        switch key {
        case "up", "down", "left", "right":
            let dir: MoveCommandDirection = key == "up" ? .up : key == "down" ? .down : key == "left" ? .left : .right
            handleMove(dir)
        case "ok":
            if let id = focusedCard, id.hasPrefix("series:") {
                Task { await state.openSeries(id: String(id.dropFirst("series:".count))) }
            } else if let tab = focusedTab {
                state.selectTab(tab)
            }
        case "menu":
            if state.path.last?.isPlayer == true {
                NotificationCenter.default.post(name: .guoduoRevealGlassMenu, object: nil)
            } else {
                state.goBack()
            }
        case "back":
            state.goBack()
        case "home":
            state.selectTab(.home)
        case "playpause":
            state.engine.togglePlayPause()
        default: break
        }
    }

    private func visibleCardIDs() -> [String] {
        if let route = state.path.last, case .detail = route {
            return (state.detail?.episodes ?? []).map { "ep:\($0.index)" }
        }
        switch state.activeTab {
        case .home: return (state.home?.forYou.items ?? []).map { "series:\($0.id)" }
        case .feed: return state.feedItems.map { "series:\($0.id)" }
        case .discover: return state.searchResults.map { "series:\($0.id)" }
        case .rank: return state.rankItems.map { "series:\($0.id)" }
        case .mine: return []
        }
    }

    private func firstCardID() -> String? { visibleCardIDs().first }
}
