import AppKit
import GuoDuoKit
import SwiftUI

// MARK: - 设置页：手机遥控

extension SettingsView {
    // MARK: - 手机遥控

    var remotePage: some View {
        VStack(alignment: .leading, spacing: 16) {
            card("连接") {
                row("允许手机遥控", subtitle: "局域网 · 端口 8765") {
                    toggle(switchBinding({ auth.remoteOn }, { v in auth.remoteOn = v }))
                }
                divider()
                row("设备名称") {
                    TextField("幕客", text: Binding(
                        get: { auth.tvName },
                        set: { auth.tvName = $0; state.remote.refreshServiceName() }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13))
                    .frame(width: 180)
                }
                divider()
                row("遥控地址", subtitle: state.remoteAddressText) {
                    HStack(spacing: 8) {
                        ghostButton("显示二维码") { RemoteQRWindowController.shared.show(state: state) }
                        ghostButton("复制地址") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(state.remoteAddressText, forType: .string)
                            state.showNotice("已复制遥控地址")
                        }
                    }
                }
            }
            card("安全") {
                row("遥控密码", subtitle: "4~6 位数字；设置后已配对手机需重新输入") {
                    HStack(spacing: 6) {
                        SecureField("未设置", text: $passwordInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13))
                            .frame(width: 130)
                        ghostButton("保存") { saveRemotePassword() }
                        if auth.hasPassword {
                            ghostButton("清除") {
                                auth.clearPassword()
                                passwordInput = ""
                                passwordError = ""
                                state.showNotice("遥控密码已清除")
                            }
                        }
                    }
                }
                if !passwordError.isEmpty {
                    Text(passwordError)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.red)
                        .padding(.top, 4)
                }
            }
            card("投屏接收") {
                row("允许投屏", subtitle: "DLNA / 映匣等 · 局域网 · 首次投屏需要配对确认") {
                    toggle(switchBinding({ state.prefs.castReceiverEnabled }, { v in
                        state.updatePrefs { $0.castReceiverEnabled = v }
                    }))
                }
                divider()
                row("设备名称", subtitle: "显示在映匣等投屏设备列表里") {
                    TextField(state.castDefaultDeviceName(), text: Binding(
                        get: { state.prefs.castReceiverName },
                        set: { v in state.updatePrefs { $0.castReceiverName = v } }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13))
                    .frame(width: 190)
                }
                divider()
                row("接收状态", subtitle: castReceiverStatusSubtitle) {
                    Text(castReceiverStatusText)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(state.castSession != nil ? Color.rmAccent : Color.rmSecondary)
                }
                if let err = state.castReceiverError, !err.isEmpty {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.red)
                        .padding(.top, 2)
                }
                if state.prefs.castPairedDevices.isEmpty {
                    Text("暂无已配对设备：首次收到投屏请求时会在幕客弹窗确认，允许后自动记住该设备。")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.rmSecondary)
                        .padding(.top, 2)
                } else {
                    divider()
                    ForEach(state.prefs.castPairedDevices) { dev in
                        row(dev.name, subtitle: "已配对 · \(dev.ip)") {
                            ghostButton("移除") { state.removePairedCastDevice(dev.ip) }
                        }
                    }
                }
            }
        }
    }

    private var castReceiverStatusText: String {
        if !state.prefs.castReceiverEnabled { return "已关闭" }
        if let session = state.castSession { return "正在投屏：\(session.title)" }
        if state.castReceiverRunning { return "等待投屏…" }
        return "启动中…"
    }

    private var castReceiverStatusSubtitle: String {
        if state.castReceiverPort > 0 {
            return "DLNA · 端口 \(state.castReceiverPort) · 仅局域网"
        }
        return "DLNA · 仅局域网"
    }

    func saveRemotePassword() {
        let value = passwordInput.trimmingCharacters(in: .whitespacesAndNewlines)
        passwordError = ""
        if value.isEmpty {
            auth.clearPassword()
            passwordInput = ""
            state.showNotice("遥控密码已清除")
            return
        }
        guard value.count >= 4, value.count <= 6, value.allSatisfy({ $0.isNumber }) else {
            passwordError = L10n.t("请输入 4~6 位数字密码")
            return
        }
        do {
            try auth.setPassword(value)
            passwordInput = ""
            state.showNotice("遥控密码已更新")
        } catch {
            passwordError = error.localizedDescription
        }
    }
}
