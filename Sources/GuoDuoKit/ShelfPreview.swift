import AVFoundation
import SwiftUI

/// 专辑架封面静音预告播放器：焦点停稳 1.2 秒后取 540p 片源起播，离开焦点立即停止。
/// 点进剧集时可用 `previewPosition(seriesId:)` 拿到盒面已播到的位置接着播。
@MainActor
public final class ShelfPreviewPlayer: ObservableObject {
    public static let settleDelay: TimeInterval = 1.2
    @Published public private(set) var player: AVPlayer?
    @Published public private(set) var activeSeriesId: String?

    private var token = 0
    private var workItem: DispatchWorkItem?
    private var timeObserver: Any?
    private var currentPositionMs: Int64 = 0
    private var startTimeMs: Int64 = 0
    private var pendingSeriesId: String?

    public init() {}

    /// 焦点落到某张卡片时调用；1.2 秒内移走不会发起任何取流。
    public func schedule(seriesId: String, resumeAtMs: Int64 = 0,
                         gearProvider: @escaping @MainActor () async -> Gear?) {
        cancel()
        pendingSeriesId = seriesId
        let my = token
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.token == my else { return }
            Task { @MainActor in
                await self.start(seriesId: seriesId, resumeAtMs: resumeAtMs,
                                 token: my, gearProvider: gearProvider, attempt: 0)
            }
        }
        workItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleDelay, execute: item)
    }

    public func cancel() {
        token += 1
        workItem?.cancel()
        workItem = nil
        pendingSeriesId = nil
        if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player?.pause()
        player = nil
        activeSeriesId = nil
        currentPositionMs = 0
        startTimeMs = 0
    }

    /// 取消指定剧集的预览：既包含已激活的播放器，也包含 1.2 秒防抖队列里的待启动任务。
    public func cancelIfCurrentOrPending(_ seriesId: String) {
        if activeSeriesId == seriesId || pendingSeriesId == seriesId { cancel() }
    }

    /// 盒面看到哪，点进去就从哪接着播；非当前预览剧集返回 nil。
    public func previewPosition(seriesId: String) -> Int64? {
        guard activeSeriesId == seriesId, player != nil else { return nil }
        if let p = player?.currentItem?.currentTime(), p.seconds.isFinite, p.seconds > 0 {
            return Int64(p.seconds * 1000)
        }
        return currentPositionMs > 0 ? currentPositionMs : (startTimeMs > 0 ? startTimeMs : nil)
    }

    private func start(seriesId: String, resumeAtMs: Int64, token my: Int,
                       gearProvider: @escaping @MainActor () async -> Gear?,
                       attempt: Int) async {
        guard self.token == my else { return }
        guard let gear = await gearProvider(), self.token == my else {
            if attempt < 1, self.token == my {
                try? await Task.sleep(nanoseconds: 400_000_000)
                await start(seriesId: seriesId, resumeAtMs: resumeAtMs, token: my,
                            gearProvider: gearProvider, attempt: attempt + 1)
            }
            return
        }
        guard let url = gear.mainUrl.flatMap({ URL(string: $0) }), self.token == my else { return }
        pendingSeriesId = nil
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 2
        let p = AVPlayer(playerItem: item)
        p.isMuted = true
        p.volume = 0
        if resumeAtMs > 0 {
            await p.seek(to: CMTime(value: resumeAtMs, timescale: 1000))
        }
        player = p
        activeSeriesId = seriesId
        startTimeMs = resumeAtMs
        currentPositionMs = resumeAtMs
        p.play()
        timeObserver = p.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] t in
            guard t.seconds.isFinite, t.seconds > 0 else { return }
            let ms = Int64(t.seconds * 1000)
            Task { @MainActor [weak self] in self?.currentPositionMs = ms }
        }
    }
}

/// 封面内的静音视频层，不安装播放器键盘监听，避免与主页焦点冲突。
public struct ShelfPreviewLayerView: NSViewRepresentable {
    public let player: AVPlayer

    public init(player: AVPlayer) { self.player = player }

    public func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer = layer
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        if let layer = nsView.layer as? AVPlayerLayer {
            layer.player = player
            layer.frame = nsView.bounds
            layer.videoGravity = .resizeAspectFill
        }
    }
}
