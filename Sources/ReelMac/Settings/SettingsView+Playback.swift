import AppKit
import GuoDuoKit
import SwiftUI

// MARK: - 设置页：播放

extension SettingsView {
    // MARK: - 播放

    var playbackPage: some View {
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

    var shortcutsSheet: some View {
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
}
