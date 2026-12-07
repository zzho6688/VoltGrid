import Foundation

public enum NotificationRuleType: String, Codable, CaseIterable, Identifiable {
    case lowBattery
    case highBattery
    case notChargedLong
    case notUpdatedLong
    case scheduledDaily

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .lowBattery: return "低电量提醒"
        case .highBattery: return "充满/高电量提醒"
        case .notChargedLong: return "长时间未充电"
        case .notUpdatedLong: return "长时间未更新"
        case .scheduledDaily: return "定时播报提醒"
        }
    }

    public var systemImage: String {
        switch self {
        case .lowBattery: return "battery.25percent"
        case .highBattery: return "battery.100percent.bolt"
        case .notChargedLong: return "clock.badge.exclamationmark"
        case .notUpdatedLong: return "wifi.exclamationmark"
        case .scheduledDaily: return "bell.badge"
        }
    }
}

public struct NotificationRule: Codable, Identifiable, Equatable, Hashable {
    public var id: String
    public var deviceID: String
    public var type: NotificationRuleType
    public var isEnabled: Bool
    /// Battery threshold (1...100) for lowBattery / highBattery
    public var thresholdPercent: Int
    /// Hours threshold for notChargedLong / notUpdatedLong
    public var thresholdHours: Int
    /// Scheduled hour (0...23) & minute (0...59) for scheduledDaily
    public var scheduleHour: Int
    public var scheduleMinute: Int
    /// Skip notification on the device itself
    public var skipOnTargetDevice: Bool
    public var lastTriggeredDate: Date?

    public init(
        id: String = UUID().uuidString,
        deviceID: String,
        type: NotificationRuleType,
        isEnabled: Bool = true,
        thresholdPercent: Int = 20,
        thresholdHours: Int = 24,
        scheduleHour: Int = 21,
        scheduleMinute: Int = 0,
        skipOnTargetDevice: Bool = false,
        lastTriggeredDate: Date? = nil
    ) {
        self.id = id
        self.deviceID = deviceID
        self.type = type
        self.isEnabled = isEnabled
        self.thresholdPercent = thresholdPercent
        self.thresholdHours = thresholdHours
        self.scheduleHour = scheduleHour
        self.scheduleMinute = scheduleMinute
        self.skipOnTargetDevice = skipOnTargetDevice
        self.lastTriggeredDate = lastTriggeredDate
    }

    public var humanSummary: String {
        switch type {
        case .lowBattery:
            return "电量低于 \(thresholdPercent)% 时提醒"
        case .highBattery:
            return "充电达到 \(thresholdPercent)% 时提醒"
        case .notChargedLong:
            return "超过 \(thresholdHours) 小时未充电时提醒"
        case .notUpdatedLong:
            return "超过 \(thresholdHours) 小时未更新时提醒"
        case .scheduledDaily:
            return String(format: "每天 %02d:%02d 定时提醒", scheduleHour, scheduleMinute)
        }
    }
}
