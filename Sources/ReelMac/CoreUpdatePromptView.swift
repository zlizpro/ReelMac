import GuoDuoKit
import SwiftUI

/// Core 热更就绪弹窗：支持立即重启、稍后（取消自动重启倒计时）。
public struct CoreUpdatePromptView: View {
    @ObservedObject public var state: AppState
    public let status: CoreUpdateStatus

    public init(state: AppState, status: CoreUpdateStatus) {
        self.state = state
        self.status = status
    }

    private var version: String { status.readyVersion }

    public var body: some View {
        ZStack {
            Color.black.opacity(0.32).ignoresSafeArea()
                .onTapGesture { /* 必须点按钮，避免误触 */ }

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(Color.rmAccent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Core 热更已就绪")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.rmText)
                        Text("lvguo-core v\(version) 已下载完成，重启幕客后生效")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.rmSecondary)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    if let n = state.autoRestartCountdown {
                        HStack(spacing: 6) {
                            Image(systemName: "timer")
                                .foregroundStyle(Color.rmAccent)
                            Text("自动重启已开启：\(n) 秒后重启应用")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.rmAccent)
                        }
                        Text("点「稍后」可取消自动重启；之后可在「设置 → 更新」里手动重启或回滚。")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.rmSecondary)
                    } else {
                        Text(state.prefs.autoRestartOnCoreUpdate
                             ? "点击「立即重启」生效。"
                             : "自动重启已关闭，点击「立即重启」生效。")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.rmSecondary)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.rmSurface2, in: RoundedRectangle(cornerRadius: 8))

                HStack(spacing: 8) {
                    Spacer()
                    Button("稍后") { state.snoozeCoreUpdate() }
                        .buttonStyle(RMGhostButtonStyle())
                    Button("立即重启") { state.restartForCoreUpdate() }
                        .buttonStyle(RMPrimaryButtonStyle())
                }
            }
            .padding(20)
            .frame(width: 430)
            .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.rmBorder, lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
        }
    }
}
