import AppKit
import GuoDuoKit
import SwiftUI

// MARK: - 登录（扫码 + 手机号验证码）

public struct LoginView: View {
    @ObservedObject public var state: AppState
    @State private var mode = 0                 // 0 扫码 / 1 手机号
    @State private var qrImage: NSImage?
    @State private var qrToken = ""
    @State private var qrState = "准备中…"
    @State private var phone = ""
    @State private var code = ""
    @State private var sessionId = ""
    @State private var codeSent = false
    @State private var busy = false

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Button { state.goBack() } label: { Label("返回", systemImage: "chevron.left") }
                    .buttonStyle(.plain)
                Spacer()
            }

            Text("登录果多账号").font(.title2.bold())
            Text("登录后收藏与观看进度会与手机同步。").font(.subheadline).foregroundStyle(.secondary)

            Picker("登录方式", selection: $mode) {
                Text("扫码登录").tag(0)
                Text("手机号登录").tag(1)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 420)

            if mode == 0 {
                qrSection
            } else {
                phoneSection
            }
            Spacer()
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task { await startQR() }
    }

    private var qrSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(Color.white)
                if let qrImage {
                    Image(nsImage: qrImage).interpolation(.none).resizable().frame(width: 200, height: 200)
                } else {
                    ProgressView().frame(width: 200, height: 200)
                }
            }
            .padding(12)
            Text(qrState).font(.subheadline).foregroundStyle(.secondary)
            HStack {
                Button("刷新二维码") { Task { await startQR() } }.buttonStyle(.bordered)
                Button("粘贴图片中的二维码") { pasteQRImage() }.buttonStyle(.bordered)
            }
        }
    }

    private var phoneSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("手机号", text: $phone).textFieldStyle(.roundedBorder).frame(width: 200)
                Button(codeSent ? "重新发送" : "获取验证码") { Task { await sendCode() } }
                    .buttonStyle(.bordered).disabled(busy || phone.isEmpty)
            }
            HStack {
                TextField("验证码", text: $code).textFieldStyle(.roundedBorder).frame(width: 140)
                Button("登录") { Task { await doPhoneLogin() } }
                    .buttonStyle(.borderedProminent).disabled(busy || code.isEmpty || sessionId.isEmpty)
            }
            if busy { ProgressView().controlSize(.small) }
        }
    }

    private func startQR() async {
        qrState = "正在获取二维码…"
        qrImage = nil
        let c = state.catalog
        do {
            let res = try await Task.detached { try c.qrStart() }.value
            qrToken = res.token
            qrImage = Self.decodeDataURL(res.qr ?? "")
            qrState = "请用手机扫码并在手机上确认"
            pollQR(token: res.token)
        } catch {
            qrState = "获取失败：\(error.localizedDescription)"
        }
    }

    private func pollQR(token: String) {
        Task { @MainActor in
            for _ in 0..<60 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard qrToken == token else { return }
                do {
                    let res = try await state.catalog.qrPoll(token: token)
                    switch res.state {
                    case "confirmed":
                        qrState = "登录成功"
                        state.loadAccount()
                        state.showNotice("登录成功")
                        state.goBack()
                        return
                    case "scanned": qrState = "已扫码，请在手机上确认"
                    case "canceled": qrState = "已取消"; return
                    case "expired": qrState = "二维码已过期，请刷新"; return
                    default: break
                    }
                } catch { qrState = "轮询失败：\(error.localizedDescription)" }
            }
            qrState = "二维码已过期，请刷新"
        }
    }

    private func sendCode() async {
        busy = true
        let c = state.catalog
        do {
            let res = try await Task.detached { try c.phoneSendCode(phone: self.phone, sessionId: self.sessionId) }.value
            sessionId = res.sessionId ?? ""
            codeSent = true
            state.showNotice("验证码已发送")
        } catch {
            state.showNotice("发送失败：\(error.localizedDescription)")
        }
        busy = false
    }

    private func doPhoneLogin() async {
        busy = true
        let c = state.catalog
        do {
            _ = try await Task.detached { try c.phoneLogin(phone: self.phone, code: self.code, sessionId: self.sessionId) }.value
            state.loadAccount()
            state.showNotice("登录成功")
            state.goBack()
        } catch {
            let msg = error.localizedDescription
            if msg.contains("MFA") || msg.contains("二次验证") {
                _ = try? await Task.detached { try c.phoneVerifyMFA(sessionId: self.sessionId) }.value
                state.loadAccount()
                state.showNotice("登录成功")
                state.goBack()
            } else {
                state.showNotice("登录失败：\(msg)")
            }
        }
        busy = false
    }

    private func pasteQRImage() {
        guard let img = NSPasteboard.general.readObjects(forClasses: [NSImage.self], options: nil)?.first as? NSImage,
              let tiff = img.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            state.showNotice("剪贴板中没有图片")
            return
        }
        // 核心 login.qr.start 生成的是红果登录二维码；图片识别由用户手机完成，
        // 这里给出提示并聚焦当前二维码，避免误导。
        _ = png
        state.showNotice("请用手机扫描上方二维码登录")
    }

    private static func decodeDataURL(_ s: String) -> NSImage? {
        var b64 = s
        if s.hasPrefix("data:"), let comma = s.firstIndex(of: ",") {
            b64 = String(s[s.index(after: comma)...])
        }
        guard let data = Data(base64Encoded: b64.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return NSImage(data: data)
    }
}

// MARK: - 设置页

public struct SettingsView: View {
    @ObservedObject public var state: AppState
    @ObservedObject public var updater = UpdateManager.shared
    @State private var passwordInput = ""
    @State private var restStartMinute: Int = 23 * 60 + 30
    @State private var restEndMinute: Int = 7 * 60

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Button { state.goBack() } label: { Label("返回", systemImage: "chevron.left") }
                        .buttonStyle(.plain)
                    Text("设置").font(.title2.bold())
                }

                GroupBox("外观与播放") {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker("主题", selection: Binding(
                            get: { state.themeMode },
                            set: { m in state.themeMode = m; state.updatePrefs { $0.themeMode = m.rawValue } }
                        )) {
                            ForEach(ThemeMode.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented).frame(maxWidth: 420)

                        Picker("默认清晰度", selection: Binding(
                            get: { state.prefs.quality },
                            set: { q in state.updatePrefs { $0.quality = q } }
                        )) {
                            ForEach(["1080p", "720p", "540p", "480p", "360p"], id: \.self) { Text($0).tag($0) }
                        }
                        .frame(maxWidth: 260)

                        Toggle("自动连播下一集", isOn: Binding(
                            get: { state.prefs.autoplayNext },
                            set: { v in state.updatePrefs { $0.autoplayNext = v } }
                        ))
                        Toggle("专辑架焦点静音预告（停稳 1.2 秒）", isOn: Binding(
                            get: { state.prefs.homePreview },
                            set: { v in state.updatePrefs { $0.homePreview = v }; if !v { state.preview.cancel() } }
                        ))
                        Picker("环境光强度", selection: Binding(
                            get: { state.prefs.ambientLevel },
                            set: { v in state.updatePrefs { $0.ambientLevel = v } }
                        )) {
                            Text("关闭").tag(0); Text("弱").tag(1); Text("中").tag(2); Text("强").tag(3)
                        }
                        .frame(maxWidth: 260)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }

                GroupBox("弹幕") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("显示弹幕", isOn: Binding(
                            get: { state.danmakuSettings.enabled },
                            set: { state.updateDanmakuSettings(now($0, for: \.enabled)) }
                        ))
                        HStack {
                            Text("速度")
                            Spacer()
                            Picker("", selection: Binding(
                                get: { state.danmakuSettings.speedIndex },
                                set: { state.updateDanmakuSettings(now($0, for: \.speedIndex)) }
                            )) {
                                ForEach(Array(DanmakuSettings.speedLabels.enumerated()), id: \.offset) { i, l in
                                    Text(l).tag(i)
                                }
                            }
                            .frame(width: 160)
                        }
                        HStack {
                            Text("字号")
                            Spacer()
                            Picker("", selection: Binding(
                                get: { state.danmakuSettings.sizeIndex },
                                set: { state.updateDanmakuSettings(now($0, for: \.sizeIndex)) }
                            )) {
                                ForEach(Array(DanmakuSettings.sizeLabels.enumerated()), id: \.offset) { i, l in
                                    Text(l).tag(i)
                                }
                            }
                            .frame(width: 160)
                        }
                        HStack {
                            Text("透明度")
                            Spacer()
                            Picker("", selection: Binding(
                                get: { state.danmakuSettings.alphaIndex },
                                set: { state.updateDanmakuSettings(now($0, for: \.alphaIndex)) }
                            )) {
                                ForEach(Array(DanmakuSettings.alphaLabels.enumerated()), id: \.offset) { i, l in
                                    Text(l).tag(i)
                                }
                            }
                            .frame(width: 160)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }

                GroupBox("健康关怀") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("连续观看每 1 小时提醒", isOn: Binding(
                            get: { state.prefs.careRemindOn },
                            set: { v in state.updatePrefs { $0.careRemindOn = v } }
                        ))
                        HStack {
                            Text("显示时间")
                            Spacer()
                            Picker("", selection: Binding(
                                get: { state.prefs.clockMode },
                                set: { v in state.updatePrefs { $0.clockMode = v } }
                            )) {
                                ForEach(Array(WatchCare.clockModeLabels.enumerated()), id: \.offset) { i, l in
                                    Text(l).tag(i)
                                }
                            }
                            .frame(width: 180)
                        }
                        Toggle("强制休息时段", isOn: Binding(
                            get: { state.prefs.restOn },
                            set: { v in state.updatePrefs { $0.restOn = v } }
                        ))
                        HStack {
                            Text("开始")
                            Picker("", selection: Binding(
                                get: { restStartMinute },
                                set: { v in restStartMinute = v; state.updatePrefs { $0.restStart = v } }
                            )) {
                                ForEach(Array(stride(from: 0, to: 1440, by: 30)), id: \.self) { m in
                                    Text(WatchCare.label(minute: m)).tag(m)
                                }
                            }
                            .frame(width: 110)
                            Text("结束")
                            Picker("", selection: Binding(
                                get: { restEndMinute },
                                set: { v in restEndMinute = v; state.updatePrefs { $0.restEnd = v } }
                            )) {
                                ForEach(Array(stride(from: 0, to: 1440, by: 30)), id: \.self) { m in
                                    Text(WatchCare.label(minute: m)).tag(m)
                                }
                            }
                            .frame(width: 110)
                        }
                        .disabled(!state.prefs.restOn)
                        Text(WatchCare.rangeLabel(start: state.prefs.restStart, end: state.prefs.restEnd))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }

                GroupBox("手机遥控") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("允许手机遥控", isOn: Binding(
                            get: { state.auth.remoteOn },
                            set: { state.auth.remoteOn = $0 }
                        ))
                        HStack {
                            Text("设备名称")
                            TextField("果多TV", text: Binding(
                                get: { state.auth.tvName },
                                set: { state.auth.tvName = $0; state.remote.refreshServiceName() }
                            ))
                            .textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                        }
                        HStack {
                            Text("遥控密码（4~6 位数字，留空关闭）")
                            TextField("未设置", text: $passwordInput)
                                .textFieldStyle(.roundedBorder).frame(width: 140)
                            Button("保存") {
                                if passwordInput.isEmpty { state.auth.clearPassword() }
                                else { try? state.auth.setPassword(passwordInput) }
                                passwordInput = ""
                            }.buttonStyle(.bordered)
                        }
                        Text("局域网地址：\(state.remoteAddressText)")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("显示二维码") { state.path.append(.remoteQR) }
                            .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }

                GroupBox("软件更新（Sparkle）") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Toggle("启动时自动检查更新", isOn: $updater.autoCheckEnabled)
                            Toggle("自动下载更新包", isOn: $updater.autoDownloadEnabled)
                                .disabled(!updater.autoCheckEnabled)
                        }
                        HStack {
                            Text("更新源")
                            TextField("https://…/appcast.xml", text: Binding(
                                get: { updater.feedURLText },
                                set: { updater.setFeedURL($0) }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 460)
                        }
                        HStack(spacing: 12) {
                            Button("立即检查更新") { updater.checkForUpdates() }
                                .buttonStyle(.borderedProminent)
                                .disabled(updater.updateInProgress)
                            Text(updater.statusText)
                                .font(.caption)
                                .foregroundStyle(updater.lastError == nil ? Color.secondary : Color.red)
                        }
                        Text("当前版本 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") · 更新包使用 Ed25519 验签，发布流程见 scripts/release.sh")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
                Spacer()
            }
            .padding(24)
        }
        .onAppear {
            restStartMinute = state.prefs.restStart
            restEndMinute = state.prefs.restEnd
        }
    }

    // 避免与 SwiftUI `$0` 闭包参数重名造成歧义的小工具
    private func now<T>(_ value: T, for keyPath: WritableKeyPath<DanmakuSettings, T>) -> DanmakuSettings {
        var s = state.danmakuSettings
        s[keyPath: keyPath] = value
        return s
    }
}
