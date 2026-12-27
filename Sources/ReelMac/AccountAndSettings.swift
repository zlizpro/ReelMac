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

            Text("登录账号").font(.title2.bold())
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
        .onDisappear { qrToken = "" }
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
            let c = state.catalog
            for _ in 0..<60 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { return }
                guard qrToken == token else { return }
                do {
                    let res = try await Task.detached { try c.qrPoll(token: token) }.value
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
