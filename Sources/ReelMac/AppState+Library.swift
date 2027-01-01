import AppKit
import AVFoundation
import Combine
import Foundation
import GuoDuoKit
import MediaPlayer

extension AppState {
    public func toggleFavorite(_ id: String, enabled: Bool? = nil) {
        guard let detail = detail, detail.id == id else {
            let entry = favorites.first(where: { $0.seriesId == id })
                ?? historyItems.first(where: { $0.seriesId == id })
            let next = enabled ?? (entry == nil)
            LocalStore.shared.setFavorite(id, enabled: next, entry: entry)
            favorites = LocalStore.shared.favorites()
            pushFavoriteToCloud(id, add: next)
            showNotice(next ? "已加入追剧" : "已取消追剧")
            syncMenuConfig()
            return
        }
        let next = enabled ?? !store.isFavorite(id)
        store.setFavorite(id, enabled: next, entry: LibraryEntry(
            seriesId: detail.id, title: detail.title, cover: detail.cover ?? "",
            vid: detail.episodes.first?.vid ?? "", episodeCount: detail.episodeCount
        ))
        favorites = store.favorites()
        pushFavoriteToCloud(id, add: next)
        showNotice(next ? "已加入追剧" : "已取消追剧")
        syncMenuConfig()
    }

    public func refreshPendingSyncCount() {
        let key = isLoggedIn ? (meInfo?.accountId ?? "") : ""
        let ops = PendingSyncStore.shared.all(for: key)
        if pendingSyncCount != ops.count { pendingSyncCount = ops.count }
        if let failed = ops.last(where: { ($0.lastError ?? "").isEmpty == false }) {
            let detail = "重试 \(failed.attempts ?? 0) 次：" + (failed.lastError ?? "")
            if pendingSyncDetail != detail { pendingSyncDetail = detail }
        } else if pendingSyncDetail != nil {
            pendingSyncDetail = nil
        }
    }

    func pushFavoriteToCloud(_ id: String, add: Bool) {
        guard !OtherSources.isOther(id) else { return }
        let accountId = isLoggedIn ? meInfo?.accountId : nil
        let op = PendingSyncOp(kind: "favorite", seriesId: id, add: add, accountId: accountId)
        if !isLoggedIn {
            // 未登录也记录意图，登录后 loadAccount 会先回放队列再拉云端列表。
            PendingSyncStore.shared.enqueue(op)
            refreshPendingSyncCount()
            return
        }
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            do {
                try c.favoriteSet(seriesId: id, add: add)
                PendingSyncStore.shared.remove(kind: "favorite", seriesId: id, accountId: accountId)
            } catch {
                PendingSyncStore.shared.enqueue(op)
                await MainActor.run {
                    self.showNotice("云端同步失败，已加入待同步队列", seconds: 2.2)
                }
            }
            await MainActor.run { self.refreshPendingSyncCount() }
        }
    }

    public func deleteHistory(_ id: String) {
        store.deleteHistory(id)
        historyItems = store.history()
        let accountId = isLoggedIn ? meInfo?.accountId : nil
        let op = PendingSyncOp(kind: "historyDelete", seriesId: id, accountId: accountId)
        if isLoggedIn {
            let c = catalog
            Task.detached { [weak self] in
                guard let self else { return }
                do {
                    try c.historyDelete(seriesId: id)
                    PendingSyncStore.shared.remove(kind: "historyDelete", seriesId: id, accountId: accountId)
                } catch {
                    PendingSyncStore.shared.enqueue(op)
                    await MainActor.run {
                        self.showNotice("离线删除已加入待同步队列", seconds: 2.2)
                    }
                }
                await MainActor.run { self.refreshPendingSyncCount() }
            }
        } else {
            PendingSyncStore.shared.enqueue(op)
            refreshPendingSyncCount()
        }
        showNotice("已从观看历史移除")
    }

    // MARK: - 离线同步队列

    nonisolated static func flushPendingQueue(catalog: CatalogService, accountId: String) -> (sent: Int, remaining: Int) {
        let ops = PendingSyncStore.shared.all(for: accountId)
        guard !ops.isEmpty else { return (0, 0) }
        var remaining: [PendingSyncOp] = []
        var sent = 0
        for var op in ops {
            op.attempts = (op.attempts ?? 0) + 1
            op.lastTriedAt = Date().timeIntervalSince1970
            do {
                switch op.kind {
                case "favorite":
                    try catalog.favoriteSet(seriesId: op.seriesId, add: op.add ?? false)
                case "historyDelete":
                    try catalog.historyDelete(seriesId: op.seriesId)
                case "progress":
                    guard let vid = op.vid, !vid.isEmpty else { continue }
                    let synced = try catalog.reportProgress(
                        seriesId: op.seriesId, vid: vid, index: op.episodeIndex ?? 1,
                        positionMs: Int64(op.positionMs ?? 0), title: op.title ?? "",
                        cover: op.cover ?? "", episodeCount: op.episodeCount ?? 0,
                        accountId: accountId.isEmpty ? nil : accountId
                    )
                    if !synced {
                        op.lastError = "仅保存到本地（云端暂未确认）"
                        remaining.append(op); continue
                    }
                default:
                    continue
                }
                op.lastError = nil
                sent += 1
            } catch {
                op.lastError = error.localizedDescription
                remaining.append(op)
            }
        }
        PendingSyncStore.shared.replace(for: accountId, with: remaining)
        return (sent, remaining.count)
    }

    func startPendingSyncTimer() {
        pendingSyncTimer?.invalidate()
        pendingSyncTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.syncPendingQueueIfNeeded() }
        }
    }

    public func syncPendingNow() {
        guard isLoggedIn else {
            showNotice("请先登录后再同步云端数据", seconds: 2.2)
            return
        }
        guard !pendingSyncInFlight else {
            showNotice("正在同步中…", seconds: 1.8)
            return
        }
        let accountId = meInfo?.accountId ?? ""
        guard PendingSyncStore.shared.count(for: accountId) > 0 else {
            refreshPendingSyncCount()
            showNotice("没有待同步的离线变更", seconds: 2)
            return
        }
        showNotice("正在同步离线变更…", seconds: 1.8)
        syncPendingQueueIfNeeded()
    }

    public func syncPendingQueueIfNeeded() {
        guard isLoggedIn, !pendingSyncInFlight else { return }
        let accountId = meInfo?.accountId ?? ""
        guard PendingSyncStore.shared.count(for: accountId) > 0 else {
            refreshPendingSyncCount()
            return
        }
        pendingSyncInFlight = true
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            let result = Self.flushPendingQueue(catalog: c, accountId: accountId)
            await MainActor.run {
                self.pendingSyncInFlight = false
                self.refreshPendingSyncCount()
                if result.sent > 0 {
                    self.showNotice("已同步 \(result.sent) 条离线收藏/历史变更", seconds: 2.2)
                    self.favorites = LocalStore.shared.favorites()
                    self.historyItems = LocalStore.shared.history()
                }
            }
        }
    }
}


// MARK: - 本地数据备份

private struct ReelMacBackupFile: Codable {
    var format: String = "reelmac-backup"
    var version: Int = 1
    var exportedAt: Double = Date().timeIntervalSince1970
    var appVersion: String = ""
    var favorites: [LibraryEntry] = []
    var history: [LibraryEntry] = []
    var prefs: AppPreferences = AppPreferences()
}

extension AppState {
    public func exportLibraryBackup() {
        let panel = NSSavePanel()
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmm"
        panel.title = "导出幕客数据备份"
        panel.nameFieldStringValue = "幕客备份-\(f.string(from: Date())).json"
        panel.allowedFileTypes = ["json"]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var prefs = self.prefs
        prefs.usageConsent = true
        let backup = ReelMacBackupFile(
            appVersion: (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "",
            favorites: store.favorites(),
            history: store.history(),
            prefs: prefs
        )
        do {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            enc.dateEncodingStrategy = .millisecondsSince1970
            let data = try enc.encode(backup)
            try data.write(to: url, options: .atomic)
            showNotice("已导出备份：收藏 \(backup.favorites.count) 部，历史 \(backup.history.count) 条", seconds: 2.8)
        } catch {
            showNotice("导出备份失败：\(error.localizedDescription)", seconds: 2.8)
        }
    }

    public func importLibraryBackup() {
        let panel = NSOpenPanel()
        panel.title = "选择幕客数据备份"
        panel.allowedFileTypes = ["json"]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .millisecondsSince1970
            let backup = try dec.decode(ReelMacBackupFile.self, from: data)
            guard backup.format == "reelmac-backup" else {
                showNotice("不是有效的幕客备份文件", seconds: 2.6)
                return
            }
            let alert = NSAlert()
            alert.messageText = "导入本地数据备份？"
            alert.informativeText = "将覆盖本机的收藏（\(backup.favorites.count) 部）、历史（\(backup.history.count) 条）和设置；不会修改账号登录状态。"
            alert.addButton(withTitle: "导入并覆盖")
            alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            var prefs = backup.prefs
            prefs.usageConsent = true
            store.restoreBackup(favorites: backup.favorites, history: backup.history, prefs: prefs)
            favorites = backup.favorites
            historyItems = backup.history
            updatePrefs { _ in }
            clearCommentsState()
            showNotice("已导入备份：收藏 \(backup.favorites.count) 部，历史 \(backup.history.count) 条", seconds: 2.8)
        } catch {
            showNotice("导入备份失败：\(error.localizedDescription)", seconds: 2.8)
        }
    }
}
