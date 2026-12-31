import AppKit
import GuoDuoKit
import SwiftUI

// MARK: - 设置页：外观与弹幕

extension SettingsView {
    // MARK: - 外观与弹幕

    var appearancePage: some View {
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

    var ambientPreview: some View {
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

    var danmakuPreview: some View {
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

    var themePreviewGrid: some View {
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

    func themePreviewBackground(_ mode: ThemeMode) -> Color {
        switch mode {
        case .system: return Color(white: 0.55)
        case .light: return Color(white: 0.88)
        case .dark: return Color(white: 0.11)
        case .timeBased: return Color(red: 0.22, green: 0.26, blue: 0.45)
        }
    }

    func themePreviewCard(_ mode: ThemeMode) -> Color {
        switch mode {
        case .system: return Color(white: 0.82)
        case .light: return Color.white
        case .dark: return Color(white: 0.2)
        case .timeBased: return Color(red: 0.34, green: 0.32, blue: 0.55)
        }
    }

    func themePreviewAccent(_ mode: ThemeMode) -> Color {
        mode == .system ? Color(white: 0.25) : Color.rmAccent
    }

    func now<T>(_ value: T, for keyPath: WritableKeyPath<DanmakuSettings, T>) -> DanmakuSettings {
        var s = state.danmakuSettings
        s[keyPath: keyPath] = value
        return s
    }
}
