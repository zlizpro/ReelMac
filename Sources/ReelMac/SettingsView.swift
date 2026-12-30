import AppKit
import GuoDuoKit
import SwiftUI

// MARK: - 小型控件

private struct RMSegmented: View {
    let labels: [String]
    @Binding var index: Int
    var disabled: Bool = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(labels.enumerated()), id: \.offset) { i, label in
                Button {
                    index = i
                } label: {
                    Text(L10n.t(label))
                        .font(.system(size: 12, weight: i == index ? .semibold : .regular))
                        .foregroundStyle(i == index ? Color.rmText : Color.rmSecondary)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(i == index ? Color.rmSurface : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .shadow(color: i == index ? Color.black.opacity(0.10) : .clear, radius: 2, y: 1)
                }
                .buttonStyle(.plain)
                .disabled(disabled)
            }
        }
        .padding(2)
        .background(Color.rmSurface2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .opacity(disabled ? 0.55 : 1)
    }
}

private struct RMIndexSlider: View {
    let labels: [String]
    @Binding var index: Int

    var body: some View {
        HStack(spacing: 8) {
            Slider(value: Binding(
                get: { Double(max(0, min(index, max(0, labels.count - 1)))) },
                set: { index = Int(round($0)) }
            ), in: 0...Double(max(1, labels.count - 1)), step: 1)
            .frame(width: 150)
            .tint(Color.rmAccent)
            Text(L10n.t(labels[max(0, min(index, labels.count - 1))]))
                .font(.system(size: 12))
                .foregroundStyle(Color.rmSecondary)
                .frame(width: 46, alignment: .trailing)
        }
    }
}

private enum SettingsSection: String, CaseIterable, Identifiable {
    case playback, appearance, care, remote, downloads, sources, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .playback: return "播放"
        case .appearance: return "外观与弹幕"
        case .care: return "关怀与定时"
        case .remote: return "手机遥控"
        case .downloads: return "下载"
        case .sources: return "片源与更新"
        case .about: return "关于与高级"
        }
    }

    var subtitle: String {
        switch self {
        case .playback: return "画质、连播与播放器行为"
        case .appearance: return "主题、环境光与弹幕样式"
        case .care: return "久看提醒、定时停止与休息时段"
        case .remote: return "手机遥控连接、地址与安全"
        case .downloads: return "保存位置与下载任务规则"
        case .sources: return "片源策略、软件更新与内核更新"
        case .about: return "版本信息、诊断与高级维护"
        }
    }

    var icon: String {
        switch self {
        case .playback: return "play.circle"
        case .appearance: return "paintpalette"
        case .care: return "heart"
        case .remote: return "antenna.radiowaves.left.and.right"
        case .downloads: return "arrow.down.circle"
        case .sources: return "shippingbox"
        case .about: return "gearshape"
        }
    }

    var keywords: String {
        switch self {
        case .playback: return "播放 清晰度 画质 倍速 连播 循环 无缝 快捷键 首页预览"
        case .appearance: return "主题 外观 环境光 弹幕 行数 不透明度 速度 字号"
        case .care: return "关怀 久看提醒 整点报时 定时停止 休息 夜间"
        case .remote: return "遥控 手机 局域网 端口 密码 二维码 设备名称"
        case .downloads: return "下载 保存 目录 磁盘 空间 画质 并发 限速 重试 提醒"
        case .sources: return "片源 来源 西饭 河马 策略 软件更新 内核 核心 热更"
        case .about: return "关于 版本 诊断 快捷键 重置 高级 维护"
        }
    }

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        return L10n.t(title).localizedCaseInsensitiveContains(q)
            || L10n.t(subtitle).localizedCaseInsensitiveContains(q)
            || keywords.localizedCaseInsensitiveContains(q)
    }
}

// MARK: - 设置页

public struct SettingsView: View {
    @ObservedObject public var state: AppState
    @ObservedObject public var updater = UpdateManager.shared
    @ObservedObject private var auth = RemoteAuth.shared

    @State private var selectedSection: SettingsSection = .playback
    @State private var searchText = ""
    @State private var showShortcuts = false
    @State private var showDownloadAdvanced = false
    @State private var showSourceAdvanced = false
    @State private var showUpdateAdvanced = false
    @State private var showCoreAdvanced = false
    @State private var showResetConfirm = false

    @State private var passwordInput = ""
    @State private var passwordError = ""
    @State private var restStartMinute: Int = 23 * 60 + 30
    @State private var restEndMinute: Int = 7 * 60
    @State private var coreCustomUrlDraft = ""
    @State private var sourcePolicyURLDraft = ""

    private let qualityLabels = ["自动", "360P", "540P", "720P", "1080P"]
    private let qualityValues = ["auto", "360p", "540p", "720p", "1080p"]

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

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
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

    private func row<Content: View>(_ label: String, subtitle: String? = nil,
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

    private func divider() -> some View {
        Rectangle().fill(Color.rmBorder.opacity(0.55)).frame(height: 1)
    }

    private func ghostButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(L10n.t(title), action: action).buttonStyle(RMGhostButtonStyle())
    }

    private func switchBinding(_ get: @escaping () -> Bool, _ set: @escaping (Bool) -> Void) -> Binding<Bool> {
        Binding(get: get, set: set)
    }

    private func toggle(_ isOn: Binding<Bool>) -> some View {
        Toggle("", isOn: isOn)
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(Color.rmAccent)
    }

    // MARK: - 播放

    private var playbackPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            card("播放体验") {
                let qIdx = qualityValues.firstIndex(of: state.prefs.quality.lowercased()) ?? 3
                row("默认清晰度") {
                    RMSegmented(labels: qualityLabels, index: Binding(
                        get: { qIdx },
                        set: { i in state.updatePrefs { $0.quality = qualityValues[max(0, min(i, qualityValues.count - 1))] } }
                    ))
                }
                divider()
                row("自动连播", subtitle: "播完自动进入下一集") {
                    toggle(switchBinding({ state.prefs.autoplayNext }, { v in state.updatePrefs { $0.autoplayNext = v } }))
                }
                divider()
                row("单集循环", subtitle: "当前这一集播完从头重播，不自动切下一集") {
                    toggle(switchBinding({ state.prefs.singleLoop }, { v in state.updatePrefs { $0.singleLoop = v } }))
                }
                divider()
                row("无缝连播", subtitle: "预加载下一集，减少切集等待") {
                    toggle(switchBinding({ state.prefs.gaplessPlayback }, { v in state.updatePrefs { $0.gaplessPlayback = v } }))
                }
                divider()
                row("多集合一", subtitle: "本季合并为连续时间轴，进度条跨集拖动") {
                    toggle(switchBinding({ state.prefs.mergeEpisodes }, { v in state.setMergeEpisodes(v) }))
                }
                divider()
                row("换集保持倍速") {
                    toggle(switchBinding({ state.prefs.speedLocked }, { v in state.updatePrefs { $0.speedLocked = v } }))
                }
                divider()
                row("首页自动预览", subtitle: "首页静音预告") {
                    toggle(switchBinding({ state.prefs.homePreview }, { v in state.updatePrefs { $0.homePreview = v } }))
                }
            }

            card("播放快捷键") {
                row("键盘与遥控操作", subtitle: "空格 播放/暂停 · ←/→ 快退/快进 · ↑/↓ 音量 · F 全屏") {
                    ghostButton("查看快捷键") { showShortcuts = true }
                }
            }
        }
    }

    private let shortcutItems: [(String, String)] = [
        ("空格", "短按播放/暂停 · 长按 350ms 纯净 2×"),
        ("← / →", "后退 / 前进 10 秒（J / L）"),
        ("↑ / ↓", "音量加 / 减"),
        ("S / D 或 [ / ]", "倍速 ±0.25（0.25×–2.0×）"),
        ("A", "开关自动连播"),
        ("F · P · M", "全屏 · 独立播放窗口 · 静音"),
        ("Esc", "显示/隐藏玻璃菜单"),
    ]

    private var shortcutsSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L10n.t("播放快捷键")).font(.system(size: 18, weight: .bold)).foregroundStyle(Color.rmText)
                Spacer()
                ghostButton("关闭") { showShortcuts = false }
            }
            divider()
            ForEach(Array(shortcutItems.enumerated()), id: \.offset) { idx, item in
                HStack(alignment: .firstTextBaseline) {
                    Text(item.0)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.rmText)
                        .frame(width: 130, alignment: .leading)
                    Text(L10n.t(item.1))
                        .font(.system(size: 12))
                        .foregroundStyle(Color.rmSecondary)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 32)
                if idx < shortcutItems.count - 1 { divider() }
            }
        }
        .padding(24)
        .frame(width: 560)
        .background(Color.rmSurface)
    }

    // MARK: - 外观与弹幕

    private var appearancePage: some View {
        VStack(alignment: .leading, spacing: 16) {
            card("主题") {
                themePreviewGrid
            }
            card("环境光") {
                ambientPreview
                divider()
                row("环境光强度", subtitle: "窗外氛围灯效 · 桌面端默认关闭") {
                    RMSegmented(labels: ["关", "弱", "中", "强"], index: Binding(
                        get: { state.prefs.ambientLevel },
                        set: { v in state.updatePrefs { $0.ambientLevel = v } }
                    ))
                }
            }
            card("弹幕") {
                danmakuPreview
                divider()
                row("显示弹幕") {
                    toggle(switchBinding({ state.danmakuSettings.enabled },
                                         { state.updateDanmakuSettings(now($0, for: \.enabled)) }))
                }
                divider()
                row("显示行数") {
                    RMSegmented(labels: DanmakuSettings.lineLabels, index: Binding(
                        get: { state.danmakuSettings.lineIndex },
                        set: { state.updateDanmakuSettings(now($0, for: \.lineIndex)) }
                    ))
                }
                .disabled(!state.danmakuSettings.enabled)
                .opacity(state.danmakuSettings.enabled ? 1 : 0.5)
                divider()
                row("不透明度") {
                    RMIndexSlider(labels: DanmakuSettings.alphaLabels, index: Binding(
                        get: { state.danmakuSettings.alphaIndex },
                        set: { state.updateDanmakuSettings(now($0, for: \.alphaIndex)) }
                    ))
                }
                .disabled(!state.danmakuSettings.enabled)
                .opacity(state.danmakuSettings.enabled ? 1 : 0.5)
                divider()
                row("速度") {
                    RMIndexSlider(labels: DanmakuSettings.speedLabels, index: Binding(
                        get: { state.danmakuSettings.speedIndex },
                        set: { state.updateDanmakuSettings(now($0, for: \.speedIndex)) }
                    ))
                }
                .disabled(!state.danmakuSettings.enabled)
                .opacity(state.danmakuSettings.enabled ? 1 : 0.5)
            }
        }
    }

    private var ambientPreview: some View {
        let level = max(0, min(state.prefs.ambientLevel, 3))
        let opacity: Double = [0.0, 0.26, 0.38, 0.50][level]
        return ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black.opacity(0.88))
            HStack(spacing: 0) {
                Circle().fill(Color.rmAccent).frame(width: 56, height: 56)
                    .blur(radius: 22).opacity(opacity)
                Spacer()
                Circle().fill(Color.blue).frame(width: 56, height: 56)
                    .blur(radius: 22).opacity(opacity * 0.7)
            }
            .padding(.horizontal, 28)
            Text(L10n.t(level == 0 ? "环境光已关闭" : "环境光预览"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
        }
        .frame(height: 64)
        .clipped()
    }

    private var danmakuPreview: some View {
        let s = state.danmakuSettings
        let alpha = DanmakuSettings.alphas[max(0, min(s.alphaIndex, DanmakuSettings.alphas.count - 1))]
        let size = DanmakuSettings.sizes[max(0, min(s.sizeIndex, DanmakuSettings.sizes.count - 1))]
        let lines = max(1, s.lineIndex == 0 ? 3 : s.lineIndex)
        let samples = ["弹幕预览 666", "这集好看", "来了来了"]
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black.opacity(0.88))
            ForEach(0..<lines, id: \.self) { i in
                Text(samples[i % samples.count])
                    .font(.system(size: size * 0.62, weight: .semibold))
                    .foregroundStyle(.white.opacity(s.enabled ? alpha : 0.15))
                    .offset(x: CGFloat(14 + i * 26), y: CGFloat(8 + i * 19))
            }
        }
        .frame(height: 72)
        .clipped()
    }

    private var themePreviewGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
            ForEach(ThemeMode.allCases) { mode in
                let selected = state.themeMode == mode
                Button {
                    state.themeMode = mode
                    state.updatePrefs { $0.themeMode = mode.rawValue }
                } label: {
                    VStack(spacing: 7) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(themePreviewBackground(mode))
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(themePreviewCard(mode))
                                .padding(12)
                            Image(systemName: "play.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(themePreviewAccent(mode))
                        }
                        .frame(height: 62)
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(selected ? Color.rmAccent : Color.clear, lineWidth: 2))

                        Text(L10n.t(mode.label))
                            .font(.system(size: 12, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.rmAccent : Color.rmText)
                    }
                    .padding(8)
                    .background(Color.rmSurface2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(selected ? Color.rmAccent.opacity(0.55) : Color.clear, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func themePreviewBackground(_ mode: ThemeMode) -> Color {
        switch mode {
        case .system: return Color(white: 0.55)
        case .light: return Color(white: 0.88)
        case .dark: return Color(white: 0.11)
        case .timeBased: return Color(red: 0.22, green: 0.26, blue: 0.45)
        }
    }

    private func themePreviewCard(_ mode: ThemeMode) -> Color {
        switch mode {
        case .system: return Color(white: 0.82)
        case .light: return Color.white
        case .dark: return Color(white: 0.2)
        case .timeBased: return Color(red: 0.34, green: 0.32, blue: 0.55)
        }
    }

    private func themePreviewAccent(_ mode: ThemeMode) -> Color {
        mode == .system ? Color(white: 0.25) : Color.rmAccent
    }

    // MARK: - 关怀与定时

    private var carePage: some View {
        VStack(alignment: .leading, spacing: 16) {
            card("观看关怀") {
                row("久看提醒", subtitle: "每 60 分钟提醒休息") {
                    toggle(switchBinding({ state.prefs.careRemindOn }, { v in state.updatePrefs { $0.careRemindOn = v } }))
                }
                divider()
                row("整点报时") {
                    Picker("", selection: Binding(
                        get: { state.prefs.clockMode },
                        set: { v in state.updatePrefs { $0.clockMode = v } }
                    )) {
                        ForEach(Array(WatchCare.clockModeLabels.enumerated()), id: \.offset) { i, label in
                            Text(L10n.t(label)).tag(i)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 150)
                }
                divider()
                row("定时停止", subtitle: state.prefs.sleepTimerMinutes == 0
                    ? "关闭" : "播放满 \(state.prefs.sleepTimerMinutes) 分钟后自动暂停") {
                    Picker("", selection: Binding(
                        get: { state.prefs.sleepTimerMinutes },
                        set: { v in state.updatePrefs { $0.sleepTimerMinutes = v } }
                    )) {
                        ForEach([0, 15, 30, 45, 60, 90, 120], id: \.self) { m in
                            Text(m == 0 ? "关闭" : "\(m) 分钟").tag(m)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 130)
                }
            }
            card("休息时段") {
                row("强制休息", subtitle: "到点后暂停播放，休息结束自动恢复") {
                    toggle(switchBinding({ state.prefs.restOn }, { v in state.updatePrefs { $0.restOn = v } }))
                }
                divider()
                row("休息时段", subtitle: WatchCare.rangeLabel(start: state.prefs.restStart, end: state.prefs.restEnd)) {
                    HStack(spacing: 4) {
                        Picker("", selection: Binding(
                            get: { restStartMinute },
                            set: { v in restStartMinute = v; state.updatePrefs { $0.restStart = v } }
                        )) {
                            ForEach(Array(stride(from: 0, to: 1440, by: 30)), id: \.self) { m in
                                Text(WatchCare.label(minute: m)).tag(m)
                            }
                        }
                        .labelsHidden().pickerStyle(.menu).frame(width: 82)
                        Text("—").font(.system(size: 11)).foregroundStyle(Color.rmMuted)
                        Picker("", selection: Binding(
                            get: { restEndMinute },
                            set: { v in restEndMinute = v; state.updatePrefs { $0.restEnd = v } }
                        )) {
                            ForEach(Array(stride(from: 0, to: 1440, by: 30)), id: \.self) { m in
                                Text(WatchCare.label(minute: m)).tag(m)
                            }
                        }
                        .labelsHidden().pickerStyle(.menu).frame(width: 82)
                    }
                    .disabled(!state.prefs.restOn)
                    .opacity(state.prefs.restOn ? 1 : 0.5)
                }
                divider()
                row("结束前提醒", subtitle: "休息开始前提示") {
                    let opts = [0, 30, 60, 120, 300]
                    Picker("", selection: Binding(
                        get: { state.prefs.restWarnSeconds },
                        set: { v in state.updatePrefs { $0.restWarnSeconds = v } }
                    )) {
                        ForEach(opts, id: \.self) { s in
                            Text(s == 0 ? "关闭" : (s < 60 ? "\(s) 秒" : "\(s / 60) 分钟")).tag(s)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 130)
                }
            }
        }
    }

    // MARK: - 手机遥控

    private var remotePage: some View {
        VStack(alignment: .leading, spacing: 16) {
            card("连接") {
                row("允许手机遥控", subtitle: "局域网 · 端口 8765") {
                    toggle(switchBinding({ auth.remoteOn }, { v in auth.remoteOn = v }))
                }
                divider()
                row("设备名称") {
                    TextField("幕客", text: Binding(
                        get: { auth.tvName },
                        set: { auth.tvName = $0; state.remote.refreshServiceName() }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13))
                    .frame(width: 180)
                }
                divider()
                row("遥控地址", subtitle: state.remoteAddressText) {
                    HStack(spacing: 8) {
                        ghostButton("显示二维码") { RemoteQRWindowController.shared.show(state: state) }
                        ghostButton("复制地址") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(state.remoteAddressText, forType: .string)
                            state.showNotice("已复制遥控地址")
                        }
                    }
                }
            }
            card("安全") {
                row("遥控密码", subtitle: "4~6 位数字；设置后已配对手机需重新输入") {
                    HStack(spacing: 6) {
                        SecureField("未设置", text: $passwordInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13))
                            .frame(width: 130)
                        ghostButton("保存") { saveRemotePassword() }
                        if auth.hasPassword {
                            ghostButton("清除") {
                                auth.clearPassword()
                                passwordInput = ""
                                passwordError = ""
                                state.showNotice("遥控密码已清除")
                            }
                        }
                    }
                }
                if !passwordError.isEmpty {
                    Text(passwordError)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.red)
                        .padding(.top, 4)
                }
            }
        }
    }

    private func saveRemotePassword() {
        let value = passwordInput.trimmingCharacters(in: .whitespacesAndNewlines)
        passwordError = ""
        if value.isEmpty {
            auth.clearPassword()
            passwordInput = ""
            state.showNotice("遥控密码已清除")
            return
        }
        guard value.count >= 4, value.count <= 6, value.allSatisfy({ $0.isNumber }) else {
            passwordError = L10n.t("请输入 4~6 位数字密码")
            return
        }
        do {
            try auth.setPassword(value)
            passwordInput = ""
            state.showNotice("遥控密码已更新")
        } catch {
            passwordError = error.localizedDescription
        }
    }

    // MARK: - 下载

    private var downloadsPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            card("保存位置") {
                row("保存目录", subtitle: state.downloadSettings.downloadDir) {
                    HStack(spacing: 8) {
                        ghostButton("选择…") { chooseDownloadDirectory() }
                        ghostButton("打开") { openDownloadDirectory() }
                        ghostButton("默认") { useDefaultDownloadDirectory() }
                    }
                }
                divider()
                row("磁盘剩余空间", subtitle: "保存目录所在卷") {
                    Text(diskFreeText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.rmText)
                }
                divider()
                row("按剧集自动分目录", subtitle: "每部剧单独一个文件夹") {
                    toggle(switchBinding({ state.downloadSettings.createSeriesSubdir },
                                         { v in state.mutateDownloadSettings { $0.createSeriesSubdir = v } }))
                }
            }
            card("下载规则") {
                let qLabels = ["480p", "540p", "720p", "1080p"]
                let qIdx = qLabels.firstIndex(of: state.downloadSettings.preferredQuality.lowercased()) ?? 2
                row("画质统一", subtitle: "优先清晰度") {
                    RMSegmented(labels: qLabels.map { $0.uppercased() }, index: Binding(
                        get: { qIdx },
                        set: { i in
                            let val = qLabels[max(0, min(i, qLabels.count - 1))]
                            state.mutateDownloadSettings { $0.preferredQuality = val }
                        }
                    ))
                }
                divider()
                row("启动时自动恢复", subtitle: "继续上次未完成的下载任务") {
                    toggle(switchBinding({ state.downloadSettings.autoResumeOnStart },
                                         { v in state.mutateDownloadSettings { $0.autoResumeOnStart = v } }))
                }
                divider()
                row("完成后提醒", subtitle: "任务完成或失败时在应用内提醒") {
                    toggle(switchBinding({ state.downloadSettings.notifyOnComplete },
                                         { v in state.mutateDownloadSettings { $0.notifyOnComplete = v } }))
                }
            }
            card("高级下载设置") {
                DisclosureGroup(isExpanded: $showDownloadAdvanced) {
                    VStack(spacing: 0) {
                        row("同时下载数 / 单任务线程数") {
                            HStack(spacing: 8) {
                                Picker("", selection: Binding(
                                    get: { state.downloadSettings.maxConcurrent },
                                    set: { v in state.mutateDownloadSettings { $0.maxConcurrent = v } }
                                )) {
                                    ForEach(1...4, id: \.self) { n in Text("\(n)").tag(n) }
                                }
                                .labelsHidden().pickerStyle(.menu).frame(width: 58)
                                Picker("", selection: Binding(
                                    get: { state.downloadSettings.threadsPerTask },
                                    set: { v in state.mutateDownloadSettings { $0.threadsPerTask = v } }
                                )) {
                                    ForEach(1...8, id: \.self) { n in Text("\(n)").tag(n) }
                                }
                                .labelsHidden().pickerStyle(.menu).frame(width: 58)
                            }
                        }
                        divider()
                        row("全局限速", subtitle: state.downloadSettings.speedLimitKbps == 0 ? "不限速" : "\(state.downloadSettings.speedLimitKbps) KB/s") {
                            Picker("", selection: Binding(
                                get: { state.downloadSettings.speedLimitKbps },
                                set: { v in state.mutateDownloadSettings { $0.speedLimitKbps = v } }
                            )) {
                                Text("不限").tag(0)
                                Text("512 KB/s").tag(512)
                                Text("1 MB/s").tag(1024)
                                Text("2 MB/s").tag(2048)
                                Text("4 MB/s").tag(4096)
                                Text("8 MB/s").tag(8192)
                            }
                            .labelsHidden().pickerStyle(.menu).frame(width: 120)
                        }
                        divider()
                        row("失败自动重试", subtitle: "最多 \(state.downloadSettings.autoRetryCount) 次") {
                            Picker("", selection: Binding(
                                get: { state.downloadSettings.autoRetryCount },
                                set: { v in state.mutateDownloadSettings { $0.autoRetryCount = v } }
                            )) {
                                ForEach(0...5, id: \.self) { n in Text("\(n) 次").tag(n) }
                            }
                            .labelsHidden().pickerStyle(.menu).frame(width: 76)
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Text(L10n.t("同时下载数、限速与重试"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.rmSecondary)
                }
            }
        }
    }

    private var diskFreeText: String {
        let configured = state.downloadSettings.downloadDir.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = configured.isEmpty ? AppPaths.defaultDownloadDirectory() : configured
        var url = URL(fileURLWithPath: path, isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            url = URL(fileURLWithPath: AppPaths.defaultDownloadDirectory(), isDirectory: true)
        }
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let bytes = values.volumeAvailableCapacityForImportantUsage else {
            return "—"
        }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func chooseDownloadDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.t("选择此目录")
        panel.message = L10n.t("选择短剧下载的保存目录")
        let current = state.downloadSettings.downloadDir.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = URL(fileURLWithPath: AppPaths.defaultDownloadDirectory(), isDirectory: true)
        let currentURL = URL(fileURLWithPath: current, isDirectory: true)
        if !current.isEmpty, FileManager.default.fileExists(atPath: currentURL.path) {
            panel.directoryURL = currentURL
        } else {
            let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? fallback.deletingLastPathComponent()
            panel.directoryURL = FileManager.default.fileExists(atPath: downloads.path) ? downloads : fallback.deletingLastPathComponent()
        }
        guard panel.runModal() == .OK, let picked = panel.url else { return }
        state.mutateDownloadSettings { $0.downloadDir = picked.path }
        state.showNotice(L10n.format("下载目录已保存：%@", picked.path), seconds: 2.5)
    }

    private func openDownloadDirectory() {
        let path = state.downloadSettings.downloadDir
        if !path.isEmpty {
            try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        }
    }

    private func useDefaultDownloadDirectory() {
        let path = AppPaths.defaultDownloadDirectory()
        state.mutateDownloadSettings { $0.downloadDir = path }
        state.showNotice(L10n.format("下载目录已保存：%@", path), seconds: 2.5)
    }

    // MARK: - 片源与更新

    private var sourcesPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            sourceCard
            softwareUpdateCard
            coreUpdateCard
        }
    }

    private var sourceCard: some View {
        card("片源") {
            row("当前策略", subtitle: "已签名片源策略") {
                Text("v\(state.sourcePolicyStatus.version) · \(state.sourcePolicyStatus.source)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.rmText)
            }
            divider()
            row("西饭入口") {
                Text(state.sourcePolicyStatus.xifanBase.isEmpty ? L10n.t("未配置") : L10n.t("已启用"))
                    .font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
            }
            divider()
            row("河马入口") {
                Text(state.sourcePolicyStatus.hemaBase.isEmpty ? L10n.t("未配置") : L10n.t("已启用"))
                    .font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
            }
            divider()
            row("片源策略更新", subtitle: "已签名策略 · 每 6 小时自动检查") {
                ghostButton(state.sourcePolicyBusy ? "检查中…" : "立即检查片源策略") {
                    Task { await state.checkSourcePolicy() }
                }
                .disabled(state.sourcePolicyBusy)
            }
            if state.sourcePolicyBusy || state.sourcePolicyMessage != nil || state.sourcePolicyStatus.lastError != nil {
                divider()
                if let msg = state.sourcePolicyMessage {
                    Text(msg).font(.system(size: 11)).foregroundStyle(Color.rmSecondary)
                        .fixedSize(horizontal: false, vertical: true).padding(.vertical, 4)
                }
                if let err = state.sourcePolicyStatus.lastError {
                    Text(L10n.format("最近错误：%@", err))
                        .font(.system(size: 11)).foregroundStyle(Color.orange)
                        .fixedSize(horizontal: false, vertical: true).padding(.vertical, 4)
                }
            }
            divider()
            DisclosureGroup(isExpanded: $showSourceAdvanced) {
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.t("策略地址")).font(.system(size: 13)).foregroundStyle(Color.rmText)
                            Text(L10n.t("远程 source-policy.json")).font(.system(size: 11)).foregroundStyle(Color.rmMuted)
                        }
                        HStack(spacing: 8) {
                            TextField("https://…/source-policy.json", text: $sourcePolicyURLDraft)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11))
                                .frame(minWidth: 120, maxWidth: .infinity)
                                .layoutPriority(1)
                            ghostButton("保存") {
                                state.saveSourcePolicyURL(sourcePolicyURLDraft)
                                state.showNotice("片源策略地址已保存")
                            }
                            .fixedSize()
                            ghostButton(state.sourcePolicyBusy ? "检查中…" : "立即检查") {
                                Task { await state.checkSourcePolicy() }
                            }
                            .fixedSize()
                            .disabled(state.sourcePolicyBusy)
                        }
                    }
                    .padding(.vertical, 8)
                    divider()
                    row("西饭入口地址", subtitle: state.sourcePolicyStatus.xifanBase) { EmptyView() }
                    divider()
                    row("河马入口地址", subtitle: state.sourcePolicyStatus.hemaBase) { EmptyView() }
                    divider()
                    row("回滚", subtitle: "回到上一版已签名策略") {
                        ghostButton("回滚") { state.rollbackSourcePolicy() }
                            .disabled(!state.sourcePolicyStatus.canRollback)
                    }
                }
                .padding(.top, 4)
            } label: {
                Text(L10n.t("片源策略高级设置"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.rmSecondary)
            }
        }
    }

    private var softwareUpdateCard: some View {
        card("软件更新") {
            row("软件更新", subtitle: "当前版本 \(appVersion)") {
                ghostButton("检查更新") { updater.checkForUpdates() }
                    .disabled(updater.updateInProgress)
            }
            if !updater.statusText.isEmpty {
                Text(updater.statusText)
                    .font(.system(size: 11))
                    .foregroundStyle(updater.lastError == nil ? Color.rmSecondary : Color.red)
                    .padding(.top, 2).padding(.bottom, 4)
            }
            divider()
            row("自动检查更新") {
                toggle($updater.autoCheckEnabled)
            }
            divider()
            row("自动下载更新包") {
                toggle($updater.autoDownloadEnabled)
                    .disabled(!updater.autoCheckEnabled)
            }
            divider()
            DisclosureGroup(isExpanded: $showUpdateAdvanced) {
                VStack(spacing: 0) {
                    row("更新源", subtitle: "appcast.xml 地址") {
                        TextField("https://…/appcast.xml", text: Binding(
                            get: { updater.feedURLText },
                            set: { updater.setFeedURL($0) }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                        .frame(width: 220)
                    }
                }
                .padding(.top, 4)
            } label: {
                Text(L10n.t("高级更新设置"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.rmSecondary)
            }
        }
    }

    private var coreUpdateCard: some View {
        card("内核更新") {
            row("Core 更新", subtitle: "幕客内核 v\(state.catalog.coreVersion) · \(state.catalog.coreIsHotLoaded ? "热更库" : "内置基线")") {
                HStack(spacing: 6) {
                    ghostButton(state.coreUpdateBusy ? "检查中…" : "检查更新") { state.checkCoreUpdate() }
                        .disabled(state.coreUpdateBusy)
                    if state.catalog.coreIsHotLoaded || state.coreUpdateStatus?.stagedExists == true
                        || state.coreUpdateStatus?.restartRequired == true {
                        ghostButton("回滚热更") { state.rollbackCoreUpdate() }
                    }
                }
            }
            if state.coreRollbackRestartPending {
                HStack(spacing: 8) {
                    Text(L10n.t("已回滚热更，重启应用后恢复内置基线"))
                        .font(.system(size: 11)).foregroundStyle(Color.rmAccent)
                    Spacer()
                    ghostButton("立即重启") { state.restartApp() }
                }.padding(.top, 4)
            }
            if let st = state.coreUpdateStatus {
                if st.isRestartReady {
                    HStack(spacing: 8) {
                        Text(L10n.format("已就绪 v%@，重启应用后生效", st.readyVersion))
                            .font(.system(size: 11)).foregroundStyle(Color.rmAccent)
                        Spacer()
                        ghostButton("立即重启") { state.restartApp() }
                    }.padding(.top, 4)
                } else if let err = st.lastError, !err.isEmpty {
                    Text(L10n.format("最近检查：%@", err))
                        .font(.system(size: 11)).foregroundStyle(Color.red)
                        .padding(.top, 2).padding(.bottom, 4)
                } else if let latest = st.latestVersion, !latest.isEmpty {
                    Text(L10n.format("签名源最新版本：v%@（当前 v%@）", latest, st.currentVersion ?? state.catalog.coreVersion))
                        .font(.system(size: 11)).foregroundStyle(Color.rmSecondary)
                        .padding(.top, 2).padding(.bottom, 4)
                }
            }
            divider()
            row("热更就绪自动重启", subtitle: "5 秒倒计时，可点稍后取消") {
                toggle(switchBinding({ state.prefs.autoRestartOnCoreUpdate },
                                     { v in state.updatePrefs { $0.autoRestartOnCoreUpdate = v } }))
            }
            divider()
            DisclosureGroup(isExpanded: $showCoreAdvanced) {
                VStack(spacing: 0) {
                    row("更新渠道") {
                        let curMode = state.coreUpdateStatus?.mode ?? "default"
                        let curIdx = curMode == "custom" ? 1 : (curMode == "default" ? 0 : 2)
                        RMSegmented(labels: ["官方签名源", "自建渠道", "关闭更新"], index: Binding(
                            get: { curIdx },
                            set: { v in
                                let mode = ["default", "custom", "disabled"][max(0, min(v, 2))]
                                if mode == "custom" {
                                    state.setCoreUpdateChannel(mode: "custom",
                                                               customUrl: coreCustomUrlDraft.isEmpty ? nil : coreCustomUrlDraft)
                                } else {
                                    state.setCoreUpdateChannel(mode: mode)
                                }
                            }
                        ))
                    }
                    if (state.coreUpdateStatus?.mode ?? "disabled") == "custom" {
                        divider()
                        row("Core 自建源", subtitle: "签名 Manifest JSON 地址") {
                            HStack(spacing: 6) {
                                TextField("https://…/core-manifest.json", text: $coreCustomUrlDraft)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11))
                                    .frame(width: 210)
                                ghostButton("保存") {
                                    state.setCoreUpdateChannel(mode: "custom", customUrl: coreCustomUrlDraft)
                                }
                            }
                        }
                    }
                }
                .padding(.top, 4)
            } label: {
                Text(L10n.t("高级内核设置"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.rmSecondary)
            }
        }
    }

    // MARK: - 关于与高级

    private var aboutPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            card("关于幕客") {
                row("应用版本", subtitle: "版本 \(appVersion)") { EmptyView() }
                divider()
                row("幕客内核", subtitle: "v\(state.catalog.coreVersion) · \(state.catalog.coreIsHotLoaded ? "热更库" : "内置基线")") { EmptyView() }
                divider()
                row("片源策略", subtitle: "v\(state.sourcePolicyStatus.version) · \(state.sourcePolicyStatus.source)") { EmptyView() }
                divider()
                row("项目仓库", subtitle: "github.com/zlizpro/ReelMac") {
                    ghostButton("打开仓库") {
                        if let url = URL(string: "https://github.com/zlizpro/ReelMac") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
            card("维护") {
                row("播放诊断", subtitle: "黑屏、卡顿或播放失败时可查看诊断") {
                    ghostButton("打开诊断") {
                        NotificationCenter.default.post(name: Notification.Name("com.reelmac.showDiagnostics"), object: nil)
                    }
                }
                divider()
                row("清理缓存", subtitle: "清除封面与页面缓存，不影响账号和下载") {
                    ghostButton("清理") {
                        PageCache.clearAll()
                        RMImageLoader.shared.clearAll()
                        Task { await OtherSources.shared.clearCaches() }
                        state.showNotice("缓存已清理")
                    }
                }
                divider()
                row("恢复默认设置", subtitle: "恢复主题、播放、弹幕、关怀等默认值") {
                    ghostButton("恢复默认") { showResetConfirm = true }
                }
            }
            card("高级") {
                row("自建源与片源策略", subtitle: "自建更新源、片源策略地址、回滚") {
                    ghostButton("前往片源与更新") { selectedSection = .sources }
                }
            }
        }
    }

    private func resetPreferences() {
        let consent = state.prefs.usageConsent
        var fresh = AppPreferences()
        fresh.usageConsent = consent
        state.updatePrefs { $0 = fresh }
        state.themeMode = ThemeMode(rawValue: fresh.themeMode) ?? .light
        state.showNotice("已恢复默认设置")
        restStartMinute = fresh.restStart
        restEndMinute = fresh.restEnd
    }

    // MARK: - 辅助

    private var appVersion: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v)（build \(b)）"
    }

    private func now<T>(_ value: T, for keyPath: WritableKeyPath<DanmakuSettings, T>) -> DanmakuSettings {
        var s = state.danmakuSettings
        s[keyPath: keyPath] = value
        return s
    }
}
