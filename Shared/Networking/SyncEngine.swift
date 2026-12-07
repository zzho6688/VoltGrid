import Foundation

public enum SyncStatus: Equatable {
    case idle
    case syncing
    case success(Date, String)
    case failed(String)

    public var label: String {
        switch self {
        case .idle: return "就绪"
        case .syncing: return "正在同步…"
        case .success(let date, let channel):
            let fmt = DateFormatter()
            fmt.dateFormat = "HH:mm:ss"
            return "已通过 \(channel) 同步 (\(fmt.string(from: date)))"
        case .failed(let msg): return "同步异常：\(msg)"
        }
    }
}

/// Hybrid Multi-Device Sync Engine (Zero Paid Apple Developer Account Required):
/// - CRDT per-device Last-Write-Wins merge preserving user customizations
/// - Transport 1: Local LAN Hub (Bonjour auto-discovered or manual IP/Tailscale)
/// - Transport 2: GitHub Private Gist (100% free, zero server to host)
/// - Transport 3: Custom HTTP / Cloudflare Worker JSON sync
public final class SyncEngine {
    public static let shared = SyncEngine()

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 12
        return URLSession(configuration: cfg)
    }()

    private init() {}

    // MARK: - CRDT Merge Logic

    /// Merges two device lists per device ID using `lastUpdated`, while preserving user metadata
    /// (customName, isPinned, isHidden, sortOrder, historyEnabled) and deduplicating USB/Wi-Fi vs iOS App entries.
    public static func mergeDevices(local: [BatteryDevice], remote: [BatteryDevice]) -> [BatteryDevice] {
        var map: [String: BatteryDevice] = [:]
        for d in local {
            map[d.id] = sanitizeStaleFields(d)
        }

        for rawIncoming in remote {
            let incoming = sanitizeStaleFields(rawIncoming)
            let matchedKey = findDuplicateKey(for: incoming, in: map) ?? (map[incoming.id] != nil ? incoming.id : nil)

            if let existingKey = matchedKey, let existing = map[existingKey] {
                let merged = mergePair(existing: existing, incoming: incoming)
                map.removeValue(forKey: existingKey)
                map.removeValue(forKey: incoming.id)
                map[merged.id] = merged
            } else {
                map[incoming.id] = incoming
            }
        }
        return Array(map.values)
    }

    private static func isAuthoritativeIOSSource(_ source: BatteryDataSource) -> Bool {
        source == .localIOS ||
        source == .mobileDeviceUSB ||
        source == .mobileDeviceWiFi ||
        source == .lanBonjour ||
        source == .cloudSync
    }

    private static func sanitizeStaleFields(_ dev: BatteryDevice) -> BatteryDevice {
        var copy = dev
        // Clear leftover USB/Wi-Fi charging health text if current source is BLE GATT (which cannot detect charging)
        if copy.source == .coreBluetoothBLE {
            copy.health = nil
        }
        // Expire closed AirPods charging case level after 60s without case broadcast
        if var ap = copy.airPods, ap.caseLevel != nil {
            if let ts = ap.caseLastUpdated {
                if Date().timeIntervalSince(ts) > 60 {
                    ap.caseLevel = nil
                    ap.caseCharging = false
                    ap.lidOpen = false
                    ap.caseLastUpdated = nil
                    copy.airPods = ap
                }
            } else if Date().timeIntervalSince(copy.lastUpdated) > 60 {
                ap.caseLevel = nil
                ap.caseCharging = false
                ap.lidOpen = false
                copy.airPods = ap
            }
        }
        return copy
    }

    private static func mergePair(existing: BatteryDevice, incoming: BatteryDevice) -> BatteryDevice {
        // Protect authoritative iOS readings (Shortcuts / Wi-Fi / USB / localIOS / Cloud) from coarse BLE GATT overwrites.
        let authSide: BatteryDevice? = isAuthoritativeIOSSource(existing.source) ? existing : (isAuthoritativeIOSSource(incoming.source) ? incoming : nil)
        let bleSide: BatteryDevice? = (incoming.source == .coreBluetoothBLE) ? incoming : ((existing.source == .coreBluetoothBLE) ? existing : nil)
        if let auth = authSide, let ble = bleSide {
            let gap = ble.lastUpdated.timeIntervalSince(auth.lastUpdated)
            if abs(gap) < 60 {
                return auth
            }
            // When Shortcuts (.lanBonjour) reported charging/plugged-in, let newer BLE GATT update batteryLevel
            // while preserving charging state unless the battery clearly dropped (>= 4%) while unplugged away from Wi-Fi.
            if auth.source == .lanBonjour && (auth.isCharging || auth.isPluggedIn) &&
               gap >= 0 && ble.batteryLevel >= auth.batteryLevel - 3 {
                var updated = auth
                updated.batteryLevel = ble.batteryLevel
                updated.lastUpdated = ble.lastUpdated
                if ble.batteryLevel > auth.batteryLevel {
                    updated.lastChargedDate = ble.lastUpdated
                }
                updated.customName = existing.customName ?? incoming.customName
                updated.isPinned = existing.isPinned || incoming.isPinned
                updated.isHidden = existing.isHidden
                updated.sortOrder = min(existing.sortOrder, incoming.sortOrder)
                updated.historyEnabled = existing.historyEnabled
                updated.id = canonicalDeviceID(existing.id, incoming.id)
                return updated
            }
        }

        let incomingIsNewer = incoming.lastUpdated >= existing.lastUpdated
        let winnerBase = incomingIsNewer ? incoming : existing
        let other = incomingIsNewer ? existing : incoming
        var winner = winnerBase

        // Prefer real user device name (e.g. "My iPhone" / "My AirPods") over generic model labels
        let genericNames: Set<String> = [
            "iphone", "ipad", "airpods", "airpods (第 2 代)", "airpods (第 3 代)",
            "airpods 4", "airpods pro", "airpods pro 2", "airpods max", "蓝牙设备", "ios 设备"
        ]
        if genericNames.contains(winner.name.lowercased()) && !genericNames.contains(other.name.lowercased()) {
            winner.name = other.name
        }

        // Unified AirPods merge (prevents 15s charging ping-pong & expires closed case cleanly)
        if winner.airPods != nil || other.airPods != nil {
            let spSide: BatteryDevice? = (winner.source == .spBluetooth) ? winner : ((other.source == .spBluetooth) ? other : nil)
            let bleSide: BatteryDevice? = (winner.source == .airPodsBLE) ? winner : ((other.source == .airPodsBLE) ? other : nil)
            var mergedAP = winner.airPods ?? other.airPods ?? AirPodsDetail()

            // 1. IOBluetoothDevice (.spBluetooth) is 1%-exact and active-only (nil = bud inside closed case)
            if let sp = spSide, let spAP = sp.airPods, abs(winner.lastUpdated.timeIntervalSince(sp.lastUpdated)) < 45 {
                if spAP.leftLevel != nil || spAP.rightLevel != nil {
                    mergedAP.leftLevel = spAP.leftLevel
                    mergedAP.rightLevel = spAP.rightLevel
                }
                if let spCase = spAP.caseLevel {
                    mergedAP.caseLevel = spCase
                    mergedAP.caseLastUpdated = spAP.caseLastUpdated ?? sp.lastUpdated
                    mergedAP.lidOpen = true
                }
                winner.source = .spBluetooth
            }

            // 2. Supplement charging flags & open-case level from recent AirPods BLE 0x07 broadcast (< 45s)
            if let ble = bleSide, let bleAP = ble.airPods, abs(winner.lastUpdated.timeIntervalSince(ble.lastUpdated)) < 45 {
                mergedAP.leftCharging = (mergedAP.leftLevel != nil) && bleAP.leftCharging
                mergedAP.rightCharging = (mergedAP.rightLevel != nil) && bleAP.rightCharging
                if mergedAP.caseLevel == nil, let bleCase = bleAP.caseLevel,
                   let caseTS = bleAP.caseLastUpdated, Date().timeIntervalSince(caseTS) <= 60 {
                    mergedAP.caseLevel = bleCase
                    mergedAP.caseLastUpdated = caseTS
                    mergedAP.lidOpen = true
                }
                mergedAP.caseCharging = (mergedAP.caseLevel != nil) && bleAP.caseCharging
            } else {
                if mergedAP.leftLevel == nil { mergedAP.leftCharging = false }
                if mergedAP.rightLevel == nil { mergedAP.rightCharging = false }
            }

            // 3. Brief 60-second grace window for caseLevel against packet jitter; expire once lid is closed > 60s
            if mergedAP.caseLevel == nil, let oldAP = other.airPods, let oldCase = oldAP.caseLevel,
               let oldTS = oldAP.caseLastUpdated, Date().timeIntervalSince(oldTS) <= 60 {
                mergedAP.caseLevel = oldCase
                mergedAP.caseLastUpdated = oldTS
                mergedAP.caseCharging = oldAP.caseCharging
                mergedAP.lidOpen = true
            } else if let ts = mergedAP.caseLastUpdated, Date().timeIntervalSince(ts) > 60 {
                mergedAP.caseLevel = nil
                mergedAP.caseCharging = false
                mergedAP.caseLastUpdated = nil
                mergedAP.lidOpen = false
            }

            winner.airPods = mergedAP
            if mergedAP.primaryLevel >= 0 {
                winner.batteryLevel = mergedAP.primaryLevel
            }
            winner.isCharging = mergedAP.anyCharging
        }

        // Prefer richer Apple device category/icon over generic .bluetooth (e.g. BLE X-Track reading of an iPhone)
        if winner.category == .bluetooth && (other.category == .iPhone || other.category == .iPad || other.category == .appleWatch || other.category == .mac) {
            winner.category = other.category
            winner.symbolName = other.symbolName
        }

        if winner.modelIdentifier == nil { winner.modelIdentifier = other.modelIdentifier }
        winner.customName = existing.customName ?? incoming.customName
        winner.isPinned = existing.isPinned || incoming.isPinned
        winner.isHidden = existing.isHidden
        winner.sortOrder = min(existing.sortOrder, incoming.sortOrder)
        winner.historyEnabled = existing.historyEnabled

        // Only carry health forward if winner isn't a plain BLE GATT fallback (prevents stale "USB 充电中")
        if winner.source == .coreBluetoothBLE {
            winner.health = nil
            winner.isCharging = false
            winner.isPluggedIn = false
        } else if winner.health == nil {
            winner.health = other.health
        }
        if winner.lastChargedDate == nil { winner.lastChargedDate = other.lastChargedDate }

        let preferredID = canonicalDeviceID(existing.id, incoming.id)
        winner.id = preferredID
        return winner
    }

    /// Collapses any pre-existing duplicate records (e.g. generic "iPhone" + USB "My iPhone").
    public static func deduplicate(_ devices: [BatteryDevice]) -> [BatteryDevice] {
        mergeDevices(local: [], remote: devices)
    }

    private static func canonicalDeviceID(_ a: String, _ b: String) -> String {
        func rank(_ id: String) -> Int {
            if id.hasPrefix("ios-udid-") { return 3 }
            if id.hasPrefix("ios-") || id.hasPrefix("mac-") { return 2 }
            if id.hasPrefix("bt-") { return 2 }
            return 1
        }
        return rank(a) >= rank(b) ? a : b
    }

    private static func findDuplicateKey(for device: BatteryDevice, in map: [String: BatteryDevice]) -> String? {
        let targetName = device.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let targetModel = device.modelIdentifier?.lowercased()
        let genericNames: Set<String> = ["iphone", "ipad", "mac", "蓝牙设备", "ios 设备"]

        for (k, existing) in map {
            if k == device.id { return k }
            let existingName = existing.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

            // 1. Exact non-generic device name match (e.g. "My iPhone" via USB + localIOS + BLE X-Track)
            if !targetName.isEmpty && !genericNames.contains(targetName) && existingName == targetName {
                // Don't merge AirPods split children with their parent
                if device.parentDeviceID == nil && existing.parentDeviceID == nil {
                    return k
                }
            }

            // 2. Hardware modelIdentifier match when one side has generic iOS 16+ "iPhone"/"iPad" name
            if (device.category == .iPhone || device.category == .iPad) && existing.category == device.category {
                if let tm = targetModel, let em = existing.modelIdentifier?.lowercased(), tm == em,
                   (genericNames.contains(targetName) || genericNames.contains(existingName) || existingName == targetName) {
                    return k
                }
            }

            // 3. AirPods BLE (0x004C, e.g. 0x1320) <-> SPBluetooth (e.g. 0x2013) cross-source merge ONLY when model matches
            if device.category == .airPods && existing.category == .airPods &&
               device.parentDeviceID == nil && existing.parentDeviceID == nil &&
               ((device.source == .airPodsBLE && existing.source == .spBluetooth) ||
                (device.source == .spBluetooth && existing.source == .airPodsBLE)) {
                if let a = device.modelIdentifier?.lowercased().replacingOccurrences(of: "0x", with: ""),
                   let b = existing.modelIdentifier?.lowercased().replacingOccurrences(of: "0x", with: "") {
                    let swappedA = a.count == 4 ? (String(a.suffix(2)) + String(a.prefix(2))) : a
                    if a == b || swappedA == b {
                        return k
                    }
                }
            }
        }
        return nil
    }

    // MARK: - Full Bidirectional Sync

    public func sync(localDevices: [BatteryDevice], config: SyncConfig) async -> (devices: [BatteryDevice], status: SyncStatus) {
        var current = localDevices
        var lastChannel: String? = nil
        var errors: [String] = []

        // 1. Try LAN Hub sync (for iOS/other Macs talking to primary Mac Hub)
        #if !os(macOS)
        let hubURL = resolvedLANHubURL(config: config)
        if let hubURL {
            do {
                let remote = try await syncWithLANHub(baseURL: hubURL, devices: current, secret: config.apiSecret)
                current = Self.mergeDevices(local: current, remote: remote)
                lastChannel = "局域网 Hub"
            } catch {
                errors.append("LAN: \(error.localizedDescription)")
            }
        }
        #else
        // On macOS, if user explicitly configured another manual hub (e.g. second Mac), sync with it too
        let manual = config.manualHubURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manual.isEmpty {
            do {
                let remote = try await syncWithLANHub(baseURL: manual, devices: current, secret: config.apiSecret)
                current = Self.mergeDevices(local: current, remote: remote)
                lastChannel = "局域网 Hub"
            } catch {
                errors.append("LAN: \(error.localizedDescription)")
            }
        }
        #endif

        // 2. Cloud Sync (GitHub Gist or Custom HTTP / Cloudflare Worker)
        switch config.cloudMode {
        case .lanOnly:
            if lastChannel == nil {
                #if os(macOS)
                lastChannel = "本机 Hub 服务"
                #endif
            }
        case .githubGist:
            let token = config.githubToken.trimmingCharacters(in: .whitespacesAndNewlines)
            let gistID = config.githubGistID.trimmingCharacters(in: .whitespacesAndNewlines)
            if !token.isEmpty && !gistID.isEmpty {
                do {
                    let merged = try await syncWithGitHubGist(token: token, gistID: gistID, localDevices: current)
                    current = merged
                    lastChannel = lastChannel == nil ? "GitHub Gist" : "\(lastChannel!) + Gist"
                } catch {
                    errors.append("Gist: \(error.localizedDescription)")
                }
            }
        case .customHTTP:
            let urlStr = config.customSyncURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if !urlStr.isEmpty {
                do {
                    let merged = try await syncWithCustomHTTP(urlString: urlStr, secret: config.apiSecret, localDevices: current)
                    current = merged
                    lastChannel = lastChannel == nil ? "云端 API" : "\(lastChannel!) + 云端"
                } catch {
                    errors.append("HTTP: \(error.localizedDescription)")
                }
            }
        }

        if let ch = lastChannel {
            return (current, .success(Date(), ch))
        } else if !errors.isEmpty {
            return (current, .failed(errors.joined(separator: "; ")))
        } else {
            return (current, .idle)
        }
    }

    // MARK: - Read-only Fetch for Widgets

    public func fetchLatestSnapshotForWidget(config: SyncConfig) async -> VoltGridSnapshot? {
        #if os(macOS)
        if let local = try? await fetchSnapshotFromURL("http://127.0.0.1:\(config.lanServerPort)/api/v1/devices", secret: config.apiSecret) {
            return local
        }
        #endif

        if let hubURL = resolvedLANHubURL(config: config),
           let lan = try? await fetchSnapshotFromURL("\(hubURL)/api/v1/devices", secret: config.apiSecret) {
            return lan
        }

        switch config.cloudMode {
        case .lanOnly:
            return nil
        case .githubGist:
            let token = config.githubToken.trimmingCharacters(in: .whitespacesAndNewlines)
            let gistID = config.githubGistID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty, !gistID.isEmpty else { return nil }
            if let devs = try? await fetchFromGitHubGist(token: token, gistID: gistID) {
                return VoltGridSnapshot(devices: devs)
            }
            return nil
        case .customHTTP:
            let urlStr = config.customSyncURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !urlStr.isEmpty else { return nil }
            return try? await fetchSnapshotFromURL(urlStr, secret: config.apiSecret)
        }
    }

    public func fetchLatestForWidget(config: SyncConfig) async -> [BatteryDevice]? {
        await fetchLatestSnapshotForWidget(config: config)?.devices
    }

    private func resolvedLANHubURL(config: SyncConfig) -> String? {
        let manual = config.manualHubURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manual.isEmpty {
            return manual.hasSuffix("/") ? String(manual.dropLast()) : manual
        }
        if config.lanAutoDiscovery {
            if let live = LANDiscoveryClient.shared.primaryVoltGridHubURL {
                return live
            }
            if let cached = SharedKeychainStore.shared.loadDiscoveredHubURL() {
                return cached
            }
        }
        return nil
    }

    // MARK: - LAN HTTP Transport

    private func syncWithLANHub(baseURL: String, devices: [BatteryDevice], secret: String) async throws -> [BatteryDevice] {
        let clean = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        guard let url = URL(string: "\(clean)/api/v1/report") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !secret.isEmpty {
            req.setValue(secret, forHTTPHeaderField: "X-VoltGrid-Secret")
        }
        req.httpBody = try encoder.encode(VoltGridSnapshot(devices: devices))
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let snap = try decoder.decode(VoltGridSnapshot.self, from: data)
        return snap.devices
    }

    private func fetchSnapshotFromURL(_ urlString: String, secret: String) async throws -> VoltGridSnapshot {
        guard let url = URL(string: urlString) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        if !secret.isEmpty {
            req.setValue(secret, forHTTPHeaderField: "X-VoltGrid-Secret")
        }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try decoder.decode(VoltGridSnapshot.self, from: data)
    }

    private func fetchDevicesFromURL(_ urlString: String, secret: String) async throws -> [BatteryDevice] {
        try await fetchSnapshotFromURL(urlString, secret: secret).devices
    }

    // MARK: - GitHub Private Gist Transport

    public func createPrivateGist(token: String, initialDevices: [BatteryDevice]) async throws -> String {
        guard let url = URL(string: "https://api.github.com/gists") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let contentData = try encoder.encode(VoltGridSnapshot(devices: initialDevices))
        let contentStr = String(data: contentData, encoding: .utf8) ?? "{}"
        let body: [String: Any] = [
            "description": "VoltGrid Battery Sync State (Private)",
            "public": false,
            "files": [
                "voltgrid-state.json": ["content": contentStr]
            ]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let gistID = json["id"] as? String else {
            throw URLError(.badServerResponse)
        }
        return gistID
    }

    private func fetchFromGitHubGist(token: String, gistID: String) async throws -> [BatteryDevice] {
        guard let url = URL(string: "https://api.github.com/gists/\(gistID)") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = json["files"] as? [String: Any],
              let file = files["voltgrid-state.json"] as? [String: Any],
              let content = file["content"] as? String,
              let contentData = content.data(using: .utf8) else {
            return []
        }
        let snap = try decoder.decode(VoltGridSnapshot.self, from: contentData)
        return snap.devices
    }

    private func syncWithGitHubGist(token: String, gistID: String, localDevices: [BatteryDevice]) async throws -> [BatteryDevice] {
        let remote = (try? await fetchFromGitHubGist(token: token, gistID: gistID)) ?? []
        let merged = Self.mergeDevices(local: localDevices, remote: remote)

        guard let url = URL(string: "https://api.github.com/gists/\(gistID)") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "PATCH"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let contentData = try encoder.encode(VoltGridSnapshot(devices: merged))
        let contentStr = String(data: contentData, encoding: .utf8) ?? "{}"
        let body: [String: Any] = [
            "files": [
                "voltgrid-state.json": ["content": contentStr]
            ]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (_, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return merged
    }

    // MARK: - Custom HTTP / Cloudflare Worker Transport

    private func syncWithCustomHTTP(urlString: String, secret: String, localDevices: [BatteryDevice]) async throws -> [BatteryDevice] {
        let remote = (try? await fetchDevicesFromURL(urlString, secret: secret)) ?? []
        let merged = Self.mergeDevices(local: localDevices, remote: remote)

        guard let url = URL(string: urlString) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !secret.isEmpty {
            req.setValue(secret, forHTTPHeaderField: "X-VoltGrid-Secret")
        }
        req.httpBody = try encoder.encode(VoltGridSnapshot(devices: merged))
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        if let serverSnap = try? decoder.decode(VoltGridSnapshot.self, from: data), !serverSnap.devices.isEmpty {
            return Self.mergeDevices(local: merged, remote: serverSnap.devices)
        }
        return merged
    }
}
