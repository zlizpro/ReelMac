import AppKit
import GuoDuoKit
import SwiftUI

/// 获取 SwiftUI 窗口背后的 NSWindow，用于设置比例、初始尺寸和置顶。
struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in onWindow(view?.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { [weak nsView] in onWindow(nsView?.window) }
    }
}

/// 独立播放器窗口：共享主 AppState/PlaybackEngine，按视频方向自动定尺寸并锁定宽高比。
struct IndependentPlayerView: View {
    @ObservedObject public var state: AppState
    @Environment(\.openWindow) private var openWindow
    @State private var window: NSWindow?
    @State private var appliedAspect: CGFloat = 0
    @State private var didPosition = false

    var body: some View {
        PlayerContainerView(state: state, inIndependentWindow: true)
            .frame(minWidth: 320, minHeight: 240)
            .overlay {
                if state.prefs.usageConsent && state.isResting {
                    RestModeView(state: state)
                }
            }
            .background(WindowAccessor { w in
                guard let w else { return }
                if window !== w {
                    window = w
                    configure(w)
                }
            })
            .onAppear {
                StartupTrace.mark("playerWindowAppear")
                updateWindowTitle()
            }
            .onHover { inside in
                // 鼠标移入独立窗口且 App 已激活时先拿到 key，避免第一下点击只激活窗口、控件“没反应”。
                guard inside, NSApp.isActive, let window, !window.isKeyWindow else { return }
                window.makeKey()
            }
            .onChange(of: state.engine.presentationSize) { _ in
                adaptWindow(force: false)
            }
            .onChange(of: state.engine.meta.title) { _ in updateWindowTitle() }
            .onChange(of: state.engine.meta.episodeNo) { _ in updateWindowTitle() }
            .onChange(of: state.playbackDetail?.title) { _ in updateWindowTitle() }
            .onChange(of: state.playerWindowAlwaysOnTop) { _ in
                applyWindowLevel()
            }
            .onChange(of: state.isPlayerDetached) { detached in
                if !detached {
                    state.autoDetachedCompact = false
                    focusMainWindow()
                    window?.close()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .guoduoReopenMain)) { _ in
                openWindow(id: "main")
            }
            .onReceive(NotificationCenter.default.publisher(for: .guoduoFocusPlayerWindow)) { _ in
                if let window {
                    NSApp.unhide(nil)
                    window.collectionBehavior.insert(.moveToActiveSpace)
                    if window.isMiniaturized { window.deminiaturize(nil) }
                    window.makeKeyAndOrderFront(nil)
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
                guard let closing = note.object as? NSWindow, closing === window else { return }
                if state.isPlayerDetached {
                    state.isPlayerDetached = false
                    state.autoDetachedCompact = false
                    state.engine.pause()
                }
            }
            .onDisappear {
                // 用户点独立窗口红叉关闭：暂停并回到主窗口（主窗口若仍在）。
                if state.isPlayerDetached {
                    state.isPlayerDetached = false
                    state.autoDetachedCompact = false
                    state.engine.pause()
                }
            }
    }

    private func configure(_ w: NSWindow) {
        // macOS 可能恢复上次的独立播放器窗口；未处于独立播放状态时直接关掉，避免凭空多出窗口。
        guard state.isPlayerDetached else {
            DispatchQueue.main.async { w.close() }
            return
        }
        w.styleMask.insert(.resizable)
        w.minSize = NSSize(width: 320, height: 240)
        w.isExcludedFromWindowsMenu = true
        updateWindowTitle()
        applyWindowLevel()
        DispatchQueue.main.async {
            self.adaptWindow(force: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            self.adaptWindow(force: true)
        }
    }

    private func updateWindowTitle() {
        guard let window else { return }
        let name = state.playbackDetail?.title ?? state.engine.meta.title
        var title = "幕客 · 独立播放器"
        if !name.isEmpty { title += " · \(name)" }
        if state.engine.meta.episodeNo > 0 { title += " · 第 \(state.engine.meta.episodeNo) 集" }
        if window.title != title { window.title = title }
    }

    private func applyWindowLevel() {
        window?.level = state.playerWindowAlwaysOnTop ? .floating : .normal
    }

    private func focusMainWindow() {
        openWindow(id: "main")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            if let main = NSApp.windows.first(where: { $0.title.contains("幕客 · ReelMac") && !($0 is NSPanel) }) {
                NSApp.unhide(nil)
                main.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    private func adaptWindow(force: Bool) {
        guard let window else { return }
        let ratio = state.engine.videoAspectRatio ?? (9.0 / 16.0)
        guard ratio.isFinite, ratio > 0.1, ratio < 10 else { return }
        if !force, abs(ratio - appliedAspect) < 0.01 { return }
        let first = appliedAspect == 0
        appliedAspect = ratio
        window.contentAspectRatio = NSSize(width: ratio, height: 1)

        let screen = window.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let compact = state.autoDetachedCompact
        let maxW = visible.width * (compact ? 0.36 : 0.72)
        let maxH = visible.height * (compact ? 0.42 : 0.84)
        var w = maxW
        var h = w / ratio
        if h > maxH {
            h = maxH
            w = h * ratio
        }
        w = max(320, min(maxW, w))
        h = max(240, h)
        let size = NSSize(width: round(w), height: round(h))
        window.setContentSize(size)
        if first || !didPosition || force {
            if compact {
                var frame = window.frame
                let margin: CGFloat = 18
                frame.origin.x = visible.maxX - frame.width - margin
                frame.origin.y = visible.maxY - frame.height - margin
                window.setFrame(frame, display: true)
            } else {
                window.center()
            }
        } else {
            var frame = window.frame
            if frame.maxX > visible.maxX { frame.origin.x = visible.maxX - frame.width }
            if frame.minX < visible.minX { frame.origin.x = visible.minX }
            if frame.maxY > visible.maxY { frame.origin.y = visible.maxY - frame.height }
            if frame.minY < visible.minY { frame.origin.y = visible.minY }
            window.setFrame(frame, display: true)
        }
        didPosition = true
        applyWindowLevel()
    }
}
