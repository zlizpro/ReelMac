import XCTest
@testable import GuoDuoKit

@MainActor
final class CastReceiverTests: XCTestCase {
    private func startReceiver(_ r: DLNACastReceiver, name: String = "幕客测试") async -> UInt16? {
        r.start(deviceName: name)
        for _ in 0..<80 {
            if r.isRunning, r.port > 0 { return r.port }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return nil
    }

    private func soapPost(port: UInt16, path: String, service: String, action: String, args: String) async throws -> (Int, String) {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        req.setValue("\"\(service)#\(action)\"", forHTTPHeaderField: "SOAPACTION")
        req.httpBody = Data("<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\"><s:Body><u:\(action) xmlns:u=\"\(service)\">\(args)</u:\(action)></s:Body></s:Envelope>".utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: data, as: UTF8.self))
    }

    func testDescriptionAndSOAPAndPairing() async throws {
        let r = DLNACastReceiver()
        var paired = Set<String>()
        var pairRequests: [String] = []
        var receivedURL: URL?
        var receivedTitle = ""
        var played = false
        r.isPaired = { paired.contains($0) }
        r.requestPairing = { ip in
            pairRequests.append(ip)
            paired.insert(ip)
            return true
        }
        r.onMedia = { url, title, _ in receivedURL = url; receivedTitle = title }
        r.onPlay = { played = true }
        guard let port = await startReceiver(r) else { XCTFail("receiver start timeout"); return }
        defer { r.stop() }

        let (dData, dResp) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/description.xml")!)
        XCTAssertEqual((dResp as? HTTPURLResponse)?.statusCode, 200)
        let desc = String(decoding: dData, as: UTF8.self)
        XCTAssertTrue(desc.contains("MediaRenderer"))
        XCTAssertTrue(desc.contains("幕客测试"))

        let didl = "<DIDL-Lite><item><dc:title>测试投屏</dc:title><res:protocolInfo>http-get:*:video/mp4:*</res:protocolInfo></item></DIDL-Lite>"
        let escaped = didl.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        let (code, body) = try await soapPost(port: port, path: "/AVTransport/control",
            service: "urn:schemas-upnp-org:service:AVTransport:1", action: "SetAVTransportURI",
            args: "<InstanceID>0</InstanceID><CurrentURI>http://192.168.1.2:8080/video.mp4</CurrentURI><CurrentURIMetaData>\(escaped)</CurrentURIMetaData>")
        XCTAssertEqual(code, 200, body)
        XCTAssertEqual(receivedURL?.absoluteString, "http://192.168.1.2:8080/video.mp4")
        XCTAssertEqual(receivedTitle, "测试投屏")
        XCTAssertEqual(pairRequests.count, 1)
        XCTAssertTrue(!pairRequests[0].isEmpty)

        let (playCode, playBody) = try await soapPost(port: port, path: "/AVTransport/control",
            service: "urn:schemas-upnp-org:service:AVTransport:1", action: "Play", args: "<InstanceID>0</InstanceID><Speed>1</Speed>")
        XCTAssertEqual(playCode, 200, playBody)
        XCTAssertTrue(played)

        let (infoCode, info) = try await soapPost(port: port, path: "/AVTransport/control",
            service: "urn:schemas-upnp-org:service:AVTransport:1", action: "GetTransportInfo", args: "<InstanceID>0</InstanceID>")
        XCTAssertEqual(infoCode, 200)
        XCTAssertTrue(info.contains("PLAYING"))
    }

    func testUnknownDeviceDenied() async throws {
        let r = DLNACastReceiver()
        var mediaCalled = false
        r.isPaired = { _ in false }
        r.requestPairing = { _ in false }
        r.onMedia = { _, _, _ in mediaCalled = true }
        guard let port = await startReceiver(r) else { XCTFail("receiver start timeout"); return }
        defer { r.stop() }
        let (code, _) = try await soapPost(port: port, path: "/AVTransport/control",
            service: "urn:schemas-upnp-org:service:AVTransport:1", action: "SetAVTransportURI",
            args: "<InstanceID>0</InstanceID><CurrentURI>http://192.168.1.2:8080/video.mp4</CurrentURI><CurrentURIMetaData></CurrentURIMetaData>")
        XCTAssertEqual(code, 500)
        XCTAssertFalse(mediaCalled)
    }
}
