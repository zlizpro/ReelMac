import Darwin
import Foundation
import Network

/// 已配对的 DLNA 投屏发送端（按来源 IP 记忆）。
public struct CastPairedDevice: Codable, Equatable, Identifiable, Sendable {
    public var ip: String
    public var name: String
    public var addedAt: Double

    public var id: String { ip }

    public init(ip: String, name: String = "DLNA 设备", addedAt: Double = Date().timeIntervalSince1970) {
        self.ip = ip
        self.name = name
        self.addedAt = addedAt
    }
}

/// 本机待确认的投屏配对请求。
public struct CastPairRequest: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let ip: String

    public init(ip: String) {
        self.id = UUID()
        self.ip = ip
    }
}

/// 极简 DLNA / UPnP MediaRenderer 接收端，专配映匣等标准 DLNA 发送端。
/// 支持 SSDP 发现、AVTransport / RenderingControl / ConnectionManager，
/// 以及基于来源 IP 的首次配对确认。
public final class DLNACastReceiver: @unchecked Sendable {
    public struct Snapshot: Sendable {
        public var transportState: String = "NO_MEDIA_PRESENT"
        public var position: Double = 0
        public var duration: Double = 0
        public var volume: Int = 80
        public var currentURI: String = ""
        public var currentTitle: String = ""
        public var currentMeta: String = ""
    }

    public let uuid: String
    private let queue = DispatchQueue(label: "reelmac.dlna.ssdp")
    private let httpQueue = DispatchQueue(label: "reelmac.dlna.http")
    private let lock = NSLock()
    private var snapshot = Snapshot()
    private var deviceName = "幕客"
    private var running = false
    private var httpPort: UInt16 = 0
    private var ssdpFD: Int32 = -1
    private var ssdpSource: DispatchSourceRead?
    private var httpListener: NWListener?

    public var onStatus: (@MainActor (Bool, String, UInt16) -> Void)?
    public var onMedia: (@MainActor (URL, String, String?) -> Void)?
    public var onPlay: (@MainActor () -> Void)?
    public var onPause: (@MainActor () -> Void)?
    public var onStop: (@MainActor () -> Void)?
    public var onSeek: (@MainActor (Double) -> Void)?
    public var onVolume: (@MainActor (Int) -> Void)?
    public var isPaired: (@MainActor (String) -> Bool)?
    public var requestPairing: (@MainActor (String) async -> Bool)?

    public init() {
        uuid = Self.loadOrCreateUUID()
    }

    public var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return running
    }

    public var port: UInt16 {
        lock.lock(); defer { lock.unlock() }
        return httpPort
    }

    public func currentSnapshot() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        return snapshot
    }

    public func updateDeviceName(_ name: String) {
        lock.lock(); deviceName = name; lock.unlock()
    }

    public func updatePlayback(transportState: String? = nil, position: Double? = nil,
                               duration: Double? = nil, volume: Int? = nil) {
        lock.lock()
        if let transportState { snapshot.transportState = transportState }
        if let position { snapshot.position = max(0, position) }
        if let duration { snapshot.duration = max(0, duration) }
        if let volume { snapshot.volume = min(100, max(0, volume)) }
        lock.unlock()
    }

    public func start(deviceName: String) {
        updateDeviceName(deviceName)
        queue.async { [weak self] in self?.startOnQueue() }
    }

    public func stop() {
        queue.async { [weak self] in self?.stopOnQueue() }
    }

    // MARK: - Lifecycle

    private func startOnQueue() {
        lock.lock()
        if running { lock.unlock(); return }
        running = true
        snapshot.transportState = "NO_MEDIA_PRESENT"
        snapshot.position = 0
        snapshot.duration = 0
        snapshot.currentURI = ""
        snapshot.currentTitle = ""
        lock.unlock()

        sendByeBye()
        let ok = startSSDP()
        startHTTPListener(port: 19000)
        if !ok {
            emitStatus(running: true, message: "SSDP 1900 端口绑定失败，可能被其他投屏软件占用")
        }
    }

    private func stopOnQueue() {
        lock.lock()
        let wasRunning = running
        running = false
        httpPort = 0
        lock.unlock()
        if wasRunning { sendByeBye() }
        if let src = ssdpSource {
            src.cancel()
            ssdpSource = nil
        }
        if ssdpFD >= 0 {
            close(ssdpFD)
            ssdpFD = -1
        }
        httpListener?.cancel()
        httpListener = nil
        emitStatus(running: false, message: "", port: 0)
    }

    private func emitStatus(running: Bool, message: String, port: UInt16? = nil) {
        let p = port ?? self.port
        Task { @MainActor [weak self] in
            self?.onStatus?(running, message, p)
        }
    }

    // MARK: - SSDP

    private func startSSDP() -> Bool {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return false }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(1900).bigEndian
        addr.sin_addr = in_addr(s_addr: INADDR_ANY)
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bindResult == 0 else { close(fd); return false }
        var mreq = ip_mreq()
        mreq.imr_multiaddr.s_addr = inet_addr("239.255.255.250")
        mreq.imr_interface.s_addr = INADDR_ANY
        setsockopt(fd, IPPROTO_IP, IP_ADD_MEMBERSHIP, &mreq, socklen_t(MemoryLayout<ip_mreq>.size))
        // 让同机发送端（映匣在同一台 Mac 上）也能收到组播
        var loop: UInt8 = 1
        setsockopt(fd, IPPROTO_IP, IP_MULTICAST_LOOP, &loop, socklen_t(MemoryLayout<UInt8>.size))
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        src.setEventHandler { [weak self] in self?.readSSDP(fd) }
        src.resume()
        ssdpFD = fd
        ssdpSource = src
        return true
    }

    private func readSSDP(_ fd: Int32) {
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            var sender = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &sender) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, &buffer, buffer.count, 0, $0, &len)
                }
            }
            guard n > 0 else { break }
            let text = String(decoding: buffer[0..<n], as: UTF8.self)
            guard text.contains("M-SEARCH") || text.uppercased().contains("M-SEARCH") else { continue }
            let upper = text.uppercased()
            let wantsRenderer = upper.contains("MEDIARENDERER")
                || upper.contains("SSDP:ALL")
                || upper.contains("UPNP:ROOTDEVICE")
                || upper.contains("UUID:\(uuid.uppercased())")
            guard wantsRenderer else { continue }
            let senderIP = Self.ipString(sender.sin_addr)
            let host = senderIP == "127.0.0.1" ? "127.0.0.1" : Self.localIPAddress()
            let port = self.port
            let response = ssdpResponse(host: host, port: port)
            var dest = sender
            let data = Array(response.utf8)
            _ = withUnsafePointer(to: &dest) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, data, data.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    private func ssdpResponse(host: String, port: UInt16) -> String {
        let udn = "uuid:\(uuid)"
        let date = HTTPDateFormatter.string(from: Date())
        return [
            "HTTP/1.1 200 OK",
            "CACHE-CONTROL: max-age=1800",
            "DATE: \(date)",
            "EXT:",
            "LOCATION: http://\(host):\(port)/description.xml",
            "SERVER: Darwin/UPnP/1.0 ReelMac/1.0 UPnP/1.1",
            "ST: urn:schemas-upnp-org:device:MediaRenderer:1",
            "USN: \(udn)::urn:schemas-upnp-org:device:MediaRenderer:1",
            "BOOTID.UPNP.ORG: 1",
            "CONFIGID.UPNP.ORG: 1",
            "",
            ""
        ].joined(separator: "\r\n")
    }

    private func sendByeBye() {
        guard ssdpFD >= 0, port > 0 else { return }
        let udn = "uuid:\(uuid)"
        let msg = [
            "NOTIFY * HTTP/1.1",
            "HOST: 239.255.255.250:1900",
            "NT: urn:schemas-upnp-org:device:MediaRenderer:1",
            "NTS: ssdp:byebye",
            "USN: \(udn)::urn:schemas-upnp-org:device:MediaRenderer:1",
            "BOOTID.UPNP.ORG: 1",
            "CONFIGID.UPNP.ORG: 1",
            "", ""
        ].joined(separator: "\r\n")
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(1900).bigEndian
        addr.sin_addr.s_addr = inet_addr("239.255.255.250")
        let bytes = Array(msg.utf8)
        _ = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(ssdpFD, bytes, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    // MARK: - HTTP server

    private func startHTTPListener(port: UInt16) {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        guard let nwPort = NWEndpoint.Port(rawValue: port),
              let listener = try? NWListener(using: params, on: nwPort) else {
            if port < 19050 { startHTTPListener(port: port + 1) } else { emitStatus(running: true, message: "HTTP 端口绑定失败") }
            return
        }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard let self, let listener else { return }
            switch state {
            case .ready:
                let bound = listener.port?.rawValue ?? port
                self.lock.lock(); self.httpPort = bound; self.lock.unlock()
                self.emitStatus(running: true, message: "", port: bound)
            case .failed:
                listener.cancel()
                self.httpQueue.async {
                    if self.port == 0 && port < 19050 { self.startHTTPListener(port: port + 1) }
                }
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] conn in
            self?.accept(conn)
        }
        httpListener = listener
        listener.start(queue: httpQueue)
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: httpQueue)
        receiveRequest(connection, buffer: Data())
    }

    private func receiveRequest(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, _ in
            guard let self else { connection.cancel(); return }
            var buf = buffer
            if let data { buf.append(data) }
            if buf.count > 4 * 1024 * 1024 {
                self.send(connection, status: 413, type: "text/plain", body: Data("Payload Too Large".utf8))
                return
            }
            if let headerRange = buf.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = buf.subdata(in: 0..<headerRange.lowerBound)
                let head = String(decoding: headerData, as: UTF8.self)
                let contentLength = Self.headerValue("content-length", in: head).flatMap(Int.init) ?? 0
                let bodyStart = headerRange.upperBound
                if buf.count - bodyStart >= contentLength {
                    let body = buf.subdata(in: bodyStart..<(bodyStart + contentLength))
                    Task { await self.handleHTTP(connection, head: head, body: body) }
                    return
                }
            }
            if isComplete {
                connection.cancel()
            } else {
                self.receiveRequest(connection, buffer: buf)
            }
        }
    }

    private func handleHTTP(_ connection: NWConnection, head: String, body: Data) async {
        let lines = head.components(separatedBy: "\r\n")
        guard let first = lines.first else { send(connection, status: 400, type: "text/plain", body: Data()); return }
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else { send(connection, status: 400, type: "text/plain", body: Data()); return }
        let method = String(parts[0]).uppercased()
        let path = String(parts[1]).components(separatedBy: "?").first ?? "/"
        if method == "GET" {
            if path == "/description.xml" {
                send(connection, status: 200, type: "text/xml; charset=\"utf-8\"", body: Data(descriptionXML().utf8))
            } else if path == "/AVTransport.xml" {
                send(connection, status: 200, type: "text/xml; charset=\"utf-8\"", body: Data(Self.avTransportSCPD.utf8))
            } else if path == "/RenderingControl.xml" {
                send(connection, status: 200, type: "text/xml; charset=\"utf-8\"", body: Data(Self.renderingControlSCPD.utf8))
            } else if path == "/ConnectionManager.xml" {
                send(connection, status: 200, type: "text/xml; charset=\"utf-8\"", body: Data(Self.connectionManagerSCPD.utf8))
            } else {
                send(connection, status: 404, type: "text/plain", body: Data("Not Found".utf8))
            }
            return
        }
        guard method == "POST" else {
            send(connection, status: 405, type: "text/plain", body: Data())
            return
        }
        let soapAction = Self.headerValue("soapaction", in: head)?
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"")) ?? ""
        let action = soapAction.components(separatedBy: "#").last ?? ""
        let service = soapAction.components(separatedBy: "#").first ?? ""
        let ip = Self.remoteIP(connection.endpoint)
        let bodyXML = String(decoding: body, as: UTF8.self)

        if path.hasPrefix("/AVTransport/") {
            // 首次投屏必须本机确认配对
            if action == "SetAVTransportURI" || action == "Play" {
                if !(await pairCheck(ip: ip)) {
                    let fault = Self.soapFault(701, "拒绝投屏：设备未配对或已取消")
                    send(connection, status: 500, type: "text/xml; charset=\"utf-8\"", body: Data(fault.utf8))
                    return
                }
            }
            let (status, xml) = handleAVTransport(action: action, body: bodyXML)
            send(connection, status: status, type: "text/xml; charset=\"utf-8\"", body: Data(xml.utf8))
            return
        }
        if path.hasPrefix("/RenderingControl/") {
            let (status, xml) = handleRendering(action: action, body: bodyXML)
            send(connection, status: status, type: "text/xml; charset=\"utf-8\"", body: Data(xml.utf8))
            return
        }
        if path.hasPrefix("/ConnectionManager/") {
            let (status, xml) = handleConnectionManager(action: action)
            send(connection, status: status, type: "text/xml; charset=\"utf-8\"", body: Data(xml.utf8))
            return
        }
        if path.contains("/event") {
            send(connection, status: 200, type: "text/plain", body: Data())
            return
        }
        _ = service
        send(connection, status: 404, type: "text/plain", body: Data())
    }

    private func pairCheck(ip: String) async -> Bool {
        let already = await MainActor.run { [isPaired] in isPaired?(ip) ?? false }
        if already { return true }
        guard let requestPairing else { return false }
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask { await requestPairing(ip) }
            group.addTask {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                return false
            }
            let result = await group.next() ?? false
            group.cancelAll()
            return result
        }
    }

    // MARK: - SOAP

    private func handleAVTransport(action: String, body: String) -> (Int, String) {
        switch action {
        case "SetAVTransportURI":
            let uriString = Self.unescape(Self.tag("CurrentURI", body))
            guard let url = URL(string: uriString), let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                return (500, Self.soapFault(701, "无效的播放地址"))
            }
            let metaRaw = Self.tag("CurrentURIMetaData", body)
            let meta = Self.unescape(metaRaw)
            let title = Self.titleInDIDL(meta) ?? url.lastPathComponent
            let mime = Self.mimeInDIDL(meta)
            lock.lock()
            snapshot.currentURI = url.absoluteString
            snapshot.currentTitle = title
            snapshot.currentMeta = metaRaw
            snapshot.transportState = "TRANSITIONING"
            snapshot.position = 0
            snapshot.duration = 0
            lock.unlock()
            Task { @MainActor [weak self] in self?.onMedia?(url, title, mime) }
            return (200, Self.soapResponse("SetAVTransportURI", service: "urn:schemas-upnp-org:service:AVTransport:1"))
        case "Play":
            lock.lock()
            let hasURI = !snapshot.currentURI.isEmpty
            if hasURI { snapshot.transportState = "PLAYING" }
            lock.unlock()
            if !hasURI { return (500, Self.soapFault(701, "尚无媒体")) }
            Task { @MainActor [weak self] in self?.onPlay?() }
            return (200, Self.soapResponse("Play", service: "urn:schemas-upnp-org:service:AVTransport:1"))
        case "Pause":
            lock.lock(); snapshot.transportState = "PAUSED_PLAYBACK"; lock.unlock()
            Task { @MainActor [weak self] in self?.onPause?() }
            return (200, Self.soapResponse("Pause", service: "urn:schemas-upnp-org:service:AVTransport:1"))
        case "Stop":
            lock.lock(); snapshot.transportState = "STOPPED"; snapshot.position = 0; lock.unlock()
            Task { @MainActor [weak self] in self?.onStop?() }
            return (200, Self.soapResponse("Stop", service: "urn:schemas-upnp-org:service:AVTransport:1"))
        case "Seek":
            let target = Self.unescape(Self.tag("Target", body))
            let seconds = Self.parseClock(target)
            lock.lock(); snapshot.position = seconds; lock.unlock()
            Task { @MainActor [weak self] in self?.onSeek?(seconds) }
            return (200, Self.soapResponse("Seek", service: "urn:schemas-upnp-org:service:AVTransport:1"))
        case "GetTransportInfo":
            lock.lock()
            let state = snapshot.transportState.isEmpty ? "NO_MEDIA_PRESENT" : snapshot.transportState
            lock.unlock()
            return (200, Self.soapResponse("GetTransportInfo", service: "urn:schemas-upnp-org:service:AVTransport:1", args: [
                ("CurrentTransportState", state),
                ("CurrentTransportStatus", "OK"),
                ("CurrentSpeed", "1")
            ]))
        case "GetPositionInfo":
            lock.lock()
            let s = snapshot
            lock.unlock()
            return (200, Self.soapResponse("GetPositionInfo", service: "urn:schemas-upnp-org:service:AVTransport:1", args: [
                ("Track", "1"),
                ("TrackDuration", Self.clock(s.duration)),
                ("TrackMetaData", ""),
                ("TrackURI", s.currentURI),
                ("RelTime", Self.clock(s.position)),
                ("AbsTime", Self.clock(s.position)),
                ("RelCount", "2147483647"),
                ("AbsCount", "2147483647")
            ]))
        case "GetMediaInfo":
            lock.lock()
            let s = snapshot
            lock.unlock()
            return (200, Self.soapResponse("GetMediaInfo", service: "urn:schemas-upnp-org:service:AVTransport:1", args: [
                ("NrTracks", "1"),
                ("MediaDuration", Self.clock(s.duration)),
                ("CurrentURI", s.currentURI),
                ("CurrentURIMetaData", s.currentMeta),
                ("NextURI", ""),
                ("NextURIMetaData", ""),
                ("PlayMedium", "NETWORK"),
                ("RecordMedium", "NOT_IMPLEMENTED"),
                ("WriteStatus", "NOT_IMPLEMENTED")
            ]))
        case "GetTransportSettings":
            return (200, Self.soapResponse("GetTransportSettings", service: "urn:schemas-upnp-org:service:AVTransport:1", args: [
                ("PlayMode", "NORMAL"), ("RecQualityMode", "NOT_IMPLEMENTED")
            ]))
        case "GetCurrentTransportActions":
            return (200, Self.soapResponse("GetCurrentTransportActions", service: "urn:schemas-upnp-org:service:AVTransport:1", args: [
                ("Actions", "Play,Pause,Stop,Seek")
            ]))
        case "GetDeviceCapabilities":
            return (200, Self.soapResponse("GetDeviceCapabilities", service: "urn:schemas-upnp-org:service:AVTransport:1", args: [
                ("PlayMedia", "NETWORK"), ("RecMedia", "NOT_IMPLEMENTED"), ("RecQualityModes", "NOT_IMPLEMENTED")
            ]))
        default:
            return (500, Self.soapFault(401, "Invalid Action"))
        }
    }

    private func handleRendering(action: String, body: String) -> (Int, String) {
        switch action {
        case "GetVolume":
            lock.lock(); let v = snapshot.volume; lock.unlock()
            return (200, Self.soapResponse("GetVolume", service: "urn:schemas-upnp-org:service:RenderingControl:1", args: [("CurrentVolume", "\(v)")]))
        case "SetVolume":
            let v = min(100, max(0, Int(Self.unescape(Self.tag("DesiredVolume", body))) ?? 80))
            lock.lock(); snapshot.volume = v; lock.unlock()
            Task { @MainActor [weak self] in self?.onVolume?(v) }
            return (200, Self.soapResponse("SetVolume", service: "urn:schemas-upnp-org:service:RenderingControl:1"))
        case "GetMute":
            return (200, Self.soapResponse("GetMute", service: "urn:schemas-upnp-org:service:RenderingControl:1", args: [("CurrentMute", "0")]))
        case "SetMute":
            return (200, Self.soapResponse("SetMute", service: "urn:schemas-upnp-org:service:RenderingControl:1"))
        default:
            return (500, Self.soapFault(401, "Invalid Action"))
        }
    }

    private func handleConnectionManager(action: String) -> (Int, String) {
        let service = "urn:schemas-upnp-org:service:ConnectionManager:1"
        switch action {
        case "GetProtocolInfo":
            return (200, Self.soapResponse("GetProtocolInfo", service: service, args: [
                ("Source", ""),
                ("Sink", "http-get:*:video/mp4:*,http-get:*:application/vnd.apple.mpegurl:*,http-get:*:application/x-mpegURL:*,http-get:*:video/*:*")
            ]))
        case "GetCurrentConnectionIDs":
            return (200, Self.soapResponse("GetCurrentConnectionIDs", service: service, args: [("ConnectionIDs", "0")]))
        case "GetCurrentConnectionInfo":
            return (200, Self.soapResponse("GetCurrentConnectionInfo", service: service, args: [
                ("RcsID", "0"), ("AVTransportID", "0"), ("ProtocolInfo", ""),
                ("PeerConnectionManager", ""), ("PeerConnectionID", "-1"),
                ("Direction", "Input"), ("Status", "OK")
            ]))
        default:
            return (500, Self.soapFault(401, "Invalid Action"))
        }
    }

    // MARK: - XML / helpers

    private func descriptionXML() -> String {
        lock.lock(); let name = deviceName; lock.unlock()
        let escaped = Self.escape(name)
        return """
        <?xml version="1.0"?>
        <root xmlns="urn:schemas-upnp-org:device-1-0">
          <specVersion><major>1</major><minor>0</minor></specVersion>
          <device>
            <deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
            <friendlyName>\(escaped)</friendlyName>
            <manufacturer>ReelMac</manufacturer>
            <manufacturerURL>https://zlizpro.github.io/ReelMac/</manufacturerURL>
            <modelDescription>幕客 DLNA 投屏接收端</modelDescription>
            <modelName>ReelMac</modelName>
            <modelNumber>1.0</modelNumber>
            <UDN>uuid:\(uuid)</UDN>
            <serviceList>
              <service>
                <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
                <serviceId>urn:upnp-org:serviceId:AVTransport</serviceId>
                <SCPDURL>/AVTransport.xml</SCPDURL>
                <controlURL>/AVTransport/control</controlURL>
                <eventSubURL>/AVTransport/event</eventSubURL>
              </service>
              <service>
                <serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType>
                <serviceId>urn:upnp-org:serviceId:RenderingControl</serviceId>
                <SCPDURL>/RenderingControl.xml</SCPDURL>
                <controlURL>/RenderingControl/control</controlURL>
                <eventSubURL>/RenderingControl/event</eventSubURL>
              </service>
              <service>
                <serviceType>urn:schemas-upnp-org:service:ConnectionManager:1</serviceType>
                <serviceId>urn:upnp-org:serviceId:ConnectionManager</serviceId>
                <SCPDURL>/ConnectionManager.xml</SCPDURL>
                <controlURL>/ConnectionManager/control</controlURL>
                <eventSubURL>/ConnectionManager/event</eventSubURL>
              </service>
            </serviceList>
          </device>
        </root>
        """
    }

    private static let avTransportSCPD = """
    <?xml version="1.0"?>
    <scpd xmlns="urn:schemas-upnp-org:service-1-0">
      <specVersion><major>1</major><minor>0</minor></specVersion>
      <actionList>
        <action><name>SetAVTransportURI</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>CurrentURI</name><direction>in</direction><relatedStateVariable>AVTransportURI</relatedStateVariable></argument>
          <argument><name>CurrentURIMetaData</name><direction>in</direction><relatedStateVariable>AVTransportURIMetaData</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>Play</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>Speed</name><direction>in</direction><relatedStateVariable>TransportPlaySpeed</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>Pause</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>Stop</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>Seek</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>Unit</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_SeekMode</relatedStateVariable></argument>
          <argument><name>Target</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_SeekTarget</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetTransportInfo</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>CurrentTransportState</name><direction>out</direction><relatedStateVariable>TransportState</relatedStateVariable></argument>
          <argument><name>CurrentTransportStatus</name><direction>out</direction><relatedStateVariable>TransportStatus</relatedStateVariable></argument>
          <argument><name>CurrentSpeed</name><direction>out</direction><relatedStateVariable>TransportPlaySpeed</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetPositionInfo</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>Track</name><direction>out</direction><relatedStateVariable>CurrentTrack</relatedStateVariable></argument>
          <argument><name>TrackDuration</name><direction>out</direction><relatedStateVariable>CurrentTrackDuration</relatedStateVariable></argument>
          <argument><name>TrackMetaData</name><direction>out</direction><relatedStateVariable>CurrentTrackMetaData</relatedStateVariable></argument>
          <argument><name>TrackURI</name><direction>out</direction><relatedStateVariable>CurrentTrackURI</relatedStateVariable></argument>
          <argument><name>RelTime</name><direction>out</direction><relatedStateVariable>RelativeTimePosition</relatedStateVariable></argument>
          <argument><name>AbsTime</name><direction>out</direction><relatedStateVariable>AbsoluteTimePosition</relatedStateVariable></argument>
          <argument><name>RelCount</name><direction>out</direction><relatedStateVariable>RelativeCounterPosition</relatedStateVariable></argument>
          <argument><name>AbsCount</name><direction>out</direction><relatedStateVariable>AbsoluteCounterPosition</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetMediaInfo</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>NrTracks</name><direction>out</direction><relatedStateVariable>NumberOfTracks</relatedStateVariable></argument>
          <argument><name>MediaDuration</name><direction>out</direction><relatedStateVariable>CurrentMediaDuration</relatedStateVariable></argument>
          <argument><name>CurrentURI</name><direction>out</direction><relatedStateVariable>AVTransportURI</relatedStateVariable></argument>
          <argument><name>CurrentURIMetaData</name><direction>out</direction><relatedStateVariable>AVTransportURIMetaData</relatedStateVariable></argument>
          <argument><name>NextURI</name><direction>out</direction><relatedStateVariable>NextAVTransportURI</relatedStateVariable></argument>
          <argument><name>NextURIMetaData</name><direction>out</direction><relatedStateVariable>NextAVTransportURIMetaData</relatedStateVariable></argument>
          <argument><name>PlayMedium</name><direction>out</direction><relatedStateVariable>PlaybackStorageMedium</relatedStateVariable></argument>
          <argument><name>RecordMedium</name><direction>out</direction><relatedStateVariable>RecordStorageMedium</relatedStateVariable></argument>
          <argument><name>WriteStatus</name><direction>out</direction><relatedStateVariable>RecordMediumWriteStatus</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetTransportSettings</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>PlayMode</name><direction>out</direction><relatedStateVariable>CurrentPlayMode</relatedStateVariable></argument>
          <argument><name>RecQualityMode</name><direction>out</direction><relatedStateVariable>CurrentRecordQualityMode</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetCurrentTransportActions</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>Actions</name><direction>out</direction><relatedStateVariable>CurrentTransportActions</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetDeviceCapabilities</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>PlayMedia</name><direction>out</direction><relatedStateVariable>PossiblePlaybackStorageMedia</relatedStateVariable></argument>
          <argument><name>RecMedia</name><direction>out</direction><relatedStateVariable>PossibleRecordStorageMedia</relatedStateVariable></argument>
          <argument><name>RecQualityModes</name><direction>out</direction><relatedStateVariable>PossibleRecordQualityModes</relatedStateVariable></argument>
        </argumentList></action>
      </actionList>
      <serviceStateTable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_InstanceID</name><dataType>ui4</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>AVTransportURI</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>AVTransportURIMetaData</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>TransportState</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>TransportStatus</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>TransportPlaySpeed</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>CurrentTrack</name><dataType>ui4</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>CurrentTrackDuration</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>CurrentTrackMetaData</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>CurrentTrackURI</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>RelativeTimePosition</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>AbsoluteTimePosition</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>RelativeCounterPosition</name><dataType>i4</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>AbsoluteCounterPosition</name><dataType>i4</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>CurrentMediaDuration</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>NumberOfTracks</name><dataType>ui4</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>NextAVTransportURI</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>NextAVTransportURIMetaData</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>PlaybackStorageMedium</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>RecordStorageMedium</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>RecordMediumWriteStatus</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>CurrentPlayMode</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>CurrentRecordQualityMode</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>CurrentTransportActions</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>PossiblePlaybackStorageMedia</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>PossibleRecordStorageMedia</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>PossibleRecordQualityModes</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_SeekMode</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_SeekTarget</name><dataType>string</dataType></stateVariable>
      </serviceStateTable>
    </scpd>
    """

    private static let renderingControlSCPD = """
    <?xml version="1.0"?>
    <scpd xmlns="urn:schemas-upnp-org:service-1-0">
      <specVersion><major>1</major><minor>0</minor></specVersion>
      <actionList>
        <action><name>GetVolume</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>Channel</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_Channel</relatedStateVariable></argument>
          <argument><name>CurrentVolume</name><direction>out</direction><relatedStateVariable>Volume</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>SetVolume</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>Channel</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_Channel</relatedStateVariable></argument>
          <argument><name>DesiredVolume</name><direction>in</direction><relatedStateVariable>Volume</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetMute</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>Channel</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_Channel</relatedStateVariable></argument>
          <argument><name>CurrentMute</name><direction>out</direction><relatedStateVariable>Mute</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>SetMute</name><argumentList>
          <argument><name>InstanceID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_InstanceID</relatedStateVariable></argument>
          <argument><name>Channel</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_Channel</relatedStateVariable></argument>
          <argument><name>DesiredMute</name><direction>in</direction><relatedStateVariable>Mute</relatedStateVariable></argument>
        </argumentList></action>
      </actionList>
      <serviceStateTable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_InstanceID</name><dataType>ui4</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_Channel</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>Volume</name><dataType>ui2</dataType><allowedValueRange><minimum>0</minimum><maximum>100</maximum><step>1</step></allowedValueRange></stateVariable>
        <stateVariable sendEvents="no"><name>Mute</name><dataType>boolean</dataType></stateVariable>
      </serviceStateTable>
    </scpd>
    """

    private static let connectionManagerSCPD = """
    <?xml version="1.0"?>
    <scpd xmlns="urn:schemas-upnp-org:service-1-0">
      <specVersion><major>1</major><minor>0</minor></specVersion>
      <actionList>
        <action><name>GetProtocolInfo</name><argumentList>
          <argument><name>Source</name><direction>out</direction><relatedStateVariable>SourceProtocolInfo</relatedStateVariable></argument>
          <argument><name>Sink</name><direction>out</direction><relatedStateVariable>SinkProtocolInfo</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetCurrentConnectionIDs</name><argumentList>
          <argument><name>ConnectionIDs</name><direction>out</direction><relatedStateVariable>CurrentConnectionIDs</relatedStateVariable></argument>
        </argumentList></action>
        <action><name>GetCurrentConnectionInfo</name><argumentList>
          <argument><name>ConnectionID</name><direction>in</direction><relatedStateVariable>A_ARG_TYPE_ConnectionID</relatedStateVariable></argument>
          <argument><name>RcsID</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_RcsID</relatedStateVariable></argument>
          <argument><name>AVTransportID</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_AVTransportID</relatedStateVariable></argument>
          <argument><name>ProtocolInfo</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_ProtocolInfo</relatedStateVariable></argument>
          <argument><name>PeerConnectionManager</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_ConnectionManager</relatedStateVariable></argument>
          <argument><name>PeerConnectionID</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_ConnectionID</relatedStateVariable></argument>
          <argument><name>Direction</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_Direction</relatedStateVariable></argument>
          <argument><name>Status</name><direction>out</direction><relatedStateVariable>A_ARG_TYPE_ConnectionStatus</relatedStateVariable></argument>
        </argumentList></action>
      </actionList>
      <serviceStateTable>
        <stateVariable sendEvents="no"><name>SourceProtocolInfo</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>SinkProtocolInfo</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>CurrentConnectionIDs</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_ConnectionID</name><dataType>i4</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_RcsID</name><dataType>i4</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_AVTransportID</name><dataType>i4</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_ProtocolInfo</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_ConnectionManager</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_Direction</name><dataType>string</dataType></stateVariable>
        <stateVariable sendEvents="no"><name>A_ARG_TYPE_ConnectionStatus</name><dataType>string</dataType></stateVariable>
      </serviceStateTable>
    </scpd>
    """

    private static func soapResponse(_ action: String, service: String, args: [(String, String)] = []) -> String {
        let inner = args.map { "<\($0.0)>\(escape($0.1))</\($0.0)>" }.joined()
        return "<?xml version=\"1.0\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><u:\(action)Response xmlns:u=\"\(service)\">\(inner)</u:\(action)Response></s:Body></s:Envelope>"
    }

    private static func soapFault(_ code: Int, _ description: String) -> String {
        "<?xml version=\"1.0\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><s:Fault><faultcode>s:Client</faultcode><faultstring>UPnPError</faultstring><detail><UPnPError xmlns=\"urn:schemas-upnp-org:control-1-0\"><errorCode>\(code)</errorCode><errorDescription>\(escape(description))</errorDescription></UPnPError></detail></s:Fault></s:Body></s:Envelope>"
    }

    private func send(_ connection: NWConnection, status: Int, type: String, body: Data) {
        let codeText: String
        switch status {
        case 200: codeText = "OK"
        case 404: codeText = "Not Found"
        case 405: codeText = "Method Not Allowed"
        case 500: codeText = "Internal Server Error"
        case 413: codeText = "Payload Too Large"
        default: codeText = "Error"
        }
        let header = "HTTP/1.1 \(status) \(codeText)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var data = Data(header.utf8)
        data.append(body)
        connection.send(content: data, completion: .contentProcessed { _ in connection.cancel() })
    }

    // MARK: - Parsing helpers

    private static func tag(_ name: String, _ xml: String) -> String {
        let pattern = "<(?:[A-Za-z0-9]+:)?\(name)[^>]*>(.*?)</(?:[A-Za-z0-9]+:)?\(name)>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive]),
              let match = regex.firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml)),
              let range = Range(match.range(at: 1), in: xml) else { return "" }
        return String(xml[range])
    }

    private static func titleInDIDL(_ didl: String) -> String? {
        let t = unescape(tag("dc:title", didl)).trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private static func mimeInDIDL(_ didl: String) -> String? {
        let proto = unescape(tag("res:protocolInfo", didl))
        let parts = proto.components(separatedBy: ":")
        return parts.count >= 3 && !parts[2].isEmpty ? parts[2] : nil
    }

    private static func headerValue(_ name: String, in head: String) -> String? {
        for line in head.components(separatedBy: "\r\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            if key == name {
                return line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private static func parseClock(_ text: String) -> Double {
        let parts = text.split(separator: ":").compactMap { Double($0) }
        if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
        if parts.count == 2 { return parts[0] * 60 + parts[1] }
        return Double(text) ?? 0
    }

    private static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%02d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    // MARK: - Network helpers

    private static func remoteIP(_ endpoint: NWEndpoint) -> String {
        switch endpoint {
        case .hostPort(let host, _):
            let text = "\(host)"
            if let pct = text.firstIndex(of: "%") { return String(text[..<pct]) }
            return text
        default:
            return "unknown"
        }
    }

    private static func ipString(_ addr: in_addr) -> String {
        var a = addr
        var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &a, &buf, socklen_t(INET_ADDRSTRLEN))
        return String(cString: buf)
    }

    private static func localIPAddress() -> String {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return "127.0.0.1" }
        defer { freeifaddrs(ifaddr) }
        var fallback = "127.0.0.1"
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(ptr.pointee.ifa_flags)
            guard (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING),
                  (flags & IFF_LOOPBACK) == 0,
                  ptr.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_INET) else { continue }
            var addr = ptr.pointee.ifa_addr!.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            let ip = ipString(addr)
            if ip.hasPrefix("169.254.") { continue }
            if ip.hasPrefix("192.168.") || ip.hasPrefix("10.") || ip.hasPrefix("172.") { return ip }
            if fallback == "127.0.0.1" { fallback = ip }
            _ = addr
        }
        return fallback
    }

    private static func loadOrCreateUUID() -> String {
        let url = AppPaths.supportDirectory().appendingPathComponent("cast-receiver-uuid.txt")
        if let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        let made = UUID().uuidString
        try? made.write(to: url, atomically: true, encoding: .utf8)
        return made
    }
}

private enum HTTPDateFormatter {
    static func string(from date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return f.string(from: date)
    }
}


public extension Gear {
    /// 为 DLNA 投屏构造一个单清晰度 Gear，直接交给 AVPlayer 播放。
    static func cast(url: URL, mime: String? = nil) -> Gear {
        Gear(definition: "投屏", codec: mime, fps: nil, width: nil, height: nil, size: nil,
             mainUrl: url.absoluteString, backupUrl: nil, backupUrls: nil,
             expiresAtMillis: nil, encrypted: nil, spadeA: nil, kid: nil)
    }
}
