import AppKit
import AVFoundation
import Combine
import Foundation
import GuoDuoKit
import MediaPlayer

extension AppState {
    // MARK: - 预约（Phase 2）

    public func isReserved(_ seriesId: String) -> Bool {
        upcomingReservations.contains { $0.seriesId == seriesId }
    }

    public func loadReservations() {
        guard isLoggedIn else {
            onlineReservations = []
            upcomingReservations = []
            return
        }
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            let on = (try? c.reservations(online: true)) ?? []
            let off = (try? c.reservations(online: false)) ?? []
            await MainActor.run {
                self.onlineReservations = on
                self.upcomingReservations = off
                PageCache.write(CachedReservations(online: on, upcoming: off,
                                                   savedAt: Date().timeIntervalSince1970),
                                key: "reservations")
            }
        }
    }

    public func setReservation(seriesId: String, add: Bool) {
        guard isLoggedIn else {
            showNotice("请先登录后预约上线提醒")
            return
        }
        let c = catalog
        Task.detached { [weak self] in
            guard let self else { return }
            do {
                try c.setReservation(seriesId: seriesId, add: add)
                let on = (try? c.reservations(online: true)) ?? []
                let off = (try? c.reservations(online: false)) ?? []
                await MainActor.run {
                    self.onlineReservations = on
                    self.upcomingReservations = off
                    PageCache.write(CachedReservations(online: on, upcoming: off,
                                                       savedAt: Date().timeIntervalSince1970),
                                    key: "reservations")
                    self.showNotice(add ? "已预约" : "已取消预约")
                }
            } catch {
                await MainActor.run {
                    self.showNotice("预约失败：\(error.localizedDescription)")
                }
            }
        }
    }
}
