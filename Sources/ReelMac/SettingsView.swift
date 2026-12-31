import AppKit
import GuoDuoKit
import SwiftUI

// MARK: - 设置页

public struct SettingsView: View {
    @ObservedObject public var state: AppState
    @ObservedObject public var updater = UpdateManager.shared
    @ObservedObject var auth = RemoteAuth.shared

    @State var selectedSection: SettingsSection = .playback
    @State var searchText = ""
    @State var showShortcuts = false
    @State var showDownloadAdvanced = false
    @State var showSourceAdvanced = false
    @State var showUpdateAdvanced = false
    @State var showCoreAdvanced = false
    @State var showResetConfirm = false

    @State var passwordInput = ""
    @State var passwordError = ""
    @State var restStartMinute: Int = 23 * 60 + 30
    @State var restEndMinute: Int = 7 * 60
    @State var coreCustomUrlDraft = ""
    @State var sourcePolicyURLDraft = ""

    let qualityLabels = ["自动", "360P", "540P", "720P", "1080P"]
    let qualityValues = ["auto", "360p", "540p", "720p", "1080p"]

    let shortcutItems: [(String, String)] = [
        ("空格", "短按播放/暂停 · 长按 350ms 纯净 2×"),
        ("← / →", "后退 / 前进 10 秒（J / L）"),
        ("↑ / ↓", "音量加 / 减"),
        ("S / D 或 [ / ]", "倍速 ±0.25（0.25×–2.0×）"),
        ("A", "开关自动连播"),
        ("F · P · M", "全屏 · 独立播放窗口 · 静音"),
        ("Esc", "显示/隐藏玻璃菜单"),
    ]

    public var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Color.rmBorder).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.t(activeSection.title))
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(Color.rmText)
                        Text(L10n.t(activeSection.subtitle))
                            .font(.system(size: 12))
                            .foregroundStyle(Color.rmSecondary)
                    }
                    pageContent
                        .frame(maxWidth: 820, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 36)
            }
            .background(Color.rmCanvas)
        }
        .background(Color.rmCanvas)
        .onAppear {
            restStartMinute = state.prefs.restStart
            restEndMinute = state.prefs.restEnd
            coreCustomUrlDraft = state.coreUpdateStatus?.customUrl ?? ""
            sourcePolicyURLDraft = state.prefs.sourcePolicyURL
            state.refreshCoreUpdateStatus()
        }
        .sheet(isPresented: $showShortcuts) { shortcutsSheet }
        .alert(L10n.t("恢复默认设置？"), isPresented: $showResetConfirm) {
            Button(L10n.t("取消"), role: .cancel) {}
            Button(L10n.t("恢复默认"), role: .destructive) { resetPreferences() }
        } message: {
            Text(L10n.t("主题、播放、弹幕、关怀等偏好会恢复默认；账号和下载文件不受影响。"))
        }
    }

    // MARK: - 侧栏 / 页面

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.t("设置"))
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(Color.rmText)
                .padding(.horizontal, 16).padding(.top, 22).padding(.bottom, 8)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.rmMuted)
                TextField(L10n.t("搜索设置"), text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.rmMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(Color.rmSurface2, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .padding(.horizontal, 8).padding(.bottom, 6)

            if filteredSections.isEmpty {
                Text(L10n.t("没有匹配的设置项"))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.rmMuted)
                    .padding(.horizontal, 16).padding(.top, 8)
            } else {
                ForEach(filteredSections) { sec in
                    Button {
                        selectedSection = sec
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: sec.icon)
                                .font(.system(size: 13, weight: .medium))
                                .frame(width: 18)
                            Text(L10n.t(sec.title))
                                .font(.system(size: 13, weight: activeSection == sec ? .semibold : .regular))
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(activeSection == sec ? Color.rmAccent : Color.rmSecondary)
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(activeSection == sec ? Color.rmAccent.opacity(0.11) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 8)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(width: 196, alignment: .leading)
        .background(Color.rmSurface)
    }

    private var filteredSections: [SettingsSection] {
        SettingsSection.allCases.filter { $0.matches(searchText) }
    }

    private var activeSection: SettingsSection {
        filteredSections.contains(selectedSection) ? selectedSection : (filteredSections.first ?? selectedSection)
    }

    @ViewBuilder
    private var pageContent: some View {
        switch activeSection {
        case .playback: playbackPage
        case .appearance: appearancePage
        case .care: carePage
        case .remote: remotePage
        case .downloads: downloadsPage
        case .sources: sourcesPage
        case .about: aboutPage
        }
    }

    // MARK: - 通用组件

    func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 2).fill(Color.rmAccent).frame(width: 3, height: 14)
                Text(L10n.t(title)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.rmText)
            }
            .padding(.bottom, 10)
            content()
        }
        .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.rmBorder, lineWidth: 1))
    }

    func row<Content: View>(_ label: String, subtitle: String? = nil,
                                   @ViewBuilder trailing: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.t(label)).font(.system(size: 13)).foregroundStyle(Color.rmText)
                if let subtitle {
                    Text(L10n.t(subtitle))
                        .font(.system(size: 11))
                        .foregroundStyle(Color.rmMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .frame(minHeight: 42)
        .padding(.vertical, 4)
    }

    func divider() -> some View {
        Rectangle().fill(Color.rmBorder.opacity(0.55)).frame(height: 1)
    }

    func ghostButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(L10n.t(title), action: action).buttonStyle(RMGhostButtonStyle())
    }

    func switchBinding(_ get: @escaping () -> Bool, _ set: @escaping (Bool) -> Void) -> Binding<Bool> {
        Binding(get: get, set: set)
    }

    func toggle(_ isOn: Binding<Bool>) -> some View {
        Toggle("", isOn: isOn)
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(Color.rmAccent)
    }
}
