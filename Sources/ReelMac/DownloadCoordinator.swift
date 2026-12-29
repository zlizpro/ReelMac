import AppKit
import Foundation
import GuoDuoKit

/// 离线下载状态与操作：启动加载、定时刷新、完成提醒和设置持久化。
@MainActor
public final class DownloadCoordinator: ObservableObject {
    @Published public var tasks: [DownloadTaskItem] = []
    @Published public var settings = DownloadSettings()

    private let catalog: CatalogService
    private let onNotice: @MainActor (String, Double) -> Void
    private let onAttention: @MainActor () -> Void
    private var lastStatuses: [String: String] = [:]
    private var pollTicks = 0
    private var pollInFlight = false

    public init(catalog: CatalogService,
                onNotice: @escaping @MainActor (String, Double) -> Void,
                onAttention: @escaping @MainActor () -> Void) {
        self.catalog = catalog
        self.onNotice = onNotice
        self.onAttention = onAttention
    }

    public func loadInitial() {
        let c = catalog
        Task.detached { [weak self] in
            var ds = (try? c.downloadSettings()) ?? DownloadSettings()
            let trimmed = ds.downloadDir.trimmingCharacters(in: .whitespacesAndNewlines)
            if AppPaths.isLegacyDownloadDirectory(trimmed) {
                ds.downloadDir = AppPaths.defaultDownloadDirectory()
                _ = try? c.downloadSetSettings(ds)
            } else if trimmed != ds.downloadDir {
                ds.downloadDir = trimmed
            }
            let items = (try? c.downloadList()) ?? []
            await MainActor.run {
                guard let self else { return }
                self.settings = ds
                self.applyTasks(items, notify: false)
            }
        }
    }

    public func tick() {
        pollTicks += 1
        if pollTicks % 2 == 0,
           tasks.contains(where: { let s = $0.status ?? ""; return s == "downloading" || s == "queued" }) {
            refresh()
        }
    }

    public func applyTasks(_ items: [DownloadTaskItem], notify: Bool) {
        if notify, settings.notifyOnComplete {
            for t in items {
                let new = t.status ?? ""
                guard let old = lastStatuses[t.id], old != new,
                      new == "completed" || new == "failed" || new == "canceled" else { continue }
                let ep = (t.episodeIndex ?? 0) > 0 ? "第 \(t.episodeIndex ?? 0) 集" : ""
                let name = "\((t.seriesTitle ?? "离线下载")) \(ep)".trimmingCharacters(in: .whitespaces)
                let msg: String
                if new == "completed" { msg = "下载完成：\(name)" }
                else if new == "failed" { msg = "下载失败：\(name)" }
                else { msg = "下载已取消：\(name)" }
                onNotice(msg, 4)
                if new == "completed" || new == "failed" { onAttention() }
            }
        }
        lastStatuses = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.status ?? "") })
        if tasks != items { tasks = items }
    }

    public func refresh() {
        guard !pollInFlight else { return }
        pollInFlight = true
        let c = catalog
        Task.detached { [weak self] in
            let items = (try? c.downloadList()) ?? []
            await MainActor.run {
                guard let self else { return }
                self.pollInFlight = false
                self.applyTasks(items, notify: true)
            }
        }
    }

    public func addDownload(detail: Detail, episodes: [DetailEpisode], quality: String) {
        guard !episodes.isEmpty else { return }
        let c = catalog
        let items: [[String: Any]] = episodes.map { ep in
            [
                "seriesId": detail.id,
                "seriesTitle": detail.title,
                "cover": detail.cover ?? "",
                "vid": ep.vid,
                "episodeIndex": ep.index,
                "episodeTitle": ep.title ?? "",
                "definition": quality
            ]
        }
        Task.detached { [weak self] in
            do {
                let count = try c.downloadAddBatch(items: items)
                await MainActor.run {
                    self?.onNotice(count > 0 ? "已加入下载队列：\(count) 集" : "没有新增下载任务", 2.4)
                    self?.refresh()
                }
            } catch {
                await MainActor.run { self?.onNotice("加入下载失败：\(error.localizedDescription)", 2.4) }
            }
        }
    }

    public func action(id: String, action: String) {
        let c = catalog
        Task.detached { [weak self] in
            do {
                try c.downloadAction(id: id, action: action,
                                     removeFile: action == "delete" || action == "cancel")
                await MainActor.run {
                    self?.refresh()
                    if action == "clear_completed" { self?.onNotice("已清理完成任务", 2.4) }
                }
            } catch {
                await MainActor.run { self?.onNotice("下载操作失败：\(error.localizedDescription)", 2.4) }
            }
        }
    }

    public func delete(id: String) {
        action(id: id, action: "delete")
    }

    public func mergeSeries(seriesId: String, seriesTitle: String) {
        let c = catalog
        Task.detached { [weak self] in
            do {
                let res = try c.downloadMerge(seriesId: seriesId, outputName: seriesTitle)
                let path = (res["outputPath"] as? String) ?? ""
                await MainActor.run {
                    self?.refresh()
                    self?.onNotice(path.isEmpty ? "整剧合并完成" : "已合并：\(path)", 3)
                }
            } catch {
                await MainActor.run { self?.onNotice("合并失败：\(error.localizedDescription)", 2.4) }
            }
        }
    }

    public func openFolder(id: String) {
        let c = catalog
        Task.detached { [weak self] in
            do { try c.downloadOpen(id: id) }
            catch { await MainActor.run { self?.onNotice("打开失败：\(error.localizedDescription)", 2.4) } }
        }
    }

    public func updateSettings(_ next: DownloadSettings) {
        settings = next
        let c = catalog
        Task.detached { [weak self] in
            if let saved = try? c.downloadSetSettings(next) {
                await MainActor.run { self?.settings = saved }
            }
        }
    }

    public func mutateSettings(_ mutate: (inout DownloadSettings) -> Void) {
        var next = settings
        mutate(&next)
        let trimmed = next.downloadDir.trimmingCharacters(in: .whitespacesAndNewlines)
        next.downloadDir = trimmed.isEmpty ? AppPaths.defaultDownloadDirectory() : trimmed
        updateSettings(next)
    }
}
