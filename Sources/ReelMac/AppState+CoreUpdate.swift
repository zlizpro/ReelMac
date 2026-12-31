import AppKit
import AVFoundation
import Combine
import Foundation
import GuoDuoKit
import MediaPlayer

extension AppState {
    // MARK: - Core 热更（宿主式 dylib 热替换 + Ed25519 签名源）

    public func restartApp() {
        let path = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-n", path]
        try? p.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { NSApp.terminate(nil) }
    }

    public func restartForCoreUpdate() { coreUpdate.restartForCoreUpdate() }
    public func snoozeCoreUpdate() { coreUpdate.snooze() }
    public func refreshCoreUpdateStatus() { coreUpdate.refreshStatus() }
    public func checkCoreUpdate() { coreUpdate.check() }
    public func setCoreUpdateChannel(mode: String, customUrl: String? = nil) {
        coreUpdate.setChannel(mode: mode, customUrl: customUrl)
    }
    public func rollbackCoreUpdate() { coreUpdate.rollback() }
}
