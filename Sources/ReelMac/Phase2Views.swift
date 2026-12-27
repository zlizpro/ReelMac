import AppKit
import GuoDuoKit
import SwiftUI

// MARK: - 首次使用须知（Phase 2）

public struct UsageConsentView: View {
    @ObservedObject public var state: AppState

    public init(state: AppState) { self.state = state }

    public var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                Text("使用须知")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Color.rmText)
                ScrollView {
                    Text("本软件仅供个人学习、技术研究与交流使用。请遵守适用的法律法规，尊重著作权及其他合法权益；未经授权，不得复制、传播或以其他方式使用受保护的内容，不得利用本软件从事任何违法、侵权活动。\n\n继续使用前，请阅读并同意上述说明。")
                        .font(.system(size: 14))
                        .lineSpacing(6)
                        .foregroundStyle(Color.rmSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 16)
                }
                .frame(maxHeight: 180)
                HStack(spacing: 12) {
                    Spacer()
                    Button("不同意并退出") {
                        NSApp.terminate(nil)
                    }
                    .buttonStyle(RMGhostButtonStyle())
                    Button("同意并继续") {
                        state.updatePrefs { $0.usageConsent = true }
                        Task { await state.start() }
                    }
                    .buttonStyle(RMPrimaryButtonStyle())
                }
                .padding(.top, 22)
            }
            .padding(28)
            .frame(width: 520, alignment: .leading)
            .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.rmBorder, lineWidth: 1))
            .shadow(color: .black.opacity(0.28), radius: 30, y: 16)
        }
    }
}

// MARK: - 强制休息全局安静屏（Phase 2）

public struct RestModeView: View {
    @ObservedObject public var state: AppState

    public init(state: AppState) { self.state = state }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "moon.stars.fill")
                    .font(.system(size: 42, weight: .light))
                    .foregroundStyle(Color.white.opacity(0.85))
                Text("休息时段")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                TimelineView(.periodic(from: Date(), by: 1)) { context in
                    let until = WatchCare.shared.restEndsAt(prefs: state.prefs, now: context.date)
                    let secs = max(0, Int(until?.timeIntervalSince(context.date) ?? 0))
                    Text("距离休息结束还剩 \(String(format: "%02d:%02d", secs / 60, secs % 60))")
                        .font(.system(size: 14).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.72))
                }
                Text("已暂停播放，休息结束后可继续使用")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .padding(.top, 4)
            }
        }
        .onAppear { state.engine.pause() }
    }
}

// MARK: - 评论表情面板（53 表情，token 写入 [name]）

struct EmojiPickerView: View {
    let onPick: (String) -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 8)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("评论表情").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.rmText)
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(CommentEmoji.items) { item in
                    Button {
                        onPick("[\(item.id)]")
                    } label: {
                        Text(item.emoji)
                            .font(.system(size: 19))
                            .frame(width: 32, height: 32)
                            .background(Color.rmSurface2, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help(item.id)
                }
            }
        }
        .padding(12)
        .frame(width: 320)
        .background(Color.rmSurface)
    }
}
