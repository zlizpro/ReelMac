import Foundation

/// 播放网络测速：媒体代理收到的字节 + AVPlayer 上报的估算带宽，供自动清晰度选档。
public final class PlaybackNetMeter: @unchecked Sendable {
    public static let shared = PlaybackNetMeter()

    private let lock = NSLock()
    private var samples: [(t: TimeInterval, n: Int)] = []
    private var last: (bps: Double, at: TimeInterval)?

    private init() {}

    public func add(_ bytes: Int) {
        guard bytes > 0 else { return }
        let now = Date.timeIntervalSinceReferenceDate
        lock.lock()
        samples.append((now, bytes))
        samples.removeAll { now - $0.t > 4 }
        if let first = samples.first, now - first.t >= 1 {
            let total = samples.reduce(0) { $0 + $1.n }
            guard total >= 256 * 1024 else { lock.unlock(); return }
            last = (Double(total) * 8 / (now - first.t), now)
        }
        lock.unlock()
    }

    public var bps: Double? {
        lock.lock(); defer { lock.unlock() }
        guard let l = last, Date.timeIntervalSinceReferenceDate - l.at < 600 else { return nil }
        return l.bps
    }

    public func reset() {
        lock.lock()
        samples.removeAll()
        last = nil
        lock.unlock()
    }
}
