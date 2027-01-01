import AppKit
import GuoDuoKit
import SwiftUI

// MARK: - 设置页：关于与高级

extension SettingsView {
    // MARK: - 关于与高级

    var aboutPage: some View {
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
                row("云端同步", subtitle: {
                    if state.pendingSyncCount > 0 {
                        let extra = state.pendingSyncDetail.map { "（\($0)）" } ?? ""
                        return "待同步 \(state.pendingSyncCount) 条离线变更（收藏/历史/进度）\(extra)"
                    }
                    return "离线变更会自动同步，也可从官方重新拉取历史/收藏"
                }()) {
                    HStack(spacing: 6) {
                        ghostButton("立即同步") { state.syncPendingNow() }
                            .disabled(state.pendingSyncCount == 0)
                        ghostButton("从官方刷新") { state.refreshCloudLibraryNow() }
                    }
                }
                divider()
                row("数据备份", subtitle: "导出 / 导入本机收藏、观看历史和偏好设置") {
                    HStack(spacing: 6) {
                        ghostButton("导出备份…") { state.exportLibraryBackup() }
                        ghostButton("导入备份…") { state.importLibraryBackup() }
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

    func resetPreferences() {
        let consent = state.prefs.usageConsent
        var fresh = AppPreferences()
        fresh.usageConsent = consent
        state.updatePrefs { $0 = fresh }
        state.themeMode = ThemeMode(rawValue: fresh.themeMode) ?? .light
        state.showNotice("已恢复默认设置")
        restStartMinute = fresh.restStart
        restEndMinute = fresh.restEnd
    }

    var appVersion: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v)（build \(b)）"
    }
}
