import Foundation
import GuoDuoKit
import os

/// 启动阶段计时：把 launch → stateInit → rootAppear → homeAppear → cached/network/image 的毫秒数写入
/// Application Support/ReelMac/startup_trace.json，同时发统一日志，方便后续回归对比。
enum StartupTrace {
    private static let logger = Logger(subsystem: "com.reelmac.app", category: "startup")
    private static let lock = NSLock()
    private static let start = Date()
    private static var events: [(String, Double)] = []
    private static let fileURL = AppPaths.supportDirectory().appendingPathComponent("startup_trace.json")

    static func mark(_ name: String) {
        let now = Date()
        lock.lock()
        if events.contains(where: { $0.0 == name }) {
            lock.unlock()
            return
        }
        let ms = now.timeIntervalSince(start) * 1000
        events.append((name, ms))
        let snapshot = events
        lock.unlock()

        logger.info("startup \(name, privacy: .public) +\(Int(ms))ms")
        let rows = snapshot.map { ["name": $0.0, "ms": $0.1] }
        if let data = try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
