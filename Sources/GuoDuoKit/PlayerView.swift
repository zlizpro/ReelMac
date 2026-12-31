import AVFoundation
import AVKit
import AppKit
import SwiftUI

extension Notification.Name {
    public static let guoduoRevealGlassMenu = Notification.Name("com.guoduomac.reveal.glassmenu")
    public static let guoduoRequestDetachPlayer = Notification.Name("com.guoduomac.request.detach")
    public static let guoduoToggleAutoplay = Notification.Name("com.guoduomac.toggle.autoplay")
    public static let guoduoTogglePiP = Notification.Name("com.guoduomac.toggle.pip")
}

/// 播放页键盘监控是否激活；激活时 AppDelegate 不再抢 Space/Return/Esc。
public enum PlayerKeyboardState {
    public static var activeCount = 0
}

/// AVPlayerLayer 宿主视图：支持铺满/适应与 90° 步进旋转，窗口/全屏 resize 时同步尺寸。
final class PlayerLayerHostView: NSView {
    let playerLayer = AVPlayerLayer()
    var videoGravity: AVLayerVideoGravity = .resizeAspect {
        didSet { playerLayer.videoGravity = videoGravity }
    }
    var rotationQuadrant: Int = 0 {
        didSet { needsLayout = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        let host = CALayer()
        host.masksToBounds = true
        layer = host
        host.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        layer?.frame = bounds
        let angle = CGFloat(rotationQuadrant % 4) * .pi / 2
        let odd = rotationQuadrant % 2 != 0
        let targetSize = odd ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.bounds = CGRect(origin: .zero, size: targetSize)
        playerLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        playerLayer.setAffineTransform(CGAffineTransform(rotationAngle: angle))
        CATransaction.commit()
    }
}

/// macOS 上的 AVPlayerLayer 承载视图。
public struct AVPlayerLayerView: NSViewRepresentable {
    public let player: AVPlayer
    public var engine: PlaybackEngine
    public var videoGravity: AVLayerVideoGravity = .resizeAspect
    public var rotationQuadrant: Int = 0

    public init(player: AVPlayer, engine: PlaybackEngine,
                videoGravity: AVLayerVideoGravity = .resizeAspect,
                rotationQuadrant: Int = 0) {
        self.player = player
        self.engine = engine
        self.videoGravity = videoGravity
        self.rotationQuadrant = rotationQuadrant
    }

    public func makeNSView(context: Context) -> NSView {
        let view = PlayerLayerHostView()
        view.playerLayer.player = player
        view.videoGravity = videoGravity
        view.playerLayer.videoGravity = videoGravity
        view.rotationQuadrant = rotationQuadrant
        context.coordinator.hostView = view
        context.coordinator.install()
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        guard let view = nsView as? PlayerLayerHostView else { return }
        view.playerLayer.player = player
        if view.videoGravity != videoGravity {
            view.videoGravity = videoGravity
        }
        if view.rotationQuadrant != rotationQuadrant {
            view.rotationQuadrant = rotationQuadrant
        } else {
            view.needsLayout = true
        }
    }

    public static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    public func makeCoordinator() -> Coordinator { Coordinator(engine: engine) }

    public final class Coordinator {
        private weak var engine: PlaybackEngine?
        weak var hostView: PlayerLayerHostView?
        private var pipController: AVPictureInPictureController?
        private var pipObserver: NSObjectProtocol?
        private var monitor: Any?
        private var keyUpMonitor: Any?
        private var holdTask: Task<Void, Never>?
        private var holdTriggered = false
        private var rateBeforeHold: Float = 1
        init(engine: PlaybackEngine) { self.engine = engine }

        func install() {
            guard monitor == nil else { return }
            PlayerKeyboardState.activeCount += 1
            pipObserver = NotificationCenter.default.addObserver(
                forName: .guoduoTogglePiP, object: nil, queue: .main
            ) { [weak self] _ in
                self?.togglePiP()
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] rawEvent in
                // 本地事件监听按 AppKit 约定在主线程回调；显式检查避免非主线程触发 assumeIsolated 崩溃
                guard Thread.isMainThread else { return rawEvent }
                nonisolated(unsafe) let event = rawEvent
                let consumed = MainActor.assumeIsolated { () -> Bool in
                    guard let self, let engine = self.engine else { return false }
                    // 带 Cmd/Ctrl/Option 的快捷键（如 ⌘F、⌘Q）交还系统；输入框聚焦时（菜单内评论）交还输入框。
                    if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                        return false
                    }
                    let responder = NSApp.keyWindow?.firstResponder
                    if responder is NSTextView || responder is NSTextField { return false }
                    switch event.keyCode {
                    case 49:                                                     // Space：短按播放/暂停，长按 350ms 纯净 2×
                        if event.isARepeat { return true }
                        self.holdTask?.cancel()
                        self.holdTriggered = false
                        self.rateBeforeHold = engine.rate
                        self.holdTask = Task { @MainActor [weak self] in
                            try? await Task.sleep(nanoseconds: 350_000_000)
                            guard !Task.isCancelled, let self else { return }
                            if engine.state == .playing || engine.state == .buffering {
                                self.holdTriggered = true
                                engine.setRate(2.0)
                            }
                        }
                        return true
                    case 123: engine.skip(by: -10); return true                     // ←
                    case 124: engine.skip(by: 10); return true                      // →
                    case 126: engine.setVolume(engine.volume + 0.1); return true    // ↑
                    case 125: engine.setVolume(engine.volume - 0.1); return true    // ↓
                    case 36, 76: engine.togglePlayPause(); return true              // Return / Enter
                    case 53, 27:                                                   // Esc / menu
                        NotificationCenter.default.post(name: .guoduoRevealGlassMenu, object: nil)
                        return true
                    default:
                        switch event.charactersIgnoringModifiers?.lowercased() {
                        case "j": engine.skip(by: -10); return true
                        case "l": engine.skip(by: 10); return true
                        case "k": engine.pause(); return true
                        case "m": engine.toggleMute(); return true
                        case "f": Self.toggleFullscreen(); return true
                        case "p":
                            NotificationCenter.default.post(name: .guoduoRequestDetachPlayer, object: nil)
                            return true
                        case "i":
                            NotificationCenter.default.post(name: .guoduoTogglePiP, object: nil)
                            return true
                        case "a":
                            NotificationCenter.default.post(name: .guoduoToggleAutoplay, object: nil)
                            return true
                        case "[":
                            engine.setRate(max(0.25, engine.rate - 0.25)); return true
                        case "]":
                            engine.setRate(min(2.0, engine.rate + 0.25)); return true
                        case "s":
                            engine.setRate(max(0.25, engine.rate - 0.25)); return true
                        case "d":
                            engine.setRate(min(2.0, engine.rate + 0.25)); return true
                        default: return false
                        }
                    }
                }
                return consumed ? nil : event
            }
            keyUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp) { [weak self] rawEvent in
                guard Thread.isMainThread else { return rawEvent }
                nonisolated(unsafe) let event = rawEvent
                let consumed = MainActor.assumeIsolated { () -> Bool in
                    guard let self, let engine = self.engine else { return false }
                    if event.keyCode == 49 {
                        self.holdTask?.cancel()
                        self.holdTask = nil
                        if self.holdTriggered {
                            engine.setRate(self.rateBeforeHold)
                            self.holdTriggered = false
                        } else if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                            return false
                        } else {
                            let responder = NSApp.keyWindow?.firstResponder
                            if !(responder is NSTextView) && !(responder is NSTextField) {
                                engine.togglePlayPause()
                            }
                        }
                        return true
                    }
                    return false
                }
                return consumed ? nil : event
            }
        }

        static func toggleFullscreen() {
            DispatchQueue.main.async {
                NSApp.keyWindow?.toggleFullScreen(nil)
            }
        }

        func togglePiP() {
            guard AVPictureInPictureController.isPictureInPictureSupported(),
                  let hostView else {
                NSLog("ReelMac PiP: unsupported or no player layer")
                return
            }
            if let pip = pipController, pip.isPictureInPictureActive {
                pip.stopPictureInPicture()
                return
            }
            if pipController == nil {
                let controller = AVPictureInPictureController(playerLayer: hostView.playerLayer)
                pipController = controller
            }
            guard let pip = pipController else { return }
            if pip.isPictureInPicturePossible {
                pip.startPictureInPicture()
                NSLog("ReelMac PiP: start requested")
            } else {
                // layer 尚未进入可 PiP 状态时，稍等后重试一次
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                    guard let self, let pip = self.pipController else { return }
                    if pip.isPictureInPicturePossible {
                        pip.startPictureInPicture()
                        NSLog("ReelMac PiP: start requested (retry)")
                    } else {
                        NSLog("ReelMac PiP: not possible")
                    }
                }
            }
        }

        func uninstall() {
            if let pipController {
                if pipController.isPictureInPictureActive { pipController.stopPictureInPicture() }
                self.pipController = nil
            }
            if let pipObserver {
                NotificationCenter.default.removeObserver(pipObserver)
                self.pipObserver = nil
            }
            holdTask?.cancel()
            holdTask = nil
            if holdTriggered, let engine {
                let restore = rateBeforeHold
                Task { @MainActor in engine.setRate(restore) }
                holdTriggered = false
            }
            if let keyUpMonitor {
                NSEvent.removeMonitor(keyUpMonitor)
                self.keyUpMonitor = nil
            }
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
                PlayerKeyboardState.activeCount = max(0, PlayerKeyboardState.activeCount - 1)
            }
        }
    }
}

private struct PlayerViewWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct PlayerViewWidthReader: View {
    var body: some View {
        GeometryReader { geo in
            Color.clear.preference(key: PlayerViewWidthKey.self, value: geo.size.width)
        }
    }
}

/// 完整播放壳：环境光 + AVPlayer + 弹幕 + 控制条。
public struct PlayerView: View {
    @ObservedObject public var engine: PlaybackEngine
    public var title: String?
    public var coverURL: String?
    public var danmakuItems: [DanmakuItem]
    public var gears: [Gear]
    public var ambientLevel: Int
    public var danmakuSettings: DanmakuSettings
    public var onSelectGear: ((Gear) -> Void)?
    public var onPrev: (() -> Void)?
    public var onNext: (() -> Void)?
    public var onBack: (() -> Void)?
    public var backLabel: String = "返回"
    public var onRevealMenu: (() -> Void)?
    public var onShowDiagnostics: (() -> Void)? = nil
    public var onRetry: (() -> Void)? = nil
    public var onDetach: (() -> Void)? = nil
    public var onAttach: (() -> Void)? = nil
    public var isAlwaysOnTop: Bool = false
    public var onToggleAlwaysOnTop: (() -> Void)? = nil
    public var videoFitMode: Int = 0
    public var videoRotation: Int = 0
    public var onSelectSpeed: ((Float) -> Void)? = nil
    public var onSelectFit: ((Int) -> Void)? = nil
    public var onRotate: ((Int) -> Void)? = nil
    public var onScreenshot: (() -> Void)? = nil
    public var mergedEnabled: Bool = false
    public var mergedTotalDuration: Double = 0
    public var mergedCurrentTime: Double = 0
    public var mergedEpisodeCount: Int = 0
    public var onSeekMerged: ((Double) -> Void)? = nil
    public var compactControls: Bool = false
    @State private var scrubValue: Double? = nil
    @State private var playerWidth: CGFloat = 0

    public init(engine: PlaybackEngine,
                title: String? = nil,
                coverURL: String? = nil,
                danmakuItems: [DanmakuItem] = [],
                gears: [Gear] = [],
                ambientLevel: Int = 2,
                danmakuSettings: DanmakuSettings = DanmakuSettings(),
                onSelectGear: ((Gear) -> Void)? = nil,
                onSelectSpeed: ((Float) -> Void)? = nil,
                onPrev: (() -> Void)? = nil,
                onNext: (() -> Void)? = nil,
                onBack: (() -> Void)? = nil,
                backLabel: String = "返回",
                onRevealMenu: (() -> Void)? = nil,
                onShowDiagnostics: (() -> Void)? = nil,
                onRetry: (() -> Void)? = nil,
                onDetach: (() -> Void)? = nil,
                onAttach: (() -> Void)? = nil,
                isAlwaysOnTop: Bool = false,
                onToggleAlwaysOnTop: (() -> Void)? = nil,
                videoFitMode: Int = 0,
                videoRotation: Int = 0,
                onSelectFit: ((Int) -> Void)? = nil,
                onRotate: ((Int) -> Void)? = nil,
                onScreenshot: (() -> Void)? = nil,
                mergedEnabled: Bool = false,
                mergedTotalDuration: Double = 0,
                mergedCurrentTime: Double = 0,
                mergedEpisodeCount: Int = 0,
                onSeekMerged: ((Double) -> Void)? = nil,
                compactControls: Bool = false) {
        self.engine = engine
        self.title = title
        self.coverURL = coverURL
        self.danmakuItems = danmakuItems
        self.gears = gears
        self.ambientLevel = ambientLevel
        self.danmakuSettings = danmakuSettings
        self.onSelectGear = onSelectGear
        self.onSelectSpeed = onSelectSpeed
        self.onPrev = onPrev
        self.onNext = onNext
        self.onBack = onBack
        self.backLabel = backLabel
        self.onRevealMenu = onRevealMenu
        self.onShowDiagnostics = onShowDiagnostics
        self.onRetry = onRetry
        self.onDetach = onDetach
        self.onAttach = onAttach
        self.isAlwaysOnTop = isAlwaysOnTop
        self.onToggleAlwaysOnTop = onToggleAlwaysOnTop
        self.videoFitMode = videoFitMode
        self.videoRotation = videoRotation
        self.onSelectFit = onSelectFit
        self.onRotate = onRotate
        self.onScreenshot = onScreenshot
        self.mergedEnabled = mergedEnabled
        self.mergedTotalDuration = mergedTotalDuration
        self.mergedCurrentTime = mergedCurrentTime
        self.mergedEpisodeCount = mergedEpisodeCount
        self.onSeekMerged = onSeekMerged
        self.compactControls = compactControls
    }

    private func compactControlIcon(_ systemName: String, _ help: String,
                                    action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 27, height: 24)
        }
        .buttonStyle(.plain)
        .background(.ultraThinMaterial, in: Capsule())
        .help(help)
    }

    private var fitLabel: String {
        switch videoFitMode {
        case 1: return "画面 · 铺满"
        case 2: return "画面 · 氛围"
        default: return "画面 · 适应"
        }
    }

    private var videoGravity: AVLayerVideoGravity {
        videoFitMode == 1 ? .resizeAspectFill : .resizeAspect
    }

    private var effectiveAmbientLevel: Int {
        videoFitMode == 2 ? max(ambientLevel, 2) : ambientLevel
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            AmbientLightView(coverURL: coverURL, level: effectiveAmbientLevel)
                .clipped()

            AVPlayerLayerView(player: engine.avPlayer, engine: engine,
                              videoGravity: videoGravity,
                              rotationQuadrant: videoRotation)
                .ignoresSafeArea()

            DanmakuOverlay(items: danmakuItems, currentTime: engine.currentTime,
                           isPlaying: engine.state == .playing, settings: danmakuSettings)
                .ignoresSafeArea()

            if engine.state == .loading || engine.state == .buffering {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
            }

            if let message = engine.errorMessage {
                VStack(spacing: 10) {
                    Text("播放异常").font(.headline).foregroundStyle(.white)
                    Text(message).font(.caption).foregroundStyle(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                    if let onRetry {
                        Button("重试") { onRetry() }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 16).padding(.vertical, 6)
                            .background(.white, in: Capsule())
                    }
                }
                .padding()
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
            }

            VStack {
                if let onRevealMenu {
            if compactControls || playerWidth < 560 {
                HStack(spacing: 6) {
                    Spacer()
                    if let onAttach {
                        compactControlIcon("rectangle.compress.vertical", "收回主窗口播放", action: onAttach)
                    }
                    compactControlIcon("pip", "系统画中画 (I)") {
                        NotificationCenter.default.post(name: .guoduoTogglePiP, object: nil)
                    }
                    if let onScreenshot {
                        compactControlIcon("camera", "保存当前画面截图", action: onScreenshot)
                    }
                    if let onToggleAlwaysOnTop {
                        compactControlIcon(isAlwaysOnTop ? "pin.fill" : "pin",
                                           isAlwaysOnTop ? "取消置顶" : "置顶",
                                           action: onToggleAlwaysOnTop)
                    }
                    if let onShowDiagnostics {
                        compactControlIcon("stethoscope", "诊断", action: onShowDiagnostics)
                    }
                    compactControlIcon("slider.horizontal.3", "菜单", action: onRevealMenu)
                }
                .padding(.trailing, 8)
            } else {
                HStack(spacing: 8) {
                    Spacer()
                    Button {
                        NotificationCenter.default.post(name: .guoduoTogglePiP, object: nil)
                    } label: {
                        Label("画中画", systemImage: "pip")
                            .font(.subheadline).foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .help("系统画中画 (I)")
                    if let onScreenshot {
                        Button(action: onScreenshot) {
                            Label("截图", systemImage: "camera")
                                .font(.subheadline).foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .help("保存当前画面截图")
                    }
                    if let onAttach {
                        Button(action: onAttach) {
                            Label("收回", systemImage: "rectangle.compress.vertical")
                                .font(.subheadline).foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .help("收回主窗口播放")
                    }
                    if let onDetach {
                        Button(action: onDetach) {
                            Label("独立窗口", systemImage: "rectangle.on.rectangle")
                                .font(.subheadline).foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .help("弹出独立播放器窗口 (P)")
                    }
                    if let onToggleAlwaysOnTop {
                        Button(action: onToggleAlwaysOnTop) {
                            Label(isAlwaysOnTop ? "已置顶" : "置顶",
                                  systemImage: isAlwaysOnTop ? "pin.fill" : "pin")
                                .font(.subheadline).foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                    }
                    if let onShowDiagnostics {
                        Button(action: onShowDiagnostics) {
                            Label("诊断", systemImage: "stethoscope")
                                .font(.subheadline).foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                    }
                    Button(action: onRevealMenu) {
                        Label("菜单", systemImage: "slider.horizontal.3")
                            .font(.subheadline).foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                }
                .padding(.trailing, 20)
            }
                }
                if let title, let onBack {
                    let tightTitle = compactControls || playerWidth < 430
                    HStack(spacing: tightTitle ? 8 : 12) {
                        Button(action: onBack) {
                            if tightTitle {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 15, weight: .semibold))
                                    .frame(width: 26, height: 26)
                                    .background(.ultraThinMaterial, in: Circle())
                            } else {
                                Label(backLabel, systemImage: "chevron.left")
                            }
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        .help(backLabel)
                        Text(L10n.t(title)).font(tightTitle ? .subheadline.weight(.semibold) : .headline)
                            .foregroundStyle(.white)
                            .lineLimit(1).truncationMode(.tail)
                            .layoutPriority(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, tightTitle ? 14 : 20).padding(.top, 16)
                } else if let title {
                    let tightTitle = compactControls || playerWidth < 430
                    HStack {
                        Text(L10n.t(title)).font(tightTitle ? .subheadline.weight(.semibold) : .headline)
                            .foregroundStyle(.white)
                            .lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, tightTitle ? 14 : 20).padding(.top, 16)
                }
                Spacer()
                controls
            }
        }
        .clipped()
        .background(PlayerViewWidthReader())
        .onPreferenceChange(PlayerViewWidthKey.self) { width in
            if abs(width - playerWidth) > 0.5 { playerWidth = width }
        }
        .onReceive(NotificationCenter.default.publisher(for: .guoduoRevealGlassMenu)) { _ in
            onRevealMenu?()
        }
    }

    enum ControlLayout: Equatable {
        case compact, medium, full
    }

    static func controlLayout(forWidth width: CGFloat) -> ControlLayout {
        if width < 430 { return .compact }
        if width < 680 { return .medium }
        return .full
    }

    private var controlLayout: ControlLayout {
        Self.controlLayout(forWidth: playerWidth)
    }

    private var timelineCurrent: Double {
        mergedEnabled ? mergedCurrentTime : engine.currentTime
    }

    private var timelineDuration: Double {
        mergedEnabled && mergedTotalDuration > 0 ? mergedTotalDuration : engine.duration
    }

    private var controls: some View {
        Group {
            switch controlLayout {
            case .full: fullControls
            case .medium: mediumControls
            case .compact: compactControlsLayout
            }
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .padding(.horizontal, controlLayout == .compact ? 14 : 20)
        .padding(.vertical, controlLayout == .compact ? 10 : 12)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.72)],
                                   startPoint: .top, endPoint: .bottom))
    }

    @ViewBuilder
    private func timelineRow(compact: Bool) -> some View {
        HStack(spacing: compact ? 8 : 12) {
            Text(Self.formatTime(scrubValue ?? timelineCurrent))
                .font((compact ? Font.caption2 : Font.caption).monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize()
            Slider(value: Binding(
                get: { scrubValue ?? timelineCurrent },
                set: { scrubValue = $0 }
            ), in: 0...max(1, timelineDuration), onEditingChanged: { editing in
                if !editing {
                    if let value = scrubValue {
                        if mergedEnabled, let onSeekMerged {
                            onSeekMerged(value)
                        } else {
                            engine.seek(to: value)
                        }
                    }
                    scrubValue = nil
                }
            })
            .tint(.white)
            .layoutPriority(1)
            Text(Self.formatTime(timelineDuration))
                .font((compact ? Font.caption2 : Font.caption).monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize()
            if mergedEnabled && mergedEpisodeCount > 0 && !compact {
                Text(L10n.format("合集 %d 集", mergedEpisodeCount))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.white.opacity(0.16), in: Capsule())
                    .fixedSize()
                    .help("连续时间轴：拖动进度条可跨集跳转")
            }
        }
    }

    @ViewBuilder
    private func transportButtons(compact: Bool) -> some View {
        let iconSize: CGFloat = compact ? 13 : 17
        let playSize: CGFloat = compact ? 18 : 22
        let spacing: CGFloat = compact ? 8 : 16
        HStack(spacing: spacing) {
            if let onPrev {
                Button(action: onPrev) {
                    Image(systemName: "backward.end.fill").font(.system(size: iconSize, weight: .semibold))
                }
                .help("上一集")
            }
            Button(action: { engine.togglePlayPause() }) {
                Image(systemName: engine.state == .playing || engine.state == .buffering ? "pause.fill" : "play.fill")
                    .font(.system(size: playSize, weight: .semibold))
            }
            .help("播放 / 暂停")
            if let onNext {
                Button(action: onNext) {
                    Image(systemName: "forward.end.fill").font(.system(size: iconSize, weight: .semibold))
                }
                .help("下一集")
            }
            Button(action: { engine.skip(by: -10) }) {
                Image(systemName: "10.arrow.trianglehead.counterclockwise")
                    .font(.system(size: iconSize, weight: .semibold))
            }
            .help("后退 10 秒 (← / J)")
            Button(action: { engine.skip(by: 10) }) {
                Image(systemName: "10.arrow.trianglehead.clockwise")
                    .font(.system(size: iconSize, weight: .semibold))
            }
            .help("前进 10 秒 (→ / L)")
            Button(action: toggleFullscreen) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: iconSize, weight: .semibold))
            }
            .help("全屏 (F)")
        }
    }

    @ViewBuilder
    private func gearMenu(iconOnly: Bool) -> some View {
        if !gears.isEmpty {
            Menu {
                ForEach(gears, id: \.id) { g in
                    Button(g.label) {
                        engine.switchGear(to: g)
                        onSelectGear?(g)
                    }
                }
            } label: {
                if iconOnly {
                    Image(systemName: "gearshape.2")
                } else {
                    Label(engine.currentGear?.definition ?? "清晰度", systemImage: "gearshape.2")
                }
            }
            .help("清晰度")
        }
    }

    private var speedMenu: some View {
        Menu {
            ForEach([0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { r in
                Button("\(String(format: "%g", r))x") {
                    if let onSelectSpeed { onSelectSpeed(Float(r)) } else { engine.setRate(Float(r)) }
                }
            }
        } label: {
            Text("\(String(format: "%g", engine.rate))x")
        }
        .help("倍速 ([ / ] 或 S / D 微调)")
    }

    @ViewBuilder
    private func fitMenu(iconOnly: Bool) -> some View {
        Menu {
            Button("适应窗口") { onSelectFit?(0) }
            Button("铺满裁切") { onSelectFit?(1) }
            Button("虚化氛围") { onSelectFit?(2) }
            Divider()
            Button("旋转 0°") { onRotate?(0) }
            Button("旋转 90°") { onRotate?(1) }
            Button("旋转 180°") { onRotate?(2) }
            Button("旋转 270°") { onRotate?(3) }
        } label: {
            if iconOnly {
                Image(systemName: "aspectratio")
            } else {
                Label(fitLabel, systemImage: "aspectratio")
            }
        }
        .help("画面适配与旋转")
    }

    private var muteButton: some View {
        Button(action: { engine.toggleMute() }) {
            Image(systemName: engine.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
        }
        .help(engine.isMuted ? "取消静音 (M)" : "静音 (M)")
    }

    private var volumeSlider: some View {
        Slider(value: Binding(
            get: { engine.volume },
            set: { engine.setVolume($0) }
        ), in: 0...1)
            .help("音量 (↑ / ↓)")
    }

    private var fullControls: some View {
        VStack(spacing: 8) {
            timelineRow(compact: false)
            HStack(spacing: 16) {
                transportButtons(compact: false)
                Spacer()
                gearMenu(iconOnly: false)
                speedMenu
                fitMenu(iconOnly: false)
                HStack(spacing: 4) {
                    muteButton
                    volumeSlider.frame(width: 80)
                }
            }
        }
    }

    private var mediumControls: some View {
        VStack(spacing: 8) {
            timelineRow(compact: false)
            HStack(spacing: 8) {
                transportButtons(compact: true)
                Spacer(minLength: 4)
                gearMenu(iconOnly: true)
                speedMenu
                fitMenu(iconOnly: true)
                HStack(spacing: 4) {
                    muteButton
                    volumeSlider.frame(width: 54)
                }
            }
        }
    }

    private var compactControlsLayout: some View {
        VStack(spacing: 6) {
            timelineRow(compact: true)
            HStack(spacing: 8) {
                transportButtons(compact: true)
                Spacer(minLength: 4)
                gearMenu(iconOnly: true)
                speedMenu
                fitMenu(iconOnly: true)
            }
            HStack(spacing: 6) {
                muteButton
                volumeSlider
            }
        }
    }

    private func toggleFullscreen() {
        DispatchQueue.main.async {
            NSApp.keyWindow?.toggleFullScreen(nil)
        }
    }

    public static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "00:00" }
        let s = Int(seconds)
        if s >= 3600 {
            return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
        }
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}
