import AppKit
import Foundation
import GuoDuoKit

/// 离线下载状态与操作：启动加载、定时刷新、完成提醒和设置持久化。
@MainActor
public final class DownloadCoordinator: ObservableObject {
    @Published public var tasks: [DownloadTaskItem] = []
    @Published public var settings = DownloadSettings()
    @Published public var mergeProgressText: String?
    @Published public var auditText: String?

    private let catalog: CatalogService
    private let onNotice: @MainActor (String, Double) -> Void
    private let onAttention: @MainActor () -> Void
    private let onTaskCompleted: @MainActor (String) -> Void
    private var lastStatuses: [String: String] = [:]
    private var pollTicks = 0
    private var pollInFlight = false
    private var activeMergeToken: String?

    public init(catalog: CatalogService,
                onNotice: @escaping @MainActor (String, Double) -> Void,
                onAttention: @escaping @MainActor () -> Void,
                onTaskCompleted: @escaping @MainActor (String) -> Void = { _ in }) {
        self.catalog = catalog
        self.onNotice = onNotice
        self.onAttention = onAttention
        self.onTaskCompleted = onTaskCompleted
    }

    public func loadInitial() {
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            var ds = (try? c.downloadSettings()) ?? DownloadSettings()
            let trimmed = ds.downloadDir.trimmingCharacters(in: .whitespacesAndNewlines)
            if AppPaths.isLegacyDownloadDirectory(trimmed) {
                ds.downloadDir = AppPaths.defaultDownloadDirectory()
                _ = try? c.downloadSetSettings(ds)
            } else if trimmed != ds.downloadDir {
                ds.downloadDir = trimmed
            }
            let items = (try? c.downloadList()) ?? []
            let settingsSnapshot = ds
            await MainActor.run {
                self.settings = settingsSnapshot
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
                if new == "completed" {
                    if let vid = t.vid, !vid.isEmpty { onTaskCompleted(vid) }
                }
                if new == "completed" || new == "failed" { onAttention() }
            }
        }
        lastStatuses = Dictionary(items.map { ($0.id, $0.status ?? "") }, uniquingKeysWith: { _, new in new })
        if tasks != items { tasks = items }
    }

    public func refresh() {
        guard !pollInFlight else { return }
        pollInFlight = true
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            let items = (try? c.downloadList()) ?? []
            await MainActor.run {
                self.pollInFlight = false
                self.applyTasks(items, notify: true)
            }
        }
    }

    public func addDownload(detail: Detail, episodes: [DetailEpisode], quality: String) {
        guard !OtherSources.isOther(detail.id) else {
            onNotice("当前片源暂不支持下载", 2.4)
            return
        }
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
            guard let self else { return }
            do {
                let count = try c.downloadAddBatch(items: items)
                await MainActor.run {
                    self.onNotice(count > 0 ? "已加入下载队列：\(count) 集" : "没有新增下载任务", 2.4)
                    self.refresh()
                }
            } catch {
                await MainActor.run { self.onNotice("加入下载失败：\(error.localizedDescription)", 2.4) }
            }
        }
    }

    public func action(id: String, action: String) {
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            do {
                try c.downloadAction(id: id, action: action,
                                     removeFile: action == "delete" || action == "cancel")
                await MainActor.run {
                    self.refresh()
                    if action == "clear_completed" { self.onNotice("已清理完成任务", 2.4) }
                }
            } catch {
                await MainActor.run { self.onNotice("下载操作失败：\(error.localizedDescription)", 2.4) }
            }
        }
    }

    public func delete(id: String) {
        action(id: id, action: "delete")
    }

    public func deleteBatch(ids: [String], removeFile: Bool = true) {
        guard !ids.isEmpty else { return }
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            do {
                try c.downloadDeleteBatch(ids: ids, removeFile: removeFile)
                await MainActor.run {
                    self.refresh()
                    self.onNotice("已删除 \(ids.count) 个下载任务", 2.4)
                }
            } catch {
                await MainActor.run { self.onNotice("批量删除失败：\(error.localizedDescription)", 2.4) }
            }
        }
    }

    public func deleteCompleted(removeFile: Bool = true) {
        let ids = tasks.filter { $0.status == "completed" }.map(\.id)
        deleteBatch(ids: ids, removeFile: removeFile)
    }

    public func mergeSeries(seriesId: String, seriesTitle: String) {
        let c = catalog
        let token = UUID().uuidString
        activeMergeToken = token
        mergeProgressText = "正在准备合并 \(seriesTitle)…"
        let poller = Task.detached { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                if let st = try? c.downloadMergeStatus(progressToken: token) {
                    let status = (st["status"] as? String) ?? ""
                    let percent = (st["percent"] as? NSNumber)?.doubleValue ?? 0
                    let engine = (st["engine"] as? String) ?? ""
                    let done = (st["completedEpisodes"] as? NSNumber)?.intValue ?? 0
                    let total = (st["totalEpisodes"] as? NSNumber)?.intValue ?? 0
                    let err = (st["error"] as? String) ?? ""
                    await MainActor.run {
                        guard self.activeMergeToken == token else { return }
                        if status == "completed" {
                            self.mergeProgressText = nil
                        } else if status == "failed" {
                            self.mergeProgressText = "合并失败：\(err)"
                        } else {
                            let suffix = engine.isEmpty ? "" : " · \(engine)"
                            self.mergeProgressText = "合并中 \(Int(percent.rounded()))% (\(done)/\(total))\(suffix)"
                        }
                    }
                    if status == "completed" || status == "failed" { break }
                }
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
        }
        Task.detached { [weak self] in
            guard let self else { return }
            do {
                let res = try c.downloadMerge(seriesId: seriesId, outputName: seriesTitle,
                                              progressToken: token)
                let path = (res["outputPath"] as? String) ?? ""
                await MainActor.run {
                    poller.cancel()
                    if self.activeMergeToken == token {
                        self.activeMergeToken = nil
                        self.mergeProgressText = nil
                    }
                    self.refresh()
                    self.onNotice(path.isEmpty ? "整剧合并完成" : "已合并：\(path)", 3)
                }
            } catch {
                await MainActor.run {
                    poller.cancel()
                    if self.activeMergeToken == token {
                        self.activeMergeToken = nil
                        self.mergeProgressText = nil
                    }
                    self.onNotice("合并失败：\(error.localizedDescription)", 2.4)
                }
            }
        }
    }

    /// 导出已完成分集的弹幕/评论 sidecar（与视频同目录，文件名 <视频名>.sidecar.json）。
    public func exportSeriesSidecars(seriesId: String, seriesTitle: String) {
        let completed = tasks.filter { $0.seriesId == seriesId && $0.status == "completed" }
        guard !completed.isEmpty else {
            onNotice("没有已完成的分集可导出", 2.4)
            return
        }
        let c = catalog
        Task.detached { [weak self] in
            let fm = FileManager.default
            let iso = ISO8601DateFormatter()
            var exported = 0
            var skipped = 0
            for t in completed {
                guard let vid = t.vid, !vid.isEmpty,
                      let savePath = t.savePath, !savePath.isEmpty else { skipped += 1; continue }
                let fileURL = URL(fileURLWithPath: savePath)
                let sidecarURL = fileURL.deletingPathExtension().appendingPathExtension("sidecar.json")
                var payload: [String: Any] = [
                    "seriesId": seriesId, "seriesTitle": seriesTitle,
                    "vid": vid, "episodeIndex": t.episodeIndex ?? 0,
                    "exportedAt": iso.string(from: Date()),
                ]
                if let dm = try? c.danmaku(id: seriesId, vid: vid, durationSec: 0) {
                    payload["danmaku"] = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(dm))) ?? [:]
                }
                if let cm = try? c.comments(id: seriesId, vid: vid) {
                    payload["comments"] = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(cm))) ?? [:]
                }
                do {
                    let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
                    let dir = fileURL.deletingLastPathComponent()
                    if !fm.fileExists(atPath: dir.path) {
                        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    }
                    try data.write(to: sidecarURL, options: .atomic)
                    exported += 1
                } catch {
                    skipped += 1
                }
            }
            await MainActor.run {
                guard let self else { return }
                if exported > 0 {
                    self.onNotice("已导出 \(exported) 个弹幕/评论 sidecar" + (skipped > 0 ? "（跳过 \(skipped) 集）" : ""), 3)
                } else {
                    self.onNotice("导出失败：没有写入任何 sidecar", 2.8)
                }
            }
        }
    }

    /// 一次检查所有已完成下载的剧：缺失集 + 本地文件缺失，结果合并到 auditText。
    public func auditAllSeries() {
        let completed = tasks.filter { $0.status == "completed" }
        guard !completed.isEmpty else {
            onNotice("还没有已完成的下载任务", 2.2)
            return
        }
        var groups: [String: (title: String, items: [DownloadTaskItem])] = [:]
        for t in completed {
            let id = t.seriesId ?? ""
            guard !id.isEmpty else { continue }
            let old = groups[id] ?? (t.seriesTitle ?? id, [])
            groups[id] = (old.title, old.items + [t])
        }
        guard !groups.isEmpty else {
            onNotice("没有可检查的剧集", 2.2)
            return
        }
        let c = catalog
        Task.detached { [weak self] in
            let fm = FileManager.default
            var lines: [String] = []
            for (sid, group) in groups.sorted(by: { $0.value.title < $1.value.title }) {
                var present: [Int] = []
                var missingFiles: [Int] = []
                for t in group.items {
                    let ep = t.episodeIndex ?? 0
                    if let p = t.savePath, !p.isEmpty, fm.fileExists(atPath: p) { present.append(ep) }
                    else { missingFiles.append(ep) }
                }
                var missingEps: [Int] = []
                var totalDesc = "总集数未知"
                if let d = try? c.detail(id: sid, lite: true) {
                    let expected = d.episodes.map { $0.index }.filter { $0 > 0 }
                    if !expected.isEmpty {
                        let got = Set(present)
                        missingEps = expected.filter { !got.contains($0) }
                        totalDesc = "共 \(expected.count) 集"
                    }
                }
                func epList(_ arr: [Int]) -> String {
                    let sorted = Array(Set(arr)).sorted()
                    let shown = sorted.prefix(16).map { "第\($0)集" }.joined(separator: "、")
                    return sorted.count > 16 ? shown + " 等 \(sorted.count) 集" : shown
                }
                var parts = ["《\(group.title)》\(totalDesc)，已有 \(present.count) 集"]
                parts.append(missingEps.isEmpty ? "分集完整" : "缺 \(missingEps.count) 集：\(epList(missingEps))")
                if !missingFiles.isEmpty { parts.append("本地文件缺失 \(missingFiles.count) 集：\(epList(missingFiles))") }
                lines.append(parts.joined(separator: "；"))
            }
            let text = lines.joined(separator: "\n")
            await MainActor.run {
                guard let self else { return }
                self.auditText = text
                self.onNotice("已检查 \(groups.count) 部已下载剧集，详见下载页", 2.8)
            }
        }
    }

    /// 重新关联已移动/重命名的下载文件：在下载目录查找同名或含 vid 的文件，并在原路径建立符号链接。
    public func relinkSeries(seriesId: String, seriesTitle: String) {
        let completed = tasks.filter { $0.seriesId == seriesId && $0.status == "completed" }
        let root = settings.downloadDir
        Task.detached { [weak self] in
            let fm = FileManager.default
            var candidates: [URL] = []
            if let e = fm.enumerator(at: URL(fileURLWithPath: root),
                                     includingPropertiesForKeys: [.isRegularFileKey],
                                     options: [.skipsHiddenFiles]) {
                for case let u as URL in e {
                    if (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                        candidates.append(u)
                    }
                }
            }
            var linked = 0
            var missing: [Int] = []
            for t in completed {
                guard let savePath = t.savePath, !savePath.isEmpty else { continue }
                let original = URL(fileURLWithPath: savePath)
                if fm.fileExists(atPath: original.path) { continue }
                let base = original.lastPathComponent
                let vid = t.vid ?? ""
                let found = candidates.first { $0.lastPathComponent == base }
                    ?? (vid.isEmpty ? nil : candidates.first { $0.lastPathComponent.contains(vid) })
                guard let found else { missing.append(t.episodeIndex ?? 0); continue }
                do {
                    try fm.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.createSymbolicLink(at: original, withDestinationURL: found)
                    linked += 1
                } catch {
                    missing.append(t.episodeIndex ?? 0)
                }
            }
            await MainActor.run {
                guard let self else { return }
                if linked > 0 {
                    self.onNotice("已重新关联《\(seriesTitle)》\(linked) 个文件" + (missing.isEmpty ? "" : "，仍缺 \(missing.count) 集"), 3)
                    self.auditSeries(seriesId: seriesId, seriesTitle: seriesTitle)
                } else {
                    self.onNotice("未找到可重新关联的文件" + (missing.isEmpty ? "" : "（缺 \(missing.count) 集）"), 2.8)
                }
            }
        }
    }

    /// 检查某部已下载剧的缺失集和本地文件缺失情况。
    public func auditSeries(seriesId: String, seriesTitle: String) {
        let completed = tasks.filter { $0.seriesId == seriesId && $0.status == "completed" }
        guard !completed.isEmpty else {
            onNotice("没有已完成的分集可检查", 2.4)
            return
        }
        let c = catalog
        Task.detached { [weak self] in
            let fm = FileManager.default
            var present: [Int] = []
            var missingFiles: [Int] = []
            for t in completed {
                let ep = t.episodeIndex ?? 0
                if let p = t.savePath, !p.isEmpty, fm.fileExists(atPath: p) {
                    present.append(ep)
                } else {
                    missingFiles.append(ep)
                }
            }
            var missingEps: [Int] = []
            var totalDesc = "总集数未知"
            if let d = try? c.detail(id: seriesId, lite: true) {
                let expected = d.episodes.map { $0.index }.filter { $0 > 0 }
                if !expected.isEmpty {
                    let got = Set(present)
                    missingEps = expected.filter { !got.contains($0) }
                    totalDesc = "共 \(expected.count) 集"
                }
            }
            func epList(_ arr: [Int]) -> String {
                let sorted = Array(Set(arr)).sorted()
                let shown = sorted.prefix(16).map { "第\($0)集" }.joined(separator: "、")
                return sorted.count > 16 ? shown + " 等 \(sorted.count) 集" : shown
            }
            var parts: [String] = ["《\(seriesTitle)》\(totalDesc)，本地已有 \(present.count) 集"]
            parts.append(missingEps.isEmpty ? "分集完整" : "缺 \(missingEps.count) 集：\(epList(missingEps))")
            if !missingFiles.isEmpty { parts.append("本地文件缺失 \(missingFiles.count) 集：\(epList(missingFiles))（可能被移动或删除）") }
            let text = parts.joined(separator: "；")
            await MainActor.run {
                guard let self else { return }
                self.auditText = text
                self.onNotice("下载检查完成，详见下载页", 2.6)
            }
        }
    }

    public func openFolder(id: String) {
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            do { try c.downloadOpen(id: id) }
            catch { await MainActor.run { self.onNotice("打开失败：\(error.localizedDescription)", 2.4) } }
        }
    }

    public func updateSettings(_ next: DownloadSettings) {
        settings = next
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            if let saved = try? c.downloadSetSettings(next) {
                await MainActor.run { self.settings = saved }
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
