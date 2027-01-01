import AppKit
import Combine
import GuoDuoKit
import SwiftUI

// MARK: - 我的预约

public struct ReservationsPageView: View {
    @ObservedObject public var state: AppState
    @State private var tab = 0   // 0 待上线 / 1 已上线

    private var items: [ReservationItem] {
        tab == 0 ? state.upcomingReservations : state.onlineReservations
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                pageHeader("预约", subtitle: "新季上线提醒 · 待上线 / 已上线")
                if !state.isLoggedIn {
                    VStack(spacing: 10) {
                        Image(systemName: "calendar.badge.clock")
                            .font(.system(size: 38, weight: .light)).foregroundStyle(Color.rmMuted)
                        Text("登录后可查看预约上线提醒")
                            .font(.system(size: 14, weight: .medium)).foregroundStyle(Color.rmText)
                        Button("登录") { state.path = [.login] }
                            .buttonStyle(RMPrimaryButtonStyle())
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 60)
                } else {
                    RMSegmentedControl(labels: ["待上线 \(state.upcomingReservations.count)",
                                                "已上线 \(state.onlineReservations.count)"],
                                       index: $tab)
                        .frame(maxWidth: 280, alignment: .leading)

                    if items.isEmpty {
                        Text(tab == 0 ? "还没有预约的待上线剧集" : "暂无已上线预约")
                            .font(.system(size: 13)).foregroundStyle(Color.rmSecondary)
                            .padding(.vertical, 40).frame(maxWidth: .infinity)
                    } else {
                        LazyVGrid(columns: RMVGRID.adaptive, alignment: .leading, spacing: 18) {
                            ForEach(items) { item in
                                Button {
                                    Task { await state.openSeries(id: item.seriesId) }
                                } label: {
                                    VStack(alignment: .leading, spacing: 7) {
                                        ZStack(alignment: .bottomTrailing) {
                                            RMCover(urlString: item.cover, title: item.title ?? "未上线剧集")
                                                .aspectRatio(3 / 4, contentMode: .fit)
                                            if let pub = item.publishText, !pub.isEmpty {
                                                Text(pub)
                                                    .font(.system(size: 10, weight: .medium))
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                                    .background(Color.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 4))
                                                    .padding(7)
                                            }
                                        }
                                        Text(item.title ?? "未命名")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(Color.rmText).lineLimit(1)
                                        if let cnt = item.episodeCount, cnt > 0 {
                                            Text("全 \(cnt) 集").font(.system(size: 10))
                                                .foregroundStyle(Color.rmSecondary)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 34)
        }
        .background(Color.rmCanvas)
        .task { state.loadReservations() }
    }
}

// MARK: - 收藏 / 历史

public enum LibraryKind {
    case favorites, history
}

public struct LibraryPageView: View {
    @ObservedObject public var state: AppState
    public let kind: LibraryKind

    private var items: [LibraryEntry] {
        kind == .favorites ? state.favorites : state.historyItems
    }

    private var title: String { kind == .favorites ? "收藏" : "历史" }
    private var subtitle: String {
        kind == .favorites ? "我的收藏 · 追剧列表" : "观看历史 · 继续上次进度"
    }
    private var emptyText: String {
        kind == .favorites ? "还没有收藏，在详情页点「收藏」即可加入" : "还没有观看记录"
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                pageHeader(title, subtitle: subtitle)
                if items.isEmpty {
                    Text(emptyText).font(.system(size: 13)).foregroundStyle(Color.rmSecondary)
                        .padding(.vertical, 50).frame(maxWidth: .infinity)
                } else {
                    LazyVGrid(columns: RMVGRID.adaptive, alignment: .leading, spacing: 18) {
                        ForEach(items) { e in
                            VStack(alignment: .leading, spacing: 7) {
                                ZStack(alignment: .topTrailing) {
                                    Button {
                                        Task {
                                            await state.openSeries(id: e.seriesId,
                                                                   resumeAtMs: Int64(e.positionMs))
                                        }
                                    } label: {
                                        ZStack(alignment: .bottomTrailing) {
                                            RMCover(urlString: e.cover.isEmpty ? nil : e.cover,
                                                    title: e.title.isEmpty ? "未命名" : e.title)
                                                .aspectRatio(3 / 4, contentMode: .fit)
                                            if e.episodeIndex > 0 {
                                                let total = max(0, e.positionMs / 1000)
                                                Text(e.positionMs > 0 ? "看到第 \(e.episodeIndex) 集 · \(String(format: "%d:%02d", total / 60, total % 60))" : "看到第 \(e.episodeIndex) 集")
                                                    .font(.system(size: 10, weight: .medium))
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                                    .background(Color.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 4))
                                                    .padding(7)
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)

                                    if kind == .history {
                                        Button {
                                            state.deleteHistory(e.seriesId)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 16))
                                                .foregroundStyle(Color.white, Color.black.opacity(0.55))
                                        }
                                        .buttonStyle(.plain)
                                        .padding(6)
                                        .help("移除观看记录")
                                    }
                                }
                                Text(e.title.isEmpty ? "未命名" : e.title)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color.rmText).lineLimit(1)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 34)
        }
        .background(Color.rmCanvas)
    }
}

// MARK: - 离线下载（Phase 3）

public struct DownloadsPageView: View {
    @ObservedObject public var state: AppState
    @State private var confirmDeleteCompleted = false

    private var activeCount: Int {
        state.downloadTasks.filter { ["queued", "downloading", "paused", "failed"].contains($0.status ?? "") }.count
    }
    private var completedCount: Int {
        state.downloadTasks.filter { $0.status == "completed" }.count
    }

    private var ownedSeries: [(id: String, title: String, count: Int)] {
        var map: [String: (String, Int)] = [:]
        for t in state.downloadTasks where t.status == "completed" {
            let id = t.seriesId ?? ""
            guard !id.isEmpty else { continue }
            let old = map[id] ?? (t.seriesTitle ?? id, 0)
            map[id] = (old.0, old.1 + 1)
        }
        return map.map { (id: $0.key, title: $0.value.0, count: $0.value.1) }
            .sorted { $0.title < $1.title }
    }

    private var mergeableSeries: [(id: String, title: String, count: Int)] {
        ownedSeries.filter { $0.count >= 2 }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                pageHeader("下载", subtitle: "离线缓存 · 断点续传 · 多线程下载")
                if state.downloadTasks.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 40, weight: .light)).foregroundStyle(Color.rmMuted)
                        Text("还没有下载任务")
                            .font(.system(size: 14, weight: .medium)).foregroundStyle(Color.rmText)
                        Text("在详情页点「下载剧集」即可加入缓存队列")
                            .font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 60)
                } else {
                    HStack(spacing: 10) {
                        Text("进行中 \(activeCount) · 已完成 \(completedCount)")
                            .font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
                        Spacer()
                        if activeCount > 0 {
                            Button("全部暂停") { state.downloadAction(id: "", action: "pause_all") }
                                .buttonStyle(RMGhostButtonStyle())
                            Button("全部继续") { state.downloadAction(id: "", action: "resume_all") }
                                .buttonStyle(RMGhostButtonStyle())
                        }
                        if completedCount > 0 {
                            Button("清理已完成") { state.downloadAction(id: "", action: "clear_completed") }
                                .buttonStyle(RMGhostButtonStyle())
                            Button("删除已完成文件") { confirmDeleteCompleted = true }
                                .buttonStyle(RMGhostButtonStyle())
                        }
                    }
                    if !ownedSeries.isEmpty {
                        HStack(spacing: 8) {
                            if !mergeableSeries.isEmpty {
                                Text("整剧合并").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.rmSecondary)
                                ForEach(mergeableSeries, id: \.id) { item in
                                    Button("合并 \(item.title)（\(item.count) 集）") {
                                        state.mergeDownloadSeries(seriesId: item.id, seriesTitle: item.title)
                                    }
                                    .buttonStyle(RMGhostButtonStyle())
                                }
                            }
                            Menu("导出 / 检查") {
                                Button("检查全部已下载剧集") {
                                    state.auditAllDownloads()
                                }
                                Divider()
                                ForEach(ownedSeries, id: \.id) { item in
                                    Button("导出《\(item.title)》弹幕/评论（\(item.count) 集）") {
                                        state.exportDownloadSidecars(seriesId: item.id, seriesTitle: item.title)
                                    }
                                    Button("检查《\(item.title)》缺失集/文件") {
                                        state.auditDownloadSeries(seriesId: item.id, seriesTitle: item.title)
                                    }
                                    Button("重新关联《\(item.title)》移动的文件") {
                                        state.relinkDownloadSeries(seriesId: item.id, seriesTitle: item.title)
                                    }
                                }
                            }
                            .menuStyle(.borderlessButton)
                            Spacer()
                        }
                    }
                    if let progress = state.mergeProgressText {
                        Text(progress)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.rmSecondary)
                    }
                    if let audit = state.downloadAuditText, !audit.isEmpty {
                        Text(audit)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.rmSecondary)
                            .textSelection(.enabled)
                    }
                    VStack(spacing: 0) {
                        ForEach(state.downloadTasks) { task in
                            downloadRow(task)
                            if task.id != state.downloadTasks.last?.id {
                                Rectangle().fill(Color.rmBorder.opacity(0.6)).frame(height: 1)
                            }
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 4)
                    .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.rmBorder, lineWidth: 1))
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 34)
        }
        .background(Color.rmCanvas)
        .confirmationDialog("删除已完成的下载文件？", isPresented: $confirmDeleteCompleted,
                            titleVisibility: .visible) {
            Button("删除已完成文件和任务", role: .destructive) { state.deleteCompletedDownloads() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会从磁盘删除已完成分集文件，无法恢复。")
        }
        .task {
            state.refreshDownloads()
            while !Task.isCancelled {
                let delay: UInt64 = state.downloadTasks.isEmpty ? 3_000_000_000 : 1_000_000_000
                try? await Task.sleep(nanoseconds: delay)
                state.refreshDownloads()
            }
        }
    }

    private func downloadRow(_ task: DownloadTaskItem) -> some View {
        HStack(spacing: 12) {
            RMCover(urlString: task.cover, title: task.seriesTitle ?? "下载", cornerRadius: 6)
                .frame(width: 42, height: 56)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text("\(task.seriesTitle ?? "未命名") · 第 \(task.episodeIndex ?? 0) 集")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.rmText)
                        .lineLimit(1)
                    if let d = task.definition, !d.isEmpty {
                        Text(d.uppercased()).font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Color.rmSecondary)
                    }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.rmSurface2)
                        Capsule().fill(task.status == "failed" ? Color.red.opacity(0.7) : Color.rmAccent)
                            .frame(width: max(0, geo.size.width * task.progress))
                    }
                }
                .frame(height: 4)
                HStack(spacing: 8) {
                    Text(task.statusLabel)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(task.status == "failed" ? Color.red : Color.rmSecondary)
                    Text("\(fmt(task.downloadedBytes ?? 0)) / \(fmt(task.totalBytes ?? 0))")
                        .font(.system(size: 10).monospacedDigit()).foregroundStyle(Color.rmMuted)
                    if (task.status == "downloading" || task.status == "queued"), (task.speedBytesPerSec ?? 0) > 0 {
                        Text("\(fmt(task.speedBytesPerSec ?? 0))/s")
                            .font(.system(size: 10).monospacedDigit()).foregroundStyle(Color.rmSecondary)
                    }
                    if let err = task.error, !err.isEmpty {
                        Text(err).font(.system(size: 10)).foregroundStyle(Color.red).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                switch task.status ?? "" {
                case "queued", "downloading":
                    Button("暂停") { state.downloadAction(id: task.id, action: "pause") }
                        .buttonStyle(RMGhostButtonStyle())
                case "paused", "failed":
                    Button("继续") { state.downloadAction(id: task.id, action: "resume") }
                        .buttonStyle(RMGhostButtonStyle())
                case "completed":
                    Button("打开") { state.openDownloadFolder(id: task.id) }
                        .buttonStyle(RMGhostButtonStyle())
                default:
                    EmptyView()
                }
                Button("删除") { state.deleteDownload(id: task.id) }
                    .buttonStyle(RMGhostButtonStyle())
            }
        }
        .padding(.vertical, 8)
    }

    private func fmt(_ bytes: Int64) -> String {
        if bytes >= 1_073_741_824 { return String(format: "%.1f GB", Double(bytes) / 1_073_741_824) }
        if bytes >= 1_048_576 { return String(format: "%.1f MB", Double(bytes) / 1_048_576) }
        if bytes >= 1024 { return String(format: "%.0f KB", Double(bytes) / 1024) }
        return "\(bytes) B"
    }
}

struct EpisodeDownloadPickerView: View {
    let detail: Detail
    let onAdd: ([DetailEpisode]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<Int>

    init(detail: Detail, onAdd: @escaping ([DetailEpisode]) -> Void) {
        self.detail = detail
        self.onAdd = onAdd
        _selected = State(initialValue: Set(detail.episodes.prefix(10).map { $0.index }))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("选择下载集数").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.rmText)
                Spacer()
                Button("全选") { selected = Set(detail.episodes.map { $0.index }) }
                    .buttonStyle(RMGhostButtonStyle())
                Button("前 10 集") { selected = Set(detail.episodes.prefix(10).map { $0.index }) }
                    .buttonStyle(RMGhostButtonStyle())
                Button("清空") { selected.removeAll() }
                    .buttonStyle(RMGhostButtonStyle())
            }
            Text("共 \(detail.episodes.count) 集 · 已选 \(selected.count) 集")
                .font(.system(size: 11)).foregroundStyle(Color.rmSecondary)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(detail.episodes) { ep in
                        Button {
                            if selected.contains(ep.index) { selected.remove(ep.index) }
                            else { selected.insert(ep.index) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selected.contains(ep.index) ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(selected.contains(ep.index) ? Color.rmAccent : Color.rmSecondary)
                                Text("第 \(ep.index) 集")
                                    .font(.system(size: 13)).foregroundStyle(Color.rmText)
                                if let d = ep.duration, d > 0 {
                                    Text("\(d / 60) 分钟")
                                        .font(.system(size: 11)).foregroundStyle(Color.rmMuted)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 7).padding(.horizontal, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider().opacity(0.4)
                    }
                }
            }
            .frame(maxHeight: 360)
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(RMGhostButtonStyle())
                Button("加入下载（\(selected.count) 集）") {
                    let eps = detail.episodes.filter { selected.contains($0.index) }
                    guard !eps.isEmpty else { return }
                    onAdd(eps)
                    dismiss()
                }
                .buttonStyle(RMPrimaryButtonStyle())
                .disabled(selected.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460, height: 520)
        .background(Color.rmCanvas)
    }
}
