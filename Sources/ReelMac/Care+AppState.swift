import Foundation
import AppKit
import GuoDuoKit

extension AppState {
    // MARK: - 关怀计时

     func startCareTimer() {
        careTimer?.invalidate()
        careTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.careTick() }
        }
    }

    private func careTick() {
        let now = Date()
        refreshTimeBasedThemeIfNeeded()
        syncRestingState(now: now)
        downloads.tick()
        if isResting { return }
        guard engine.state == .playing else {
            lastCareTick = now
            return
        }
        let delta = now.timeIntervalSince(lastCareTick)
        lastCareTick = now
        guard delta < 10 else { return }   // 暂停或后台回来不补算

        // 定时停止：只累计真正播放的时间
        if prefs.sleepTimerMinutes > 0 {
            sleepAccumMs += delta * 1000
            if sleepAccumMs >= Double(prefs.sleepTimerMinutes) * 60_000 {
                sleepAccumMs = 0
                engine.pause()
                showNotice("定时停止：已暂停播放")
            }
        } else {
            sleepAccumMs = 0
        }

        if let minutes = care.onWatching(remindOn: prefs.careRemindOn, now: now) {
            careMessage = "已连续观看 \(WatchCare.durationLabel(minutes))，休息一下吧"
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if self.careMessage?.contains("已连续观看") == true { self.careMessage = nil }
            }
        }
        if let clock = care.clockDue(mode: prefs.clockMode, now: now) {
            clockOverlay = clock
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if self.clockOverlay == clock { self.clockOverlay = nil }
            }
        }
        let seconds = care.secondsUntilRest(prefs: prefs, now: now)
        if restSecondsLeft != seconds { restSecondsLeft = seconds }
    }
}
