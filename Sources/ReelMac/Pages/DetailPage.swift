import AppKit
import Combine
import GuoDuoKit
import SwiftUI

// MARK: - 占位页（预约 / 下载）

public struct PlaceholderPageView: View {
    @ObservedObject public var state: AppState
    public let title: String
    public let subtitle: String
    public let detail: String
    public let symbol: String

    public var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(Color.rmMuted)
            Text(subtitle).font(.system(size: 18, weight: .semibold)).foregroundStyle(Color.rmText)
            Text(detail).font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
                .multilineTextAlignment(.center).frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
        .background(Color.rmCanvas)
    }
}

// MARK: - 详情与选集

public struct SeriesDetailView: View {
    @ObservedObject public var state: AppState
    public let seriesID: String
    @State private var commentDraft = ""
    @State private var showEmojiPicker = false
    @State private var showDownloadOptions = false
    @State private var showAllComments = false
    @State private var showEpisodePicker = false
    @State private var replyTarget: CommentItem?
    @State private var replyDraft = ""

    private var loading: Bool { state.detail?.id != seriesID }

    private var episodeColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 7), count: 14)
    }

    private var resume: (episodeIndex: Int, positionMs: Int)? {
        // 当前播放器正在本剧时，优先用播放器当前分集/进度，避免历史记录滞后时续播按钮消失或指错集
        if state.engine.meta.seriesId == seriesID, state.nowPlayingEpisodeNo > 0 {
            switch state.engine.state {
            case .playing, .paused, .buffering, .loading:
                return (state.nowPlayingEpisodeNo, Int(max(0, state.engine.currentTime) * 1000))
            default: break
            }
        }
        if let r = state.store.resumePosition(seriesID), r.positionMs > 0 { return r }
        if let last = state.resumePrompt, last.seriesId == seriesID, last.episodeNumber > 0 {
            return (last.episodeNumber, Int(last.positionMs))
        }
        if let last = LastPlaybackStore.load(), last.seriesId == seriesID, last.episodeNumber > 0 {
            return (last.episodeNumber, Int(last.positionMs))
        }
        // 只要本地/官方历史里有本剧记录，即使接近片尾或进度为 0，也保留「续播当前集」入口
        if let w = state.store.watched(seriesID), w.episodeIndex > 0 {
            return (w.episodeIndex, max(0, w.positionMs))
        }
        return nil
    }

    private func resumeTimeText(_ ms: Int) -> String {
        let total = max(0, ms / 1000)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Button { state.goBack() } label: {                    Label("返回", systemImage: "chevron.left")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.rmText)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.rmBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)

                if let d = state.detail, d.id == seriesID {
                    detailContent(d)
                } else if loading {
                    ProgressView("正在加载详情…").frame(maxWidth: .infinity).padding(.vertical, 80)
                } else {
                    Text("没有找到详情").foregroundStyle(Color.rmSecondary).padding(.vertical, 40)
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 34)
        }
        .background(Color.rmCanvas)
        .task(id: seriesID) {
            if state.detail?.id != seriesID {
                await state.openSeries(id: seriesID)
            }
            if state.isLoggedIn { state.loadReservations() }
        }
        .sheet(item: $replyTarget) { target in
            VStack(alignment: .leading, spacing: 12) {
                Text("回复 \(target.user ?? "观众")").font(.system(size: 15, weight: .semibold))
                TextField("写回复…", text: $replyDraft)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("取消") { replyTarget = nil }
                        .buttonStyle(RMGhostButtonStyle())
                    Button("发送回复") {
                        state.replyToComment(commentId: target.id, text: replyDraft)
                        replyTarget = nil
                    }
                    .buttonStyle(RMPrimaryButtonStyle())
                    .disabled(replyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(18)
            .frame(width: 420)
        }
        .sheet(isPresented: $showEpisodePicker) {
            if let d = state.detail, d.id == seriesID {
                EpisodeDownloadPickerView(detail: d) { eps in
                    state.addDownload(detail: d, episodes: eps)
                }
            }
        }
    }

    @ViewBuilder
    private func detailContent(_ d: Detail) -> some View {
        HStack(alignment: .top, spacing: 24) {
            RMCover(urlString: d.cover, title: d.title, cornerRadius: 12)
                .frame(width: 196, height: 268)
                .shadow(color: .black.opacity(0.17), radius: 13, y: 8)

            VStack(alignment: .leading, spacing: 10) {
                Text(d.title)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(Color.rmText)

                HStack(spacing: 8) {
                    Text("新剧")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.rmAccent)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color.rmAccentSoft, in: RoundedRectangle(cornerRadius: 4))
                    Text("全 \(d.episodeCount) 集")
                    if let plays = d.plays, plays > 0 { Text("· \(formatPlays(plays))") }
                    if let r = d.rating, !r.isEmpty { Text("· 评分 \(r)") }
                    if let tag = d.tag, !tag.isEmpty { Text("· \(tag)") }
                    if let reserved = state.upcomingReservations.first(where: { $0.seriesId == d.id }),
                       let pub = reserved.publishText, !pub.isEmpty {
                        Text("· \(pub)")
                    }
                }
                .font(.system(size: 12))
                .foregroundStyle(Color.rmSecondary)

                Text(d.intro ?? "")
                    .font(.system(size: 12))
                    .lineSpacing(4)
                    .foregroundStyle(Color.rmSecondary)
                    .lineLimit(4)
                    .frame(maxWidth: 700, alignment: .leading)

                if let actors = d.actors, !actors.isEmpty {
                    Text("主演：\(actors.prefix(4).joined(separator: " / "))")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.rmSecondary)
                } else if let cast = d.cast, !cast.isEmpty {
                    Text("主演：\(cast.prefix(4).compactMap { $0.name }.joined(separator: " / "))")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.rmSecondary)
                }

                if state.isPlayerDetached, state.playbackDetail?.id == d.id {
                    HStack(spacing: 10) {
                        Image(systemName: "play.rectangle.fill")
                        Text("独立播放器中正在播放 · 第 \(state.nowPlayingEpisodeNo) 集")
                            .font(.system(size: 12, weight: .semibold))
                        Button("显示播放器") { state.focusPlayerWindow() }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Color.rmSurface, in: Capsule())
                            .overlay(Capsule().stroke(Color.rmAccent.opacity(0.35), lineWidth: 1))
                    }
                    .foregroundStyle(Color.rmAccentStrong)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Color.rmAccentSoft, in: RoundedRectangle(cornerRadius: 8))
                }

                HStack(spacing: 9) {
                    if let firstPlayable = d.episodes.firstIndex(where: { $0.locked != true }) {
                        Button {
                            state.playEpisode(firstPlayable, startAtMs: 0)
                        } label: {
                            Label("播放第 \(d.episodes[firstPlayable].index) 集", systemImage: "play.fill")
                        }
                        .buttonStyle(RMPrimaryButtonStyle())

                        if let resume, resume.episodeIndex > 0,
                           let resumeIndex = d.episodes.firstIndex(where: {
                               $0.index == resume.episodeIndex && $0.locked != true
                           }) {
                            Button {
                                state.playEpisode(resumeIndex, startAtMs: Int64(resume.positionMs))
                            } label: {
                                Label("续播第 \(resume.episodeIndex) 集 · \(resumeTimeText(resume.positionMs))", systemImage: "clock.arrow.circlepath")
                            }
                            .buttonStyle(RMGhostButtonStyle())
                        } else if let resume, resume.episodeIndex > 0,
                                  d.episodes.contains(where: { $0.index == resume.episodeIndex && $0.locked == true }) {
                            Text("上次看到第 \(resume.episodeIndex) 集（当前不可免费播放）")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.rmMuted)
                        }
                    } else if OtherSources.isOther(d.id) || !d.episodes.isEmpty {
                        Text("暂无可免费播放的分集")
                            .font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
                    } else if state.isReserved(d.id) {
                        Button {
                            state.setReservation(seriesId: d.id, add: false)
                        } label: {
                            Label("已预约", systemImage: "checkmark.circle.fill")
                        }
                        .buttonStyle(RMGhostButtonStyle())
                    } else {
                        Button {
                            state.setReservation(seriesId: d.id, add: true)
                        } label: {
                            Label("预约上线", systemImage: "calendar.badge.plus")
                        }
                        .buttonStyle(RMPrimaryButtonStyle())
                    }

                    Button {
                        state.toggleFavorite(d.id)
                    } label: {
                        Label(state.store.isFavorite(d.id) ? "已收藏" : "收藏",
                              systemImage: state.store.isFavorite(d.id) ? "heart.fill" : "heart")
                    }
                    .buttonStyle(RMGhostButtonStyle())

                    if !OtherSources.isOther(d.id) && !d.episodes.isEmpty {
                        Button {
                            showDownloadOptions = true
                        } label: {
                            Label("下载剧集", systemImage: "arrow.down.circle")
                        }
                        .buttonStyle(RMGhostButtonStyle())
                        .confirmationDialog("下载剧集", isPresented: $showDownloadOptions, titleVisibility: .visible) {
                            Button("下载整部剧（\(d.episodes.count) 集）") {
                                state.addDownload(detail: d, episodes: d.episodes)
                            }
                            if d.episodes.count > 10 {
                                Button("下载前 10 集") {
                                    state.addDownload(detail: d, episodes: Array(d.episodes.prefix(10)))
                                }
                            }
                            Button("选择集数…") {
                                showEpisodePicker = true
                            }
                            Button("取消", role: .cancel) {}
                        }
                    }
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        if !state.seasons.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("选集")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.rmText)
                HStack(spacing: 7) {
                    ForEach(state.seasons) { s in
                        let isOn = s.id == d.id || (s.current == true && d.id == state.detail?.id && state.seasons.count == 1)
                        Button {
                            Task { await state.openSeries(id: s.id) }
                        } label: {
                            Text("第 \(s.number ?? 1) 季\(s.title.map { " · \($0)" } ?? "")")
                                .font(.system(size: 11, weight: isOn ? .semibold : .regular))
                                .foregroundStyle(isOn ? Color.rmAccentStrong : Color.rmSecondary)
                                .padding(.horizontal, 11).padding(.vertical, 5)
                                .background(isOn ? Color.rmAccentSoft : Color.rmSurface, in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6)
                                    .stroke(isOn ? Color.rmAccent : Color.rmBorder, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }

        if !d.episodes.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("选集 \(d.episodeCount) 集")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.rmText)
                LazyVGrid(columns: episodeColumns, spacing: 7) {
                    ForEach(d.episodes) { ep in
                        let locked = ep.locked == true
                        let position = d.episodes.firstIndex(where: { $0.vid == ep.vid }) ?? (ep.index - 1)
                        let current = !locked && state.detail?.id == d.id && state.engine.meta.episodeIndex == position
                        let watched = (state.store.watched(d.id)?.episodeIndex ?? 0) >= ep.index
                        Button {
                            if locked {
                                state.showNotice("第 \(ep.index) 集当前锁定，请前往官方平台观看")
                            } else {
                                state.playEpisode(position)
                            }
                        } label: {
                            HStack(spacing: 2) {
                                if locked {
                                    Image(systemName: "lock.fill")
                                        .font(.system(size: 8, weight: .semibold))
                                }
                                Text("\(ep.index)")
                            }
                            .font(.system(size: 11, weight: current ? .semibold : .regular))
                            .foregroundStyle(current ? .white : ((watched || locked) ? Color.rmMuted : Color.rmText))
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .background(current ? Color.rmAccent : (watched ? Color.rmSurface2 : Color.rmSurface),
                                        in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6)
                                .stroke(current ? Color.clear : Color.rmBorder, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("热门评论 \(state.commentsTotal ?? state.comments.count) 条")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.rmText)
                Spacer()
                if state.comments.count > 3 {
                    Button(showAllComments ? "收起" : "展开全部 \(state.commentsTotal ?? state.comments.count) 条") {
                        showAllComments.toggle()
                    }
                    .buttonStyle(RMGhostButtonStyle())
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                let visible = showAllComments ? Array(state.comments) : Array(state.comments.prefix(3))
                ForEach(visible) { c in
                    HStack(alignment: .top, spacing: 10) {
                        Text(String((c.user ?? "观").prefix(1)))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.rmMuted)
                            .frame(width: 24, height: 24)
                            .background(Color.rmSurface2, in: Circle())
                            .overlay(Circle().stroke(Color.rmBorder, lineWidth: 1))
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(c.user ?? "观众").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.rmText)
                                if let score = c.score, !score.isEmpty {
                                    Text("评分 \(score)").font(.system(size: 10)).foregroundStyle(Color.rmMuted)
                                }
                                if let likes = c.likes, likes > 0 {
                                    Text("\(likes) 赞").font(.system(size: 10)).foregroundStyle(Color.rmMuted)
                                }
                                if let ts = c.createdAt, ts > 0 {
                                    Text(commentDateText(ts)).font(.system(size: 10)).foregroundStyle(Color.rmMuted)
                                }
                            }
                            Text(CommentEmoji.render(c.text ?? "")).font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
                            HStack(spacing: 12) {
                                Button {
                                    state.toggleCommentLike(commentId: c.id, currentlyLiked: c.liked ?? false)
                                } label: {
                                    Label("\(c.likes ?? 0)", systemImage: (c.liked == true) ? "heart.fill" : "heart")
                                        .font(.system(size: 10))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle((c.liked == true) ? Color.red : Color.rmMuted)
                                .disabled(!state.isLoggedIn || OtherSources.isOther(d.id))
                                Button {
                                    replyTarget = c
                                    replyDraft = ""
                                } label: {
                                    Label("回复", systemImage: "arrowshape.turn.up.left")
                                        .font(.system(size: 10))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.rmMuted)
                                .disabled(!state.isLoggedIn || OtherSources.isOther(d.id))
                                if let rc = c.replyCount, rc > 0 {
                                    Text("\(rc) 条回复").font(.system(size: 10)).foregroundStyle(Color.rmMuted)
                                }
                            }
                            .padding(.top, 2)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 8)
                    if c.id != visible.last?.id {
                        Rectangle().fill(Color.rmBorder).frame(height: 1)
                    }
                }
                if state.commentsHasMore {
                    HStack {
                        Spacer()
                        Button(state.commentsLoadingMore ? "加载中…" : "加载更多评论") {
                            state.loadMoreComments()
                        }
                        .buttonStyle(RMGhostButtonStyle())
                        .disabled(state.commentsLoadingMore)
                        Spacer()
                    }
                    .padding(.top, 8)
                }
                let commentsDisabled = !state.isLoggedIn || OtherSources.isOther(d.id)
                HStack(spacing: 8) {
                    Button {
                        showEmojiPicker.toggle()
                    } label: {
                        Text("😀").font(.system(size: 17))
                            .frame(width: 30, height: 30)
                            .background(Color.rmSurface2, in: RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.rmBorder, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(commentsDisabled)
                    .help("插入表情")
                    .popover(isPresented: $showEmojiPicker) {
                        EmojiPickerView { token in
                            commentDraft += token
                            showEmojiPicker = false
                        }
                    }

                    TextField(OtherSources.isOther(d.id) ? "当前片源暂不支持评论"
                              : (state.isLoggedIn ? "写评论…" : "登录后可发表评论"),
                              text: $commentDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.rmText)
                        .padding(.horizontal, 10).frame(height: 32)
                        .background(Color.rmSurface2, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.rmBorder, lineWidth: 1))
                        .disabled(commentsDisabled)
                    Button("发送") {
                        let text = commentDraft
                        commentDraft = ""
                        showEmojiPicker = false
                        state.sendComment(text)
                    }
                    .buttonStyle(RMPrimaryButtonStyle())
                    .disabled(commentsDisabled)
                }
                .padding(.top, 10)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .frame(maxWidth: 760, alignment: .leading)
            .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.rmBorder, lineWidth: 1))
        }
    }

    private func commentDateText(_ ts: Int64) -> String {
        let seconds = ts > 10_000_000_000 ? Double(ts) / 1000 : Double(ts)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date(timeIntervalSince1970: seconds))
    }

    private func formatPlays(_ p: Int64) -> String {
        if p >= 100_000_000 { return String(format: "%.1f亿次播放", Double(p) / 100_000_000) }
        if p >= 10_000 { return String(format: "%.1f万次播放", Double(p) / 10_000) }
        return "\(p)次播放"
    }
}
