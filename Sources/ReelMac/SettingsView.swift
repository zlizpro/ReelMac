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
                        .font(.system(size: 11, weight: i == index ? .semibold : .regular))
                        .foregroundStyle(i == index ? Color.rmText : Color.rmSecondary)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(i == index ? Color.rmSurface : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .shadow(color: i == index ? Color.black.opacity(0.10) : .clear, radius: 2, y: 1)
                }
                .buttonStyle(.plain)
                .disabled(disabled)
            }
        }
        .padding(2)
        .background(Color.rmSurface2, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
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
            .frame(width: 110)
            .tint(Color.rmAccent)
            Text(L10n.t(labels[max(0, min(index, labels.count - 1))]))
                .font(.system(size: 11))
                .foregroundStyle(Color.rmSecondary)
                .frame(width: 38, alignment: .trailing)
        }
    }
}

// MARK: - 设置页

public struct SettingsView: View {
    @ObservedObject public var state: AppState
    @ObservedObject public var updater = UpdateManager.shared
    @State private var passwordInput = ""
    @State private var restStartMinute: Int = 23 * 60 + 30
    @State private var restEndMinute: Int = 7 * 60
    @State private var singleLoop = false
    @State private var updateChannel = 0
    @State private var coreCustomUrlDraft = ""
    @State private var downloadDirDraft = ""
    @State private var sourcePolicyURLDraft = ""

    private let qualityLabels = ["360P", "540P", "720P", "1080P"]
    private let qualityValues = ["360p", "540p", "720p", "1080p"]
    private let columns = [GridItem(.flexible(minimum: 300), spacing: 16, alignment: .top),
                           GridItem(.flexible(minimum: 300), spacing: 16, alignment: .top)]

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("设置").font(.system(size: 26, weight: .bold)).foregroundStyle(Color.rmText)
                    Text("播放偏好、弹幕外观、关怀提醒、更新与下载")
                        .font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
                }

                LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                    playbackCard
                    shortcutCard
                    danmakuCard
                    careCard
                    remoteCard
                    updateCard
                    sourcePolicyCard
                    downloadCard
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 34)
        }
        .background(Color.rmCanvas)
        .onAppear {
            restStartMinute = state.prefs.restStart
            restEndMinute = state.prefs.restEnd
            downloadDirDraft = state.downloadSettings.downloadDir
            coreCustomUrlDraft = state.coreUpdateStatus?.customUrl ?? ""
            sourcePolicyURLDraft = state.prefs.sourcePolicyURL
            state.refreshCoreUpdateStatus()
        }
        .onChange(of: state.downloadSettings.downloadDir) { newDir in
            if !newDir.isEmpty { downloadDirDraft = newDir }
        }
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
        let path = picked.path
        downloadDirDraft = path
        state.mutateDownloadSettings { $0.downloadDir = path }
        state.showNotice(L10n.format("下载目录已保存：%@", path), seconds: 2.5)
    }

    // MARK: cards

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 2).fill(Color.rmAccent).frame(width: 3, height: 13)
                Text(L10n.t(title)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.rmText)
            }
            .padding(.bottom, 10)
            content()
        }
        .padding(.horizontal, 16).padding(.top, 15).padding(.bottom, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.rmBorder, lineWidth: 1))
    }

    private func row<Content: View>(_ label: String, subtitle: String? = nil,
                                   @ViewBuilder trailing: () -> Content) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.t(label)).font(.system(size: 12)).foregroundStyle(Color.rmText)
                if let subtitle {
                    Text(L10n.t(subtitle)).font(.system(size: 10)).foregroundStyle(Color.rmMuted)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .frame(minHeight: 34)
        .padding(.vertical, 3)
    }

    private func divider() -> some View {
        Rectangle().fill(Color.rmBorder.opacity(0.55)).frame(height: 1)
    }

    private var playbackCard: some View {
        card("播放") {
            row("主题") {
                Picker("", selection: Binding(
                    get: { state.themeMode },
                    set: { m in state.themeMode = m; state.updatePrefs { $0.themeMode = m.rawValue } }
                )) {
                    ForEach(ThemeMode.allCases) { Text(L10n.t($0.label)).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 128)
            }
            divider()
            let qIdx = qualityValues.firstIndex(of: state.prefs.quality.lowercased()) ?? 2
            row("默认清晰度") {
                RMSegmented(labels: qualityLabels, index: Binding(
                    get: { qIdx },
                    set: { i in state.updatePrefs { $0.quality = qualityValues[max(0, min(i, qualityValues.count - 1))] } }
                ))
            }
            divider()
            row("自动连播") {
                Toggle("", isOn: Binding(
                    get: { state.prefs.autoplayNext },
                    set: { v in state.updatePrefs { $0.autoplayNext = v } }
                )).labelsHidden().toggleStyle(.switch).tint(Color.rmAccent)
            }
            divider()
            row("单集循环") {
                Toggle("", isOn: $singleLoop)
                    .labelsHidden().toggleStyle(.switch).tint(Color.rmAccent)
            }
            divider()
            row("无缝连播", subtitle: "预加载下一集，减少切集等待") {
                Toggle("", isOn: Binding(
                    get: { state.prefs.gaplessPlayback },
                    set: { v in state.updatePrefs { $0.gaplessPlayback = v } }
                )).labelsHidden().toggleStyle(.switch).tint(Color.rmAccent)
            }
            divider()
            row("多集合一", subtitle: "本季合并为连续时间轴，进度条跨集拖动") {
                Toggle("", isOn: Binding(
                    get: { state.prefs.mergeEpisodes },
                    set: { v in state.setMergeEpisodes(v) }
                )).labelsHidden().toggleStyle(.switch).tint(Color.rmAccent)
            }
            divider()
            row("换集保持倍速") {
                Toggle("", isOn: Binding(
                    get: { state.prefs.speedLocked },
                    set: { v in state.updatePrefs { $0.speedLocked = v } }
                )).labelsHidden().toggleStyle(.switch).tint(Color.rmAccent)
            }
            divider()
            row("环境光", subtitle: "窗外氛围灯效 · 桌面端默认关闭") {
                RMSegmented(labels: ["关", "弱", "中", "强"], index: Binding(
                    get: { state.prefs.ambientLevel },
                    set: { v in state.updatePrefs { $0.ambientLevel = v } }
                ))
            }
        }
    }

    private var shortcutCard: some View {
        card("播放快捷键") {
            let items: [(String, String)] = [
                ("空格", "短按播放/暂停 · 长按 350ms 纯净 2×"),
                ("← / →", "后退 / 前进 10 秒（J / L）"),
                ("↑ / ↓", "音量加 / 减"),
                ("S / D 或 [ / ]", "倍速 ±0.25（0.25×–2.0×）"),
                ("A", "开关自动连播"),
                ("F · P · M", "全屏 · 独立播放窗口 · 静音"),
                ("Esc", "显示/隐藏玻璃菜单"),
            ]
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.0)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(Color.rmText)
                            .frame(width: 120, alignment: .leading)
                        Text(item.1)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.rmSecondary)
                        Spacer()
                    }
                    .frame(minHeight: 28)
                    if idx < items.count - 1 { divider() }
                }
            }
        }
    }

    private var danmakuCard: some View {
        card("弹幕") {
            row("显示弹幕") {
                Toggle("", isOn: Binding(
                    get: { state.danmakuSettings.enabled },
                    set: { state.updateDanmakuSettings(now($0, for: \.enabled)) }
                )).labelsHidden().toggleStyle(.switch).tint(Color.rmAccent)
            }
            divider()
            row("显示行数") {
                RMSegmented(labels: DanmakuSettings.lineLabels, index: Binding(
                    get: { state.danmakuSettings.lineIndex },
                    set: { state.updateDanmakuSettings(now($0, for: \.lineIndex)) }
                ))
            }
            divider()
            row("不透明度") {
                RMIndexSlider(labels: DanmakuSettings.alphaLabels, index: Binding(
                    get: { state.danmakuSettings.alphaIndex },
                    set: { state.updateDanmakuSettings(now($0, for: \.alphaIndex)) }
                ))
            }
            divider()
            row("速度") {
                RMIndexSlider(labels: DanmakuSettings.speedLabels, index: Binding(
                    get: { state.danmakuSettings.speedIndex },
                    set: { state.updateDanmakuSettings(now($0, for: \.speedIndex)) }
                ))
            }
        }
    }

    private var careCard: some View {
        card("关怀与健康") {
            row("久看提醒", subtitle: "每 60 分钟提醒休息") {
                Toggle("", isOn: Binding(
                    get: { state.prefs.careRemindOn },
                    set: { v in state.updatePrefs { $0.careRemindOn = v } }
                )).labelsHidden().toggleStyle(.switch).tint(Color.rmAccent)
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
                .labelsHidden().pickerStyle(.menu).frame(width: 128)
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
                .labelsHidden().pickerStyle(.menu).frame(width: 110)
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
                    .labelsHidden().pickerStyle(.menu).frame(width: 72)
                    Text("—").font(.system(size: 10)).foregroundStyle(Color.rmMuted)
                    Picker("", selection: Binding(
                        get: { restEndMinute },
                        set: { v in restEndMinute = v; state.updatePrefs { $0.restEnd = v } }
                    )) {
                        ForEach(Array(stride(from: 0, to: 1440, by: 30)), id: \.self) { m in
                            Text(WatchCare.label(minute: m)).tag(m)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 72)
                }
                .disabled(!state.prefs.restOn)
                .opacity(state.prefs.restOn ? 1 : 0.55)
            }
            divider()
            row("强制休息", subtitle: "桌面端默认关闭") {
                Toggle("", isOn: Binding(
                    get: { state.prefs.restOn },
                    set: { v in state.updatePrefs { $0.restOn = v } }
                )).labelsHidden().toggleStyle(.switch).tint(Color.rmAccent)
            }
        }
    }

    private var remoteCard: some View {
        card("手机遥控") {
            row("允许手机遥控", subtitle: "局域网 · 端口 8765") {
                Toggle("", isOn: Binding(
                    get: { state.auth.remoteOn },
                    set: { state.auth.remoteOn = $0 }
                )).labelsHidden().toggleStyle(.switch).tint(Color.rmAccent)
            }
            divider()
            row("设备名称") {
                TextField("幕客", text: Binding(
                    get: { state.auth.tvName },
                    set: { state.auth.tvName = $0; state.remote.refreshServiceName() }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11))
                .frame(width: 140)
            }
            divider()
            row("遥控密码", subtitle: "4~6 位数字，留空关闭") {
                HStack(spacing: 6) {
                    TextField("未设置", text: $passwordInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                        .frame(width: 90)
                    Button("保存") {
                        if passwordInput.isEmpty { state.auth.clearPassword() }
                        else { try? state.auth.setPassword(passwordInput) }
                        passwordInput = ""
                        state.showNotice("遥控密码已更新")
                    }
                    .buttonStyle(RMGhostButtonStyle())
                }
            }
            divider()
            row("遥控地址", subtitle: state.remoteAddressText) {
                Button("显示二维码") { state.path.append(.remoteQR) }
                    .buttonStyle(RMGhostButtonStyle())
            }
        }
    }

    private var updateCard: some View {
        card("更新") {
            row("更新渠道") {
                let curMode = state.coreUpdateStatus?.mode ?? "default"
                let curIdx = curMode == "custom" ? 1 : (curMode == "default" ? 0 : 2)
                RMSegmented(labels: ["官方签名源", "自建渠道", "关闭更新"], index: Binding(
                    get: { curIdx },
                    set: { v in
                        updateChannel = v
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
                            .font(.system(size: 10))
                            .frame(maxWidth: 180)
                        Button("保存") {
                            state.setCoreUpdateChannel(mode: "custom", customUrl: coreCustomUrlDraft)
                        }
                        .buttonStyle(RMGhostButtonStyle())
                    }
                }
            }
            divider()
            row("热更就绪自动重启", subtitle: "5 秒倒计时，弹窗可点稍后取消") {
                Toggle("", isOn: Binding(
                    get: { state.prefs.autoRestartOnCoreUpdate },
                    set: { v in state.updatePrefs { $0.autoRestartOnCoreUpdate = v } }
                )).labelsHidden().toggleStyle(.switch).tint(Color.rmAccent)
            }
            divider()
            row("自动检查更新") {
                Toggle("", isOn: $updater.autoCheckEnabled)
                    .labelsHidden().toggleStyle(.switch).tint(Color.rmAccent)
            }
            divider()
            row("自动下载更新包") {
                Toggle("", isOn: $updater.autoDownloadEnabled)
                    .labelsHidden().toggleStyle(.switch).tint(Color.rmAccent)
                    .disabled(!updater.autoCheckEnabled)
            }
            divider()
            row("更新源") {
                TextField("https://…/appcast.xml", text: Binding(
                    get: { updater.feedURLText },
                    set: { updater.setFeedURL($0) }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 10))
                .frame(maxWidth: 190)
            }
            divider()
            row("软件更新", subtitle: "当前版本 \(appVersion)") {
                Button("检查更新") { updater.checkForUpdates() }
                    .buttonStyle(RMGhostButtonStyle())
                    .disabled(updater.updateInProgress)
            }
            if !updater.statusText.isEmpty {
                Text(updater.statusText)
                    .font(.system(size: 10))
                    .foregroundStyle(updater.lastError == nil ? Color.rmSecondary : Color.red)
                    .padding(.top, 2)
            }
            divider()
            row("Core 更新",
                subtitle: "幕客内核 v\(state.catalog.coreVersion) · \(state.catalog.coreIsHotLoaded ? "热更库" : "内置基线")") {
                HStack(spacing: 6) {
                    Button(state.coreUpdateBusy ? "检查中…" : "检查更新") { state.checkCoreUpdate() }
                        .buttonStyle(RMGhostButtonStyle())
                        .disabled(state.coreUpdateBusy)
                    if state.catalog.coreIsHotLoaded || state.coreUpdateStatus?.stagedExists == true
                        || state.coreUpdateStatus?.restartRequired == true {
                        Button("回滚热更") { state.rollbackCoreUpdate() }
                            .buttonStyle(RMGhostButtonStyle())
                    }
                }
            }
            if let st = state.coreUpdateStatus {
                if st.isRestartReady {
                    HStack(spacing: 8) {
                        Text("已就绪 v\(st.readyVersion)，重启应用后生效")
                            .font(.system(size: 10)).foregroundStyle(Color.rmAccent)
                        Spacer()
                        Button("立即重启") { state.restartApp() }
                            .buttonStyle(RMGhostButtonStyle())
                    }
                    .padding(.top, 2)
                } else if let err = st.lastError, !err.isEmpty {
                    Text("最近检查：\(err)")
                        .font(.system(size: 10)).foregroundStyle(Color.red)
                        .padding(.top, 2)
                } else if let latest = st.latestVersion, !latest.isEmpty {
                    Text("签名源最新版本：v\(latest)（当前 v\(st.currentVersion ?? state.catalog.coreVersion)）")
                        .font(.system(size: 10)).foregroundStyle(Color.rmSecondary)
                        .padding(.top, 2)
                }
            }
        }
    }

    // 重启操作统一走 AppState.restartApp()

    private var downloadCard: some View {
        card("下载") {
            row("保存目录") {
                HStack(spacing: 6) {
                    TextField("保存目录", text: $downloadDirDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 10))
                        .frame(width: 175)
                        .help(state.downloadSettings.downloadDir)
                    Button(L10n.t("选择…")) {
                        chooseDownloadDirectory()
                    }
                    .buttonStyle(RMGhostButtonStyle())
                    .help("选择下载保存目录")
                    Button("保存") {
                        let path = downloadDirDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        let finalPath = path.isEmpty ? AppPaths.defaultDownloadDirectory() : path
                        downloadDirDraft = finalPath
                        state.mutateDownloadSettings { $0.downloadDir = finalPath }
                        state.showNotice(L10n.format("下载目录已保存：%@", finalPath), seconds: 2.5)
                    }
                    .buttonStyle(RMGhostButtonStyle())
                    Button("打开") {
                        let path = state.downloadSettings.downloadDir
                        if !path.isEmpty {
                            try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(URL(fileURLWithPath: path))
                        }
                    }
                    .buttonStyle(RMGhostButtonStyle())
                }
            }
            divider()
            row("按剧集自动分目录") {
                Toggle("", isOn: Binding(
                    get: { state.downloadSettings.createSeriesSubdir },
                    set: { v in state.mutateDownloadSettings { $0.createSeriesSubdir = v } }
                )).labelsHidden().toggleStyle(.switch).tint(Color.rmAccent)
            }
            divider()
            row("同时下载数 / 单任务线程数") {
                HStack(spacing: 8) {
                    Picker("", selection: Binding(
                        get: { state.downloadSettings.maxConcurrent },
                        set: { v in state.mutateDownloadSettings { $0.maxConcurrent = v } }
                    )) {
                        ForEach(1...4, id: \.self) { n in Text("\(n)").tag(n) }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 52)
                    Picker("", selection: Binding(
                        get: { state.downloadSettings.threadsPerTask },
                        set: { v in state.mutateDownloadSettings { $0.threadsPerTask = v } }
                    )) {
                        ForEach(1...8, id: \.self) { n in Text("\(n)").tag(n) }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 52)
                }
            }
            divider()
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
                .labelsHidden().pickerStyle(.menu).frame(width: 110)
            }
            divider()
            row("启动时自动恢复", subtitle: "继续上次未完成的下载任务") {
                Toggle("", isOn: Binding(
                    get: { state.downloadSettings.autoResumeOnStart },
                    set: { v in state.mutateDownloadSettings { $0.autoResumeOnStart = v } }
                )).labelsHidden().toggleStyle(.switch).tint(Color.rmAccent)
            }
            divider()
            row("完成后通知", subtitle: "任务完成时发送系统通知") {
                Toggle("", isOn: Binding(
                    get: { state.downloadSettings.notifyOnComplete },
                    set: { v in state.mutateDownloadSettings { $0.notifyOnComplete = v } }
                )).labelsHidden().toggleStyle(.switch).tint(Color.rmAccent)
            }
            divider()
            row("失败自动重试", subtitle: "最多 \(state.downloadSettings.autoRetryCount) 次") {
                Picker("", selection: Binding(
                    get: { state.downloadSettings.autoRetryCount },
                    set: { v in state.mutateDownloadSettings { $0.autoRetryCount = v } }
                )) {
                    ForEach(0...5, id: \.self) { n in Text("\(n) 次").tag(n) }
                }
                .labelsHidden().pickerStyle(.menu).frame(width: 70)
            }
        }
    }

    private var sourcePolicyCard: some View {
        card("片源策略") {
            row("当前策略", subtitle: "Ed25519 签名 · 仅结构化 JSON · 6 小时检查") {
                Text("v\(state.sourcePolicyStatus.version) · \(state.sourcePolicyStatus.source)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.rmText)
            }
            divider()
            row("西饭入口", subtitle: state.sourcePolicyStatus.xifanBase) {
                EmptyView()
            }
            divider()
            row("河马入口", subtitle: state.sourcePolicyStatus.hemaBase) {
                EmptyView()
            }
            divider()
            row("策略地址", subtitle: "远程 source-policy.json（https）") {
                HStack(spacing: 6) {
                    TextField("https://…/source-policy.json", text: $sourcePolicyURLDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 10))
                        .frame(width: 150)
                    Button("保存") {
                        state.saveSourcePolicyURL(sourcePolicyURLDraft)
                        state.showNotice("片源策略地址已保存")
                    }
                    .buttonStyle(RMGhostButtonStyle())
                    Button(state.sourcePolicyBusy ? "检查中…" : "立即检查") {
                        Task { await state.checkSourcePolicy() }
                    }
                    .buttonStyle(RMGhostButtonStyle())
                    .disabled(state.sourcePolicyBusy)
                }
            }
            if let msg = state.sourcePolicyMessage {
                divider()
                Text(msg)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.rmSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let err = state.sourcePolicyStatus.lastError {
                Text("最近错误：\(err)")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            divider()
            row("回滚", subtitle: "回到上一版已签名策略") {
                Button("回滚") { state.rollbackSourcePolicy() }
                    .buttonStyle(RMGhostButtonStyle())
                    .disabled(!state.sourcePolicyStatus.canRollback)
            }
        }
    }

    private var appVersion: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v)（build \(b)）"
    }

    // 避免与 SwiftUI `$0` 闭包参数重名造成歧义的小工具
    private func now<T>(_ value: T, for keyPath: WritableKeyPath<DanmakuSettings, T>) -> DanmakuSettings {
        var s = state.danmakuSettings
        s[keyPath: keyPath] = value
        return s
    }
}

private extension Text {
    func fieldChip() -> some View {
        self.font(.system(size: 11)).foregroundStyle(Color.rmSecondary)
            .frame(width: 34, height: 26)
            .background(Color.rmSurface2, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.rmBorder, lineWidth: 1))
    }
}
