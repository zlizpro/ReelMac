import AppKit
import GuoDuoKit
import SwiftUI

// MARK: - 设置页：片源与更新

extension SettingsView {
    // MARK: - 片源与更新

    var sourcesPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            sourceCard
            softwareUpdateCard
            coreUpdateCard
        }
    }

    var sourceCard: some View {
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
                    row("导入签名策略", subtitle: "仅接受 Ed25519 签名 JSON") {
                        ghostButton("选择文件…") { state.importSourcePolicyFile() }
                            .disabled(state.sourcePolicyBusy)
                    }
                    divider()
                    row("导出当前策略", subtitle: "导出当前生效的签名策略包") {
                        ghostButton("导出…") { state.exportSourcePolicyFile() }
                    }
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

    var softwareUpdateCard: some View {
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

    var coreUpdateCard: some View {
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
}
