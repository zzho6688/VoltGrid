import Foundation

public enum CloudSyncMode: String, Codable, CaseIterable, Identifiable {
    case lanOnly
    case githubGist
    case customHTTP

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .lanOnly: return "仅局域网自动同步"
        case .githubGist: return "局域网 + GitHub 私密 Gist（推荐，免费免服务器）"
        case .customHTTP: return "局域网 + 自定义 HTTP / Cloudflare Worker"
        }
    }
}

public struct SyncConfig: Codable, Equatable {
    public var lanServerPort: UInt16
    public var lanAutoDiscovery: Bool
    /// Optional manually pinned LAN / Tailscale hub base URL, e.g. "http://192.168.1.10:18282"
    public var manualHubURL: String
    /// Shared secret header for LAN / Custom HTTP writes
    public var apiSecret: String

    public var cloudMode: CloudSyncMode
    public var githubToken: String
    public var githubGistID: String
    public var customSyncURL: String

    // Menu bar preferences (macOS)
    public var menuBarShowPercentage: Bool
    public var menuBarColorfulIcon: Bool
    public var menuBarPinnedDeviceID: String? // nil = local Mac

    public init(
        lanServerPort: UInt16 = 18282,
        lanAutoDiscovery: Bool = true,
        manualHubURL: String = "",
        apiSecret: String = "",
        cloudMode: CloudSyncMode = .lanOnly,
        githubToken: String = "",
        githubGistID: String = "",
        customSyncURL: String = "",
        menuBarShowPercentage: Bool = true,
        menuBarColorfulIcon: Bool = true,
        menuBarPinnedDeviceID: String? = nil
    ) {
        self.lanServerPort = lanServerPort
        self.lanAutoDiscovery = lanAutoDiscovery
        self.manualHubURL = manualHubURL
        self.apiSecret = apiSecret
        self.cloudMode = cloudMode
        self.githubToken = githubToken
        self.githubGistID = githubGistID
        self.customSyncURL = customSyncURL
        self.menuBarShowPercentage = menuBarShowPercentage
        self.menuBarColorfulIcon = menuBarColorfulIcon
        self.menuBarPinnedDeviceID = menuBarPinnedDeviceID
    }
}

public struct BatteryHistoryPoint: Codable, Identifiable, Equatable {
    public var id: Int64
    public var deviceID: String
    public var level: Int
    public var isCharging: Bool
    public var timestamp: Date

    public init(id: Int64 = 0, deviceID: String, level: Int, isCharging: Bool, timestamp: Date) {
        self.id = id
        self.deviceID = deviceID
        self.level = level
        self.isCharging = isCharging
        self.timestamp = timestamp
    }
}

public enum HistoryRange: String, CaseIterable, Identifiable {
    case today
    case days3
    case days7
    case days30

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .today: return "今天"
        case .days3: return "近 3 天"
        case .days7: return "近 7 天"
        case .days30: return "近 30 天"
        }
    }

    public var sinceDate: Date {
        let cal = Calendar.current
        switch self {
        case .today:
            return cal.startOfDay(for: Date())
        case .days3:
            return Date().addingTimeInterval(-3 * 86400)
        case .days7:
            return Date().addingTimeInterval(-7 * 86400)
        case .days30:
            return Date().addingTimeInterval(-30 * 86400)
        }
    }
}
