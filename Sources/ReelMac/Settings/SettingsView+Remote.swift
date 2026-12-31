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
        }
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
