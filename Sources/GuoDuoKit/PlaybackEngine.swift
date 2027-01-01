import AVFoundation
import Combine
import Foundation

/// 当前播放剧集的元信息，供手机遥控 /api/status 与进度上报使用。
public struct PlaybackMeta: Sendable {
    public var seriesId: String = ""
    public var title: String = "未在播放"
    public var cover: String = ""
    public var episodeIndex: Int = 0
    public var episodeNo: Int = 0

    public init(seriesId: String = "", title: String = "未在播放", cover: String = "",
                episodeIndex: Int = 0, episodeNo: Int = 0) {
        self.seriesId = seriesId
        self.title = title
        self.cover = cover
        self.episodeIndex = episodeIndex
        self.episodeNo = episodeNo
    }
}

/// AVPlayer 播放引擎：吃核心 media_server 的本地解密流，含缓冲状态、重试退避与降档恢复。
@MainActor
public final class PlaybackEngine: ObservableObject {
    public enum State: Equatable {
        case idle, loading, playing, paused, buffering, ended, failed
    }

    private static let retryDelays: [TimeInterval] = [0.75, 1.5, 3, 6, 12, 20]
    private static let networkRetryLimit = 6
    private static let sourceRetryLimit = 2
    private static let backupRetryLimit = 4
    private static let stallTimeout: TimeInterval = 45

    @Published public private(set) var state: State = .idle {
        didSet { updatePlaybackActivity() }
    }
    @Published public private(set) var currentTime: Double = 0
    @Published public private(set) var duration: Double = 0
    @Published public private(set) var buffered: Double = 0
    @Published public private(set) var presentationSize: CGSize = .zero
    public var videoAspectRatio: CGFloat? {
        guard presentationSize.width > 0, presentationSize.height > 0 else { return nil }
        return presentationSize.width / presentationSize.height
    }
    @Published public private(set) var rate: Float = 1
    @Published public private(set) var volume: Float = 0.8
    @Published public private(set) var isMuted: Bool = false
    @Published public private(set) var currentGear: Gear?
    @Published public private(set) var availableGears: [Gear] = []
    @Published public private(set) var meta = PlaybackMeta()
    @Published public private(set) var statusVersion: Int = 1
    @Published public private(set) var errorMessage: String?

    /// 宿主提供下一档更低清晰度，供源/解码失败时自动降级。
    public var fallbackGearProvider: ((_ currentShortSide: Int) -> Gear?)?
    /// 播放到片尾时回调（用于自动切下一集）。
    public var onEpisodeEnd: (() -> Void)?
    /// 队列自动切到预加载的下一集后回调（无缝连播）。
    public var onGaplessAdvance: ((PlaybackMeta, [Gear]) -> Void)?
    /// 本地流式代理失败（多为上游取流/解密失败返回 502），由宿主刷新播放模型后重载。
    public var onRecoverableFailure: ((String) -> Void)?
    /// 最终失败回调（网络重试耗尽/其他片源失败），供宿主统一做自动恢复。
    public var onFinalFailure: ((String) -> Void)?
    /// 每 ~0.5 秒回报一次播放进度（毫秒），供核心 progress.report 使用。
    public var onProgressMs: ((Int64) -> Void)?
    public var onSnapshot: ((Int64) -> Void)?

    private let player = AVQueuePlayer()
    private var currentItem: AVPlayerItem?
    private var queuedNext: (item: AVPlayerItem, gear: Gear, meta: PlaybackMeta, gears: [Gear])?
    private var timeObserver: Any?
    private var observations: [NSKeyValueObservation] = []
    private var retryTask: Task<Void, Never>?
    private var networkRetries = 0
    private var sourceRetries = 0
    private var backupRetries = 0
    private var backupIndex = 0
    private var activeURLString: String?
    private var lastProgressAt = Date()
    private var lastObservedTime: Double = -1
    private var stallTimer: Timer?
    private var sleepActivity: NSObjectProtocol?
    private var lastProgressReport: Double = -1
    private var endObserver: NSObjectProtocol?
    private var loadToken = 0
    private var presentationFallbackTask: Task<Void, Never>?

    public init() {
        player.allowsExternalPlayback = false
        player.automaticallyWaitsToMinimizeStalling = true
        player.volume = volume

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                guard let self else { return }
                guard let ended = note.object as? AVPlayerItem, ended === self.currentItem else { return }
                if let next = self.queuedNext {
                    self.queuedNext = nil
                    self.clearObservers()
                    self.currentItem = next.item
                    self.meta = next.meta
                    self.currentGear = next.gear
                    if !next.gears.isEmpty { self.availableGears = next.gears }
                    self.errorMessage = nil
                    self.currentTime = 0
                    self.duration = 0
                    self.buffered = 0
                    self.lastProgressReport = -1
                    self.attachObservers(to: next.item)
                    self.installTimeObserver()
                    self.state = .playing
                    if self.rate != 1 { self.player.rate = self.rate }
                    self.onGaplessAdvance?(next.meta, next.gears)
                    return
                }
                self.state = .ended
                self.onEpisodeEnd?()
            }
        }
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        observations.removeAll()
        retryTask?.cancel()
        stallTimer?.invalidate()
        stallTimer = nil
        player.pause()
    }

    /// 返回播放器供 NSViewRepresentable 挂 AVPlayerLayer。
    public var avPlayer: AVPlayer { player }

    /// 载入指定清晰度并从 startAt 秒开始播放。
    /// resetRetries 为 false 用于内部失败重试/降档，避免重试次数被清零后无限循环。
    public func load(gear: Gear, startAt: Double = 0, autoPlay: Bool = true,
                     meta: PlaybackMeta? = nil, gears: [Gear] = [], resetRetries: Bool = true,
                     urlOverride: String? = nil) {
        guard let urlString = urlOverride ?? gear.mainUrl, let url = URL(string: urlString) else {
            fail("清晰度缺少有效播放地址: \(gear.label)")
            return
        }
        retryTask?.cancel()
        clearObservers()
        loadToken += 1
        let token = loadToken
        if let meta { self.meta = meta }
        if !gears.isEmpty { availableGears = gears }
        statusVersion += 1
        currentGear = gear
        errorMessage = nil
        state = .loading
        currentTime = max(0, startAt)
        duration = 0
        buffered = 0
        presentationSize = .zero
        if resetRetries {
            networkRetries = 0
            sourceRetries = 0
            backupRetries = 0
            backupIndex = 0
        }
        lastProgressReport = -1
        activeURLString = urlString
        lastObservedTime = max(0, startAt)
        lastProgressAt = Date()

        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 8
        currentItem = item
        queuedNext = nil
        player.removeAllItems()
        player.insert(item, after: nil)
        attachObservers(to: item)
        installTimeObserver()

        let target = max(0, startAt)
        if target > 0.05 {
            player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.loadToken == token else { return }
                    if autoPlay { self.startPlayback() }
                }
            }
        } else if autoPlay {
            startPlayback()
        }
    }

    private func startPlayback() {
        guard currentItem != nil else { return }
        if abs(rate - 1) < 0.001 {
            player.play()
        } else {
            player.rate = rate
        }
    }

    /// 无缝连播：把下一集 AVPlayerItem 预先插入 AVQueuePlayer，当前集播完直接切换。
    public var hasQueuedNext: Bool { queuedNext != nil }

    public func enqueueNext(gear: Gear, meta: PlaybackMeta, gears: [Gear]) {
        guard let urlString = gear.mainUrl, let url = URL(string: urlString) else { return }
        guard let currentItem, player.items().contains(currentItem) else { return }
        if let old = queuedNext?.item { player.remove(old) }
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 8
        player.insert(item, after: currentItem)
        queuedNext = (item, gear, meta, gears)
    }

    /// 取消已预加载的下一集（关闭无缝连播 / 开启单集循环 / 关闭自动连播时调用）。
    public func clearQueuedNext() {
        if let old = queuedNext?.item { player.remove(old) }
        queuedNext = nil
        // 刷新播放活动状态（熄屏/卡顿看门狗跟随 state 的 didSet）
        updatePlaybackActivity()
    }

    /// 切换清晰度，尽量保持当前进度和播放状态。
    public func switchGear(to gear: Gear) {
        let pos = currentTime
        let wasPlaying = (state == .playing || state == .buffering)
        load(gear: gear, startAt: pos, autoPlay: wasPlaying)
    }

    /// 停止并释放当前条目（投屏接收停止时清理独立播放引擎）。
    public func stop() {
        if state == .playing || state == .paused || state == .buffering || state == .loading {
            onSnapshot?(Int64(max(0, currentTime) * 1000))
        }
        retryTask?.cancel()
        clearObservers()
        loadToken += 1
        player.pause()
        player.removeAllItems()
        currentItem = nil
        queuedNext = nil
        currentGear = nil
        availableGears = []
        state = .idle
        currentTime = 0
        duration = 0
        buffered = 0
        errorMessage = nil
    }

    public func play() {
        guard currentItem != nil else { return }
        errorMessage = nil
        if state == .ended {
            seek(to: 0)
            startPlayback()
            state = .playing
            return
        }
        startPlayback()
        state = .playing
    }

    public func pause() {
        if state == .playing || state == .buffering || state == .loading {
            onSnapshot?(Int64(max(0, currentTime) * 1000))
        }
        player.pause()
        if state == .playing || state == .buffering || state == .loading { state = .paused }
    }

    public func togglePlayPause() {
        if state == .playing || state == .buffering || state == .loading { pause() } else { play() }
    }

    public func seek(to seconds: Double) {
        guard currentItem != nil else { return }
        let maxTime = duration > 0 ? duration : max(0, seconds)
        let target = min(max(0, seconds), maxTime)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = target
        lastProgressReport = -1
        onSnapshot?(Int64(max(0, target) * 1000))
    }

    private func applyPresentationSize(_ size: CGSize) {
        let w = abs(size.width), h = abs(size.height)
        guard w > 1, h > 1 else { return }
        let next = CGSize(width: w, height: h)
        if presentationSize != next { presentationSize = next }
    }

    public func skip(by seconds: Double) {
        seek(to: currentTime + seconds)
    }

    public func setRate(_ newRate: Float) {
        rate = newRate
        player.rate = (state == .playing || state == .buffering) ? newRate : 0
    }

    public func setVolume(_ newVolume: Float) {
        volume = min(max(newVolume, 0), 1)
        player.volume = volume
        isMuted = false
    }

    public func toggleMute() {
        isMuted.toggle()
        player.isMuted = isMuted
    }

    // MARK: - 内部

    private func clearObservers() {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        observations.removeAll()
        presentationFallbackTask?.cancel()
        presentationFallbackTask = nil
        currentItem = nil
    }

    private func installTimeObserver() {
        let interval = CMTime(seconds: 0.2, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self, let item = self.currentItem else { return }
                let sec = time.seconds.isFinite ? max(0, time.seconds) : 0
                if abs(sec - self.lastObservedTime) > 0.05 {
                    self.lastObservedTime = sec
                    self.lastProgressAt = Date()
                }
                self.currentTime = sec
                let dur = item.duration.seconds.isFinite ? item.duration.seconds : 0
                if dur > 0 { self.duration = dur }
                if let range = item.loadedTimeRanges.last?.timeRangeValue,
                   range.duration.seconds.isFinite {
                    let end = range.end.seconds
                    self.buffered = max(0, dur > 0 ? min(dur, end) : end)
                }
                if sec - self.lastProgressReport >= 0.5 {
                    self.lastProgressReport = sec
                    self.onProgressMs?(Int64(sec * 1000))
                }
            }
        }
    }

    private func attachObservers(to item: AVPlayerItem) {
        observations.append(item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.currentItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    self.networkRetries = 0
                    self.sourceRetries = 0
                    self.backupRetries = 0
                    self.backupIndex = 0
                    self.lastProgressAt = Date()
                    self.state = self.player.rate > 0 ? .playing : .paused
                case .failed:
                    self.handleFailure(item.error)
                default:
                    break
                }
            }
        })
        observations.append(item.observe(\.isPlaybackLikelyToKeepUp, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.currentItem === item, item.status == .readyToPlay else { return }
                self.state = item.isPlaybackLikelyToKeepUp ? (self.player.rate > 0 ? .playing : .paused) : .buffering
            }
        })
        observations.append(player.observe(\.rate, options: [.new]) { [weak self] player, _ in
            Task { @MainActor in
                guard let self, self.currentItem != nil, self.state != .failed, self.state != .ended else { return }
                if player.rate > 0 && self.state == .paused { self.state = .playing }
            }
        })
        observations.append(item.observe(\.presentationSize, options: [.initial, .new]) { [weak self] item, _ in
            let size = item.presentationSize
            Task { @MainActor [weak self] in
                guard let self, self.currentItem === item else { return }
                self.applyPresentationSize(size)
            }
        })
        // HLS 的 presentationSize 可能一开始为 0；兜底读轨道 naturalSize + preferredTransform（竖屏旋转）。
        presentationFallbackTask?.cancel()
        presentationFallbackTask = Task.detached { [weak self, weak item] in
            guard let item else { return }
            guard let track = try? await item.asset.loadTracks(withMediaType: .video).first else { return }
            let natural = (try? await track.load(.naturalSize)) ?? .zero
            let transform = (try? await track.load(.preferredTransform)) ?? .identity
            let transformed = natural.applying(transform)
            let size = CGSize(width: abs(transformed.width), height: abs(transformed.height))
            guard size.width > 1, size.height > 1 else { return }
            await MainActor.run { [weak self] in
                guard let self, self.currentItem === item else { return }
                if self.presentationSize == .zero {
                    self.presentationSize = size
                }
            }
        }
    }

    private func handleFailure(_ error: Error?) {
        let message = error?.localizedDescription ?? "播放失败（未知错误）"
        let ns = error as? NSError
        let isNetwork = ns?.domain == NSURLErrorDomain ||
            (ns?.underlyingErrors.contains { ($0 as NSError).domain == NSURLErrorDomain } ?? false) ||
            message.contains("网络") || message.contains("timed out")

        // 本地 media_server 是流式解密代理，AVPlayer 只看到 502，真正的上游错误在代理响应体里。
        // 交给宿主强制刷新播放模型（fresh=1）/降档重载，不要在这里对同一个坏地址做 40 秒退避重试。
        if (activeURLString?.contains("127.0.0.1") == true || activeURLString?.contains("localhost") == true),
           let recover = onRecoverableFailure {
            retryTask?.cancel()
            recover(message)
            return
        }

        // 先尝试同一清晰度的备用线路（backupUrl / backupUrls），成功前不降清晰度。
        if let gear = currentGear {
            var urls: [String] = []
            if let u = gear.backupUrl, !u.isEmpty { urls.append(u) }
            urls.append(contentsOf: (gear.backupUrls ?? []).filter { !$0.isEmpty })
            var seen = Set<String>()
            urls = urls.filter { u in u != activeURLString && seen.insert(u).inserted }
            if !urls.isEmpty && backupRetries < Self.backupRetryLimit {
                let next = urls[backupIndex % urls.count]
                backupIndex += 1
                backupRetries += 1
                errorMessage = "\(message) → 切换备用线路 \(backupRetries)"
                let pos = currentTime
                retryTask?.cancel()
                retryTask = Task { [weak self] in
                    guard let self else { return }
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    guard !Task.isCancelled else { return }
                    self.load(gear: gear, startAt: pos, autoPlay: true, resetRetries: false, urlOverride: next)
                }
                return
            }
        }

        // 先尝试降级清晰度（源/解码类故障，最多 2 次）
        if !isNetwork && sourceRetries < Self.sourceRetryLimit,
           let provider = fallbackGearProvider,
           let lower = provider(currentGear?.shortSide ?? 1080),
           lower.mainUrl != currentGear?.mainUrl {
            sourceRetries += 1
            errorMessage = "\(message) → 自动降至 \(lower.label)"
            let pos = currentTime
            retryTask?.cancel()
            retryTask = Task { [weak self] in
                guard let self else { return }
                try? await Task.sleep(nanoseconds: UInt64(Self.retryDelays[min(sourceRetries, Self.retryDelays.count - 1)] * 1e9))
                guard !Task.isCancelled else { return }
                self.load(gear: lower, startAt: pos, autoPlay: true, resetRetries: false)
            }
            return
        }

        // 网络类退避重试
        if networkRetries < Self.networkRetryLimit {
            let delay = Self.retryDelays[min(networkRetries, Self.retryDelays.count - 1)]
            networkRetries += 1
            errorMessage = "\(message) → \(Int(delay)) 秒后重试 (\(networkRetries)/\(Self.networkRetryLimit))"
            retryTask?.cancel()
            retryTask = Task { [weak self] in
                guard let self else { return }
                try? await Task.sleep(nanoseconds: UInt64(delay * 1e9))
                guard !Task.isCancelled, let gear = self.currentGear else { return }
                self.load(gear: gear, startAt: self.currentTime, autoPlay: true, resetRetries: false)
            }
            return
        }

        fail(message)
    }

    private func fail(_ message: String) {
        player.pause()
        state = .failed
        errorMessage = message
        onFinalFailure?(message)
    }

    /// 宿主在自动恢复耗尽后，把可读的最终错误显示到播放器覆盖层。
    public func surfaceFailure(_ message: String) {
        fail(message)
    }

    // MARK: - 防休眠 + 卡顿看门狗

    private func updatePlaybackActivity() {
        let active = (state == .playing || state == .buffering)
        if active {
            if sleepActivity == nil {
                sleepActivity = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiated, .idleSystemSleepDisabled],
                    reason: "幕客正在播放视频"
                )
            }
            if stallTimer == nil {
                lastProgressAt = Date()
                let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
                    Task { @MainActor in self?.checkPlaybackStall() }
                }
                RunLoop.main.add(timer, forMode: .common)
                stallTimer = timer
            }
        } else {
            endPlaybackActivity()
            stallTimer?.invalidate()
            stallTimer = nil
        }
    }

    private func endPlaybackActivity() {
        if let activity = sleepActivity {
            ProcessInfo.processInfo.endActivity(activity)
            sleepActivity = nil
        }
    }

    private func checkPlaybackStall() {
        guard state == .playing || state == .buffering else { return }
        guard currentItem != nil, Date().timeIntervalSince(lastProgressAt) >= Self.stallTimeout else { return }
        // 先重置计时，避免重试任务启动前重复触发。
        lastProgressAt = Date()
        let err = NSError(domain: "ReelMacPlayback", code: -1001,
                          userInfo: [NSLocalizedDescriptionKey: "播放停滞超过 \(Int(Self.stallTimeout)) 秒"])
        handleFailure(err)
    }
}
