import AppKit
import GuoDuoKit
import SwiftUI

public struct RootView: View {
    @ObservedObject public var state: AppState

    public init(state: AppState) {
        self.state = state
    }

    private var isPlayer: Bool { state.path.last?.isPlayer == true }

    private var pageTitle: String {
        if let route = state.path.last {
            switch route {
            case .detail: return "详情"
            case .player: return "播放"
            case .settings: return "设置"
            case .remoteQR: return "手机遥控"
            case .login: return "登录"
            }
        }
        return state.activeTab.rawValue
    }

    public var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Color.rmBorder).frame(width: 1)
            VStack(spacing: 0) {
                if !isPlayer { topBar }
                contentArea
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.rmCanvas)
        }
        .background(Color.rmCanvas)
        .preferredColorScheme(state.isDark ? .dark : .light)
        .overlay(alignment: .bottom) { toastOverlay }
        .onReceive(NotificationCenter.default.publisher(for: .guoduoRemoteKey)) { note in
            guard let key = note.userInfo?["key"] as? String,
                  let phase = note.userInfo?["phase"] as? String else { return }
            handleRemoteKey(key, phase: phase)
        }
        .task { await state.start() }
    }

    // MARK: - 侧边栏

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Text("幕")
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(
                        LinearGradient(colors: [Color.rmAccent, Color(red: 0.12, green: 0.42, blue: 0.23)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                VStack(alignment: .leading, spacing: 1) {
                    Text("幕客").font(.system(size: 16, weight: .bold)).foregroundStyle(Color.rmText)
                    Text("REELMAC").font(.system(size: 9, weight: .medium)).tracking(1.2)
                        .foregroundStyle(Color.rmMuted)
                }
            }
            .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    navLabel("浏览")
                    ForEach([MainTab.home, .rank, .category, .search]) { tab in
                        navButton(tab)
                    }
                    navLabel("我的")
                    ForEach([MainTab.favorites, .history, .appointments, .downloads]) { tab in
                        navButton(tab)
                    }
                    navLabel("其他")
                    navButton(.settings)
                }
                .padding(.horizontal, 10)
            }
            .scrollIndicators(.hidden)

            accountArea
        }
        .frame(width: 214)
        .background(Color.rmSidebar)
    }

    private func navLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Color.rmMuted)
            .padding(.horizontal, 10)
            .padding(.top, 10).padding(.bottom, 5)
    }

    private func navButton(_ tab: MainTab) -> some View {
        let selected = state.path.isEmpty && state.activeTab == tab
        return Button {
            state.selectTab(tab)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 13, weight: .regular))
                    .frame(width: 17)
                    .opacity(selected ? 1 : 0.78)
                Text(tab.rawValue)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected ? Color.rmAccentStrong : Color.rmText)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(selected ? Color.rmAccentSoft : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var accountArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle().fill(Color.rmBorder).frame(height: 1)
            HStack(spacing: 8) {
                Text(state.isLoggedIn ? "已" : "未")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.rmMuted)
                    .frame(width: 28, height: 28)
                    .background(Color.rmSurface, in: Circle())
                    .overlay(Circle().stroke(Color.rmBorder, lineWidth: 1))
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.isLoggedIn ? (state.meInfo?.accountId ?? "已登录") : "未登录")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.rmText).lineLimit(1)
                    Text(state.isLoggedIn ? "收藏与进度可同步" : "登录以同步追剧")
                        .font(.system(size: 10)).foregroundStyle(Color.rmMuted)
                }
                Spacer(minLength: 0)
            }
            Button {
                if state.isLoggedIn { state.logout() } else { state.path = [.login] }
            } label: {
                Text(state.isLoggedIn ? "退出登录" : "登录")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(state.isLoggedIn ? Color.rmText : .white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(state.isLoggedIn ? Color.rmSurface : Color.rmAccent,
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(state.isLoggedIn ? Color.rmBorder : Color.clear, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.bottom, 12)
    }

    // MARK: - 顶部栏

    private var topBar: some View {
        HStack(spacing: 14) {
            Text(pageTitle)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.rmText)
                .frame(minWidth: 60, alignment: .leading)

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.rmMuted)
                TextField("搜索剧名、演员或关键词...", text: $state.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.rmText)
                    .onSubmit {
                        state.selectTab(.search)
                        state.runSearch(state.searchQuery)
                    }
                Text("⌘F").font(.system(size: 10)).foregroundStyle(Color.rmMuted)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Color.rmSurface2, in: RoundedRectangle(cornerRadius: 4))
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: 520)
            .frame(height: 30)
            .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Color.rmBorder, lineWidth: 1))

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                Button {
                    state.path.append(.remoteQR)
                } label: {
                    Label("手机遥控", systemImage: "qrcode")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.rmSecondary)
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(Color.rmBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("扫码打开手机遥控页")

                Button {
                    let next: ThemeMode = state.isDark ? .light : .dark
                    state.themeMode = next
                    state.updatePrefs { $0.themeMode = next.rawValue }
                } label: {
                    Label(state.isDark ? "浅色预览" : "深色预览", systemImage: state.isDark ? "sun.max" : "moon")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.rmSecondary)
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(Color.rmBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 24)
        .frame(height: 48)
        .background(Color.rmCanvas)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.rmBorder).frame(height: 1)
        }
    }

    // MARK: - 内容区

    @ViewBuilder
    private var contentArea: some View {
        if let route = state.path.last {
            switch route {
            case .detail(let id):
                SeriesDetailView(state: state, seriesID: id)
            case .player:
                PlayerContainerView(state: state)
            case .settings:
                SettingsView(state: state)
            case .remoteQR:
                ScrollView { RemoteQRView(state: state) }
                    .background(Color.rmCanvas)
            case .login:
                LoginView(state: state)
            }
        } else {
            switch state.activeTab {
            case .home:
                HomeShelfView(state: state)
            case .rank:
                RankView(state: state)
            case .category:
                CategoryView(state: state)
            case .search:
                SearchPageView(state: state)
            case .favorites:
                LibraryPageView(state: state, kind: .favorites)
            case .history:
                LibraryPageView(state: state, kind: .history)
            case .appointments:
                PlaceholderPageView(state: state, title: "预约",
                                    subtitle: "新季预约即将上线",
                                    detail: "Phase 2 接入 lvguo-core 1.5.2 的 reservation.set 后启用。",
                                    symbol: "calendar")
            case .downloads:
                PlaceholderPageView(state: state, title: "下载",
                                    subtitle: "离线缓存即将上线",
                                    detail: "Phase 3 接入 download.* 整剧/批量/断点下载后启用。",
                                    symbol: "arrow.down.circle")
            case .settings:
                SettingsView(state: state)
            }
        }
    }

    @ViewBuilder
    private var toastOverlay: some View {
        if let msg = state.errorMessage ?? state.notice {
            Text(msg)
                .font(.system(size: 12))
                .foregroundStyle(.white)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(Color.black.opacity(0.82), in: Capsule())
                .padding(.bottom, 16)
                .transition(.opacity)
        }
    }

    // MARK: - 遥控/键盘

    private func handleRemoteKey(_ key: String, phase: String) {
        if key == "ok" { return }
        switch key {
        case "back", "menu":
            if state.path.last?.isPlayer == true {
                NotificationCenter.default.post(name: .guoduoRevealGlassMenu, object: nil)
            } else {
                state.goBack()
            }
        case "home":
            state.selectTab(.home)
        case "playpause":
            state.engine.togglePlayPause()
        default:
            break
        }
    }
}
