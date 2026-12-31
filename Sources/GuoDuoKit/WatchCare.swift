import Foundation

/// 移植自原版 `care/WatchCare.java` 与 `care/RestMode.java`：
/// - 累计观看每满 60 分钟提醒一次（不暂停）
/// - 整点提示：关闭 / 一直显示 / 每 30 分钟 / 每 60 分钟
/// - 强制休息时段：到点全应用拦截，遥控器返回 423
public final class WatchCare {
    public static let shared = WatchCare()

    public static let remindStepMinutes = 60
    public static let clockModeLabels = ["关闭", "一直显示", "每 30 分钟", "每 60 分钟"]
    public static let warnOptions = [60, 30, 15]

    private static let breakMs: Int64 = 10 * 60 * 1000
    private let lock = NSLock()
    private var lastTickMs: Int64 = 0
    private var accMs: Int64 = 0
    private var shownSteps = 0
    private var lastClockKey: Int64 = -1

    private init() {}

    public static func label(minute: Int) -> String {
        let m = ((minute % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", m / 60, m % 60)
    }

    public static func windowLabel(start: Int, end: Int) -> String {
        label(minute: start) + " ~ " + (end <= start ? "次日 " : "") + label(minute: end)
    }

    public static func rangeLabel(start: Int, end: Int) -> String {
        let len = ((end - start) % 1440 + 1440) % 1440
        var dur = ""
        if len / 60 > 0 { dur += "\(len / 60) 小时" }
        if len % 60 > 0 { dur += (dur.isEmpty ? "" : " ") + "\(len % 60) 分" }
        return windowLabel(start: start, end: end) + " · 共 " + dur
    }

    public static func durationLabel(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) 分钟" }
        return m == 0 ? "\(h) 小时" : "\(h) 小时 \(m) 分钟"
    }

    /// 强制休息判定：start == end 视为不生效；start > end 跨午夜。
    public static func inWindow(minute: Int, start: Int, end: Int) -> Bool {
        if start == end { return false }
        return start < end ? (minute >= start && minute < end) : (minute >= start || minute < end)
    }

    public func isResting(prefs: AppPreferences, now: Date = Date()) -> Bool {
        guard prefs.restOn else { return false }
        let m = Calendar.current.component(.hour, from: now) * 60 +
                Calendar.current.component(.minute, from: now)
        return Self.inWindow(minute: m, start: prefs.restStart, end: prefs.restEnd)
    }

    /// 距离强制休息开始的秒数（用于开始前提示），不在休息时段返回 nil。
    public func restEndsAt(prefs: AppPreferences, now: Date = Date()) -> Date? {
        guard prefs.restOn, isResting(prefs: prefs, now: now) else { return nil }
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day], from: now)
        comps.hour = prefs.restEnd / 60
        comps.minute = prefs.restEnd % 60
        comps.second = 0
        guard var end = cal.date(from: comps) else { return nil }
        if end <= now { end = cal.date(byAdding: .day, value: 1, to: end) ?? end }
        return end
    }

    public func secondsUntilRest(prefs: AppPreferences, now: Date = Date()) -> Int? {
        guard prefs.restOn, !isResting(prefs: prefs, now: now) else { return nil }
        // start == end 视为不生效（与 inWindow 一致），不存在“即将进入休息”
        if prefs.restStart == prefs.restEnd { return nil }
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day], from: now)
        comps.hour = prefs.restStart / 60
        comps.minute = prefs.restStart % 60
        comps.second = 0
        guard var next = cal.date(from: comps) else { return nil }
        if next <= now { next = cal.date(byAdding: .day, value: 1, to: next) ?? next }
        return max(0, Int(next.timeIntervalSince(now)))
    }

    public func resetWatch() {
        lock.lock(); defer { lock.unlock() }
        lastTickMs = 0; accMs = 0; shownSteps = 0
    }

    /// 播放器心跳（只在真正播放时调用）。返回本次刚跨过的累计观看分钟数，否则 nil。
    public func onWatching(remindOn: Bool, now: Date = Date()) -> Int? {
        let ms = Int64(now.timeIntervalSince1970 * 1000)
        lock.lock(); defer { lock.unlock() }
        let delta = lastTickMs <= 0 ? 0 : ms - lastTickMs
        if delta < 0 || delta > Self.breakMs {
            accMs = 0; shownSteps = 0
        } else {
            accMs += min(delta, 5_000)
        }
        lastTickMs = ms
        guard remindOn else { return nil }
        let stepMs = Int64(Self.remindStepMinutes) * 60_000
        let reached = Int(accMs / stepMs)
        guard reached > shownSteps else { return nil }
        shownSteps = reached
        return reached * Self.remindStepMinutes
    }

    /// 整点报时：返回需要显示的 HH:MM，否则 nil。
    public func clockDue(mode: Int, now: Date = Date()) -> String? {
        let step: Int
        switch mode {
        case 2: step = 30
        case 3: step = 60
        default: return nil
        }
        let cal = Calendar.current
        let minute = cal.component(.minute, from: now)
        guard minute % step == 0 else { return nil }
        let day = cal.ordinality(of: .day, in: .year, for: now) ?? 1
        let key = Int64(cal.component(.year, from: now)) * 100_000
                + Int64(day) * 10_000
                + Int64(cal.component(.hour, from: now)) * 100
                + Int64(minute)
        lock.lock(); defer { lock.unlock() }
        guard key != lastClockKey else { return nil }
        lastClockKey = key
        return String(format: "%02d:%02d", cal.component(.hour, from: now), minute)
    }

    /// 始终显示时钟时的当前 HH:MM。
    public static func clockText(now: Date = Date()) -> String {
        let cal = Calendar.current
        return String(format: "%02d:%02d", cal.component(.hour, from: now),
                      cal.component(.minute, from: now))
    }
}
