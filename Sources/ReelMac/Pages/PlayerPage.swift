import AppKit
import Combine
import GuoDuoKit
import SwiftUI

// MARK: - 播放容器（玻璃菜单 + 关怀提示）

public struct DetachedPlayerPlaceholder: View {
    @ObservedObject public var state: AppState

    public init(state: AppState) { self.state = state }

    public var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "rectangle.on.rectangle.angled")
                .font(.system(size: 42, weight: .regular))
                .foregroundStyle(Color.rmAccent)
            Text("正在独立播放器中播放")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.rmText)
            if let d = state.detail {
                Text("\(d.title) · 第 \(state.currentEpisodeLabel) 集")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.rmSecondary)
            }
            HStack(spacing: 10) {
                Button("收回播放器") { state.attachPlayer() }
                    .buttonStyle(RMPrimaryButtonStyle())
                Button("返回详情") { state.goBack() }
                    .buttonStyle(RMGhostButtonStyle())
            }
            .padding(.top, 4)
            Text("关闭主窗口不会中断独立播放器；⌘Q 退出应用会结束播放。")
                .font(.system(size: 10))
                .foregroundStyle(Color.rmMuted)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.rmCanvas)
    }
}

public struct PlayerContainerView: View {
    @ObservedObject public var state: AppState
    public var inIndependentWindow: Bool = false
    @Environment(\.openWindow) private var openWindow
    @State private var glassShowing = false
    @State private var showDiagnostics = false

    public init(state: AppState, inIndependentWindow: Bool = false) {
        self.state = state
        self.inIndependentWindow = inIndependentWindow
    }

    private func detachPlayer() {
        guard !inIndependentWindow, !state.isPlayerDetached else { return }
        let seriesId = state.playbackDetail?.id ?? state.detail?.id ?? state.engine.meta.seriesId
        state.syncMenuConfig()
        state.autoDetachedCompact = false
        state.isPlayerDetached = true
        state.path = seriesId.isEmpty ? [] : [.detail(seriesId)]
        openWindow(id: "player")
    }

    private var playerTitle: String {
        let name = state.playbackDetail?.title ?? state.detail?.title ?? ""
        let epText = L10n.format("第 %@ 集", state.currentEpisodeLabel)
        if state.prefs.mergeEpisodes, let plan = state.mergedPlan, plan.totalDuration > 0 {
            return "\(name) · " + L10n.format("合集 %d 集", plan.episodeNumbers.count) + " · " + epText
        }
        return "\(name) · " + epText
    }

    private var mergedUIEnabled: Bool {
        guard state.prefs.mergeEpisodes, let plan = state.mergedPlan, plan.totalDuration > 0 else { return false }
        let id = state.playbackDetail?.id ?? state.detail?.id ?? ""
        return plan.seriesId == id
    }

    public var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            PlayerView(
                engine: state.engine,
                title: playerTitle,
                coverURL: state.playbackDetail?.cover ?? state.detail?.cover,
                danmakuItems: state.danmaku,
                gears: state.gears,
                ambientLevel: state.prefs.ambientLevel,
                danmakuSettings: state.danmakuSettings,
                onSelectGear: { state.selectGear($0) },
                onSelectSpeed: { state.setSpeed($0) },
                onPrev: state.engine.meta.episodeIndex > 0
                    ? { state.playEpisode(state.engine.meta.episodeIndex - 1, usePlaybackContext: true) } : nil,
                onNext: state.engine.meta.episodeIndex + 1 < ((state.playbackDetail ?? state.detail)?.episodes.count ?? 0)
                    ? { state.playEpisode(state.engine.meta.episodeIndex + 1, usePlaybackContext: true) } : nil,
                onBack: { state.goBack() },
                onRevealMenu: {
                    if glassShowing {
                        glassShowing = false
                    } else {
                        glassShowing = true
                        state.syncMenuConfig()
                    }
                },
                onShowDiagnostics: { showDiagnostics = true },
                onRetry: { state.retryCurrentPlayback() },
                onDetach: inIndependentWindow ? nil : { detachPlayer() },
                onAttach: inIndependentWindow ? { state.attachPlayer() } : nil,
                isAlwaysOnTop: state.playerWindowAlwaysOnTop,
                onToggleAlwaysOnTop: inIndependentWindow
                    ? { state.playerWindowAlwaysOnTop.toggle() } : nil,
                videoFitMode: state.prefs.videoFitMode,
                videoRotation: state.prefs.videoRotation,
                onSelectFit: { v in
                    state.updatePrefs { $0.videoFitMode = v }
                    state.syncMenuConfig()
                },
                onRotate: { v in
                    state.updatePrefs { $0.videoRotation = v }
                    state.syncMenuConfig()
                },
                onScreenshot: { state.captureScreenshot() },
                mergedEnabled: mergedUIEnabled,
                mergedTotalDuration: state.mergedTotalDuration,
                mergedCurrentTime: state.mergedCurrentTime,
                mergedEpisodeCount: state.mergedEpisodeCount,
                onSeekMerged: { state.seekMerged(to: $0) },
                compactControls: state.autoDetachedCompact
            )
            .onReceive(NotificationCenter.default.publisher(for: .guoduoRequestDetachPlayer)) { _ in
                if !inIndependentWindow { detachPlayer() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .guoduoToggleAutoplay)) { _ in
                let next = !state.prefs.autoplayNext
                state.updatePrefs { $0.autoplayNext = next }
                state.syncMenuConfig()
                state.showNotice(next ? "已开启自动连播" : "已关闭自动连播", seconds: 1.5)
            }

            if state.lightsOff {
                Color.black.opacity(0.72)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        state.lightsOff = false
                        state.syncMenuConfig()
                    }
                    .transition(.opacity)
            }

            GlassMenu(isShowing: $glassShowing, config: $state.menuConfig)
                .onSelectEpisode { state.playEpisode($0, usePlaybackContext: true) }
                .onSelectSpeed { state.setSpeed($0) }
                .onSpeedLock { on in state.updatePrefs { $0.speedLocked = on } }
                .onSelectGear { state.selectGear($0) }
                .onDanmakuSettings { state.updateDanmakuSettings($0) }
                .onToggleFavorite {
                    if let id = state.playbackDetail?.id ?? state.detail?.id { state.toggleFavorite(id) }
                    state.syncMenuConfig()
                }
                .onToggleAutoplay { on in state.updatePrefs { $0.autoplayNext = on } }
                .onAmbientLevel { v in state.updatePrefs { $0.ambientLevel = v } }
                .onClockMode { v in state.updatePrefs { $0.clockMode = v } }
                .onSendComment { state.sendComment($0) }
                .onSendDanmaku { state.sendDanmaku($0) }
                .onShowRemoteQR {
                    RemoteQRWindowController.shared.show(state: state)
                }
                .onShowDetail {
                    state.engine.pause()
                    state.isPlayerDetached = false
                    let id = state.playbackDetail?.id ?? state.detail?.id ?? ""
                    state.path = [.detail(id)]
                }
                .onSkipSettings { intro, outro in state.updateSkipSettings(intro: intro, outro: outro) }
                .onVideoFitMode { v in
                    state.updatePrefs { $0.videoFitMode = v }
                    state.syncMenuConfig()
                }
                .onVideoRotation { v in
                    state.updatePrefs { $0.videoRotation = v }
                    state.syncMenuConfig()
                }
                .onToggleLightsOff { on in
                    state.lightsOff = on
                    state.syncMenuConfig()
                }
                .onToggleMergeEpisodes { on in state.setMergeEpisodes(on) }
                .padding(.top, 46)
                .onChange(of: glassShowing) { showing in state.glassMenuOpen = showing }
                .onDisappear { state.glassMenuOpen = false }

            VStack(spacing: 8) {
                if let msg = state.careMessage {
                    Text(msg).font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.top, 56)
                } else if state.prefs.clockMode == 1 {
                    Text(WatchCare.clockText()).font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(.black.opacity(0.35), in: Capsule())
                        .padding(.top, 56)
                } else if let clock = state.clockOverlay {
                    Text(clock).font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(.black.opacity(0.35), in: Capsule())
                        .padding(.top, 56)
                }
                if let left = state.restSecondsLeft, left <= state.prefs.restWarnSeconds {
                    Text("\(left) 秒后进入休息时段").font(.caption)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 4)
                        .background(Color.orange.opacity(0.8), in: Capsule())
                }
                Spacer()
            }
            .allowsHitTesting(false)
        }
        .animation(.easeInOut(duration: 0.2), value: state.lightsOff)
        .onAppear { state.syncMenuConfig() }
        .sheet(isPresented: $showDiagnostics) {
            PlaybackDiagnosticsView(state: state)
        }
    }
}

private extension AppState {
    var currentEpisodeLabel: String {
        guard let d = playbackDetail ?? detail, engine.meta.episodeIndex < d.episodes.count else { return "1" }
        return "\(d.episodes[engine.meta.episodeIndex].index)"
    }
}
