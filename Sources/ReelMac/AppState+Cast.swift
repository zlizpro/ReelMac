import AppKit
import Combine
import Foundation
import GuoDuoKit

public struct CastSessionInfo: Equatable, Sendable {
    public var title: String
    public var url: URL
    public var mime: String?

    public init(title: String, url: URL, mime: String?) {
        self.title = title
        self.url = url
        self.mime = mime
    }
}

extension AppState {
    // MARK: - 投屏接收配置

    func castDefaultDeviceName() -> String {
        let host = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        let short = host.components(separatedBy: ".").first ?? host
        return "幕客(\(short.isEmpty ? "Mac" : short))"
    }

    public func resolvedCastDeviceName() -> String {
        let custom = prefs.castReceiverName.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? castDefaultDeviceName() : custom
    }

    func setupCastReceiverIfNeeded() {
        guard !castReceiverConfigured else { return }
        castReceiverConfigured = true
        castReceiver.onStatus = { [weak self] running, message, port in
            guard let self else { return }
            self.castReceiverRunning = running
            self.castReceiverPort = port
            self.castReceiverError = message.isEmpty ? nil : message
        }
        castReceiver.onMedia = { [weak self] url, title, mime in
            self?.startCastSession(url: url, title: title, mime: mime)
        }
        castReceiver.onPlay = { [weak self] in
            guard let self, self.castSession != nil else { return }
            if self.castEngine.state == .paused {
                self.castEngine.play()
            } else if self.castEngine.state == .ended {
                let volume = self.castEngine.volume
                self.castEngine.seek(to: 0)
                self.castEngine.setVolume(volume)
                self.castEngine.play()
            }
        }
        castReceiver.onPause = { [weak self] in self?.castEngine.pause() }
        castReceiver.onStop = { [weak self] in self?.stopCastPlayback() }
        castReceiver.onSeek = { [weak self] seconds in self?.castEngine.seek(to: seconds) }
        castReceiver.onVolume = { [weak self] volume in
            self?.castEngine.setVolume(Float(volume) / 100.0)
        }
        castReceiver.isPaired = { [weak self] ip in
            self?.isCastDevicePaired(ip: ip) ?? false
        }
        castReceiver.requestPairing = { [weak self] ip in
            guard let self else { return false }
            return await self.requestCastPairing(ip: ip)
        }
        castEngine.onFinalFailure = { [weak self] message in
            self?.castReceiver.updatePlayback(transportState: "STOPPED")
            self?.showNotice("投屏播放失败：\(message)", seconds: 3.0)
        }
        castEngine.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.syncCastSnapshotFromEngine() }
        }.store(in: &mediaCancellables)
    }

    public func startCastReceiver() {
        setupCastReceiverIfNeeded()
        guard prefs.castReceiverEnabled else { return }
        castReceiver.start(deviceName: resolvedCastDeviceName())
    }

    public func stopCastReceiver() {
        resolveCastPairing(allow: false)
        if castSession != nil { stopCastPlayback() }
        castReceiver.stop()
        castReceiverRunning = false
        castReceiverPort = 0
    }

    func syncCastReceiverWithPrefs(old: AppPreferences) {
        if old.castReceiverEnabled != prefs.castReceiverEnabled {
            if prefs.castReceiverEnabled { startCastReceiver() } else { stopCastReceiver() }
        }
        if old.castReceiverName != prefs.castReceiverName {
            castReceiver.updateDeviceName(resolvedCastDeviceName())
        }
        // 设备名可能依赖主机名；确保已启动时同步一次
        if prefs.castReceiverEnabled && castReceiverRunning {
            castReceiver.updateDeviceName(resolvedCastDeviceName())
        }
    }

    // MARK: - 播放

    static func cleanCastTitle(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [" · 播放", " - 播放", "·播放"] where t.hasSuffix(suffix) {
            t = String(t.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return t.isEmpty ? "DLNA 投屏" : t
    }

    public var castDisplayTitle: String {
        Self.cleanCastTitle(castSession?.title ?? "DLNA 投屏")
    }

    public func syncCastSnapshotNow() { syncCastSnapshotFromEngine() }

    public func startCastSession(url: URL, title: String, mime: String?) {
        if engine.state == .playing || engine.state == .buffering { engine.pause() }
        let title = Self.cleanCastTitle(title)
        castSession = CastSessionInfo(title: title, url: url, mime: mime)
        let gear = Gear.cast(url: url, mime: mime)
        let vol = Float(castReceiver.currentSnapshot().volume) / 100.0
        castEngine.setVolume(vol)
        castEngine.load(gear: gear, startAt: 0, autoPlay: true,
                        meta: PlaybackMeta(seriesId: "cast", title: title, cover: "", episodeIndex: 0, episodeNo: 0),
                        gears: [gear])
        showNotice("正在投屏：\(title)", seconds: 2.2)
    }

    public func retryCastPlayback() {
        guard let session = castSession else { return }
        let gear = Gear.cast(url: session.url, mime: session.mime)
        castEngine.load(gear: gear, startAt: 0, autoPlay: true,
                        meta: PlaybackMeta(seriesId: "cast", title: session.title, cover: "", episodeIndex: 0, episodeNo: 0),
                        gears: [gear])
    }

    public func stopCastPlayback() {
        castEngine.stop()
        castSession = nil
        castReceiver.updatePlayback(transportState: "STOPPED", position: 0, duration: 0)
    }

    private func syncCastSnapshotFromEngine() {
        let state: String
        switch castEngine.state {
        case .playing: state = "PLAYING"
        case .paused: state = "PAUSED_PLAYBACK"
        case .loading, .buffering: state = "TRANSITIONING"
        case .ended, .failed: state = "STOPPED"
        case .idle: state = castSession == nil ? "NO_MEDIA_PRESENT" : "TRANSITIONING"
        }
        castReceiver.updatePlayback(transportState: state,
                                    position: castEngine.currentTime,
                                    duration: castEngine.duration,
                                    volume: Int((castEngine.volume * 100).rounded()))
    }

    // MARK: - 配对

    public func isCastDevicePaired(ip: String) -> Bool {
        prefs.castPairedDevices.contains { $0.ip == ip }
    }

    public func requestCastPairing(ip: String) async -> Bool {
        if isCastDevicePaired(ip: ip) { return true }
        if castPairRequest != nil { return false }
        castPairRequest = CastPairRequest(ip: ip)
        castReceiverError = nil
        NSApp.requestUserAttention(.criticalRequest)
        NSSound.beep()
        return await withCheckedContinuation { cont in
            castPairContinuation = cont
            castPairTimeoutTask?.cancel()
            castPairTimeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 25_000_000_000)
                guard !Task.isCancelled, let self, self.castPairRequest?.ip == ip else { return }
                self.resolveCastPairing(allow: false)
            }
        }
    }

    public func resolveCastPairing(allow: Bool) {
        guard let req = castPairRequest else { return }
        castPairRequest = nil
        castPairTimeoutTask?.cancel()
        castPairTimeoutTask = nil
        if allow {
            updatePrefs { p in
                p.castPairedDevices.removeAll { $0.ip == req.ip }
                p.castPairedDevices.append(CastPairedDevice(ip: req.ip))
            }
            showNotice("已允许 \(req.ip) 投屏")
        } else {
            showNotice("已拒绝 \(req.ip) 的投屏请求")
        }
        let cont = castPairContinuation
        castPairContinuation = nil
        cont?.resume(returning: allow)
    }

    public func removePairedCastDevice(_ ip: String) {
        updatePrefs { $0.castPairedDevices.removeAll { $0.ip == ip } }
        showNotice("已移除配对设备 \(ip)")
    }
}
