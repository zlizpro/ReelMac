import AppKit
import GuoDuoKit
import SwiftUI

// MARK: - 设置页：下载

extension SettingsView {
    // MARK: - 下载

    var downloadsPage: some View {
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

    var diskFreeText: String {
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

    func chooseDownloadDirectory() {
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

    func openDownloadDirectory() {
        let path = state.downloadSettings.downloadDir
        if !path.isEmpty {
            try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        }
    }

    func useDefaultDownloadDirectory() {
        let path = AppPaths.defaultDownloadDirectory()
        state.mutateDownloadSettings { $0.downloadDir = path }
        state.showNotice(L10n.format("下载目录已保存：%@", path), seconds: 2.5)
    }
}
