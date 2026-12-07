import Foundation
import AppIntents
import WidgetKit
#if os(iOS)
import UIKit
#endif

public struct WidgetDeviceEntity: AppEntity, Hashable {
    public static var typeDisplayRepresentation: TypeDisplayRepresentation = "电池设备"
    public static var defaultQuery = WidgetDeviceEntityQuery()

    public var id: String
    public var name: String

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct WidgetDeviceEntityQuery: EntityQuery {
    public init() {}

    public func entities(for identifiers: [String]) async throws -> [WidgetDeviceEntity] {
        let all = await loadAllEntities()
        let map = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        return identifiers.compactMap { map[$0] }
    }

    public func suggestedEntities() async throws -> [WidgetDeviceEntity] {
        await loadAllEntities()
    }

    public func defaultResult() async -> WidgetDeviceEntity? {
        await loadAllEntities().first
    }

    private func loadAllEntities() async -> [WidgetDeviceEntity] {
        let cfg = SharedKeychainStore.shared.loadSyncConfig()
        let live = await SyncEngine.shared.fetchLatestForWidget(config: cfg)
        let raw = (live?.isEmpty == false ? live! : (SharedKeychainStore.shared.loadSnapshot()?.devices ?? []))
        return raw.filter { !$0.isHidden }
            .sorted { a, b in
                if a.isPinned != b.isPinned { return a.isPinned && !b.isPinned }
                if a.sortOrder != b.sortOrder { return a.sortOrder < b.sortOrder }
                return a.displayName.localizedCompare(b.displayName) == .orderedAscending
            }
            .map { WidgetDeviceEntity(id: $0.id, name: $0.displayName) }
    }
}

public struct SelectDevicesWidgetIntent: WidgetConfigurationIntent {
    public static var title: LocalizedStringResource = "选择显示设备"
    public static var description = IntentDescription("自定义此小组件要显示的设备；留空则自动显示全部设备。")

    @Parameter(title: "指定显示设备（留空显示全部）")
    public var selectedDevices: [WidgetDeviceEntity]?

    @Parameter(title: "隐藏离线蓝牙配件", default: true)
    public var hideOfflineAccessories: Bool

    public init() {}
}

public struct SelectFocusDeviceIntent: WidgetConfigurationIntent {
    public static var title: LocalizedStringResource = "选择聚焦设备"
    public static var description = IntentDescription("选择单设备聚焦卡片要盯防的设备；留空则自动显示排在首位的设备。")

    @Parameter(title: "聚焦设备（留空自动）")
    public var targetDevice: WidgetDeviceEntity?

    public init() {}
}

// MARK: - Interactive Widget Intents

public struct RefreshVoltGridWidgetIntent: AppIntent {
    public static var title: LocalizedStringResource = "刷新 VoltGrid 电量"
    public static var description = IntentDescription("立即从局域网 Hub 或云端同步最新设备电量并刷新小组件。")

    public init() {}

    public func perform() async throws -> some IntentResult {
        let cfg = SharedKeychainStore.shared.loadSyncConfig()
        #if os(macOS)
        // Ping local Mac Hub to re-poll sensors
        if let url = URL(string: "http://127.0.0.1:\(cfg.lanServerPort)/api/v1/refresh") {
            var req = URLRequest(url: url, timeoutInterval: 3)
            req.httpMethod = "POST"
            _ = try? await URLSession.shared.data(for: req)
        }
        #endif
        if let latest = await SyncEngine.shared.fetchLatestForWidget(config: cfg), !latest.isEmpty {
            let local = SharedKeychainStore.shared.loadSnapshot()?.devices ?? []
            let merged = SyncEngine.mergeDevices(local: local, remote: latest)
            SharedKeychainStore.shared.saveSnapshot(VoltGridSnapshot(updatedAt: Date(), devices: merged))
        }
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

public struct WidgetNextPageIntent: AppIntent {
    public static var title: LocalizedStringResource = "小组件下一页"
    public static var description = IntentDescription("切换到下一页设备电量。")

    public init() {}

    public func perform() async throws -> some IntentResult {
        let cur = SharedKeychainStore.shared.loadWidgetPage()
        SharedKeychainStore.shared.saveWidgetPage(cur + 1)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

public struct WidgetPreviousPageIntent: AppIntent {
    public static var title: LocalizedStringResource = "小组件上一页"
    public static var description = IntentDescription("切换到上一页设备电量。")

    public init() {}

    public func perform() async throws -> some IntentResult {
        let cur = SharedKeychainStore.shared.loadWidgetPage()
        SharedKeychainStore.shared.saveWidgetPage(max(0, cur - 1))
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

// MARK: - Siri & Shortcuts AppIntents

public struct BatteryReportIntent: AppIntent {
    public static var title: LocalizedStringResource = "汇报全部设备电量"
    public static var description = IntentDescription("汇总播报所有已追踪设备的电量、充电状态和低电量预警。")
    public static var openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let cfg = SharedKeychainStore.shared.loadSyncConfig()
        var devices = SharedKeychainStore.shared.loadSnapshot()?.devices ?? []
        if let latest = await SyncEngine.shared.fetchLatestForWidget(config: cfg), !latest.isEmpty {
            devices = SyncEngine.mergeDevices(local: devices, remote: latest)
            SharedKeychainStore.shared.saveSnapshot(VoltGridSnapshot(updatedAt: Date(), devices: devices))
        }
        let visible = devices.filter { !$0.isHidden && $0.batteryLevel >= 0 }
        guard !visible.isEmpty else {
            let msg = "目前还没有已同步的设备电量记录。"
            return .result(value: msg, dialog: IntentDialog(stringLiteral: msg))
        }
        let low = visible.filter { $0.batteryLevel <= 20 && !$0.isCharging }
        let summaryParts = visible.prefix(6).map { "\($0.displayName) \($0.clampedLevel)%\($0.isCharging ? "（充电中）" : "")" }
        var text = "共追踪 \(visible.count) 台设备：" + summaryParts.joined(separator: "，") + "。"
        if !low.isEmpty {
            text += " 注意：\(low.map(\.displayName).joined(separator: "、")) 处于低电量状态。"
        }
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

public struct GetDeviceBatteryIntent: AppIntent {
    public static var title: LocalizedStringResource = "查询单个设备电量"
    public static var description = IntentDescription("按名称查询指定设备的剩余电量与更新时间。")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "设备名称")
    public var deviceName: String

    public init() {}

    public func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let devices = SharedKeychainStore.shared.loadSnapshot()?.devices ?? []
        let query = deviceName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let found = devices.first(where: { $0.displayName.lowercased().contains(query) || $0.name.lowercased().contains(query) }) {
            let msg = "\(found.displayName) 当前电量 \(found.clampedLevel)%\(found.isCharging ? "（充电中）" : "")，更新于 \(found.relativeUpdateText)。"
            return .result(value: found.clampedLevel, dialog: IntentDialog(stringLiteral: msg))
        }
        let msg = "未找到名称包含「\(deviceName)」的设备。"
        return .result(value: -1, dialog: IntentDialog(stringLiteral: msg))
    }
}

public struct UpdateCustomBatteryIntent: AppIntent {
    public static var title: LocalizedStringResource = "更新设备电量"
    public static var description = IntentDescription("通过快捷指令自动化更新自定义设备或本机电量，并同步到所有设备与小组件。")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "设备名称")
    public var deviceName: String

    @Parameter(title: "电量百分比 (0-100)")
    public var batteryLevel: Int

    @Parameter(title: "是否正在充电", default: false)
    public var isCharging: Bool

    public init() {}

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let level = min(max(batteryLevel, 0), 100)
        let cfg = SharedKeychainStore.shared.loadSyncConfig()
        var devices = SharedKeychainStore.shared.loadSnapshot()?.devices ?? []

        let query = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let idx = devices.firstIndex(where: { $0.displayName.caseInsensitiveCompare(query) == .orderedSame || $0.name.caseInsensitiveCompare(query) == .orderedSame }) {
            devices[idx].batteryLevel = level
            devices[idx].isCharging = isCharging
            devices[idx].isPluggedIn = isCharging
            devices[idx].lastUpdated = Date()
            if isCharging { devices[idx].lastChargedDate = Date() }
        } else {
            let newDev = BatteryDevice(
                id: "shortcut-\(query.lowercased().replacingOccurrences(of: " ", with: "-"))",
                name: query,
                category: .custom,
                batteryLevel: level,
                isCharging: isCharging,
                isPluggedIn: isCharging,
                source: .manual,
                lastUpdated: Date(),
                lastChargedDate: isCharging ? Date() : nil
            )
            devices.append(newDev)
        }

        let res = await SyncEngine.shared.sync(localDevices: devices, config: cfg)
        SharedKeychainStore.shared.saveSnapshot(VoltGridSnapshot(updatedAt: Date(), devices: res.devices))
        WidgetCenter.shared.reloadAllTimelines()

        return .result(dialog: IntentDialog(stringLiteral: "已将 \(query) 电量更新为 \(level)%。"))
    }
}

public struct SyncCurrentDeviceBatteryIntent: AppIntent {
    public static var title: LocalizedStringResource = "实时同步本机电量"
    public static var description = IntentDescription("立即读取本机最新电量与充电状态并推送到 Mac Hub / 云端与小组件，适合搭配快捷指令自动化（插拔充电器/电量变化）实现秒级同步。")
    public static var openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let cfg = SharedKeychainStore.shared.loadSyncConfig()
        var devices = SharedKeychainStore.shared.loadSnapshot()?.devices ?? []

        #if os(iOS)
        let localDev = await MainActor.run { () -> BatteryDevice in
            UIDevice.current.isBatteryMonitoringEnabled = true
            let raw = UIDevice.current.batteryLevel
            let lvl = raw >= 0 ? Int(round(raw * 100)) : -1
            let state = UIDevice.current.batteryState
            let isPad = UIDevice.current.userInterfaceIdiom == .pad
            var sysinfo = utsname()
            uname(&sysinfo)
            let modelID = Mirror(reflecting: sysinfo.machine).children.reduce("") { acc, elem in
                guard let v = elem.value as? Int8, v != 0 else { return acc }
                return acc + String(UnicodeScalar(UInt8(v)))
            }
            return BatteryDevice(
                id: SharedKeychainStore.shared.localDeviceID,
                name: UIDevice.current.name,
                category: isPad ? .iPad : .iPhone,
                batteryLevel: lvl,
                isCharging: state == .charging,
                isPluggedIn: state == .charging || state == .full,
                isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                source: .localIOS,
                modelIdentifier: modelID,
                symbolName: isPad ? "ipad" : "iphone",
                lastUpdated: Date(),
                lastChargedDate: state == .charging ? Date() : nil,
                isPinned: true,
                sortOrder: 0
            )
        }
        if localDev.batteryLevel >= 0 {
            devices = SyncEngine.mergeDevices(local: devices, remote: [localDev])
        }
        #endif

        let res = await SyncEngine.shared.sync(localDevices: devices, config: cfg)
        SharedKeychainStore.shared.saveSnapshot(VoltGridSnapshot(updatedAt: Date(), devices: res.devices))
        WidgetCenter.shared.reloadAllTimelines()

        let text = "已同步最新电量（\(res.devices.count) 台设备）。"
        return .result(dialog: IntentDialog(stringLiteral: text))
    }
}

public struct VoltGridShortcuts: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SyncCurrentDeviceBatteryIntent(),
            phrases: [
                "用 \(.applicationName) 同步本机电量",
                "同步 \(.applicationName)"
            ],
            shortTitle: "实时同步本机电量",
            systemImageName: "bolt.horizontal.circle.fill"
        )
        AppShortcut(
            intent: BatteryReportIntent(),
            phrases: [
                "用 \(.applicationName) 汇报设备电量",
                "检查 \(.applicationName) 电量"
            ],
            shortTitle: "汇报设备电量",
            systemImageName: "battery.100percent"
        )
        AppShortcut(
            intent: RefreshVoltGridWidgetIntent(),
            phrases: [
                "刷新 \(.applicationName) 电量"
            ],
            shortTitle: "刷新电量",
            systemImageName: "arrow.clockwise"
        )
    }
}
