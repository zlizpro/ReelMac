import AppKit
import Combine
import Foundation
import GuoDuoKit

/// 内核热更状态机：启动轮询、6 小时节流检查、重启提示/倒计时、渠道切换与回滚。
@MainActor
public final class CoreUpdateCoordinator: ObservableObject {
    @Published public private(set) var status: CoreUpdateStatus?
    @Published public private(set) var busy = false
    @Published public var restartPrompt: CoreUpdateStatus?
    @Published public private(set) var autoRestartCountdown: Int?
    @Published public private(set) var rollbackRestartPending = false

    private let catalog: CatalogService
    private let autoRestartEnabled: @MainActor () -> Bool
    private let canAutoCheck: @MainActor () -> Bool
    private let onNotice: @MainActor (String) -> Void
    private let onRestart: @MainActor () -> Void

    private var timer: Timer?
    private var activeObserver: NSObjectProtocol?
    private var pollInFlight = false
    private var autoCheckInFlight = false
    private var lastAutoCheckAttempt: Date?
    private var autoRestartTask: Task<Void, Never>?
    private var promptedVersion = ""

    public init(catalog: CatalogService,
                autoRestartEnabled: @escaping @MainActor () -> Bool,
                canAutoCheck: @escaping @MainActor () -> Bool,
                onNotice: @escaping @MainActor (String) -> Void,
                onRestart: @escaping @MainActor () -> Void) {
        self.catalog = catalog
        self.autoRestartEnabled = autoRestartEnabled
        self.canAutoCheck = canAutoCheck
        self.onNotice = onNotice
        self.onRestart = onRestart
    }

    public func start() {
        timer?.invalidate()
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
        }
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.maybeAutoCheck() }
        }
        pollStatus()
        timer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollStatus() }
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
            self.activeObserver = nil
        }
        autoRestartTask?.cancel()
        autoRestartTask = nil
    }

    private func pollStatus() {
        guard !pollInFlight else { return }
        pollInFlight = true
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            let st = try? c.coreUpdateStatus()
            await MainActor.run {
                self.pollInFlight = false
                if let st { self.apply(st) }
                self.maybeAutoCheck()
            }
        }
    }

    private func maybeAutoCheck() {
        guard canAutoCheck(), !busy, !autoCheckInFlight, restartPrompt == nil else { return }
        if let last = lastAutoCheckAttempt, Date().timeIntervalSince(last) < 60 { return }
        guard CoreUpdateCadence.shouldCheck(lastCheckAt: status?.lastCheckAt) else { return }
        lastAutoCheckAttempt = Date()
        autoCheckInFlight = true
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            let st = try? c.coreUpdateCheck(autoDownload: true)
            await MainActor.run {
                self.autoCheckInFlight = false
                if let st { self.apply(st) }
            }
        }
    }

    public func apply(_ st: CoreUpdateStatus, promptIfReady: Bool = true) {
        if status != st { status = st }
        guard promptIfReady, st.isRestartReady else { return }
        let ver = st.readyVersion
        guard !ver.isEmpty, restartPrompt == nil, promptedVersion != ver else { return }
        restartPrompt = st
        startAutoRestartCountdownIfNeeded()
    }

    private func startAutoRestartCountdownIfNeeded() {
        autoRestartTask?.cancel()
        autoRestartTask = nil
        guard autoRestartEnabled() else {
            autoRestartCountdown = nil
            return
        }
        autoRestartCountdown = 5
        autoRestartTask = Task { @MainActor [weak self] in
            for n in stride(from: 4, through: 0, by: -1) {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                guard let self, !Task.isCancelled else { return }
                self.autoRestartCountdown = n
            }
            if Task.isCancelled { return }
            self?.restartForCoreUpdate()
        }
    }

    public func cancelAutoRestartIfDisabled() {
        guard !autoRestartEnabled() else { return }
        autoRestartTask?.cancel()
        autoRestartTask = nil
        autoRestartCountdown = nil
    }

    public func restartForCoreUpdate() {
        autoRestartTask?.cancel()
        autoRestartTask = nil
        autoRestartCountdown = nil
        restartPrompt = nil
        rollbackRestartPending = false
        onRestart()
    }

    public func snooze() {
        autoRestartTask?.cancel()
        autoRestartTask = nil
        if let st = restartPrompt { promptedVersion = st.readyVersion }
        restartPrompt = nil
        autoRestartCountdown = nil
        onNotice("已暂缓重启，可在设置 → 更新中立即重启")
    }

    public func refreshStatus() {
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            if let st = try? c.coreUpdateStatus() {
                await MainActor.run { self.apply(st, promptIfReady: false) }
            }
        }
    }

    public func check() {
        guard !busy else { return }
        busy = true
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            do {
                let st = try c.coreUpdateCheck(autoDownload: true)
                await MainActor.run {
                    self.busy = false
                    self.apply(st)
                    if st.isRestartReady {
                        // 弹窗与自动重启已在 apply 中触发
                    } else if let err = st.lastError, !err.isEmpty {
                        self.onNotice("Core 更新检查失败：\(err)")
                    } else {
                        self.onNotice("Core 已是最新（v\(st.currentVersion ?? self.catalog.coreVersion)）")
                    }
                }
            } catch {
                await MainActor.run {
                    self.busy = false
                    self.onNotice("Core 更新检查失败：\(error.localizedDescription)")
                }
            }
        }
    }

    public func setChannel(mode: String, customUrl: String? = nil) {
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            do {
                let st = try c.coreUpdateChannel(mode: mode, customUrl: customUrl)
                await MainActor.run {
                    self.apply(st, promptIfReady: false)
                    self.onNotice("Core 更新渠道：\(st.modeLabel)")
                }
            } catch {
                await MainActor.run { self.onNotice("切换 Core 更新渠道失败：\(error.localizedDescription)") }
            }
        }
    }

    public func rollback() {
        autoRestartTask?.cancel()
        autoRestartTask = nil
        autoRestartCountdown = nil
        restartPrompt = nil
        promptedVersion = ""
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            do {
                let st = try c.coreUpdateRollback()
                await MainActor.run {
                    self.apply(st, promptIfReady: false)
                    self.rollbackRestartPending = true
                    self.onNotice("已清除热更 Core，重启应用后恢复内置基线")
                }
            } catch {
                await MainActor.run { self.onNotice("回滚 Core 失败：\(error.localizedDescription)") }
            }
        }
    }
}
