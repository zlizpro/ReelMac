import Foundation
import Network

/// 第三方片源的本地 HTTP Range 代理：AVPlayer 只看到 127.0.0.1 的一次性 token 地址，
/// 上游 URL 不经客户端暴露，并统一处理 UA/Referer、Range、302 校验与 403 换 Referer 重试。
public final class OtherMediaProxy: @unchecked Sendable {
    public static let shared = OtherMediaProxy()

    public enum ProxyError: Error, Equatable {
        case upstreamBlocked
        case listenerUnavailable
    }

    struct Target: Sendable {
        let url: URL
        let userAgent: String
        let referer: String?
        let alternateReferer: String?
    }

    private struct Cooldown {
        var failures: Int
        var until: Date?
    }

    private let queue = DispatchQueue(label: "com.reelmac.othermediaproxy", qos: .userInitiated)
    private let lock = NSLock()
    private let startLock = NSLock()
    private let validator: @Sendable (URL) async -> Bool
    private let sessionDelegate: ProxySessionDelegate
    private let upstreamSession: URLSession

    private var targets: [String: Target] = [:]
    private var targetOrder: [String] = []
    private var cooldowns: [String: Cooldown] = [:]
    private var listener: NWListener?
    private var port: UInt16?
    private var contexts: [ObjectIdentifier: StreamContext] = [:]

    init(validateTarget: @escaping @Sendable (URL) async -> Bool = { url in
        guard SSRFGuard.isPublicURL(url), let host = url.host else { return false }
        return await SSRFGuard.resolveAllPublic(host)
    }) {
        validator = validateTarget
        let delegate = ProxySessionDelegate()
        self.sessionDelegate = delegate
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 300
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.upstreamSession = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    fileprivate func makeUpstreamTask(context: StreamContext, request: URLRequest,
                                      generation: Int) -> URLSessionDataTask {
        let task = upstreamSession.dataTask(with: request)
        sessionDelegate.register(taskIdentifier: task.taskIdentifier, context: context,
                                 generation: generation)
        return task
    }

    /// 注册一个上游地址并返回一次性代理地址。默认只接受公网 HTTPS 上游。
    public func register(target: URL, userAgent: String, referer: String?,
                         alternateReferer: String? = nil) async throws -> String {
        guard await validator(target) else { throw ProxyError.upstreamBlocked }
        let boundPort = try ensureStarted()
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        storeTarget(Target(url: target, userAgent: userAgent, referer: referer,
                           alternateReferer: alternateReferer), token: token)
        return "http://127.0.0.1:\(boundPort)/stream/\(token)"
    }

    private func storeTarget(_ target: Target, token: String) {
        lock.lock(); defer { lock.unlock() }
        targets[token] = target
        targetOrder.append(token)
        while targetOrder.count > 128 {
            let old = targetOrder.removeFirst()
            targets.removeValue(forKey: old)
        }
    }

    public func stop() {
        startLock.lock()
        lock.lock()
        let current = listener
        listener = nil
        port = nil
        targets.removeAll()
        targetOrder.removeAll()
        let active = contexts.values
        contexts.removeAll()
        lock.unlock()
        current?.cancel()
        active.forEach { $0.close() }
        startLock.unlock()
    }

    private func ensureStarted() throws -> UInt16 {
        startLock.lock()
        defer { startLock.unlock() }
        lock.lock()
        if let port { lock.unlock(); return port }
        lock.unlock()

        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host("127.0.0.1"),
                                                 port: NWEndpoint.Port.any)
        guard let candidate = try? NWListener(using: params) else {
            throw ProxyError.listenerUnavailable
        }
        let ready = DispatchSemaphore(value: 0)
        var boundPort: UInt16?
        candidate.stateUpdateHandler = { state in
            switch state {
            case .ready:
                boundPort = candidate.port?.rawValue
                ready.signal()
            case .failed, .cancelled:
                ready.signal()
            default:
                break
            }
        }
        candidate.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        candidate.start(queue: queue)
        if ready.wait(timeout: .now() + 2) != .success {
            candidate.cancel()
            throw ProxyError.listenerUnavailable
        }
        guard let boundPort, boundPort > 0 else {
            candidate.cancel()
            throw ProxyError.listenerUnavailable
        }
        lock.lock()
        listener = candidate
        port = boundPort
        lock.unlock()
        return boundPort
    }

    private func lookup(_ token: String) -> Target? {
        lock.lock(); defer { lock.unlock() }
        return targets[token]
    }

    private func registerContext(_ context: StreamContext) {
        lock.lock()
        contexts[ObjectIdentifier(context)] = context
        lock.unlock()
    }

    private func removeContext(_ context: StreamContext) {
        lock.lock()
        contexts.removeValue(forKey: ObjectIdentifier(context))
        lock.unlock()
    }

    private func isCoolingDown(_ host: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let state = cooldowns[host], let until = state.until else { return false }
        if until > Date() { return true }
        cooldowns.removeValue(forKey: host)
        return false
    }

    private func recordFailure(_ host: String) {
        guard !host.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        let failures = (cooldowns[host]?.failures ?? 0) + 1
        let delay: TimeInterval = failures >= 3 ? 180 : 60
        cooldowns[host] = Cooldown(failures: failures,
                                   until: failures >= 2 ? Date().addingTimeInterval(delay) : nil)
    }

    private func recordSuccess(_ host: String) {
        guard !host.isEmpty else { return }
        lock.lock()
        cooldowns.removeValue(forKey: host)
        lock.unlock()
    }

    private func accept(_ connection: NWConnection) {
        let context = StreamContext(proxy: self, connection: connection)
        registerContext(context)
        connection.start(queue: queue)
        context.readRequest(Data())
    }

    fileprivate func validate(_ url: URL) async -> Bool {
        await validator(url)
    }

    fileprivate var localPort: UInt16 {
        lock.lock(); defer { lock.unlock() }
        return port ?? 0
    }

    fileprivate func looksLikeLocalHost(_ host: String) -> Bool {
        let expected = "127.0.0.1:\(localPort)"
        let localhost = "localhost:\(localPort)"
        return host == expected || host == localhost
    }

    fileprivate func coolingDown(_ host: String) -> Bool { isCoolingDown(host) }
    fileprivate func failure(_ host: String) { recordFailure(host) }
    fileprivate func success(_ host: String) { recordSuccess(host) }
    fileprivate func detach(_ context: StreamContext) { removeContext(context) }

    fileprivate final class StreamContext: @unchecked Sendable {
        private weak var proxy: OtherMediaProxy?
        private let connection: NWConnection

        private var target: Target?
        private var currentURL: URL?
        private var currentReferer: String?
        private var alternateTried = false
        private var redirects = 0
        private var headOnly = false
        private var rangeHeader: String?
        private var responseSent = false
        private var closed = false
        private var generation = 0
        private var task: URLSessionDataTask?

        init(proxy: OtherMediaProxy, connection: NWConnection) {
            self.proxy = proxy
            self.connection = connection
            connection.stateUpdateHandler = { [weak self] state in
                switch state {
                case .failed, .cancelled:
                    self?.enqueue { $0.close() }
                default:
                    break
                }
            }
        }

        func enqueue(_ body: @escaping (StreamContext) -> Void) {
            guard let proxy else { return }
            proxy.queue.async { [weak self] in
                guard let self, !self.closed else { return }
                body(self)
            }
        }

        func readRequest(_ buffer: Data) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, isComplete, error in
                guard let self else { return }
                var buf = buffer
                if let data { buf.append(data) }
                if let end = buf.range(of: Data("\r\n\r\n".utf8)) {
                    let head = String(decoding: buf[..<end.lowerBound], as: UTF8.self)
                    self.enqueue { $0.handle(head: head) }
                    return
                }
                if isComplete || error != nil || buf.count > (1 << 16) {
                    self.enqueue { $0.sendError(400, "bad request") }
                    return
                }
                self.enqueue { $0.readRequest(buf) }
            }
        }

        private func handle(head: String) {
            guard let proxy else { return }
            let lines = head.split(separator: "\r\n", omittingEmptySubsequences: false)
            let parts = (lines.first.map(String.init) ?? "").split(separator: " ")
            guard parts.count >= 2 else { sendError(400, "bad request"); return }
            let method = String(parts[0]).uppercased()
            let path = String(parts[1])
            guard method == "GET" || method == "HEAD" else {
                sendError(405, "method not allowed"); return
            }
            guard path.hasPrefix("/stream/") else {
                sendError(404, "not found"); return
            }
            guard let token = path.split(separator: "/").last.map(String.init),
                  let target = proxy.lookup(token) else {
                sendError(404, "not found"); return
            }
            var headers: [String: String] = [:]
            for line in lines.dropFirst() {
                guard let colon = line.firstIndex(of: ":") else { continue }
                headers[String(line[..<colon]).lowercased()] =
                    String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            }
            if let host = headers["host"], !proxy.looksLikeLocalHost(host) {
                sendError(403, "forbidden"); return
            }
            self.target = target
            self.headOnly = method == "HEAD"
            self.rangeHeader = headers["range"]
            self.currentReferer = target.referer
            self.currentURL = target.url
            guard let host = target.url.host, !proxy.coolingDown(host) else {
                sendError(503, "upstream cooling down"); return
            }
            startUpstream(target.url, hop: 0)
        }

        private func startUpstream(_ url: URL, hop: Int) {
            guard hop <= 5 else { sendError(502, "too many redirects"); return }
            guard let proxy else { return }
            Task { [weak self] in
                let allowed = await proxy.validate(url)
                proxy.queue.async { [weak self] in
                    guard let self, !self.closed else { return }
                    guard allowed else {
                        self.sendError(403, "blocked upstream")
                        return
                    }
                    self.openUpstream(url, hop: hop)
                }
            }
        }

        private func openUpstream(_ url: URL, hop: Int) {
            guard let target else { return }
            cancelUpstream()
            let gen = generation
            var req = URLRequest(url: url)
            req.httpMethod = headOnly ? "HEAD" : "GET"
            req.timeoutInterval = 20
            if let rangeHeader { req.setValue(rangeHeader, forHTTPHeaderField: "Range") }
            req.setValue(target.userAgent, forHTTPHeaderField: "User-Agent")
            if let currentReferer, !currentReferer.isEmpty {
                req.setValue(currentReferer, forHTTPHeaderField: "Referer")
            }
            guard let proxy else { return }
            let task = proxy.makeUpstreamTask(context: self, request: req, generation: gen)
            self.task = task
            self.redirects = hop
            task.resume()
        }

        private func generatorAdvance() {
            generation &+= 1
        }

        private func cancelUpstream() {
            generatorAdvance()
            task?.cancel()
            task = nil
        }

        fileprivate func receivedResponse(_ response: URLResponse, generation gen: Int) {
            guard gen == generation, let proxy, let target, let activeURL = currentURL else { return }
            guard let http = response as? HTTPURLResponse else {
                sendError(502, "invalid upstream response"); return
            }
            let status = http.statusCode
            let host = activeURL.host ?? ""
            if (300..<400).contains(status) {
                guard let location = http.value(forHTTPHeaderField: "Location"),
                      let next = URL(string: location, relativeTo: activeURL) else {
                    sendError(502, "bad redirect"); return
                }
                let hop = redirects + 1
                guard hop <= 5 else { sendError(502, "too many redirects"); return }
                cancelUpstream()
                currentURL = next
                startUpstream(next, hop: hop)
                return
            }
            if status == 403, !alternateTried,
               let alternate = target.alternateReferer, !alternate.isEmpty,
               alternate != currentReferer {
                alternateTried = true
                currentReferer = alternate
                let hop = redirects
                cancelUpstream()
                openUpstream(activeURL, hop: hop)
                return
            }
            if status == 403 || status == 429 || status >= 500 {
                proxy.failure(host)
            } else if (200..<300).contains(status) {
                proxy.success(host)
            }
            guard (200..<300).contains(status) else {
                sendError(502, "upstream HTTP \(status)"); return
            }
            var out = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
            let headers = http.allHeaderFields
            let contentType = (headers["Content-Type"] as? String) ?? "video/mp4"
            out += "Content-Type: \(contentType)\r\n"
            let acceptRanges = (headers["Accept-Ranges"] as? String) ?? "bytes"
            out += "Accept-Ranges: \(acceptRanges)\r\n"
            if let contentRange = headers["Content-Range"] as? String {
                out += "Content-Range: \(contentRange)\r\n"
            }
            if let length = headers["Content-Length"] as? String {
                out += "Content-Length: \(length)\r\n"
            }
            out += "Cache-Control: no-store\r\nConnection: close\r\n\r\n"
            responseSent = true
            let headerData = Data(out.utf8)
            if headOnly {
                connection.send(content: headerData, completion: .contentProcessed { [weak self] _ in
                    self?.enqueue { $0.close() }
                })
                cancelUpstream()
            } else {
                connection.send(content: headerData, completion: .contentProcessed { [weak self] error in
                    if error != nil { self?.enqueue { $0.close() } }
                })
            }
        }

        fileprivate func receivedData(_ data: Data, generation gen: Int) {
            guard gen == generation, responseSent, !headOnly else { return }
            connection.send(content: data, completion: .contentProcessed { [weak self] error in
                if error != nil { self?.enqueue { $0.close() } }
            })
        }

        fileprivate func completed(_ error: Error?, generation gen: Int) {
            guard gen == generation else { return }
            if let error {
                if !responseSent {
                    if let host = currentURL?.host { proxy?.failure(host) }
                    if (error as? URLError)?.code == .timedOut {
                        sendError(504, "upstream timeout")
                    } else {
                        sendError(502, "upstream failed")
                    }
                } else {
                    enqueue { $0.close() }
                }
                return
            }
            guard responseSent else {
                sendError(502, "empty upstream response")
                return
            }
            enqueue { $0.finishResponse() }
        }

        private func finishResponse() {
            guard !closed else { return }
            connection.send(content: Data(), contentContext: .defaultMessage, isComplete: true,
                            completion: .contentProcessed { [weak self] _ in
                self?.enqueue { $0.close() }
            })
        }

        private func sendError(_ status: Int, _ message: String) {
            guard !responseSent, !closed else { return }
            let body = Data(message.utf8)
            let head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n" +
                "Content-Type: text/plain; charset=utf-8\r\n" +
                "Content-Length: \(body.count)\r\n" +
                "Cache-Control: no-store\r\nConnection: close\r\n\r\n"
            var payload = Data(head.utf8)
            payload.append(body)
            responseSent = true
            connection.send(content: payload, completion: .contentProcessed { [weak self] _ in
                self?.enqueue { $0.close() }
            })
        }

        func close() {
            guard !closed else { return }
            closed = true
            task?.cancel()
            task = nil
            connection.cancel()
            proxy?.detach(self)
        }

        private static func reason(_ status: Int) -> String {
            switch status {
            case 200: return "OK"
            case 206: return "Partial Content"
            case 304: return "Not Modified"
            case 400: return "Bad Request"
            case 401: return "Unauthorized"
            case 403: return "Forbidden"
            case 404: return "Not Found"
            case 405: return "Method Not Allowed"
            case 416: return "Range Not Satisfiable"
            case 429: return "Too Many Requests"
            case 502: return "Bad Gateway"
            case 503: return "Service Unavailable"
            case 504: return "Gateway Timeout"
            default: return "Error"
            }
        }
    }

    private final class ProxySessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private struct Handler {
            weak var context: StreamContext?
            let generation: Int
        }

        private let lock = NSLock()
        private var handlers: [Int: Handler] = [:]

        func register(taskIdentifier: Int, context: StreamContext, generation: Int) {
            lock.lock()
            handlers[taskIdentifier] = Handler(context: context, generation: generation)
            lock.unlock()
        }

        private func handler(for taskIdentifier: Int) -> Handler? {
            lock.lock(); defer { lock.unlock() }
            return handlers[taskIdentifier]
        }

        private func remove(_ taskIdentifier: Int) {
            lock.lock()
            handlers.removeValue(forKey: taskIdentifier)
            lock.unlock()
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                        didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            completionHandler(.allow)
            guard let h = handler(for: dataTask.taskIdentifier) else { return }
            h.context?.enqueue { $0.receivedResponse(response, generation: h.generation) }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard let h = handler(for: dataTask.taskIdentifier) else { return }
            PlaybackNetMeter.shared.add(data.count)
            h.context?.enqueue { $0.receivedData(data, generation: h.generation) }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            guard let h = handler(for: task.taskIdentifier) else { return }
            remove(task.taskIdentifier)
            h.context?.enqueue { $0.completed(error, generation: h.generation) }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
