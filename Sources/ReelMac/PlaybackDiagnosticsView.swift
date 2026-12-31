import AppKit
import GuoDuoKit
import SwiftUI

/// 播放诊断面板：一键诊断、重试当前集、脱敏复制。
public struct PlaybackDiagnosticsView: View {
    @ObservedObject public var state: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var busy = false
    @State private var dnsText = "未检测"
    @State private var playProbeText = "未检测"
    @State private var repairLog: [String] = []
    @State private var lastRun = Date()

    public init(state: AppState) {
        self.state = state
    }

    private var engine: PlaybackEngine { state.engine }

    private var playbackDetail: Detail? { state.playbackDetail ?? state.detail }

    private var currentEpisodeVid: String? {
        guard let d = playbackDetail, !d.episodes.isEmpty else { return nil }
        let idx = max(0, min(engine.meta.episodeIndex, d.episodes.count - 1))
        return d.episodes[idx].vid
    }

    private var failureStage: String {
        if engine.state != .failed && engine.errorMessage == nil { return "正常播放" }
        let msg = engine.errorMessage ?? ""
        if msg.contains("停滞") { return "播放停滞（45 秒看门狗）" }
        if msg.contains("身份") || msg.contains("鉴权") || msg.contains("401") || msg.contains("403") { return "鉴权 / 播放身份" }
        if msg.contains("Could not connect") || msg.contains("502") || msg.contains("连接") || msg.contains("超时") { return "媒体流 / 本地代理" }
        if msg.contains("暂无可用播放源") || msg.contains("没有可用") { return "上游取流 / 清晰度" }
        return "取流 / 播放失败"
    }

    private var statusText: String {
        switch engine.state {
        case .idle: return "空闲"
        case .loading: return "加载中"
        case .playing: return "播放中"
        case .buffering: return "缓冲中"
        case .paused: return "已暂停"
        case .ended: return "已结束"
        case .failed: return "失败"
        }
    }

    private var gearLine: String {
        guard let g = engine.currentGear else { return "无" }
        let codec = g.codec ?? "-"
        let res = "\(g.width ?? 0)×\(g.height ?? 0)"
        return "\(g.definition) · \(codec) · \(res) · \(Int(g.fps ?? 0))fps"
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "stethoscope").foregroundStyle(Color.rmAccent)
                Text("播放诊断").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.rmText)
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(RMGhostButtonStyle())
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            .background(Color.rmSurface)
            Rectangle().fill(Color.rmBorder).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Button {
                            Task { await runDiagnose() }
                        } label: {
                            HStack(spacing: 5) {
                                if busy { ProgressView().controlSize(.small) }
                                Text(busy ? "诊断中…" : "一键诊断")
                            }
                        }
                        .buttonStyle(RMGhostButtonStyle())
                        .disabled(busy)

                        Button("重试播放并重新探测") {
                            state.retryCurrentPlayback()
                            Task {
                                try? await Task.sleep(nanoseconds: 800_000_000)
                                await runDiagnose()
                            }
                        }
                        .buttonStyle(RMGhostButtonStyle())
                        .disabled(busy)

                        Button {
                            Task {
                                busy = true
                                repairLog = await state.autoRepairPlayback()
                                busy = false
                                await runDiagnose()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                if busy { ProgressView().controlSize(.small) }
                                Text("一键自动修复")
                            }
                        }
                        .buttonStyle(RMPrimaryButtonStyle())
                        .disabled(busy)

                        Button("复制诊断信息") { copyReport() }
                            .buttonStyle(RMGhostButtonStyle())

                        Button("清空轨迹") { state.clearPlaybackRecoveryTrace() }
                            .buttonStyle(RMGhostButtonStyle())
                            .disabled(state.playbackRecoveryTrace.isEmpty)

                        Spacer()
                        Text("最近诊断 \(timeString(lastRun))")
                            .font(.system(size: 10)).foregroundStyle(Color.rmMuted)
                    }

                    section("播放状态") {
                        kv("状态", statusText + (engine.errorMessage.map { " · \($0)" } ?? ""))
                        kv("失败阶段", failureStage)
                        kv("下一集预取", engine.hasQueuedNext ? "已预加载下一集" : "未预加载")
                        kv("剧集", "\(engine.meta.title) · 第 \(engine.meta.episodeNo) 集")
                        kv("进度", "\(fmtTime(engine.currentTime)) / \(fmtTime(engine.duration)) · 缓冲 \(fmtTime(engine.buffered))")
                        kv("速度 / 音量", String(format: "%.2fx / %.0f%%", engine.rate, engine.volume * 100))
                        kv("清晰度", gearLine)
                        kv("清晰度档数", "\(engine.availableGears.count)")
                    }

                    section("片源") {
                        kv("当前地址", sanitize(engine.currentGear?.mainUrl ?? "无"))
                        kv("备用地址数", "\(engine.currentGear?.backupUrls?.count ?? 0)")
                        kv("取流探测", playProbeText)
                    }

                    section("网络探测（DNS）") {
                        Text(dnsText)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Color.rmSecondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if !state.playbackRecoveryTrace.isEmpty {
                        section("恢复轨迹（最近 \(state.playbackRecoveryTrace.count) 条）") {
                            ForEach(Array(state.playbackRecoveryTrace.suffix(12).enumerated()), id: \.offset) { _, line in
                                Text(sanitize(line))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Color.rmSecondary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }

                    if !repairLog.isEmpty {
                        section("自动修复记录") {
                            ForEach(Array(repairLog.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.rmText)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }

                    section("环境") {
                        kv("Core 版本 / 目标", "\(state.catalog.coreVersion) · \(state.catalog.target)")
                        kv("媒体服务", sanitize(state.catalog.mediaBaseURL))
                        kv("App 版本", Bundle.main.appInfoShortVersion)
                        kv("屏幕刷新 / 预热", "\(state.detail == nil ? "未打开详情" : "已打开详情")")
                    }
                }
                .padding(18)
            }
        }
        .frame(width: 700, height: 620)
        .background(Color.rmCanvas)
        .task { await runDiagnose() }
    }

    // MARK: - Actions

    @MainActor
    private func runDiagnose() async {
        busy = true
        defer { busy = false; lastRun = Date() }

        let host = "api5-normal-sinfonlinea.fqnovel.com"
        let c = state.catalog
        let dnsResult: [String: Any]? = await Task.detached {
            try? c.raw("dns.probe", params: ["host": host])
        }.value
        dnsText = sanitize(prettyJSON(dnsResult ?? ["error": "DNS 探测无返回"]))

        guard let vid = currentEpisodeVid, let seriesID = playbackDetail?.id else {
            playProbeText = "当前没有在播放的剧集"
            return
        }
        let other = OtherSources.isOther(seriesID)
        playProbeText = await Task.detached {
            if other {
                do {
                    let gears = try await OtherSources.shared.play(seriesId: seriesID, vid: vid)
                    return "外源重取成功：\(gears.count) 个清晰度"
                } catch {
                    return "外源重取失败：\(error.localizedDescription)"
                }
            }
            do {
                let r = try c.play(vid: vid, fresh: true)
                return "fresh 重取成功：\(r.gears.count) 个清晰度"
            } catch {
                return "fresh 重取失败：\(error.localizedDescription)"
            }
        }.value
    }

    private func copyReport() {
        var lines: [String] = []
        lines.append("【幕客播放诊断】\(timeString(Date()))")
        lines.append("App: \(Bundle.main.appInfoShortVersion)")
        lines.append("Core: \(state.catalog.coreVersion) · \(state.catalog.target)")
        lines.append("状态: \(statusText)\(engine.errorMessage.map { " · \($0)" } ?? "")")
        lines.append("失败阶段: \(failureStage)")
        lines.append("下一集预取: \(engine.hasQueuedNext ? "已预加载" : "未预加载")")
        lines.append("剧集: \(engine.meta.title) · 第 \(engine.meta.episodeNo) 集")
        lines.append("进度: \(fmtTime(engine.currentTime)) / \(fmtTime(engine.duration)) · 缓冲 \(fmtTime(engine.buffered))")
        lines.append("倍速/音量: \(String(format: "%.2fx / %.0f%%", engine.rate, engine.volume * 100))")
        lines.append("清晰度: \(gearLine)")
        lines.append("清晰度档数: \(engine.availableGears.count)")
        lines.append("片源地址: \(engine.currentGear?.mainUrl ?? "无")")
        lines.append("取流探测: \(playProbeText)")
        lines.append("DNS 探测:")
        lines.append(dnsText)
        if !state.playbackRecoveryTrace.isEmpty {
            lines.append("恢复轨迹:")
            lines.append(contentsOf: state.playbackRecoveryTrace.suffix(30).map { sanitize($0) })
        }
        let report = sanitize(lines.joined(separator: "\n"))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        state.showNotice("已复制脱敏诊断信息")
    }

    // MARK: - UI helpers

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.rmText)
            VStack(alignment: .leading, spacing: 6) { content() }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.rmBorder, lineWidth: 1))
        }
    }

    private func kv(_ key: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(key)
                .font(.system(size: 11)).foregroundStyle(Color.rmSecondary)
                .frame(width: 96, alignment: .leading)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Color.rmText)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func fmtTime(_ t: Double) -> String {
        guard t.isFinite, t >= 0 else { return "00:00" }
        let s = Int(t)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    private func timeString(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }

    private func prettyJSON(_ obj: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj,
                                                       options: [.prettyPrinted, .sortedKeys]),
              let s = String(data: data, encoding: .utf8) else { return "\(obj)" }
        return s
    }

    /// 复制/展示前脱敏：去掉 URL query、Cookie/Token 字段、长十六进制/ JWT、用户目录。
    private func sanitize(_ raw: String) -> String {
        var s = raw
        s = s.replacingOccurrences(of: #"(https?://[^\s"?]+)\?[^\s"]*"#, with: "$1?…", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?i)"(token|sign|signature|authorization|cookie|password|secret|key)"\s*:\s*"[^"]*""#,
                                   with: #""$1":"[REDACTED]""#, options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?i)(cookie|authorization|token|signature)\s*[:=]\s*[^\s,;"\n]+"#,
                                   with: "$1=[REDACTED]", options: .regularExpression)
        s = s.replacingOccurrences(of: #"eyJ[A-Za-z0-9._-]{20,}"#, with: "[REDACTED]", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[A-Fa-f0-9]{32,}"#, with: "[REDACTED]", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(\d{1,3})\.(\d{1,3})\.\d{1,3}\.\d{1,3}"#,
                                   with: "$1.$2.x.x", options: .regularExpression)
        s = s.replacingOccurrences(of: #"/Users/[^/\s"]+"#, with: "~", options: .regularExpression)
        return s
    }
}

private extension Bundle {
    var appInfoShortVersion: String {
        let v = infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        let b = infoDictionary?["CFBundleVersion"] as? String ?? "0"
        return "\(v) (\(b))"
    }
}
