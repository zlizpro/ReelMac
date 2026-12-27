import AppKit
import GuoDuoKit
import SwiftUI

extension Notification.Name {
    static let guoduoReopenMain = Notification.Name("com.reelmac.reopen.main")
    static let guoduoFocusPlayerWindow = Notification.Name("com.reelmac.focus.player")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var keyMonitor: Any?
    private var windowObservers: [NSObjectProtocol] = []
    var onTerminate: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        StartupTrace.mark("appLaunch")
        NSApp.setActivationPolicy(.regular)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // ⌘F：聚焦搜索框（顶栏或搜索页），在玩家页时先回到搜索页。
            let mods = event.modifierFlags.intersection([.command, .control, .option])
            if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "f" {
                NotificationCenter.default.post(name: .guoduoFocusSearch, object: nil)
                return nil
            }
            // 播放页自己的键盘监控已接管 Space/Return/Esc 等，避免双重处理或吞键。
            if PlayerKeyboardState.activeCount > 0 { return event }
            // 正在编辑文本（搜索框/评论框/设置输入框等）时，把按键原样交给输入框，
            // 否则 Return/Space/Esc 会被全局遥控快捷键吞掉，导致回车不能搜索、打不出空格。
            let responder = NSApp.keyWindow?.firstResponder
            if responder is NSTextView || responder is NSTextField { return event }
            if !mods.isEmpty {
                return event
            }
            let key: String?
            switch event.keyCode {
            case 36, 76: key = "ok"          // Return / Enter
            case 53: key = "back"            // Escape
            case 49: key = "playpause"       // Space
            case 27: key = "menu"            // Escape (alternate)
            default: key = nil
            }
            if let key {
                NotificationCenter.default.post(
                    name: .guoduoRemoteKey, object: nil,
                    userInfo: ["key": key, "phase": "tap"]
                )
                return nil
            }
            return event
        }
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification,
                     NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
            windowObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refreshDockBadge()
            })
        }
        refreshDockBadge()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        windowObservers.forEach { NotificationCenter.default.removeObserver($0) }
        windowObservers.removeAll()
        onTerminate?()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func windowList(_ sender: NSApplication = NSApp) -> [NSWindow] {
        sender.windows.filter {
            $0.styleMask.contains(.titled) && !$0.title.isEmpty
                && !($0 is NSPanel)
                && ($0.isVisible || $0.isMiniaturized)
        }
    }

    private func refreshDockBadge() {
        let count = windowList().count
        NSApp.dockTile.badgeLabel = count > 1 ? "\(count)" : nil
        NSApp.dockTile.display()
    }

    /// 右键 Dock 图标：隐藏系统自动窗口列表，自己统一显示「窗口数量 + 每个窗口标题」。
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let windows = windowList(sender)
        let menu = NSMenu()
        menu.autoenablesItems = false
        let header = NSMenuItem(title: "窗口数量：\(windows.count) 个", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        if !windows.isEmpty { menu.addItem(.separator()) }
        for w in windows {
            let item = NSMenuItem(title: w.title, action: #selector(dockSelectWindow(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = w
            item.isEnabled = true
            if w.isKeyWindow { item.state = .on }
            menu.addItem(item)
        }
        return menu
    }

    @objc private func dockSelectWindow(_ sender: NSMenuItem) {
        guard let w = sender.representedObject as? NSWindow else { return }
        NSApp.unhide(nil)
        w.collectionBehavior.insert(.moveToActiveSpace)
        if w.isMiniaturized { w.deminiaturize(nil) }
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 主窗口关闭后点 Dock 图标：请求现存窗口（独立播放器）打开主窗口。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let mainVisible = sender.windows.contains { $0.isVisible && $0.title.contains("幕客 · ReelMac") }
        if !mainVisible {
            NotificationCenter.default.post(name: .guoduoReopenMain, object: nil)
        }
        return true
    }
}

@main
struct ReelMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState()
    @StateObject private var updater = UpdateManager.shared

    var body: some Scene {
        Window("幕客 · ReelMac", id: "main") {
            RootView(state: state)
                .frame(minWidth: 980, minHeight: 640)
                .onAppear {
                    let appState = state
                    appDelegate.onTerminate = { [weak appState] in appState?.stop() }
                }
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1360, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("幕客") {
                Button("刷新首页") { Task { await state.refresh() } }
                Button("手机遥控二维码") { state.path = [.remoteQR] }
                Divider()
                Button("切换深浅主题") {
                    state.themeMode = state.isDark ? .light : .dark
                }
                Divider()
                Button("检查更新…") { updater.checkForUpdates() }
                    .disabled(updater.updateInProgress)
            }
        }

        Window("幕客 · 独立播放器", id: "player") {
            IndependentPlayerView(state: state)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 420, height: 760)
    }
}
