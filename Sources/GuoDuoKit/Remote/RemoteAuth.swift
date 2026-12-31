import Combine
import CryptoKit
import Foundation

/// 手机遥控的开关、访问密码与长期授权（与 Android 版 RemoteAuth 同一套契约）。
///
/// - 总开关关闭时拒绝所有 `/api/*` 请求（App 本身照常使用）。
/// - 设了密码时手机首次要输入密码；验证通过后发 HttpOnly Cookie 授权，
///   每次访问自动续期；改/清密码会换一把 HMAC 密钥，所有旧授权立即失效。
/// - 状态持久化在 `~/Library/Application Support/ReelMac/remote-state.json`（权限 0600），
///   避免未签名开发版访问系统钥匙串时弹出登录密码框；重启 app 后 tvId / 授权仍有效。
public final class RemoteAuth: ObservableObject {
    public static let shared = RemoteAuth(stateURL: AppPaths.supportDirectory()
        .appendingPathComponent("remote-state.json"))
    public static let cookieName = "reelmac_remote"
    private static let legacyCookieNames = ["lvguo_remote"]

    private static let maxAgeSeconds = 400 * 24 * 3600

    private struct State: Codable {
        var tvId: String = hex(randomBytes(10))
        var tvName: String = "幕客"
        var remoteOn: Bool = true
        var pwdSalt: String?
        var pwdHash: String?
        var secret: String = hex(randomBytes(32))
    }

    private var state: State
    private var failures = 0
    private var lockedUntil: Date = .distantPast
    private let lock = NSLock()
    private let stateURL: URL
    private let clock: () -> Date

    /// 测试可注入：状态文件路径与时钟（锁定期限用 clock 推时间，不 sleep）。
    init(stateURL: URL, clock: @escaping () -> Date = Date.init) {
        self.stateURL = stateURL
        self.clock = clock
        if let data = try? Data(contentsOf: stateURL),
           let decoded = try? JSONDecoder().decode(State.self, from: data) {
            state = decoded
        } else {
            state = State()
            saveLocked()
        }
    }

    // MARK: - 公开状态

    public var tvId: String {
        lock.lock(); defer { lock.unlock() }
        return state.tvId
    }
    public var tvName: String {
        get { lock.lock(); defer { lock.unlock() }; return state.tvName }
        set {
            lock.lock(); state.tvName = newValue; saveLocked(); lock.unlock()
            objectWillChange.send()
        }
    }
    public var remoteOn: Bool {
        get { lock.lock(); defer { lock.unlock() }; return state.remoteOn }
        set {
            lock.lock(); state.remoteOn = newValue; saveLocked(); lock.unlock()
            objectWillChange.send()
        }
    }
    public var hasPassword: Bool {
        lock.lock(); defer { lock.unlock() }
        return state.pwdHash != nil && !(state.pwdHash?.isEmpty ?? true)
    }

    public func setPassword(_ pwd: String) throws {
        guard Self.validFormat(pwd) else {
            throw NSError(domain: "RemoteAuth", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "密码需要 4~6 位数字"])
        }
        let salt = Self.hex(Self.randomBytes(16))
        lock.lock()
        state.pwdSalt = salt
        state.pwdHash = Self.hash(salt: salt, password: pwd)
        state.secret = Self.hex(Self.randomBytes(32))
        saveLocked()
        failures = 0; lockedUntil = .distantPast
        lock.unlock()
        objectWillChange.send()
    }

    public func clearPassword() {
        lock.lock()
        state.pwdSalt = nil
        state.pwdHash = nil
        state.secret = Self.hex(Self.randomBytes(32))
        saveLocked()
        failures = 0; lockedUntil = .distantPast
        lock.unlock()
        objectWillChange.send()
    }

    public static func validFormat(_ pwd: String) -> Bool {
        (4...6).contains(pwd.count) && pwd.allSatisfy { $0.isASCII && $0.isNumber }
    }

    // MARK: - 授权

    public struct LoginResult {
        public let ok: Bool
        public let locked: Bool
        public let waitSeconds: Int
        public let cookie: String?
    }

    /// 校验密码；连错 5 次锁 60 秒，之后每多错一次再锁 60 秒。
    public func login(password: String) -> LoginResult {
        let now = clock()
        lock.lock()
        if now < lockedUntil {
            let wait = Int(ceil(lockedUntil.timeIntervalSince(now)))
            lock.unlock()
            return LoginResult(ok: false, locked: true, waitSeconds: wait, cookie: nil)
        }
        let salt = state.pwdSalt ?? ""
        let expectedHash = state.pwdHash ?? ""
        let hasPwd = state.pwdHash != nil && !expectedHash.isEmpty
        lock.unlock()

        let match = hasPwd
            && Self.constantEquals(Self.hash(salt: salt, password: password), expectedHash)

        lock.lock()
        // 哈希计算期间密码被修改：旧密码不能继续通过
        if (state.pwdSalt ?? "") != salt || (state.pwdHash ?? "") != expectedHash {
            lock.unlock()
            return LoginResult(ok: false, locked: false, waitSeconds: 0, cookie: nil)
        }
        if !match {
            failures += 1
            if failures >= 5 { lockedUntil = now.addingTimeInterval(60) }
            let isLocked = failures >= 5
            lock.unlock()
            return LoginResult(ok: false, locked: isLocked, waitSeconds: isLocked ? 60 : 0, cookie: nil)
        }
        failures = 0
        lockedUntil = .distantPast
        let token = issueTokenLocked()
        lock.unlock()
        return LoginResult(ok: true, locked: false, waitSeconds: 0, cookie: Self.setCookie(token))
    }

    public func issueToken() -> String {
        lock.lock(); defer { lock.unlock() }
        return issueTokenLocked()
    }

    private func issueTokenLocked() -> String {
        let id = Self.hex(Self.randomBytes(12))
        return "\(id).\(signLocked(id))"
    }

    private static func tokenFromCookie(_ cookieHeader: String?) -> String? {
        if let token = cookieValue(cookieHeader, name: cookieName) { return token }
        for legacy in legacyCookieNames {
            if let token = cookieValue(cookieHeader, name: legacy) { return token }
        }
        return nil
    }

    public func authorized(cookieHeader: String?) -> Bool {
        guard let token = Self.tokenFromCookie(cookieHeader) else { return false }
        return verifyToken(token)
    }

    public func bearerOk(_ authorization: String?) -> Bool {
        guard let a = authorization?.trimmingCharacters(in: .whitespacesAndNewlines),
              a.lowercased().hasPrefix("bearer ") else { return false }
        return verifyToken(String(a.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public func allowed(cookieHeader: String?, authorization: String? = nil) -> Bool {
        !hasPassword || authorized(cookieHeader: cookieHeader) || bearerOk(authorization)
    }

    public func renewCookie(_ cookieHeader: String?) -> String? {
        guard let token = Self.tokenFromCookie(cookieHeader) else { return nil }
        return verifyToken(token) ? Self.setCookie(token) : nil
    }

    public static func setCookie(_ token: String) -> String {
        "\(cookieName)=\(token); Max-Age=\(maxAgeSeconds); Path=/; HttpOnly; SameSite=Strict"
    }

    private func verifyToken(_ token: String) -> Bool {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return false }
        lock.lock()
        let secret = state.secret
        lock.unlock()
        return Self.constantEquals(Self.sign(String(parts[0]), secret: secret), String(parts[1]))
    }

    private func signLocked(_ id: String) -> String {
        Self.sign(id, secret: state.secret)
    }

    private static func sign(_ id: String, secret: String) -> String {
        let key = SymmetricKey(data: Data(secret.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: Data(id.utf8), using: key)
        return Self.hex(Data(mac))
    }

    private static func hash(salt: String, password: String) -> String {
        var out = Array("\(salt):\(password)".utf8)
        for _ in 0..<20_000 {
            out = Array(SHA256.hash(data: out))
        }
        return hex(Data(out))
    }

    private static func constantEquals(_ a: String, _ b: String) -> Bool {
        let da = Array(a.utf8), db = Array(b.utf8)
        guard da.count == db.count else { return false }
        var diff = 0
        for i in 0..<da.count { diff |= Int(da[i]) ^ Int(db[i]) }
        return diff == 0
    }

    public static func cookieValue(_ header: String?, name: String) -> String? {
        guard let header else { return nil }
        for part in header.split(separator: ";") {
            let p = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if p.hasPrefix(name + "=") {
                let v = String(p.dropFirst(name.count + 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                return v.isEmpty ? nil : v
            }
        }
        return nil
    }

    // MARK: - 工具与持久化

    private static func randomBytes(_ n: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: n)
        _ = SecRandomCopyBytes(kSecRandomDefault, n, &bytes)
        return bytes
    }

    private static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", Int($0)) }.joined()
    }

    private static func hex(_ data: Data) -> String {
        hex(Array(data))
    }

    /// 调用方必须持有 `lock`。
    private func saveLocked() {
        guard let data = try? JSONEncoder().encode(state) else { return }
        let url = stateURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
