import AppKit
import GuoDuoKit
import SwiftUI

/// 首次投屏的设备配对确认弹窗（防止陌生设备乱投）。
public struct CastPairPromptView: View {
    @ObservedObject public var state: AppState
    public var request: CastPairRequest

    public init(state: AppState, request: CastPairRequest) {
        self.state = state
        self.request = request
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Color.rmAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("投屏配对请求").font(.system(size: 17, weight: .bold))
                    Text("设备 \(request.ip) 请求投屏到幕客").font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
                }
            }
            Text("允许后会在幕客播放它的投屏内容，并记住这台设备；以后不需要再次确认。如非本人操作请拒绝。")
                .font(.system(size: 12))
                .foregroundStyle(Color.rmSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("拒绝") { state.resolveCastPairing(allow: false) }
                    .keyboardShortcut(.cancelAction)
                Button("允许并记住此设备") { state.resolveCastPairing(allow: true) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 380)
    }
}

/// 投屏播放覆盖层：复用现有 PlayerView，独立于短剧播放引擎。
public struct CastPlayerOverlay: View {
    @ObservedObject public var state: AppState

    public init(state: AppState) { self.state = state }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PlayerView(
                engine: state.castEngine,
                title: "投屏 · \(state.castDisplayTitle)",
                danmakuItems: [],
                gears: [],
                ambientLevel: 0,
                danmakuSettings: state.danmakuSettings,
                onBack: { state.stopCastPlayback() },
                backLabel: "停止投屏",
                onRetry: { state.retryCastPlayback() },
                videoFitMode: state.prefs.videoFitMode,
                videoRotation: state.prefs.videoRotation,
                onSelectFit: { mode in state.updatePrefs { $0.videoFitMode = mode } },
                onRotate: { deg in state.updatePrefs { $0.videoRotation = deg } }
            )
            VStack {
                HStack {
                    Spacer()
                    Label("DLNA 投屏 · 局域网", systemImage: "dot.radiowaves.left.and.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.black.opacity(0.45), in: Capsule())
                        .padding(.top, 14).padding(.trailing, 18)
                }
                Spacer()
            }
        }
    }
}
