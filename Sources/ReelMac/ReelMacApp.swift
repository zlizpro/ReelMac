import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var keyMonitor: Any?
    var onTerminate: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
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
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        onTerminate?()
    }
}

@main
struct ReelMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState()
    @StateObject private var updater = UpdateManager.shared

    var body: some Scene {
        WindowGroup("幕客 · ReelMac") {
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
    }
}
