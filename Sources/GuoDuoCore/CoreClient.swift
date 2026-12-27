import Foundation
import LvguoCoreC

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

/// Swift 侧对 lvguo-core C-ABI 的薄封装；所有堆字符串均由 lvguo_free 释放。
public final class CoreClient {
    public static var abiVersion: UInt32 { lvguo_core_abi_version() }
    public static var coreVersion: String { String(cString: lvguo_core_version()) }

    public let initInfo: [String: Any]

    public init(dataDir: String, hostKind: String = "macos") throws {
        let config: [String: Any] = ["dataDir": dataDir, "hostKind": hostKind]
        let configJSON = try Self.jsonString(config)
        guard let ptr = configJSON.withCString({ lvguo_init($0) }) else {
            throw CoreError.initFailed("lvguo_init 返回空指针")
        }
        defer { lvguo_free(ptr) }
        let raw = String(cString: ptr)
        let obj = try Self.parseObject(raw)
        guard let ok = obj["ok"] as? Bool, ok else {
            throw CoreError.initFailed(obj["error"] as? String ?? raw)
        }
        self.initInfo = obj["data"] as? [String: Any] ?? [:]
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
                lvguo_call(actionPtr, paramsPtr)
            }
        }
        guard let ptr = raw else {
            throw CoreError.callFailed(action: action, message: "lvguo_call 返回空指针")
        }
        defer { lvguo_free(ptr) }
        let text = String(cString: ptr)
        let obj = try Self.parseObject(text)
        guard let ok = obj["ok"] as? Bool, ok else {
            throw CoreError.callFailed(action: action, message: obj["error"] as? String ?? text)
        }
        return obj
    }

    public func shutdown() {
        lvguo_shutdown()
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
