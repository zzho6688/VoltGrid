import Foundation
import Security

/// Free Personal Team compatible App <-> Widget shared storage.
/// Uses Data Protection Keychain access group ("<TEAM_ID>.com.voltgrid.shared")
/// which is granted automatically on Apple Free Personal Team profiles without requiring App Groups.
/// Falls back transparently to UserDefaults when running in Simulator, macOS, or unsigned environments.
public final class SharedKeychainStore {
    public static let shared = SharedKeychainStore()

    public static let accessGroup = "YOUR_TEAM_ID.com.voltgrid.shared"
    private static let service = "com.voltgrid.shared"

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

    // MARK: - Keys
    private enum Key {
        static let snapshot = "voltgrid_snapshot_v1"
        static let syncConfig = "voltgrid_sync_config_v1"
        static let notificationRules = "voltgrid_notification_rules_v1"
        static let localDeviceID = "voltgrid_local_device_id_v1"
        static let discoveredHubURL = "voltgrid_discovered_hub_url_v1"
        static let widgetPage = "voltgrid_widget_page_v1"
        static let sortMode = "voltgrid_sort_mode_v1"
    }

    // MARK: - Local Stable Device ID

    public var localDeviceID: String {
        if let existing = readString(forKey: Key.localDeviceID), !existing.isEmpty {
            return existing
        }
        let created: String
        #if os(macOS)
        created = "mac-" + (Self.macHardwareUUID() ?? UUID().uuidString)
        #else
        created = "ios-" + UUID().uuidString
        #endif
        writeString(created, forKey: Key.localDeviceID)
        return created
    }

    #if os(macOS)
    private static func macHardwareUUID() -> String? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        if let prop = IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String {
            return prop
        }
        return nil
    }
    #endif

    // MARK: - Typed Accessors

    public func saveSnapshot(_ snapshot: VoltGridSnapshot) {
        // Keep snapshot compact for Keychain (< 32 KB)
        if let data = try? encoder.encode(snapshot) {
            writeData(data, forKey: Key.snapshot)
        }
    }

    public func loadSnapshot() -> VoltGridSnapshot? {
        guard let data = readData(forKey: Key.snapshot) else { return nil }
        return try? decoder.decode(VoltGridSnapshot.self, from: data)
    }

    public func saveSyncConfig(_ config: SyncConfig) {
        if let data = try? encoder.encode(config) {
            writeData(data, forKey: Key.syncConfig)
        }
    }

    public func loadSyncConfig() -> SyncConfig {
        guard let data = readData(forKey: Key.syncConfig),
              let cfg = try? decoder.decode(SyncConfig.self, from: data) else {
            return SyncConfig()
        }
        return cfg
    }

    public func saveNotificationRules(_ rules: [NotificationRule]) {
        if let data = try? encoder.encode(rules) {
            writeData(data, forKey: Key.notificationRules)
        }
    }

    public func loadNotificationRules() -> [NotificationRule] {
        guard let data = readData(forKey: Key.notificationRules),
              let rules = try? decoder.decode([NotificationRule].self, from: data) else {
            return []
        }
        return rules
    }

    public func saveDiscoveredHubURL(_ url: String?) {
        if let url, !url.isEmpty {
            writeString(url, forKey: Key.discoveredHubURL)
        }
    }

    public func loadDiscoveredHubURL() -> String? {
        readString(forKey: Key.discoveredHubURL)
    }

    public func saveWidgetPage(_ page: Int) {
        writeString(String(max(0, page)), forKey: Key.widgetPage)
    }

    public func loadWidgetPage() -> Int {
        Int(readString(forKey: Key.widgetPage) ?? "0") ?? 0
    }

    public func saveSortMode(_ mode: DeviceSortMode) {
        writeString(mode.rawValue, forKey: Key.sortMode)
    }

    public func loadSortMode() -> DeviceSortMode {
        guard let raw = readString(forKey: Key.sortMode),
              let mode = DeviceSortMode(rawValue: raw) else {
            return .custom
        }
        return mode
    }

    // MARK: - Low-level Keychain + UserDefaults Fallback

    private func writeString(_ value: String, forKey key: String) {
        writeData(Data(value.utf8), forKey: key)
    }

    private func readString(forKey key: String) -> String? {
        guard let data = readData(forKey: key) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func writeData(_ data: Data, forKey key: String) {
        UserDefaults.standard.set(data, forKey: key)
        #if os(iOS)
        // Data Protection Shared Keychain shares data across App + Widget on iOS Free Personal Team without App Groups
        var baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: key,
            kSecAttrAccessGroup as String: Self.accessGroup,
            kSecUseDataProtectionKeychain as String: true
        ]
        SecItemDelete(baseQuery as CFDictionary)
        baseQuery[kSecValueData as String] = data
        baseQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(baseQuery as CFDictionary, nil)
        if status != errSecSuccess {
            var fallbackQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: Self.service,
                kSecAttrAccount as String: key
            ]
            SecItemDelete(fallbackQuery as CFDictionary)
            fallbackQuery[kSecValueData as String] = data
            _ = SecItemAdd(fallbackQuery as CFDictionary, nil)
        }
        #endif
    }

    private func readData(forKey key: String) -> Data? {
        #if os(iOS)
        // 1. On iOS, try shared Data Protection Keychain first (shared across App + Widget)
        let sharedQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: key,
            kSecAttrAccessGroup as String: Self.accessGroup,
            kSecUseDataProtectionKeychain as String: true,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        if SecItemCopyMatching(sharedQuery as CFDictionary, &result) == errSecSuccess,
           let data = result as? Data {
            return data
        }
        #endif

        // 2. Fast local UserDefaults (authoritative on macOS where Widget talks to App via 127.0.0.1 HTTP Hub)
        if let ud = UserDefaults.standard.data(forKey: key) {
            return ud
        }

        #if os(iOS)
        // 3. Fallback to non-grouped Keychain on iOS simulator
        let localQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var localResult: AnyObject?
        if SecItemCopyMatching(localQuery as CFDictionary, &localResult) == errSecSuccess,
           let data = localResult as? Data {
            return data
        }
        #endif
        return nil
    }
}
