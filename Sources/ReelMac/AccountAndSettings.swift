import AppKit
import GuoDuoKit
import SwiftUI

// MARK: - 登录（扫码 + 手机号验证码）

public struct LoginView: View {
    @ObservedObject public var state: AppState
    public var addAccount: Bool = false
    @State private var mode = 0                 // 0 扫码 / 1 手机号
    @State private var qrImage: NSImage?
    @State private var qrToken = ""
    @State private var qrState = "准备中…"
    @State private var phone = ""
    @State private var code = ""
    @State private var sessionId = ""
    @State private var codeSent = false
    @State private var busy = false

    public init(state: AppState, addAccount: Bool = false) {
        self.state = state
        self.addAccount = addAccount
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Button {
                    state.loginAddAccount = false
                    state.reopenAccountSwitcherAfterLogin = false
                    state.goBack()
                } label: { Label("返回", systemImage: "chevron.left") }
                    .buttonStyle(.plain)
                Spacer()
            }

            Text(L10n.t(addAccount ? "添加新账号" : "登录账号")).font(.title2.bold())
            Text(L10n.t(addAccount ? "登录后将添加为新的红果账号，可随时切换。" : "登录后收藏与观看进度会与手机同步。")).font(.subheadline).foregroundStyle(.secondary)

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
            pollQR(token: res.token, addAccount: addAccount)
        } catch {
            qrState = "获取失败：\(error.localizedDescription)"
        }
    }

    private func pollQR(token: String, addAccount: Bool = false) {
        Task { @MainActor in
            let c = state.catalog
            for _ in 0..<60 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { return }
                guard qrToken == token else { return }
                do {
                    let res = try await Task.detached { try c.qrPoll(token: token, addAccount: addAccount) }.value
                    switch res.state {
                    case "confirmed":
                        qrState = "登录成功"
                        state.loginAddAccount = false
                        state.loadAccount()
                        state.refreshAccounts()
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
        // @State 只能在主线程读：先拷到局部常量再进后台任务
        let phone = self.phone
        let sessionId = self.sessionId
        do {
            let res = try await Task.detached { try c.phoneSendCode(phone: phone, sessionId: sessionId) }.value
            self.sessionId = res.sessionId ?? ""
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
        let phone = self.phone
        let code = self.code
        let sessionId = self.sessionId
        let addAccount = self.addAccount
        do {
            _ = try await Task.detached {
                try c.phoneLogin(phone: phone, code: code, sessionId: sessionId, addAccount: addAccount)
            }.value
            state.loginAddAccount = false
            state.loadAccount()
            state.refreshAccounts()
            state.showNotice("登录成功")
            state.goBack()
        } catch {
            let msg = error.localizedDescription
            if msg.contains("MFA") || msg.contains("二次验证") {
                _ = try? await Task.detached {
                    try c.phoneVerifyMFA(sessionId: sessionId, addAccount: addAccount)
                }.value
                state.loginAddAccount = false
                state.loadAccount()
                state.refreshAccounts()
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

// MARK: - 账号头像 / 账号与切换

struct RMAccountAvatar: View {
    let urlString: String
    let name: String
    var size: CGFloat = 42
    @State private var image: NSImage?

    private var initial: String {
        if let c = name.trimmingCharacters(in: .whitespacesAndNewlines).first { return String(c) }
        return "客"
    }

    var body: some View {
        ZStack {
            Circle().fill(Color.rmAccentSoft)
            Text(initial)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(Color.rmAccent)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.rmBorder, lineWidth: 1))
        .task(id: urlString) {
            image = nil
            guard !urlString.isEmpty else { return }
            let px = Int(size * 2)
            if let cached = RMImageLoader.shared.cached(url: urlString, maxPixel: px) {
                image = cached
                return
            }
            let loaded = await RMImageLoader.shared.load(urlString: urlString, maxPixel: px)
            if !Task.isCancelled { image = loaded }
        }
    }
}

private enum AccountAlert: Identifiable {
    case logout
    case remove(AccountSummary)

    var id: String {
        switch self {
        case .logout: return "logout"
        case .remove(let acc): return "remove-\(acc.id)"
        }
    }
}

public struct AccountSwitcherView: View {
    @ObservedObject public var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var activeAlert: AccountAlert?
    @State private var errorMessage: String?
    @State private var expiredIds: Set<String> = []

    public init(state: AppState) {
        self.state = state
    }

    private var displayAccounts: [AccountSummary] {
        if !state.accounts.isEmpty { return state.accounts }
        if state.isLoggedIn {
            return [AccountSummary(id: state.meInfo?.accountId ?? "default",
                                   uid: state.meInfo?.profile?.uid,
                                   name: state.accountDisplayName,
                                   avatar: state.accountAvatarURL,
                                   vip: state.meInfo?.profile?.vip,
                                   loggedIn: true,
                                   daysLeft: state.meInfo?.daysLeft,
                                   active: true)]
        }
        return []
    }

    private func isActive(_ acc: AccountSummary) -> Bool {
        if acc.active == true { return true }
        if let active = state.accounts.first(where: { $0.active == true }) { return active.id == acc.id }
        return acc.id == state.meInfo?.accountId
    }

    private func isExpired(_ acc: AccountSummary) -> Bool {
        expiredIds.contains(acc.id)
    }

    private static let lastUsedFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    private var logoutMessage: String {
        if state.pendingSyncCount > 0 {
            return L10n.format("当前有 %d 条未同步变更，退出后将丢失。其他已保存账号不受影响。", state.pendingSyncCount)
        }
        return L10n.t("退出后将切换到未登录状态，其他已保存账号不受影响。")
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("账号与切换"))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Color.rmText)
                Text(L10n.t("可添加并切换其他红果账号，或退出当前账号。"))
                    .font(.system(size: 13))
                    .foregroundStyle(Color.rmSecondary)
            }

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(displayAccounts) { acc in
                        accountRow(acc)
                    }
                }
            }
            .frame(maxHeight: 320)

            if state.pendingSyncCount > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                    Text(L10n.format("待同步 %d 条", state.pendingSyncCount))
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.orange)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                state.reopenAccountSwitcherAfterLogin = true
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    state.beginLogin(addAccount: true)
                }
            } label: {
                Label(L10n.t("切换其他账号（添加新号）"), systemImage: "person.badge.plus")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(Color.rmAccent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(state.accountSwitchingId != nil || state.isLoggedIn == false)

            Button {
                activeAlert = .logout
            } label: {
                Text(L10n.t("退出当前账号"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(Color(red: 0.82, green: 0.14, blue: 0.14),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!state.isLoggedIn || state.accountSwitchingId != nil)

            Button {
                dismiss()
            } label: {
                Text(L10n.t("取消"))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.rmText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color.rmBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
        .padding(26)
        .frame(width: 460)
        .background(Color(NSColor.windowBackgroundColor))
        .onAppear {
            state.refreshAccounts()
            state.refreshPendingSyncCount()
        }
        .alert(item: $activeAlert) { item in
            switch item {
            case .logout:
                return Alert(
                    title: Text(L10n.t("退出当前账号？")),
                    message: Text(logoutMessage),
                    primaryButton: .destructive(Text(L10n.t("退出当前账号"))) {
                        errorMessage = nil
                        state.logoutCurrentAccount { dismiss() }
                    },
                    secondaryButton: .cancel(Text(L10n.t("取消")))
                )
            case .remove(let acc):
                let name = (acc.name?.isEmpty == false) ? acc.name! : L10n.t("红果用户")
                return Alert(
                    title: Text(L10n.t("移除已保存账号？")),
                    message: Text(L10n.format("将从本机移除「%@」，不影响云端数据。", name)),
                    primaryButton: .destructive(Text(L10n.t("移除账号"))) {
                        errorMessage = nil
                        state.removeAccount(acc.id) { err in
                            if let err { errorMessage = L10n.format("移除失败：%@", err) }
                        }
                    },
                    secondaryButton: .cancel(Text(L10n.t("取消")))
                )
            }
        }
    }

    private func relogin(_ acc: AccountSummary) {
        errorMessage = nil
        state.reopenAccountSwitcherAfterLogin = true
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            state.beginLogin(addAccount: true)
        }
    }

    private func accountRow(_ acc: AccountSummary) -> some View {
        let active = isActive(acc)
        let expired = isExpired(acc)
        let switching = state.accountSwitchingId == acc.id
        let name = (acc.name?.isEmpty == false) ? acc.name! : L10n.t("红果用户")
        let uid = acc.uid ?? ""
        let days = acc.daysLeft ?? 0
        var metaParts: [String] = [L10n.t(expired ? "登录已失效" : (active ? "当前使用中" : "点击切换"))]
        if !uid.isEmpty { metaParts.append("UID " + uid) }
        if days > 0 { metaParts.append(L10n.format("剩余 %d 天", days)) }
        if !active, !expired, let last = acc.lastUsedAt, last > 0 {
            let d = Date(timeIntervalSince1970: TimeInterval(last))
            metaParts.append(L10n.format("上次使用 %@", Self.lastUsedFormatter.string(from: d)))
        }
        let metaText = metaParts.joined(separator: " · ")
        return HStack(spacing: 0) {
            Button {
                guard state.accountSwitchingId == nil else { return }
                errorMessage = nil
                if expired {
                    relogin(acc)
                    return
                }
                guard !active else { return }
                state.switchAccount(acc.id) { err in
                    if let err {
                        if err.contains("失效") || err.contains("重新登录") {
                            expiredIds.insert(acc.id)
                        }
                        errorMessage = L10n.format("切换失败：%@", err)
                    } else {
                        dismiss()
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    RMAccountAvatar(urlString: acc.avatar ?? "", name: name, size: 42)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(name)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Color.rmText)
                                .lineLimit(1)
                            if acc.vip == true {
                                Text("VIP")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Color.orange, in: Capsule())
                            }
                        }
                        Text(metaText)
                            .font(.system(size: 10))
                            .foregroundStyle(expired ? Color.red : Color.rmMuted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if switching {
                        ProgressView().controlSize(.small)
                    } else if expired {
                        Text(L10n.t("重新登录"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.rmAccent)
                    } else if active {
                        Text(L10n.t("当前"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 3)
                            .background(Color.rmAccent, in: Capsule())
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !active {
                Menu {
                    Button(L10n.t("切换到此账号")) {
                        guard state.accountSwitchingId == nil else { return }
                        errorMessage = nil
                        state.switchAccount(acc.id) { err in
                            if let err {
                                if err.contains("失效") || err.contains("重新登录") {
                                    expiredIds.insert(acc.id)
                                }
                                errorMessage = L10n.format("切换失败：%@", err)
                            } else {
                                dismiss()
                            }
                        }
                    }
                    Button(L10n.t("移除已保存账号"), role: .destructive) {
                        activeAlert = .remove(acc)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 16))
                        .foregroundStyle(Color.rmMuted)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .padding(.trailing, 8)
            }
        }
        .background(active ? Color.rmAccentSoft : Color.rmSurface,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(active ? Color.rmAccent : (expired ? Color.red.opacity(0.6) : Color.rmBorder),
                    lineWidth: active ? 1.5 : 1))
        .disabled(state.accountSwitchingId != nil)
    }
}
