import AppKit
import GuoDuoKit
import SwiftUI

public struct RootView: View {
    @ObservedObject public var state: AppState
    @AppStorage("reelmac.sidebarCollapsed") private var sidebarCollapsed = false
    @State private var hoveringSidebarToggle = false
    @State private var showDiagnostics = false
    @State private var showAccountSwitcher = false
    @State private var searchFocusRequest = 0
    @State private var hostWindow: NSWindow?
    @Environment(\.openWindow) private var openWindow

    public init(state: AppState) {
        self.state = state
    }

    private var isPlayer: Bool { state.path.last?.isPlayer == true }

    private var mainWindowTitle: String {
        if state.castSession != nil {
            return "幕客 · ReelMac · " + L10n.t("投屏") + " · " + state.castDisplayTitle
        }
        if let route = state.path.last {
            switch route {
            case .detail(let id):
                let name = state.detail?.id == id ? state.detail?.title : state.playbackDetail?.title
                var title = "幕客 · ReelMac · " + L10n.t("详情") + (name.map { " · \($0)" } ?? "")
                if state.isPlayerDetached, state.playbackDetail?.id == id, state.nowPlayingEpisodeNo > 0 {
                    title += " · 独立播放第 \(state.nowPlayingEpisodeNo) 集"
                }
                return title
            case .player:
                let name = state.playbackDetail?.title ?? state.detail?.title ?? ""
                return "幕客 · ReelMac · " + L10n.t("播放") + (name.isEmpty ? "" : " · \(name)")
            case .settings: return "幕客 · ReelMac · " + L10n.t("设置")
            case .remoteQR: return "幕客 · ReelMac · " + L10n.t("手机遥控")
            case .login: return "幕客 · ReelMac · " + L10n.t("登录")
            }
        }
        return "幕客 · ReelMac · \(L10n.t(state.activeTab.rawValue))"
    }

    private func refreshMainWindowTitle() {
        guard let w = hostWindow else { return }
        let want = mainWindowTitle
        if w.title != want { w.title = want }
    }

    private var pageTitle: String {
        if let route = state.path.last {
            switch route {
            case .detail: return L10n.t("详情")
            case .player: return L10n.t("播放")
            case .settings: return L10n.t("设置")
            case .remoteQR: return L10n.t("手机遥控")
            case .login: return L10n.t("登录")
            }
        }
        return L10n.t(state.activeTab.rawValue)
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
        .background(WindowAccessor { w in
            guard let w else { return }
            w.isExcludedFromWindowsMenu = true
            if hostWindow !== w { hostWindow = w }
            let want = mainWindowTitle
            if w.title != want { w.title = want }
        })
        .onChange(of: state.path) { newPath in
            RemoteFocusNavigator.shared.clear()
            refreshMainWindowTitle()
            if state.reopenAccountSwitcherAfterLogin, newPath.last != .login, !state.loginAddAccount {
                showAccountSwitcher = true
                state.reopenAccountSwitcherAfterLogin = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("com.reelmac.showDiagnostics"))) { _ in
            showDiagnostics = true
        }
        .onChange(of: state.activeTab) { _ in
            RemoteFocusNavigator.shared.clear()
            refreshMainWindowTitle()
        }
        .onChange(of: state.autoDetachPlayerRequest) { _ in
            openWindow(id: "player")
            // 独立小窗置顶显示，但把焦点还给主窗口，方便继续浏览/搜索。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                if let w = hostWindow {
                    NSApp.unhide(nil)
                    NSApp.activate(ignoringOtherApps: true)
                    w.makeKeyAndOrderFront(nil)
                }
            }
        }
        .onChange(of: state.detail?.title) { _ in refreshMainWindowTitle() }
        .onChange(of: state.nowPlayingEpisodeNo) { _ in refreshMainWindowTitle() }
        .onChange(of: state.castSession) { _ in refreshMainWindowTitle() }
        .preferredColorScheme(state.isDark ? .dark : .light)
        .overlay(alignment: .bottom) { toastOverlay }
        .overlay {
            if !state.prefs.usageConsent {
                UsageConsentView(state: state)
            }
        }
        .overlay {
            if state.prefs.usageConsent && state.isResting {
                RestModeView(state: state)
            }
        }
        .overlay {
            if state.prefs.usageConsent && state.coreRestartPrompt != nil {
                CoreUpdatePromptView(state: state, status: state.coreRestartPrompt!)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .guoduoRemoteKey)) { note in
            guard let key = note.userInfo?["key"] as? String,
                  let phase = note.userInfo?["phase"] as? String else { return }
            handleRemoteKey(key, phase: phase)
        }
        .onReceive(NotificationCenter.default.publisher(for: .guoduoFocusSearch)) { _ in
            if state.path.last?.isPlayer == true {
                state.selectTab(.search, autoDetachPlayer: true)
            }
            searchFocusRequest += 1
        }
        .onAppear { StartupTrace.mark("rootAppear") }
        .task { await state.start() }
        .sheet(isPresented: $showDiagnostics) {
            PlaybackDiagnosticsView(state: state)
        }
        .sheet(isPresented: $showAccountSwitcher) {
            AccountSwitcherView(state: state)
        }
        .sheet(item: $state.castPairRequest) { req in
            CastPairPromptView(state: state, request: req)
        }
        .overlay {
            if state.castSession != nil {
                CastPlayerOverlay(state: state)
            }
        }
    }

    // MARK: - 侧边栏

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            sidebarHeader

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

            NowPlayingSidebarCard(state: state, engine: state.engine, collapsed: sidebarCollapsed)
            accountArea
        }
        .frame(width: sidebarCollapsed ? 68 : 214)
        .background(RMSidebarMaterial())
        .clipped()
        .animation(.easeInOut(duration: 0.18), value: sidebarCollapsed)
    }

    private func toggleSidebar() {
        withAnimation(.easeInOut(duration: 0.18)) {
            sidebarCollapsed.toggle()
        }
    }

    private var sidebarHeader: some View {
        Group {
            if sidebarCollapsed {
                VStack(spacing: 8) {
                    Image(nsImage: RMAppIcon.image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 32, height: 32)
                    sidebarToggleButton
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 14).padding(.bottom, 10)
            } else {
                HStack(spacing: 9) {
                    Image(nsImage: RMAppIcon.image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("幕客").font(.system(size: 16, weight: .bold)).foregroundStyle(Color.rmText)
                        Text("REELMAC").font(.system(size: 9, weight: .medium)).tracking(1.2)
                            .foregroundStyle(Color.rmMuted)
                    }
                    Spacer(minLength: 0)
                    sidebarToggleButton
                }
                .padding(.horizontal, 12)
                .padding(.top, 18).padding(.bottom, 14)
            }
        }
    }

    private var sidebarToggleButton: some View {
        Button { toggleSidebar() } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.rmSecondary)
                .frame(width: 28, height: 28)
                .background(hoveringSidebarToggle ? Color.rmSurface2 : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveringSidebarToggle = $0 }
        .help(sidebarCollapsed ? "展开侧边栏" : "收起侧边栏")
    }

    @ViewBuilder
    private func navLabel(_ text: String) -> some View {
        if sidebarCollapsed {
            Rectangle().fill(Color.rmBorder.opacity(0.7))
                .frame(height: 1)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
        } else {
            Text(L10n.t(text))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.rmMuted)
                .padding(.horizontal, 10)
                .padding(.top, 10).padding(.bottom, 5)
        }
    }

    private func navButton(_ tab: MainTab) -> some View {
        let selected = state.path.isEmpty && state.activeTab == tab
        return Button {
            state.selectTab(tab, autoDetachPlayer: true)
        } label: {
            HStack(spacing: sidebarCollapsed ? 0 : 9) {
                Image(systemName: tab.symbol)
                    .symbolVariant(selected ? .fill : .none)
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 17)
                    .opacity(selected ? 1 : 0.82)
                if !sidebarCollapsed {
                    Text(L10n.t(tab.rawValue))
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    Spacer(minLength: 0)
                }
            }
            .foregroundStyle(selected ? Color.rmAccentStrong : Color.rmText)
            .padding(.horizontal, sidebarCollapsed ? 0 : 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(selected ? Color.rmAccentSoft : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L10n.t(tab.rawValue))
    }

    @ViewBuilder
    private var accountArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle().fill(Color.rmBorder).frame(height: 1)
            if sidebarCollapsed {
                Button {
                    if state.isLoggedIn { showAccountSwitcher = true } else { state.beginLogin(addAccount: false) }
                } label: {
                    if state.isLoggedIn {
                        RMAccountAvatar(urlString: state.accountAvatarURL, name: state.accountDisplayName, size: 32)
                    } else {
                        Image(systemName: "person.crop.circle")
                            .font(.system(size: 21, weight: .medium))
                            .foregroundStyle(Color.rmMuted)
                            .frame(width: 34, height: 34)
                            .background(Color.rmSurface, in: Circle())
                            .overlay(Circle().stroke(Color.rmBorder, lineWidth: 1))
                    }
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .help(L10n.t(state.isLoggedIn ? "账号与切换" : "登录"))
            } else {
                Button {
                    if state.isLoggedIn { showAccountSwitcher = true } else { state.beginLogin(addAccount: false) }
                } label: {
                    HStack(spacing: 8) {
                        if state.isLoggedIn {
                            RMAccountAvatar(urlString: state.accountAvatarURL, name: state.accountDisplayName, size: 34)
                        } else {
                            Image(systemName: "person.crop.circle")
                                .font(.system(size: 21, weight: .medium))
                                .foregroundStyle(Color.rmMuted)
                                .frame(width: 34, height: 34)
                                .background(Color.rmSurface, in: Circle())
                                .overlay(Circle().stroke(Color.rmBorder, lineWidth: 1))
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(state.isLoggedIn ? state.accountDisplayName : L10n.t("未登录"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.rmText).lineLimit(1)
                            Text(L10n.t(state.isLoggedIn ? "当前使用中" : "登录以同步追剧"))
                                .font(.system(size: 10)).foregroundStyle(Color.rmMuted).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button {
                    if state.isLoggedIn { showAccountSwitcher = true } else { state.beginLogin(addAccount: false) }
                } label: {
                    Text(L10n.t(state.isLoggedIn ? "账号与切换" : "登录"))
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

            // 搜索页使用页面内的大搜索框（带搜索按钮）；其余页面用顶栏全局搜索，
            // 同一时间只显示一个搜索入口，避免重复和状态不同步。
            if !(state.path.isEmpty && state.activeTab == .search) {
                TopSearchField(initialText: state.searchQuery, focusRequest: searchFocusRequest) { query in
                    state.selectTab(.search)
                    state.runSearch(query)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                Button {
                    showDiagnostics = true
                } label: {
                    Label("诊断", systemImage: "stethoscope")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.rmSecondary)
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(Color.rmBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("播放诊断面板")

                Button {
                    RemoteQRWindowController.shared.show(state: state)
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
                if state.isPlayerDetached {
                    SeriesDetailView(state: state,
                                     seriesID: state.playbackDetail?.id ?? state.detail?.id ?? "")
                } else {
                    PlayerContainerView(state: state)
                }
            case .settings:
                SettingsView(state: state)
            case .remoteQR:
                ScrollView { RemoteQRView(state: state) }
                    .background(Color.rmCanvas)
            case .login:
                LoginView(state: state, addAccount: state.loginAddAccount)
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
                SearchPageView(state: state, focusRequest: searchFocusRequest)
            case .favorites:
                LibraryPageView(state: state, kind: .favorites)
            case .history:
                LibraryPageView(state: state, kind: .history)
            case .appointments:
                ReservationsPageView(state: state)
            case .downloads:
                DownloadsPageView(state: state)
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
        let inPlayer = state.path.last?.isPlayer == true || state.isPlayerDetached
        switch key {
        case "back":
            state.remoteBackAction()
        case "menu":
            if inPlayer {
                NotificationCenter.default.post(name: Notification.Name("com.guoduo.open.glass.panel"),
                                                object: nil, userInfo: ["panel": "more"])
            } else { state.goBack() }
        case "home":
            state.remoteHomeAction()
        case "playpause":
            if inPlayer { state.engine.togglePlayPause() } else { state.remoteTogglePlay() }
        case "ok":
            if phase == "tap" {
                if inPlayer { state.engine.togglePlayPause() }
                else { RemoteFocusNavigator.shared.activate() }
            }
        case "left":
            if inPlayer { state.engine.skip(by: -10) }
            else { RemoteFocusNavigator.shared.move("left") }
        case "right":
            if inPlayer { state.engine.skip(by: 10) }
            else { RemoteFocusNavigator.shared.move("right") }
        case "up":
            if inPlayer { state.playEpisode(state.engine.meta.episodeIndex - 1, usePlaybackContext: true) }
            else { RemoteFocusNavigator.shared.move("up") }
        case "down":
            if inPlayer { state.playEpisode(state.engine.meta.episodeIndex + 1, usePlaybackContext: true) }
            else { RemoteFocusNavigator.shared.move("down") }
        default:
            break
        }
    }
}

/// 顶栏搜索框：输入只更新局部状态，不每次按键都发布 AppState，避免焦点丢失/回车失效和整页重绘。
private struct TopSearchField: View {
    let initialText: String
    let focusRequest: Int
    let onSubmit: (String) -> Void
    @State private var text = ""

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(Color.rmMuted)
            RMPlainTextField(text: $text, placeholder: L10n.t("搜索剧名、演员或关键词..."),
                             fontSize: 12, focusRequest: focusRequest) { value in onSubmit(value) }
                .frame(maxWidth: .infinity)
                .frame(height: 18)
            Text("⌘F").font(.system(size: 10)).foregroundStyle(Color.rmMuted)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(Color.rmSurface2, in: RoundedRectangle(cornerRadius: 4))
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: 520)
        .frame(height: 30)
        .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Color.rmBorder, lineWidth: 1))
        .onAppear { text = initialText }
        .onChange(of: initialText) { newValue in
            if newValue != text { text = newValue }
        }
    }
}

// MARK: - 侧边栏「正在播放」入口

private struct NowPlayingSidebarCard: View {
    @ObservedObject var state: AppState
    @ObservedObject var engine: PlaybackEngine
    let collapsed: Bool

    private var isLive: Bool {
        guard !engine.meta.seriesId.isEmpty else { return false }
        switch engine.state {
        case .loading, .playing, .paused, .buffering: return true
        default: return false
        }
    }

    private var lastPlayback: LastPlayback? { isLive ? nil : state.resumePrompt }

    private var statusText: String {
        if lastPlayback != nil { return L10n.t("可继续") }
        switch engine.state {
        case .playing: return L10n.t("播放中")
        case .paused: return L10n.t("已暂停")
        case .loading: return L10n.t("加载中")
        case .buffering: return L10n.t("缓冲中")
        default: return ""
        }
    }

    private var title: String {
        if let last = lastPlayback {
            return last.title.isEmpty ? L10n.t("上次播放") : last.title
        }
        let t = state.playbackDetail?.title ?? engine.meta.title
        return t.isEmpty ? L10n.t("正在播放") : t
    }

    private var cover: String {
        if let last = lastPlayback { return last.cover }
        return state.playbackDetail?.cover ?? engine.meta.cover
    }

    private var episodeNo: Int {
        if let last = lastPlayback { return max(1, last.episodeNumber) }
        return max(1, engine.meta.episodeNo > 0 ? engine.meta.episodeNo : engine.meta.episodeIndex + 1)
    }

    private var isDetached: Bool { state.isPlayerDetached }

    private func primaryAction() {
        if let last = lastPlayback {
            state.continueLastPlayback(last)
        } else {
            state.openNowPlaying()
        }
    }

    private func toggleAction() {
        if let last = lastPlayback {
            state.continueLastPlayback(last)
        } else {
            state.remoteTogglePlay()
        }
    }

    var body: some View {
        if isLive || lastPlayback != nil {
            if collapsed {
                Button { primaryAction() } label: {
                    RMCover(urlString: cover, title: title, cornerRadius: 6)
                        .frame(width: 40, height: 54)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: lastPlayback != nil ? "play.fill" : (engine.state == .playing ? "waveform" : "pause.fill"))
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(3)
                                .background(Color.black.opacity(0.6), in: Circle())
                                .padding(3)
                        }
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .help(L10n.t(lastPlayback != nil ? "继续上次播放" : "正在播放"))
                .contextMenu {
                    if lastPlayback != nil {
                        Button(L10n.t("不再提示")) { state.dismissResumePrompt(clear: true) }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 5) {
                        Circle().fill(lastPlayback != nil ? Color.rmMuted : Color.rmAccent).frame(width: 6, height: 6)
                        Text(L10n.t(lastPlayback != nil ? "上次播放" : "正在播放"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.rmSecondary)
                        Spacer(minLength: 0)
                        Text(statusText)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Color.rmAccent)
                    }
                    HStack(spacing: 6) {
                        Button { primaryAction() } label: {
                            HStack(spacing: 8) {
                                RMCover(urlString: cover, title: title, cornerRadius: 5)
                                    .frame(width: 36, height: 48)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(title)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Color.rmText)
                                        .lineLimit(1)
                                    Text(L10n.format("第 %d 集", episodeNo))
                                        .font(.system(size: 9))
                                        .foregroundStyle(Color.rmSecondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(lastPlayback != nil ? L10n.t("继续上次播放") : (isDetached ? L10n.t("显示独立播放器") : L10n.t("回到播放页")))

                        VStack(spacing: 4) {
                            Button { toggleAction() } label: {
                                Image(systemName: lastPlayback != nil ? "play.fill" : (engine.state == .playing ? "pause.fill" : "play.fill"))
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Color.rmText)
                                    .frame(width: 24, height: 21)
                                    .background(Color.rmSurface2, in: RoundedRectangle(cornerRadius: 5))
                            }
                            .buttonStyle(.plain)
                            .help(lastPlayback != nil ? L10n.t("继续播放") : (engine.state == .playing ? L10n.t("暂停") : L10n.t("继续播放")))
                            if isDetached && lastPlayback == nil {
                                Button { state.attachPlayer() } label: {
                                    Image(systemName: "rectangle.compress.vertical")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Color.rmAccent)
                                        .frame(width: 24, height: 21)
                                        .background(Color.rmAccentSoft, in: RoundedRectangle(cornerRadius: 5))
                                }
                                .buttonStyle(.plain)
                                .help(L10n.t("收回主窗口播放"))
                            }
                        }
                    }
                }
                .padding(9)
                .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.rmBorder, lineWidth: 1))
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
                .contextMenu {
                    if lastPlayback != nil {
                        Button(L10n.t("不再提示")) { state.dismissResumePrompt(clear: true) }
                    }
                }
            }
        }
    }
}
