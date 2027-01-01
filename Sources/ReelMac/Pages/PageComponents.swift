import AppKit
import Combine
import GuoDuoKit
import SwiftUI

// MARK: - 通用卡片

struct PosterCard: View {
    @ObservedObject var state: AppState
    let series: Series
    var rank: Int? = nil
    var width: CGFloat? = nil
    @State private var hovering = false

    private var subtitle: String {
        if let c = series.category, !c.isEmpty { return c }
        if !series.playText.isEmpty { return series.playText }
        return series.epText
    }

    var body: some View {
        Button {
            Task { await state.openSeries(id: series.id) }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .bottomTrailing) {
                    // 固定 3:4 画幅：不同来源封面比例不一致，不能用图片自身尺寸撑开卡片。
                    Color.clear
                        .aspectRatio(3 / 4, contentMode: .fit)
                        .overlay(
                            RMCover(urlString: series.cover, title: series.title, cornerRadius: 10)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    if let previewPlayer = state.preview.player,
                       state.preview.activeSeriesId == series.id {
                        ShelfPreviewLayerView(player: previewPlayer)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else if hovering {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.black.opacity(0.28))
                            VStack(spacing: 5) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 13))
                                    .frame(width: 34, height: 34)
                                    .background(Color.white.opacity(0.2), in: Circle())
                                    .overlay(Circle().stroke(Color.white.opacity(0.65), lineWidth: 1))
                                Text("1.2s 静音预览").font(.system(size: 10))
                            }
                            .foregroundStyle(.white)
                        }
                    }

                    if !series.epText.isEmpty {
                        Text(series.epText)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 4))
                            .padding(7)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let rank {
                        Text("\(rank)")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(minWidth: 22, minHeight: 22)
                            .padding(.horizontal, 4)
                            .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 6))
                            .padding(7)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if let src = OtherSources.sourceLabel(forSeriesID: series.id) {
                        Text(src)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Color.rmAccent.opacity(0.92), in: RoundedRectangle(cornerRadius: 4))
                            .padding(7)
                    }
                }
                .shadow(color: Color.black.opacity(hovering ? 0.18 : 0.10),
                        radius: hovering ? 12 : 5, x: 0, y: hovering ? 7 : 3)
                .scaleEffect(hovering ? 1.012 : 1)
                .animation(.easeOut(duration: 0.14), value: hovering)

                Text(series.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.rmText)
                    .lineLimit(1)
                    .frame(height: 17, alignment: .leading)
                Text(subtitle.isEmpty ? " " : subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.rmSecondary)
                    .lineLimit(1)
                    .frame(height: 14, alignment: .leading)
                    .opacity(subtitle.isEmpty ? 0 : 1)
            }
            .frame(width: width, alignment: .leading)
        }
        .buttonStyle(.plain)
        .onHover { on in
            hovering = on
            if on {
                state.schedulePreview(for: series)
            } else {
                state.preview.cancelIfCurrentOrPending(series.id)
            }
        }
        .onDisappear {
            state.preview.cancelIfCurrentOrPending(series.id)
        }
    }
}

struct RMVGRID {
    static let cards = Array(repeating: GridItem(.flexible(minimum: 120), spacing: 16), count: 5)
    static let adaptive = [GridItem(.adaptive(minimum: 148), spacing: 16)]
    static let episodes = Array(repeating: GridItem(.flexible(), spacing: 7), count: 14)
}

struct ContinueCard: View {
    @ObservedObject var state: AppState
    let item: ContinueItem

    private var progress: Double {
        let idx = Double(item.episodeIndex ?? 0)
        let total = Double(item.episodeCount ?? 0)
        guard total > 0 else { return 0 }
        return max(0.04, min(1, idx / total))
    }

    var body: some View {
        Button { play() } label: {
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .bottomLeading) {
                    RMCover(urlString: item.cover, title: item.title ?? "继续观看", cornerRadius: 8)
                        .frame(width: 218, height: 124)
                    LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .center, endPoint: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .frame(width: 218, height: 124)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.25))
                            Rectangle().fill(Color.rmAccent).frame(width: geo.size.width * progress)
                        }
                    }
                    .frame(width: 218, height: 3)
                    .offset(y: 0)
                    if let idx = item.episodeIndex, idx > 0 {
                        Text("第 \(idx) 集")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 4))
                            .padding(7)
                    }
                }
                .frame(width: 218, height: 124)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: Color.black.opacity(0.10), radius: 5, y: 3)

                Text(item.title ?? "继续观看")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.rmText).lineLimit(1)
                Text("已看第 \(item.episodeIndex ?? 1) 集 · 共 \(item.episodeCount ?? 0) 集")
                    .font(.system(size: 10)).foregroundStyle(Color.rmSecondary)
            }
            .frame(width: 218, alignment: .leading)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { state.prefetchDetailForContinue(item.seriesId) }
        }
    }

    private func play() {
        let id = item.seriesId
        let itemPos = Int64(item.positionMs ?? 0)
        let itemIdx = max(0, (item.episodeIndex ?? 1) - 1)
        Task {
            await state.openSeries(id: id, resumeAtMs: itemPos)
            guard state.detail?.id == id else { return }
            // 本地历史接近片尾时 resumePosition 会返回 nil，不能因此退回第 1 集；
            // 优先用历史记录，否则至少沿用卡片自己的分集和进度。
            if let resume = state.store.resumePosition(id), resume.episodeIndex > 0 {
                state.playEpisode(resume.episodeIndex - 1, startAtMs: Int64(resume.positionMs))
            } else {
                state.playEpisode(itemIdx, startAtMs: itemPos)
            }
        }
    }
}

func pageHeader(_ title: String, subtitle: String? = nil) -> some View {
    HStack(alignment: .lastTextBaseline, spacing: 12) {
        Text(title).font(.system(size: 26, weight: .bold)).foregroundStyle(Color.rmText)
        if let subtitle {
            Text(subtitle).font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
        }
        Spacer()
    }
}

func rowHeader(_ title: String, actionTitle: String = "查看全部 ›", action: @escaping () -> Void) -> some View {
    HStack {
        Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.rmText)
        Spacer()
        Button(actionTitle) { action() }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(Color.rmSecondary)
    }
}
