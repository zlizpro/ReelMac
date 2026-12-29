import Foundation

final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

func mapOtherHTTPStatus(_ status: Int) -> OtherSourceError? {
    switch status {
    case 200..<300: return nil
    case 403, 429: return .unavailable("请求过于频繁或拒绝访问")
    case 500...599: return .unavailable("上游暂时不可用")
    default: return .upstream("HTTP \(status)")
    }
}

func mapPublicHTTPError(_ error: Error) -> OtherSourceError {
    if let other = error as? OtherSourceError { return other }
    if let urlError = error as? URLError, urlError.code == .timedOut {
        return .timeout
    }
    return .unavailable("网络请求失败，请检查网络后重试")
}

func otherSourceCacheKey(source: String, path: String, params: [String: String]) -> String {
    let query = params.keys.sorted().map { "\($0)=\(params[$0] ?? "")" }.joined(separator: "&")
    return "\(source)|\(path)|\(query)"
}

actor OtherSourceCache {
    private struct Entry {
        let expires: Date
        let data: Data
    }

    private var entries: [String: Entry] = [:]
    private var inflight: [String: Task<Data, Error>] = [:]

    func value(for key: String, ttl: TimeInterval,
               operation: @escaping @Sendable () async throws -> Data) async throws -> Data {
        if let entry = entries[key] {
            if entry.expires > Date() { return entry.data }
            entries.removeValue(forKey: key)
        }
        if let running = inflight[key] {
            return try await running.value
        }
        let task = Task { try await operation() }
        inflight[key] = task
        do {
            let data = try await task.value
            inflight.removeValue(forKey: key)
            entries[key] = Entry(expires: Date().addingTimeInterval(ttl), data: data)
            return data
        } catch {
            inflight.removeValue(forKey: key)
            throw error
        }
    }

    func removeAll() {
        entries.removeAll()
        inflight.removeAll()
    }
}

actor HostCooldown {
    private struct State {
        var failures: Int
        var until: Date?
    }

    private var states: [String: State] = [:]

    func shouldSkip(_ host: String, now: Date = Date()) -> Bool {
        guard let state = states[host], let until = state.until else { return false }
        if until > now { return true }
        states.removeValue(forKey: host)
        return false
    }

    func recordFailure(_ host: String, now: Date = Date()) {
        let failures = (states[host]?.failures ?? 0) + 1
        let delay: TimeInterval = failures >= 3 ? 180 : 60
        states[host] = State(failures: failures, until: failures >= 2 ? now.addingTimeInterval(delay) : nil)
    }

    func recordSuccess(_ host: String) {
        states.removeValue(forKey: host)
    }
}

enum PublicHTTP {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 20
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration, delegate: NoRedirectDelegate(), delegateQueue: nil)
    }()

    static func request(url: URL, method: String = "GET", headers: [String: String] = [:],
                        body: Data? = nil, followRedirects: Bool = false,
                        timeout: TimeInterval = 10) async throws -> (Data, HTTPURLResponse) {
        var current = url
        var redirects = 0
        while true {
            guard SSRFGuard.isPublicURL(current), let host = current.host,
                  await SSRFGuard.resolveAllPublic(host) else {
                throw OtherSourceError.blockedURL
            }
            var req = URLRequest(url: current)
            req.httpMethod = method
            req.timeoutInterval = timeout
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
            if let body { req.httpBody = body }
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: req)
            } catch {
                throw mapPublicHTTPError(error)
            }
            guard let http = response as? HTTPURLResponse else {
                throw OtherSourceError.unavailable("网络响应异常")
            }
            if (300..<400).contains(http.statusCode) {
                guard followRedirects, redirects < 5,
                      let location = http.value(forHTTPHeaderField: "Location"),
                      let next = URL(string: location, relativeTo: current) else {
                    throw OtherSourceError.upstream("HTTP \(http.statusCode)")
                }
                redirects += 1
                current = next
                continue
            }
            if let error = mapOtherHTTPStatus(http.statusCode) {
                throw error
            }
            guard data.count <= 8 * 1024 * 1024 else {
                throw OtherSourceError.unavailable("响应过大")
            }
            return (data, http)
        }
    }
}
