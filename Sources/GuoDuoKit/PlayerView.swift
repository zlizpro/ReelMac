import AVFoundation
import AppKit
import SwiftUI

extension Notification.Name {
    public static let guoduoRevealGlassMenu = Notification.Name("com.guoduomac.reveal.glassmenu")
    public static let guoduoRequestDetachPlayer = Notification.Name("com.guoduomac.request.detach")
}

/// 播放页键盘监控是否激活；激活时 AppDelegate 不再抢 Space/Return/Esc。
public enum PlayerKeyboardState {
    public static var activeCount = 0
}

/// AVPlayerLayer 宿主视图：窗口/全屏 resize 时同步 layer 尺寸。
final class PlayerLayerHostView: NSView {
    override func layout() {
        super.layout()
        layer?.frame = bounds
    }
}

/// macOS 上的 AVPlayerLayer 承载视图。
public struct AVPlayerLayerView: NSViewRepresentable {
    public let player: AVPlayer
    public var engine: PlaybackEngine

    public init(player: AVPlayer, engine: PlaybackEngine) {
        self.player = player
        self.engine = engine
    }

    public func makeNSView(context: Context) -> NSView {
        let view = PlayerLayerHostView()
        view.wantsLayer = true
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        layer.frame = view.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer = layer
        context.coordinator.install()
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        if let layer = nsView.layer as? AVPlayerLayer {
            layer.player = player
            layer.frame = nsView.bounds
        }
    }

    public static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    public func makeCoordinator() -> Coordinator { Coordinator(engine: engine) }

    public final class Coordinator {
        private weak var engine: PlaybackEngine?
        private var monitor: Any?
        init(engine: PlaybackEngine) { self.engine = engine }

        func install() {
            guard monitor == nil else { return }
            PlayerKeyboardState.activeCount += 1
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let engine = self.engine else { return event }
                // 带 Cmd/Ctrl/Option 的快捷键（如 ⌘F、⌘Q）交还系统；输入框聚焦时（菜单内评论）交还输入框。
                if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                    return event
                }
                let responder = NSApp.keyWindow?.firstResponder
                if responder is NSTextView || responder is NSTextField { return event }
                switch event.keyCode {
                case 49: engine.togglePlayPause(); return nil                 // Space
                case 123: engine.skip(by: -10); return nil                     // ←
                case 124: engine.skip(by: 10); return nil                      // →
                case 126: engine.setVolume(engine.volume + 0.1); return nil    // ↑
                case 125: engine.setVolume(engine.volume - 0.1); return nil    // ↓
                case 36, 76: engine.togglePlayPause(); return nil              // Return / Enter
                case 53, 27:                                                   // Esc / menu
                    NotificationCenter.default.post(name: .guoduoRevealGlassMenu, object: nil)
                    return nil
                default:
                    switch event.charactersIgnoringModifiers?.lowercased() {
                    case "j": engine.skip(by: -10); return nil
                    case "l": engine.skip(by: 10); return nil
                    case "k": engine.pause(); return nil
                    case "m": engine.toggleMute(); return nil
                    case "f": Self.toggleFullscreen(); return nil
                    case "p":
                        NotificationCenter.default.post(name: .guoduoRequestDetachPlayer, object: nil)
                        return nil
                    default: return event
                    }
                }
            }
        }

        static func toggleFullscreen() {
            DispatchQueue.main.async {
                NSApp.keyWindow?.toggleFullScreen(nil)
            }
        }

        func uninstall() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
                PlayerKeyboardState.activeCount = max(0, PlayerKeyboardState.activeCount - 1)
            }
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
    public var onRevealMenu: (() -> Void)?
    public var onShowDiagnostics: (() -> Void)? = nil
    public var onRetry: (() -> Void)? = nil
    public var onDetach: (() -> Void)? = nil
    public var onAttach: (() -> Void)? = nil
    public var isAlwaysOnTop: Bool = false
    public var onToggleAlwaysOnTop: (() -> Void)? = nil
    @State private var scrubValue: Double? = nil

    public init(engine: PlaybackEngine,
                title: String? = nil,
                coverURL: String? = nil,
                danmakuItems: [DanmakuItem] = [],
                gears: [Gear] = [],
                ambientLevel: Int = 2,
                danmakuSettings: DanmakuSettings = DanmakuSettings(),
                onSelectGear: ((Gear) -> Void)? = nil,
                onPrev: (() -> Void)? = nil,
                onNext: (() -> Void)? = nil,
                onBack: (() -> Void)? = nil,
                onRevealMenu: (() -> Void)? = nil,
                onShowDiagnostics: (() -> Void)? = nil,
                onRetry: (() -> Void)? = nil,
                onDetach: (() -> Void)? = nil,
                onAttach: (() -> Void)? = nil,
                isAlwaysOnTop: Bool = false,
                onToggleAlwaysOnTop: (() -> Void)? = nil) {
        self.engine = engine
        self.title = title
        self.coverURL = coverURL
        self.danmakuItems = danmakuItems
        self.gears = gears
        self.ambientLevel = ambientLevel
        self.danmakuSettings = danmakuSettings
        self.onSelectGear = onSelectGear
        self.onPrev = onPrev
        self.onNext = onNext
        self.onBack = onBack
        self.onRevealMenu = onRevealMenu
        self.onShowDiagnostics = onShowDiagnostics
        self.onRetry = onRetry
        self.onDetach = onDetach
        self.onAttach = onAttach
        self.isAlwaysOnTop = isAlwaysOnTop
        self.onToggleAlwaysOnTop = onToggleAlwaysOnTop
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            AmbientLightView(coverURL: coverURL, level: ambientLevel)
                .clipped()

            AVPlayerLayerView(player: engine.avPlayer, engine: engine)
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
                    HStack(spacing: 8) {
                        Spacer()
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
                if let title, let onBack {
                    HStack {
                        Button(action: onBack) {
                            Label("返回", systemImage: "chevron.left")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        Text(title).font(.headline).foregroundStyle(.white)
                        Spacer()
                    }
                    .padding(.horizontal, 20).padding(.top, 16)
                } else if let title {
                    HStack {
                        Text(title).font(.headline).foregroundStyle(.white)
                        Spacer()
                    }
                    .padding(.horizontal, 20).padding(.top, 16)
                }
                Spacer()
                controls
            }
        }
        .clipped()
        .onReceive(NotificationCenter.default.publisher(for: .guoduoRevealGlassMenu)) { _ in
            onRevealMenu?()
        }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Text(Self.formatTime(scrubValue ?? engine.currentTime))
                    .font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.85))
                Slider(value: Binding(
                    get: { scrubValue ?? engine.currentTime },
                    set: { scrubValue = $0 }
                ), in: 0...max(1, engine.duration), onEditingChanged: { editing in
                    if !editing {
                        if let value = scrubValue { engine.seek(to: value) }
                        scrubValue = nil
                    }
                })
                .tint(.white)
                Text(Self.formatTime(engine.duration))
                    .font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.85))
            }

            HStack(spacing: 16) {
                if let onPrev { Button(action: onPrev) { Image(systemName: "backward.end.fill") } }
                Button(action: { engine.togglePlayPause() }) {
                    Image(systemName: engine.state == .playing || engine.state == .buffering ? "pause.fill" : "play.fill")
                        .font(.title2)
                }
                if let onNext { Button(action: onNext) { Image(systemName: "forward.end.fill") } }
                Button(action: { engine.skip(by: -10) }) { Image(systemName: "10.arrow.trianglehead.counterclockwise") }
                    .help("后退 10 秒 (← / J)")
                Button(action: { engine.skip(by: 10) }) { Image(systemName: "10.arrow.trianglehead.clockwise") }
                    .help("前进 10 秒 (→ / L)")
                Button(action: toggleFullscreen) { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .help("全屏 (F)")

                Spacer()

                if !gears.isEmpty {
                    Menu {
                        ForEach(gears, id: \.id) { g in
                            Button(g.label) {
                                engine.switchGear(to: g)
                                onSelectGear?(g)
                            }
                        }
                    } label: {
                        Label(engine.currentGear?.definition ?? "清晰度", systemImage: "gearshape.2")
                    }
                }

                Menu {
                    ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { r in
                        Button("\(String(format: "%g", r))x") { engine.setRate(Float(r)) }
                    }
                } label: {
                    Text("\(String(format: "%g", engine.rate))x")
                }

                HStack(spacing: 4) {
                    Button(action: { engine.toggleMute() }) {
                        Image(systemName: engine.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    }
                    .help(engine.isMuted ? "取消静音 (M)" : "静音 (M)")
                    Slider(value: Binding(
                        get: { engine.volume },
                        set: { engine.setVolume($0) }
                    ), in: 0...1)
                    .frame(width: 80)
                    .help("音量 (↑ / ↓)")
                }
            }
            .foregroundStyle(.white)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .top, endPoint: .bottom))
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
