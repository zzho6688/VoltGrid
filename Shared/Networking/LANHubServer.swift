#if os(macOS)
import Foundation
import Network
import Darwin

/// Embedded zero-dependency HTTP/1.1 + Bonjour server running inside the macOS app.
/// Serves:
/// - `GET  /api/v1/health`
/// - `GET  /api/v1/devices`   (consumed by macOS Widgets on 127.0.0.1 and iOS/iPadOS on LAN)
/// - `POST /api/v1/report`    (accepts BatteryDevice, [BatteryDevice], VoltGridSnapshot, or simple JSON)
/// - `POST /api/v1/refresh`   (triggers immediate sensor refresh)
public final class LANHubServer {
    public static let shared = LANHubServer()

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.voltgrid.lanhub", qos: .userInitiated)
    public private(set) var activePort: UInt16 = 18282
    public private(set) var isRunning = false

    public var snapshotProvider: (() -> VoltGridSnapshot)?
    public var onRemoteDevicesReceived: (([BatteryDevice]) -> VoltGridSnapshot)?
    public var onRefreshRequested: (() -> Void)?
    public var secretProvider: (() -> String)?
    public var widgetReloadLogProvider: (() -> [String])?
    private var recentFetchLog: [String] = []

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private init() {}

    public func start(port: UInt16 = 18282) {
        stop()
        activePort = port
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return }

        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let listener = try NWListener(using: params, on: nwPort)
            let hostName = Host.current().localizedName ?? "VoltGrid-Mac"
            listener.service = NWListener.Service(name: hostName, type: "_voltgrid._tcp")

            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.isRunning = true
                case .failed, .cancelled:
                    self?.isRunning = false
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn)
            }

            listener.start(queue: queue)
            self.listener = listener
        } catch {
            self.isRunning = false
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    private func handleConnection(_ conn: NWConnection) {
        conn.start(queue: queue)
        receiveHTTP(on: conn, accumulated: Data())
    }

    private func receiveHTTP(on conn: NWConnection, accumulated: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, isComplete, error in
            guard let self else { conn.cancel(); return }
            var buffer = accumulated
            if let data { buffer.append(data) }

            if let separatorRange = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = buffer.subdata(in: 0..<separatorRange.lowerBound)
                let bodyStart = separatorRange.upperBound
                let headerText = String(data: headerData, encoding: .utf8) ?? ""
                let contentLength = Self.parseContentLength(from: headerText)
                let bodyLength = buffer.count - bodyStart

                if bodyLength >= contentLength || isComplete {
                    let targetEnd = contentLength > 0 ? min(buffer.count, bodyStart + contentLength) : buffer.count
                    let bodyData = targetEnd > bodyStart
                        ? buffer.subdata(in: bodyStart..<targetEnd)
                        : Data()
                    self.processRequest(headerText: headerText, body: bodyData, connection: conn)
                    return
                }
            }

            if isComplete || error != nil || buffer.count > 2_000_000 {
                conn.cancel()
                return
            }
            self.receiveHTTP(on: conn, accumulated: buffer)
        }
    }

    private func processRequest(headerText: String, body: Data, connection: NWConnection) {
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendResponse(status: "400 Bad Request", body: Data("{\"error\":\"bad_request\"}".utf8), on: connection)
            return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendResponse(status: "400 Bad Request", body: Data("{\"error\":\"bad_request\"}".utf8), on: connection)
            return
        }
        let method = String(parts[0]).uppercased()
        let rawPath = String(parts[1])
        let path = rawPath.split(separator: "?").first.map(String.init) ?? rawPath

        // Parse headers (case-insensitive)
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let idx = line.firstIndex(of: ":") {
                let k = line[..<idx].trimmingCharacters(in: .whitespaces).lowercased()
                let v = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
                headers[k] = v
            }
        }

        // Optional secret check for mutating remote calls (always allow loopback)
        let configuredSecret = (secretProvider?() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let isLoopback = isLoopbackConnection(connection)
        if !configuredSecret.isEmpty && !isLoopback && method == "POST" {
            let provided = headers["x-voltgrid-secret"] ?? headers["authorization"]?.replacingOccurrences(of: "Bearer ", with: "")
            if provided != configuredSecret {
                sendResponse(status: "401 Unauthorized", body: Data("{\"error\":\"unauthorized\"}".utf8), on: connection)
                return
            }
        }

        switch (method, path) {
        case ("GET", "/api/v1/health"), ("GET", "/hello"):
            let info: [String: Any] = [
                "ok": true,
                "app": "VoltGrid",
                "host": Host.current().localizedName ?? "Mac",
                "port": Int(activePort)
            ]
            let data = (try? JSONSerialization.data(withJSONObject: info)) ?? Data("{\"ok\":true}".utf8)
            sendResponse(status: "200 OK", body: data, on: connection)

        case ("GET", "/api/v1/devices"), ("GET", "/battery"):
            let ua = headers["user-agent"] ?? "?"
            let client = ua.split(separator: " ").first.map(String.init) ?? ua
            recentFetchLog.append("[\(ISO8601DateFormatter().string(from: Date()))] \(client)")
            if recentFetchLog.count > 40 { recentFetchLog.removeFirst(recentFetchLog.count - 40) }
            let snap = snapshotProvider?() ?? VoltGridSnapshot()
            let data = (try? encoder.encode(snap)) ?? Data("{\"devices\":[]}".utf8)
            sendResponse(status: "200 OK", body: data, on: connection)

        case ("POST", "/api/v1/report"):
            let incoming = parseIncomingDevices(body)
            guard !incoming.isEmpty else {
                sendResponse(status: "400 Bad Request", body: Data("{\"error\":\"invalid_payload\"}".utf8), on: connection)
                return
            }
            let merged = onRemoteDevicesReceived?(incoming) ?? VoltGridSnapshot()
            let data = (try? encoder.encode(merged)) ?? Data("{\"ok\":true}".utf8)
            sendResponse(status: "200 OK", body: data, on: connection)

        case ("POST", "/api/v1/refresh"):
            onRefreshRequested?()
            sendResponse(status: "200 OK", body: Data("{\"ok\":true}".utf8), on: connection)

        case ("GET", "/api/v1/debug"):
            let info: [String: Any] = [
                "mobileDeviceLogs": MacMobileDeviceCollector.shared.debugLogs,
                "deviceFetches": recentFetchLog,
                "widgetReloads": widgetReloadLogProvider?() ?? [],
                "localIPs": Self.localIPAddresses()
            ]
            let data = (try? JSONSerialization.data(withJSONObject: info)) ?? Data("{}".utf8)
            sendResponse(status: "200 OK", body: data, on: connection)

        case ("OPTIONS", _):
            sendResponse(status: "204 No Content", body: Data(), on: connection)

        default:
            sendResponse(status: "404 Not Found", body: Data("{\"error\":\"not_found\"}".utf8), on: connection)
        }
    }

    private func parseIncomingDevices(_ data: Data) -> [BatteryDevice] {
        if let snap = try? decoder.decode(VoltGridSnapshot.self, from: data) {
            return snap.devices
        }
        if let list = try? decoder.decode([BatteryDevice].self, from: data) {
            return list
        }
        if let single = try? decoder.decode(BatteryDevice.self, from: data) {
            return [single]
        }
        // Lightweight friendly JSON for iOS Shortcuts / Android / Windows / EV:
        // Accepts strict Int/Bool OR Shortcuts text values like "85", "85%", "true", "是", "1".
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let level = Self.parseIntField(obj["batteryLevel"])
                ?? Self.parseIntField(obj["battery_level"])
                ?? Self.parseIntField(obj["level"])
                ?? Self.parseIntField(obj["battery"])
            guard let level else { return [] }

            let name = (obj["name"] as? String)
                ?? (obj["deviceName"] as? String)
                ?? (obj["device_name"] as? String)
                ?? "网络设备"
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalName = trimmedName.isEmpty ? "网络设备" : trimmedName
            let rawID = (obj["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalID = (rawID?.isEmpty == false)
                ? rawID!
                : "lan-\(finalName.lowercased().replacingOccurrences(of: " ", with: "-"))"

            let charging = Self.parseBoolField(obj["isCharging"])
                ?? Self.parseBoolField(obj["is_charging"])
                ?? Self.parseBoolField(obj["charging"])
                ?? false
            let plugged = Self.parseBoolField(obj["isPluggedIn"])
                ?? Self.parseBoolField(obj["is_plugged_in"])
                ?? Self.parseBoolField(obj["pluggedIn"])
                ?? charging
            let lowPower = Self.parseBoolField(obj["isLowPowerMode"])
                ?? Self.parseBoolField(obj["is_low_power_mode"])
                ?? Self.parseBoolField(obj["lowPowerMode"])
                ?? false

            let catStr = (obj["category"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let cat = Self.parseCategory(catStr, name: finalName)
            let symbol = (obj["symbolName"] as? String)
                ?? (obj["symbol"] as? String)
                ?? cat.defaultSymbol

            let powerDesc: String
            if charging {
                powerDesc = "快捷指令 · 充电中"
            } else if plugged {
                powerDesc = "快捷指令 · 外接电源"
            } else {
                powerDesc = "快捷指令同步"
            }

            return [BatteryDevice(
                id: finalID,
                name: finalName,
                category: cat,
                batteryLevel: min(max(level, 0), 100),
                isCharging: charging,
                isPluggedIn: plugged,
                isLowPowerMode: lowPower,
                health: BatteryHealthMetrics(
                    isFullyCharged: plugged && !charging && level >= 99,
                    powerSourceDescription: powerDesc
                ),
                source: .lanBonjour,
                symbolName: symbol,
                lastUpdated: Date(),
                lastChargedDate: (charging || plugged) ? Date() : nil
            )]
        }
        return []
    }

    private static func parseIntField(_ raw: Any?) -> Int? {
        if let n = raw as? Int { return n }
        if let d = raw as? Double { return Int(round(d)) }
        if let num = raw as? NSNumber { return num.intValue }
        if let s = raw as? String {
            let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "%", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let i = Int(cleaned) { return i }
            if let d = Double(cleaned) { return Int(round(d)) }
        }
        return nil
    }

    private static func parseBoolField(_ raw: Any?) -> Bool? {
        if let b = raw as? Bool { return b }
        if let n = raw as? NSNumber { return n.intValue != 0 }
        if let s = raw as? String {
            let low = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if ["true", "yes", "1", "on", "是", "正在充电", "充电中", "已连接"].contains(low) {
                return true
            }
            if ["false", "no", "0", "off", "否", "未充电", "未连接", ""].contains(low) {
                return false
            }
        }
        return nil
    }

    private static func parseCategory(_ raw: String?, name: String) -> DeviceCategory {
        if let raw, !raw.isEmpty {
            if let exact = DeviceCategory(rawValue: raw) { return exact }
            let low = raw.lowercased()
            if low == "iphone" { return .iPhone }
            if low == "ipad" { return .iPad }
            if low == "mac" || low == "macbook" { return .mac }
            if low == "watch" || low == "applewatch" { return .appleWatch }
            if low == "airpods" { return .airPods }
            if low == "custom" { return .custom }
        }
        let lowName = name.lowercased()
        if lowName.contains("iphone") { return .iPhone }
        if lowName.contains("ipad") || lowName.contains("mini") { return .iPad }
        if lowName.contains("watch") { return .appleWatch }
        if lowName.contains("airpods") { return .airPods }
        return .network
    }

    private func sendResponse(status: String, body: Data, on conn: NWConnection) {
        let header = """
        HTTP/1.1 \(status)\r
        Content-Type: application/json; charset=utf-8\r
        Content-Length: \(body.count)\r
        Access-Control-Allow-Origin: *\r
        Access-Control-Allow-Headers: Content-Type, X-VoltGrid-Secret, Authorization\r
        Connection: close\r
        \r

        """
        var packet = Data(header.utf8)
        packet.append(body)
        conn.send(content: packet, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    private func isLoopbackConnection(_ conn: NWConnection) -> Bool {
        if case .hostPort(let host, _) = conn.endpoint {
            let desc = "\(host)"
            return desc.contains("127.0.0.1") || desc.contains("::1") || desc.contains("localhost")
        }
        return false
    }

    private static func parseContentLength(from headers: String) -> Int {
        for line in headers.components(separatedBy: "\r\n") {
            if line.lowercased().hasPrefix("content-length:") {
                let val = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                return Int(val) ?? 0
            }
        }
        return 0
    }

    /// Returns non-loopback IPv4 LAN addresses for easy copy in Settings UI.
    public static func localIPAddresses() -> [String] {
        var results: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING)
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && !isLoopback, let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: hostname)
                    if !ip.hasPrefix("169.254.") {
                        results.append(ip)
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return results
    }
}
#endif
