import AppKit
import Darwin
import Foundation
import Network

/// 局域网手机遥控服务：NWListener(8765~8775) + Bonjour `_guoduo._tcp`，
/// 接口契约与 Android 版 `LocalService` 完全一致，直接复用 `companion.html`。
public final class RemoteService {
    public static let shared = RemoteService()

    public weak var delegate: RemoteControlDelegate?
    public var catalog: CatalogService?
    @MainActor private var fallbackDelegate = PlaybackRemoteBridge()

    private let queue = DispatchQueue(label: "com.guoduomac.remote.http", qos: .userInitiated)
    private var listener: NWListener?
    public private(set) var isRunning = false
    public private(set) var port: Int = 8765

    /// 局域网访问地址（扫码页/手机直连用）。
    public var lanBaseURL: URL? {
        guard let ip = Self.lanIP() else { return nil }
        return URL(string: "http://\(ip):\(port)/")
    }

    public init() {}

    // MARK: - 生命周期

    public func start() {
        guard !isRunning else { return }
        for candidate in 8765...8775 {
            guard let endpoint = NWEndpoint.Port(rawValue: UInt16(candidate)) else { continue }
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = false
            guard let candidateListener = try? NWListener(using: params, on: endpoint) else { continue }
            let ready = DispatchSemaphore(value: 0)
            var bound = false
            candidateListener.stateUpdateHandler = { state in
                switch state {
                case .ready: bound = true; ready.signal()
                case .failed, .cancelled: ready.signal()
                default: break
                }
            }
            candidateListener.newConnectionHandler = { [weak self] conn in
                self?.handle(conn)
            }
            candidateListener.start(queue: queue)
            if ready.wait(timeout: .now() + 1.5) == .success && bound {
                let txt = NWTXTRecord([
                    "id": RemoteAuth.shared.tvId,
                    "api": "1",
                    "app": "guoduo-tv",
                ])
                candidateListener.service = NWListener.Service(
                    name: RemoteAuth.shared.tvName,
                    type: "_guoduo._tcp",
                    domain: nil,
                    txtRecord: txt
                )
                listener = candidateListener
                port = candidate
                isRunning = true
                return
            }
            candidateListener.cancel()
        }
        isRunning = false
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    /// 修改设备名后刷新 Bonjour 广播名称。
    public func refreshServiceName() {
        guard let listener else { return }
        let txt = NWTXTRecord([
            "id": RemoteAuth.shared.tvId,
            "api": "1",
            "app": "guoduo-tv",
        ])
        listener.service = NWListener.Service(
            name: RemoteAuth.shared.tvName,
            type: "_guoduo._tcp",
            domain: nil,
            txtRecord: txt
        )
    }

    // MARK: - HTTP 收发

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(from: connection, buffer: Data())
    }

    private func read(from connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 18) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }
            if let headerEnd = buf.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buf[..<headerEnd.lowerBound], as: UTF8.self)
                let bodyStart = headerEnd.upperBound
                let lines = head.split(separator: "\r\n", omittingEmptySubsequences: false)
                let requestLine = lines.first.map(String.init) ?? ""
                let parts = requestLine.split(separator: " ")
                let method = parts.first.map(String.init) ?? "GET"
                let target = parts.count > 1 ? String(parts[1]) : "/"
                var headers: [String: String] = [:]
                for line in lines.dropFirst() {
                    guard let colon = line.firstIndex(of: ":") else { continue }
                    headers[String(line[..<colon]).lowercased()] =
                        String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                }
                let contentLength = Int(headers["content-length"] ?? "") ?? 0
                if buf.count - bodyStart >= contentLength {
                    let bodyData = buf.subdata(in: bodyStart..<(bodyStart + contentLength))
                    let body = (try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]) ?? [:]
                    let urlParts = target.split(separator: "?", maxSplits: 1)
                    let path = String(urlParts.first ?? "/")
                    var query: [String: String] = [:]
                    if urlParts.count > 1 {
                        for pair in String(urlParts[1]).split(separator: "&") {
                            let kv = pair.split(separator: "=", maxSplits: 1)
                            if kv.count == 2 {
                                let k = String(kv[0]).removingPercentEncoding ?? String(kv[0])
                                let v = String(kv[1]).removingPercentEncoding ?? String(kv[1])
                                query[k] = v
                            }
                        }
                    }
                    let req = RemoteHTTPRequest(method: method, path: path, query: query, headers: headers, body: body)
                    self.respond(to: connection, request: req)
                    return
                }
            }
            if isComplete || error != nil || buf.count > (1 << 20) {
                connection.cancel()
            } else {
                self.read(from: connection, buffer: buf)
            }
        }
    }

    private func respond(to connection: NWConnection, request: RemoteHTTPRequest) {
        Task { @MainActor in
            let router = RemoteRouter(auth: RemoteAuth.shared,
                                      bridge: delegate ?? self.fallbackDelegate,
                                      catalog: self.catalog,
                                      port: self.port)
            let (status, mime, body, setCookie) = await router.route(request)
            let reason = RemoteRouter.reason(status)
            var header = "HTTP/1.1 \(status) \(reason)\r\n" +
                "Content-Type: \(mime)\r\n" +
                "Content-Length: \(body.count)\r\n" +
                "Cache-Control: no-store\r\n" +
                "Connection: close\r\n"
            if let setCookie { header += "Set-Cookie: \(setCookie)\r\n" }
            header += "\r\n"
            var payload = Data(header.utf8)
            payload.append(body)
            connection.send(content: payload, completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    // MARK: - 工具

    private static func onMain<T>(_ body: @MainActor () -> T) -> T {
        if Thread.isMainThread { return MainActor.assumeIsolated(body) }
        var box: Any?
        DispatchQueue.main.sync { box = body() }
        return box as! T
    }

    private static func lanIP() -> String? {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0, var current = addresses else { return nil }
        defer { freeifaddrs(addresses) }
        while true {
            let cur = current.pointee
            if let sa = cur.ifa_addr, sa.pointee.sa_family == AF_INET {
                let addr = UnsafeMutablePointer<sockaddr_in>(OpaquePointer(sa)).pointee
                let name = String(cString: cur.ifa_name)
                if name.hasPrefix("en") {
                    let host = String(cString: inet_ntoa(addr.sin_addr))
                    if host != "127.0.0.1" { return host }
                }
            }
            guard let next = cur.ifa_next else { break }
            current = next
        }
        return nil
    }
}
