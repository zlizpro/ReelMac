import Foundation
import Darwin

public enum CoreError: Error, CustomStringConvertible {
    case initFailed(String)
    case callFailed(action: String, message: String)
    case invalidJSON(String)

    public var description: String {
        switch self {
        case .initFailed(let msg): return "核心初始化失败: \(msg)"
        case .callFailed(let action, let msg): return "核心调用 \(action) 失败: \(msg)"
        case .invalidJSON(let msg): return "核心响应解析失败: \(msg)"
        }
    }
}

private typealias FnAbiVersion = @convention(c) () -> UInt32
private typealias FnVersion = @convention(c) () -> UnsafePointer<CChar>?
private typealias FnInit = @convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?
private typealias FnCall = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?
private typealias FnFree = @convention(c) (UnsafeMutablePointer<CChar>?) -> Void
private typealias FnShutdown = @convention(c) () -> Void

/// 运行时加载的 lvguo-core 动态库（内置基线或 core_hot 热更库）。
fileprivate final class CoreLibrary {
    let handle: UnsafeMutableRawPointer
    let path: String
    let version: String
    let abiVersion: UInt32
    let fnInit: FnInit
    let fnCall: FnCall
    let fnFree: FnFree
    let fnShutdown: FnShutdown

    private static func messageFromDlerror() -> String {
        if let err = dlerror() { return String(cString: err) }
        return "unknown"
    }

    private static func symbol<T>(_ handle: UnsafeMutableRawPointer, _ name: String, as type: T.Type) throws -> T {
        guard let p = dlsym(handle, name) else {
            throw CoreError.initFailed("缺少符号 \(name)")
        }
        return unsafeBitCast(p, to: T.self)
    }

    init(path: String) throws {
        guard let h = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
            throw CoreError.initFailed("dlopen 失败: \(Self.messageFromDlerror())")
        }
        do {
            let abiFn: FnAbiVersion = try Self.symbol(h, "lvguo_core_abi_version", as: FnAbiVersion.self)
            let verFn: FnVersion = try Self.symbol(h, "lvguo_core_version", as: FnVersion.self)
            let abi = abiFn()
            guard abi == CoreLoader.expectedABI else {
                throw CoreError.initFailed("ABI 不兼容（核心 ABI v\(abi)，宿主期望 v\(CoreLoader.expectedABI)）")
            }
            let ver = verFn().map { String(cString: $0) } ?? ""
            let fnInit: FnInit = try Self.symbol(h, "lvguo_init", as: FnInit.self)
            let fnCall: FnCall = try Self.symbol(h, "lvguo_call", as: FnCall.self)
            let fnFree: FnFree = try Self.symbol(h, "lvguo_free", as: FnFree.self)
            let fnShutdown: FnShutdown = try Self.symbol(h, "lvguo_shutdown", as: FnShutdown.self)
            self.handle = h
            self.path = path
            self.version = ver
            self.abiVersion = abi
            self.fnInit = fnInit
            self.fnCall = fnCall
            self.fnFree = fnFree
            self.fnShutdown = fnShutdown
        } catch {
            dlclose(h)
            throw error
        }
    }

    /// 只读取 ABI 与版本符号，不调用 init；用于加载前比较基线与热更版本。
    static func probe(path: String) throws -> (version: String, abi: UInt32) {
        guard let h = dlopen(path, RTLD_LAZY | RTLD_LOCAL) else {
            throw CoreError.initFailed("dlopen 失败: \(messageFromDlerror())")
        }
        defer { dlclose(h) }
        let abiFn: FnAbiVersion = try symbol(h, "lvguo_core_abi_version", as: FnAbiVersion.self)
        let verFn: FnVersion = try symbol(h, "lvguo_core_version", as: FnVersion.self)
        return (verFn().map { String(cString: $0) } ?? "", abiFn())
    }
}

/// 绿果宿主式加载器：内置基线 dylib + <dataDir>/core_hot/liblvguo_core.dylib。
/// 规则：热更版本严格高于基线才加载；`.attempt` 计数连续失败两次回退基线；异常自动清理热更。
fileprivate enum CoreLoader {
    static let filename = "liblvguo_core.dylib"
    static let expectedABI: UInt32 = 1
    private static let minimumHotBytes: Int64 = 16 * 1024

    static func baselineCandidates() -> [String] {
        var paths: [String] = []
        let fm = FileManager.default
        if let env = ProcessInfo.processInfo.environment["REELMAC_CORE_BASELINE"], !env.isEmpty {
            paths.append(env)
        }
        if let fw = Bundle.main.privateFrameworksPath {
            paths.append(fw + "/" + filename)
        }
        if let res = Bundle.main.resourcePath {
            paths.append(res + "/" + filename)
        }
        if let exe = Bundle.main.executableURL {
            let dir = exe.deletingLastPathComponent()
            paths.append(dir.appendingPathComponent(filename).path)
            paths.append(dir.appendingPathComponent("lib").appendingPathComponent(filename).path)
            paths.append(dir.appendingPathComponent("Resources").appendingPathComponent(filename).path)
        }
        let cwd = fm.currentDirectoryPath
        paths.append(cwd + "/Vendor/" + filename)
        paths.append(cwd + "/" + filename)
        return paths
    }

    static func isNewerVersion(_ candidate: String, _ current: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            var head = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if head.hasPrefix("v") || head.hasPrefix("V") { head.removeFirst() }
            if let cut = head.firstIndex(where: { $0 == "-" || $0 == "+" }) {
                head = String(head[..<cut])
            }
            let nums = head.split(separator: ".").map { Int($0) ?? 0 }
            return Array(nums.prefix(4)) + Array(repeating: 0, count: max(0, 4 - nums.count))
        }
        let a = parts(candidate), b = parts(current)
        for i in 0..<4 where a[i] != b[i] { return a[i] > b[i] }
        return false
    }

    private static func readAttemptCount(_ url: URL) -> Int {
        guard let s = try? String(contentsOf: url, encoding: .utf8),
              let n = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) else { return 0 }
        return max(0, n)
    }

    private static func writeAttemptCount(_ url: URL, _ count: Int) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? String(count).write(to: url, atomically: true, encoding: .utf8)
    }

    private static func ensureDefaultChannel(dataDir: String) {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: dataDir, isDirectory: true)
        let file = dir.appendingPathComponent("core_channel.json")
        guard !fm.fileExists(atPath: file.path) else { return }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? "{\"mode\":\"default\",\"customUrl\":\"\"}".write(to: file, atomically: true, encoding: .utf8)
    }

    static func openAndInit(dataDir: String) throws -> (library: CoreLibrary, isHot: Bool, info: [String: Any]) {
        let fm = FileManager.default
        ensureDefaultChannel(dataDir: dataDir)
        let hotDir = URL(fileURLWithPath: dataDir).appendingPathComponent("core_hot", isDirectory: true)
        let hotURL = hotDir.appendingPathComponent(filename)
        let attemptURL = hotURL.deletingPathExtension().appendingPathExtension("attempt")
        let versionURL = hotDir.appendingPathComponent("version.txt")

        func cleanupHot() {
            try? fm.removeItem(at: hotURL)
            try? fm.removeItem(at: attemptURL)
            try? fm.removeItem(at: versionURL)
        }

        // 1. 找到可用的内置基线并读取版本（不初始化）。
        var baselinePath: String?
        var baselineVersion = ""
        for cand in baselineCandidates() where fm.fileExists(atPath: cand) {
            if let p = try? CoreLibrary.probe(path: cand), p.abi == expectedABI {
                baselinePath = cand
                baselineVersion = p.version
                break
            }
        }

        // 2. 尝试热更库（必须严格高于基线版本）。
        if fm.fileExists(atPath: hotURL.path) {
            let size = ((try? fm.attributesOfItem(atPath: hotURL.path))?[.size] as? NSNumber)?.int64Value ?? 0
            if size <= minimumHotBytes {
                cleanupHot()
            } else if let hotProbe = try? CoreLibrary.probe(path: hotURL.path), hotProbe.abi == expectedABI {
                let newer = baselineVersion.isEmpty || isNewerVersion(hotProbe.version, baselineVersion)
                if newer {
                    let count = readAttemptCount(attemptURL)
                    if count >= 2 {
                        cleanupHot()
                    } else {
                        writeAttemptCount(attemptURL, count + 1)
                        do {
                            let lib = try CoreLibrary(path: hotURL.path)
                            let info = try initLibrary(lib, dataDir: dataDir)
                            try? fm.removeItem(at: attemptURL)
                            try? hotProbe.version.write(to: versionURL, atomically: true, encoding: .utf8)
                            return (lib, true, info)
                        } catch {
                            cleanupHot()
                        }
                    }
                } else {
                    cleanupHot()
                }
            } else {
                cleanupHot()
            }
        }

        // 3. 回退内置基线。
        if let b = baselinePath {
            do {
                let lib = try CoreLibrary(path: b)
                let info = try initLibrary(lib, dataDir: dataDir)
                return (lib, false, info)
            } catch {
                throw CoreError.initFailed("加载基线 core 失败: \(error)")
            }
        }
        throw CoreError.initFailed("找不到可用的基线 \(filename)")
    }

    private static func initLibrary(_ lib: CoreLibrary, dataDir: String) throws -> [String: Any] {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        let config: [String: Any] = [
            "dataDir": dataDir,
            "hostKind": "macos",
            "appVersion": version,
            // 系统代理/TUN 的 fake-ip DNS 可能把红果取流设备注册域名解析成 0.0.0.0；
            // 强制走核心 FastDNS（并发公共 DNS 汇总 + 多 IP 优选）避免红果源取流失败。
            "options": ["fastDns": "on"],
        ]
        let configJSON = try jsonString(config)
        guard let ptr = configJSON.withCString({ lib.fnInit($0) }) else {
            throw CoreError.initFailed("lvguo_init 返回空指针")
        }
        defer { lib.fnFree(ptr) }
        let raw = String(cString: ptr)
        let obj = try parseObject(raw)
        guard let ok = obj["ok"] as? Bool, ok else {
            throw CoreError.initFailed(obj["error"] as? String ?? raw)
        }
        return obj["data"] as? [String: Any] ?? [:]
    }

    private static func jsonString(_ value: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [])
        return String(decoding: data, as: UTF8.self)
    }

    private static func parseObject(_ text: String) throws -> [String: Any] {
        guard let data = text.data(using: .utf8),
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CoreError.invalidJSON(text)
        }
        return obj
    }
}

/// Swift 侧对 lvguo-core C-ABI 的薄封装；动态加载基线或热更 dylib，所有堆字符串均由 lvguo_free 释放。
public final class CoreClient {
    public static private(set) var lastLoadedVersion = ""
    public static var abiVersion: UInt32 { CoreLoader.expectedABI }
    public static var coreVersion: String { lastLoadedVersion.isEmpty ? "unknown" : lastLoadedVersion }

    public let initInfo: [String: Any]
    public let isHotLoaded: Bool
    public let loadedPath: String

    private let library: CoreLibrary
    private var didShutdown = false

    public init(dataDir: String, hostKind: String = "macos") throws {
        let (lib, hot, info) = try CoreLoader.openAndInit(dataDir: dataDir)
        self.library = lib
        self.isHotLoaded = hot
        self.loadedPath = lib.path
        self.initInfo = info
        Self.lastLoadedVersion = info["version"] as? String ?? lib.version
    }

    /// 执行业务动作，返回响应中的 data 对象。
    public func call(_ action: String, params: [String: Any] = [:]) throws -> [String: Any] {
        let obj = try callRaw(action, params: params)
        return obj["data"] as? [String: Any] ?? [:]
    }

    /// 执行业务动作并把 data 解码为指定的 Codable 模型。
    public func call<T: Decodable>(_ action: String, params: [String: Any] = [:], as type: T.Type) throws -> T {
        let data = try call(action, params: params)
        let json = try JSONSerialization.data(withJSONObject: data, options: [])
        return try JSONDecoder().decode(T.self, from: json)
    }

    /// 执行业务动作，返回完整响应（含 ok / error / data）。
    public func callRaw(_ action: String, params: [String: Any] = [:]) throws -> [String: Any] {
        let paramsJSON = try Self.jsonString(params)
        let raw = action.withCString { actionPtr in
            paramsJSON.withCString { paramsPtr in
                library.fnCall(actionPtr, paramsPtr)
            }
        }
        guard let ptr = raw else {
            throw CoreError.callFailed(action: action, message: "lvguo_call 返回空指针")
        }
        defer { library.fnFree(ptr) }
        let text = String(cString: ptr)
        let obj = try Self.parseObject(text)
        guard let ok = obj["ok"] as? Bool, ok else {
            throw CoreError.callFailed(action: action, message: obj["error"] as? String ?? text)
        }
        return obj
    }

    public func shutdown() {
        guard !didShutdown else { return }
        didShutdown = true
        library.fnShutdown()
    }

    // 不在 deinit 中 shutdown/dlclose：SwiftUI 可能短暂创建多个 AppState，
    // 提前卸载 dylib 会中断仍被其他实例使用的 Core 运行时。进程退出时由宿主显式 shutdown。

    private static func jsonString(_ value: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [])
        return String(decoding: data, as: UTF8.self)
    }

    private static func parseObject(_ text: String) throws -> [String: Any] {
        guard let data = text.data(using: .utf8),
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CoreError.invalidJSON(text)
        }
        return obj
    }
}
