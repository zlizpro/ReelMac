import Foundation
import AppKit
import Sparkle

/// Sparkle 2 自动更新封装：管理 appcast 地址、自动检查与手动检查。
/// - bundle 侧配置见 Resources/Info.plist（SUFeedURL / SUPublicEDKey / SUEnableAutomaticChecks）
/// - 发行侧签名、公证与 appcast 生成见 scripts/release.sh
public final class UpdateManager: NSObject, ObservableObject, SPUUpdaterDelegate {
    public static let shared = UpdateManager()

    public enum DefaultsKey {
        public static let feedURL = "reelmac.update.feedURL"
        public static let autoCheck = "reelmac.update.autoCheck"
        public static let autoDownload = "reelmac.update.autoDownload"
    }

    @Published public private(set) var statusText: String = "尚未检查更新"
    @Published public private(set) var lastError: String?
    @Published public private(set) var updateInProgress: Bool = false
    @Published public var feedURLText: String = ""
    @Published public var autoCheckEnabled: Bool = false {
        didSet {
            updater?.automaticallyChecksForUpdates = autoCheckEnabled
            UserDefaults.standard.set(autoCheckEnabled, forKey: DefaultsKey.autoCheck)
        }
    }
    @Published public var autoDownloadEnabled: Bool = false {
        didSet {
            updater?.automaticallyDownloadsUpdates = autoDownloadEnabled
            UserDefaults.standard.set(autoDownloadEnabled, forKey: DefaultsKey.autoDownload)
        }
    }

    private var updater: SPUUpdater?

    public override init() {
        let defaults = UserDefaults.standard
        let plistFeed = (Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String) ?? ""
        feedURLText = defaults.string(forKey: DefaultsKey.feedURL) ?? plistFeed
        let autoCheck = defaults.object(forKey: DefaultsKey.autoCheck) != nil
            ? defaults.bool(forKey: DefaultsKey.autoCheck)
            : defaults.bool(forKey: "SUEnableAutomaticChecks")
        let autoDownload = defaults.object(forKey: DefaultsKey.autoDownload) != nil
            ? defaults.bool(forKey: DefaultsKey.autoDownload)
            : defaults.bool(forKey: "SUAutomaticallyUpdate")
        autoCheckEnabled = autoCheck
        autoDownloadEnabled = autoDownload

        super.init()
        let host = Bundle.main
        let driver = SPUStandardUserDriver(hostBundle: host, delegate: nil)
        let u = SPUUpdater(
            hostBundle: host,
            applicationBundle: host,
            userDriver: driver,
            delegate: self
        )
        updater = u
        u.automaticallyChecksForUpdates = autoCheck
        u.automaticallyDownloadsUpdates = autoDownload
        u.sendsSystemProfile = false

        do {
            try u.start()
        } catch {
            lastError = error.localizedDescription
            statusText = "更新器启动失败：\(error.localizedDescription)"
        }
    }

    /// 动态提供 appcast 地址；设置页修改后立即生效，无需重新打包。
    public func feedURLString(for updater: SPUUpdater) -> String? {
        let text = feedURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    public func setFeedURL(_ url: String) {
        let text = url.trimmingCharacters(in: .whitespacesAndNewlines)
        feedURLText = text
        if text.isEmpty { UserDefaults.standard.removeObject(forKey: DefaultsKey.feedURL) }
        else { UserDefaults.standard.set(text, forKey: DefaultsKey.feedURL) }
    }

    public func checkForUpdates() {
        lastError = nil
        guard !feedURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            statusText = "请先设置更新源地址"
            lastError = "SUFeedURL is empty"
            return
        }
        statusText = "正在检查更新…"
        updateInProgress = true
        updater?.checkForUpdates()
    }

    // MARK: - SPUUpdaterDelegate

    public func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        updateInProgress = false
        statusText = "已是最新版本（\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")）"
    }

    public func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        updateInProgress = false
        statusText = "发现新版本 \(item.versionString)"
    }

    public func updater(_ updater: SPUUpdater, failedToDownloadUpdate item: SUAppcastItem, error: Error) {
        updateInProgress = false
        lastError = error.localizedDescription
        statusText = "更新下载失败：\(error.localizedDescription)"
    }

    public func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        updateInProgress = false
        lastError = error.localizedDescription
        statusText = "更新检查失败：\(error.localizedDescription)"
    }
}
