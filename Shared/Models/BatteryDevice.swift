import Foundation

public enum DeviceCategory: String, Codable, CaseIterable, Identifiable, Hashable {
    case mac
    case iPhone
    case iPad
    case appleWatch
    case airPods
    case appleAccessory
    case bluetooth
    case network
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .mac: return "Mac"
        case .iPhone: return "iPhone"
        case .iPad: return "iPad"
        case .appleWatch: return "Apple Watch"
        case .airPods: return "AirPods / 耳机"
        case .appleAccessory: return "Apple 配件"
        case .bluetooth: return "蓝牙设备"
        case .network: return "局域网设备"
        case .custom: return "自定义设备"
        }
    }

    public var defaultSymbol: String {
        switch self {
        case .mac: return "laptopcomputer"
        case .iPhone: return "iphone"
        case .iPad: return "ipad"
        case .appleWatch: return "applewatch"
        case .airPods: return "airpodspro"
        case .appleAccessory: return "keyboard"
        case .bluetooth: return "headphones"
        case .network: return "network"
        case .custom: return "bolt.batteryblock"
        }
    }
}

public enum BatteryDataSource: String, Codable, Hashable {
    case localMac
    case localIOS
    case mobileDeviceUSB
    case mobileDeviceWiFi
    case ioKitHID
    case spBluetooth
    case coreBluetoothBLE
    case airPodsBLE
    case lanBonjour
    case cloudSync
    case manual

    public var label: String {
        switch self {
        case .localMac: return "本机 IOKit"
        case .localIOS: return "本机系统"
        case .mobileDeviceUSB: return "USB 直读"
        case .mobileDeviceWiFi: return "Wi-Fi 直读"
        case .ioKitHID: return "IOKit HID"
        case .spBluetooth: return "系统蓝牙"
        case .coreBluetoothBLE: return "BLE GATT"
        case .airPodsBLE: return "AirPods BLE"
        case .lanBonjour: return "局域网同步"
        case .cloudSync: return "云端同步"
        case .manual: return "手动/接口"
        }
    }
}

public struct AirPodsDetail: Codable, Equatable, Hashable {
    public var leftLevel: Int?
    public var rightLevel: Int?
    public var caseLevel: Int?
    public var leftCharging: Bool
    public var rightCharging: Bool
    public var caseCharging: Bool
    public var lidOpen: Bool
    public var caseLastUpdated: Date?

    public init(
        leftLevel: Int? = nil,
        rightLevel: Int? = nil,
        caseLevel: Int? = nil,
        leftCharging: Bool = false,
        rightCharging: Bool = false,
        caseCharging: Bool = false,
        lidOpen: Bool = false,
        caseLastUpdated: Date? = nil
    ) {
        self.leftLevel = leftLevel
        self.rightLevel = rightLevel
        self.caseLevel = caseLevel
        self.leftCharging = leftCharging
        self.rightCharging = rightCharging
        self.caseCharging = caseCharging
        self.lidOpen = lidOpen
        self.caseLastUpdated = caseLastUpdated ?? (caseLevel != nil ? Date() : nil)
    }

    /// Representative battery percentage (minimum of active buds, else case)
    public var primaryLevel: Int {
        let buds = [leftLevel, rightLevel].compactMap { $0 }.filter { $0 >= 0 }
        if let minBud = buds.min() {
            return minBud
        }
        if let c = caseLevel, c >= 0 {
            return c
        }
        return -1
    }

    public var anyCharging: Bool {
        (leftLevel != nil && leftCharging) ||
        (rightLevel != nil && rightCharging) ||
        (caseLevel != nil && caseCharging)
    }
}

public struct BatteryHealthMetrics: Codable, Equatable, Hashable {
    public var cycleCount: Int?
    public var healthPercent: Double?        // MaxCapacity / DesignCapacity * 100
    public var maxCapacityMah: Int?
    public var designCapacityMah: Int?
    public var currentCapacityMah: Int?
    public var temperatureC: Double?
    public var voltageMV: Int?
    public var amperageMA: Int?
    public var powerWatts: Double?           // Instantaneous power (+ charging, - discharging)
    public var adapterWatts: Int?
    public var timeRemainingMinutes: Int?
    public var isFullyCharged: Bool?
    public var powerSourceDescription: String?

    public init(
        cycleCount: Int? = nil,
        healthPercent: Double? = nil,
        maxCapacityMah: Int? = nil,
        designCapacityMah: Int? = nil,
        currentCapacityMah: Int? = nil,
        temperatureC: Double? = nil,
        voltageMV: Int? = nil,
        amperageMA: Int? = nil,
        powerWatts: Double? = nil,
        adapterWatts: Int? = nil,
        timeRemainingMinutes: Int? = nil,
        isFullyCharged: Bool? = nil,
        powerSourceDescription: String? = nil
    ) {
        self.cycleCount = cycleCount
        self.healthPercent = healthPercent
        self.maxCapacityMah = maxCapacityMah
        self.designCapacityMah = designCapacityMah
        self.currentCapacityMah = currentCapacityMah
        self.temperatureC = temperatureC
        self.voltageMV = voltageMV
        self.amperageMA = amperageMA
        self.powerWatts = powerWatts
        self.adapterWatts = adapterWatts
        self.timeRemainingMinutes = timeRemainingMinutes
        self.isFullyCharged = isFullyCharged
        self.powerSourceDescription = powerSourceDescription
    }
}

public struct BatteryDevice: Codable, Identifiable, Equatable, Hashable {
    public var id: String
    public var name: String
    public var customName: String?
    public var category: DeviceCategory
    public var batteryLevel: Int             // 0...100, -1 means unknown
    public var isCharging: Bool
    public var isPluggedIn: Bool
    public var isLowPowerMode: Bool
    public var airPods: AirPodsDetail?
    public var health: BatteryHealthMetrics?
    public var source: BatteryDataSource
    public var managerDeviceID: String?
    public var managerDeviceName: String?
    public var modelIdentifier: String?
    public var symbolName: String
    public var lastUpdated: Date
    public var lastChargedDate: Date?
    public var isHidden: Bool
    public var isPinned: Bool
    public var sortOrder: Int
    public var historyEnabled: Bool
    public var parentDeviceID: String?       // For split AirPods earphones/case entries

    public init(
        id: String,
        name: String,
        customName: String? = nil,
        category: DeviceCategory,
        batteryLevel: Int,
        isCharging: Bool = false,
        isPluggedIn: Bool = false,
        isLowPowerMode: Bool = false,
        airPods: AirPodsDetail? = nil,
        health: BatteryHealthMetrics? = nil,
        source: BatteryDataSource,
        managerDeviceID: String? = nil,
        managerDeviceName: String? = nil,
        modelIdentifier: String? = nil,
        symbolName: String? = nil,
        lastUpdated: Date = Date(),
        lastChargedDate: Date? = nil,
        isHidden: Bool = false,
        isPinned: Bool = false,
        sortOrder: Int = 1000,
        historyEnabled: Bool = true,
        parentDeviceID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.customName = customName
        self.category = category
        self.batteryLevel = batteryLevel
        self.isCharging = isCharging
        self.isPluggedIn = isPluggedIn
        self.isLowPowerMode = isLowPowerMode
        self.airPods = airPods
        self.health = health
        self.source = source
        self.managerDeviceID = managerDeviceID
        self.managerDeviceName = managerDeviceName
        self.modelIdentifier = modelIdentifier
        self.symbolName = symbolName ?? category.defaultSymbol
        self.lastUpdated = lastUpdated
        self.lastChargedDate = lastChargedDate
        self.isHidden = isHidden
        self.isPinned = isPinned
        self.sortOrder = sortOrder
        self.historyEnabled = historyEnabled
        self.parentDeviceID = parentDeviceID
    }

    public var displayName: String {
        if let customName, !customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return customName
        }
        return name
    }

    public var clampedLevel: Int {
        min(max(batteryLevel, 0), 100)
    }

    public var levelFraction: Double {
        guard batteryLevel >= 0 else { return 0 }
        return Double(clampedLevel) / 100.0
    }

    public var isStale: Bool {
        guard source != .manual else { return false }
        return Date().timeIntervalSince(lastUpdated) > 15 * 60
    }

    public var relativeUpdateText: String {
        let delta = Date().timeIntervalSince(lastUpdated)
        if delta < 60 { return "刚刚" }
        if delta < 3600 { return "\(Int(delta / 60)) 分钟前" }
        if delta < 86400 { return "\(Int(delta / 3600)) 小时前" }
        return "\(Int(delta / 86400)) 天前"
    }
}

public enum DeviceSortMode: String, Codable, CaseIterable, Identifiable {
    case custom
    case batteryAsc
    case batteryDesc
    case recentlyUpdated
    case leastRecentlyUpdated
    case recentlyCharged

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .custom: return "自定义 / 置顶优先"
        case .batteryAsc: return "电量由低到高"
        case .batteryDesc: return "电量由高到低"
        case .recentlyUpdated: return "最近更新"
        case .leastRecentlyUpdated: return "最久未更新"
        case .recentlyCharged: return "最近充电"
        }
    }
}

/// Compact snapshot serialized to Shared Keychain and Sync endpoints
public struct VoltGridSnapshot: Codable, Equatable {
    public var version: Int
    public var updatedAt: Date
    public var devices: [BatteryDevice]
    public var sortMode: DeviceSortMode?

    public init(
        version: Int = 1,
        updatedAt: Date = Date(),
        devices: [BatteryDevice] = [],
        sortMode: DeviceSortMode? = nil
    ) {
        self.version = version
        self.updatedAt = updatedAt
        self.devices = devices
        self.sortMode = sortMode
    }
}
