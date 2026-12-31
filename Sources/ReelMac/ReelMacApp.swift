import AppKit
import GuoDuoKit
import SwiftUI

extension Notification.Name {
    static let guoduoReopenMain = Notification.Name("com.reelmac.reopen.main")
    static let guoduoFocusPlayerWindow = Notification.Name("com.reelmac.focus.player")
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var keyMonitor: Any?
    private var windowObservers: [NSObjectProtocol] = []
    private var mainMenu: NSMenu?
    private var menuGuardTimer: Timer?
    var onTerminate: (() -> Void)?
    var onCommand: ((String) -> Void)?
    var isPlayerActive: (() -> Bool)?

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
                self?.installMainMenu()
                self?.interceptMainWindowClose()
            })
        }
        windowObservers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                 object: nil, queue: .main) { [weak self] _ in
            self?.installMainMenu()
        })
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.installMainMenu() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.installMainMenu() }
        menuGuardTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self else { return }
            if let m = NSApp.mainMenu, !m.items.contains(where: { $0.title == "播放" }) {
                self.installMainMenu()
            }
        }
        if let menuGuardTimer { RunLoop.main.add(menuGuardTimer, forMode: .common) }
        refreshDockBadge()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        for item in windowObservers { NotificationCenter.default.removeObserver(item) }
        windowObservers.removeAll()
        menuGuardTimer?.invalidate()
        menuGuardTimer = nil
        onTerminate?()
    }

    // MARK: - 中文精简菜单栏

    private func makeItem(_ title: String, action: Selector?, key: String = "",
                          mods: NSEvent.ModifierFlags = [.command], target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = mods
        item.target = target
        return item
    }

    func installMainMenu() {
        guard let root = NSApp.mainMenu else { return }
        if root.items.contains(where: { $0.title == "播放" }) { return }
        root.removeAllItems()

        // 幕客（应用菜单）
        let appItem = NSMenuItem(title: "幕客", action: nil, keyEquivalent: "")
        let appMenu = NSMenu(title: "幕客")
        appMenu.addItem(makeItem("关于幕客", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), target: NSApp))
        appMenu.addItem(.separator())
        appMenu.addItem(makeItem("设置…", action: #selector(menuOpenSettings(_:)), key: ",", target: self))
        appMenu.addItem(makeItem("检查更新…", action: #selector(menuCheckUpdate(_:)), target: self))
        appMenu.addItem(.separator())
        appMenu.addItem(makeItem("隐藏幕客", action: #selector(NSApplication.hide(_:)), key: "h", target: NSApp))
        appMenu.addItem(makeItem("隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)),
                                 key: "h", mods: [.command, .option], target: NSApp))
        appMenu.addItem(makeItem("全部显示", action: #selector(NSApplication.unhideAllApplications(_:)), target: NSApp))
        appMenu.addItem(.separator())
        appMenu.addItem(makeItem("退出幕客", action: #selector(NSApplication.terminate(_:)), key: "q", target: NSApp))
        appItem.submenu = appMenu
        root.addItem(appItem)

        // 播放
        let playItem = NSMenuItem(title: "播放", action: nil, keyEquivalent: "")
        let playMenu = NSMenu(title: "播放")
        playMenu.addItem(makeItem("播放 / 暂停", action: #selector(menuPlayPause(_:)), target: self))
        playMenu.addItem(makeItem("上一集", action: #selector(menuPrevEpisode(_:)), target: self))
        playMenu.addItem(makeItem("下一集", action: #selector(menuNextEpisode(_:)), target: self))
        playMenu.addItem(.separator())
        playMenu.addItem(makeItem("手机遥控二维码", action: #selector(menuRemoteQR(_:)), target: self))
        playMenu.addItem(makeItem("刷新首页", action: #selector(menuRefreshHome(_:)), key: "r", target: self))
        playMenu.addItem(makeItem("切换深浅主题", action: #selector(menuToggleTheme(_:)), target: self))
        playItem.submenu = playMenu
        root.addItem(playItem)

        // 编辑（保留文本输入的标准快捷键）
        let editItem = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(makeItem("撤销", action: #selector(menuUndo(_:)), key: "z", target: self))
        editMenu.addItem(makeItem("重做", action: #selector(menuRedo(_:)), key: "z", mods: [.command, .shift], target: self))
        editMenu.addItem(.separator())
        editMenu.addItem(makeItem("剪切", action: #selector(NSText.cut(_:)), key: "x"))
        editMenu.addItem(makeItem("复制", action: #selector(NSText.copy(_:)), key: "c"))
        editMenu.addItem(makeItem("粘贴", action: #selector(NSText.paste(_:)), key: "v"))
        editMenu.addItem(makeItem("全选", action: #selector(NSText.selectAll(_:)), key: "a"))
        editItem.submenu = editMenu
        root.addItem(editItem)

        mainMenu = root
        interceptMainWindowClose()
    }

    @objc private func menuUndo(_ sender: Any?) {
        NSApp.sendAction(Selector(("undo:")), to: nil, from: sender)
    }

    @objc private func menuRedo(_ sender: Any?) {
        NSApp.sendAction(Selector(("redo:")), to: nil, from: sender)
    }

    @objc private func menuOpenSettings(_ sender: Any?) { onCommand?("settings") }
    @objc private func menuCheckUpdate(_ sender: Any?) { onCommand?("update") }
    @objc private func menuPlayPause(_ sender: Any?) { onCommand?("playpause") }
    @objc private func menuPrevEpisode(_ sender: Any?) { onCommand?("prev") }
    @objc private func menuNextEpisode(_ sender: Any?) { onCommand?("next") }
    @objc private func menuRemoteQR(_ sender: Any?) { onCommand?("remoteQR") }
    @objc private func menuRefreshHome(_ sender: Any?) { onCommand?("refresh") }
    @objc private func menuToggleTheme(_ sender: Any?) { onCommand?("theme") }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(menuPlayPause(_:)), #selector(menuPrevEpisode(_:)), #selector(menuNextEpisode(_:)):
            return isPlayerActive?() ?? false
        default:
            return true
        }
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

    /// 主窗口（非独立播放器）。关闭按钮只是隐藏它，保留窗口对象以便 Dock/菜单重新显示。
    private var mainAppWindow: NSWindow? {
        NSApp.windows.first(where: { $0.title.contains("幕客 · ReelMac") && !$0.title.contains("独立播放器") })
    }

    func activateMainWindowIfAvailable() {
        if let w = mainAppWindow {
            NSApp.unhide(nil)
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @objc private func hideMainWindow(_ sender: Any?) {
        mainAppWindow?.orderOut(nil)
    }

    private func interceptMainWindowClose() {
        guard let w = mainAppWindow, let button = w.standardWindowButton(.closeButton) else { return }
        if button.target !== self || button.action != #selector(hideMainWindow(_:)) {
            button.target = self
            button.action = #selector(hideMainWindow(_:))
        }
    }

    /// 主窗口关闭后点 Dock 图标：主窗口还在（已隐藏）就重新显示；否则请求独立播放器打开主窗口。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if mainAppWindow != nil {
            activateMainWindowIfAvailable()
            return true
        }
        NotificationCenter.default.post(name: .guoduoReopenMain, object: nil)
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
                    appDelegate.onCommand = { [weak appState] command in
                        guard let appState else { return }
                        switch command {
                        case "settings":
                            appDelegate.activateMainWindowIfAvailable()
                            appState.selectTab(.settings)
                        case "update":
                            UpdateManager.shared.checkForUpdates()
                        case "playpause":
                            appState.remoteTogglePlay()
                        case "prev", "next":
                            let delta = command == "prev" ? -1 : 1
                            let idx = appState.engine.meta.episodeIndex + delta
                            appState.playEpisode(idx, usePlaybackContext: true)
                            appState.revealPlayerIfNeeded()
                        case "remoteQR":
                            appDelegate.activateMainWindowIfAvailable()
                            RemoteQRWindowController.shared.show(state: appState)
                        case "refresh":
                            appDelegate.activateMainWindowIfAvailable()
                            Task { await appState.refresh() }
                        case "theme":
                            appState.themeMode = appState.isDark ? .light : .dark
                        default:
                            break
                        }
                    }
                    appDelegate.isPlayerActive = { [weak appState] in
                        guard let appState else { return false }
                        return appState.path.last?.isPlayer == true || appState.isPlayerDetached
                    }
                    DispatchQueue.main.async { appDelegate.installMainMenu() }
                }
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1360, height: 860)
        .commandsRemoved()

        Window("幕客 · 独立播放器", id: "player") {
            IndependentPlayerView(state: state)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 420, height: 760)
        .commandsRemoved()
    }
}
