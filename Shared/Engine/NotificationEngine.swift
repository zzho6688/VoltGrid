import Foundation
import UserNotifications

/// Evaluates and delivers all 5 smart notification rule types with cooldown and 30-min snooze support.
public final class NotificationEngine: NSObject, UNUserNotificationCenterDelegate {
    public static let shared = NotificationEngine()

    private static let categoryID = "VOLTGRID_BATTERY_ALERT"
    private static let snoozeActionID = "SNOOZE_30M"

    private override init() {
        super.init()
    }

    public func configure() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let snooze = UNNotificationAction(
            identifier: Self.snoozeActionID,
            title: "30 分钟后提醒我",
            options: []
        )
        let category = UNNotificationCategory(
            identifier: Self.categoryID,
            actions: [snooze],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
    }

    public func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        do {
            return try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            return false
        }
    }

    public func evaluate(
        devices: [BatteryDevice],
        rules: inout [NotificationRule],
        localDeviceID: String
    ) -> Bool {
        let now = Date()
        var mutated = false
        let deviceMap = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, $0) })

        for idx in rules.indices {
            guard rules[idx].isEnabled else { continue }
            guard let dev = deviceMap[rules[idx].deviceID] else { continue }
            if rules[idx].skipOnTargetDevice && dev.id == localDeviceID { continue }
            guard dev.batteryLevel >= 0 else { continue }

            let rule = rules[idx]
            let cooldown: TimeInterval = 3600 * 2 // 2-hour anti-spam cooldown

            switch rule.type {
            case .lowBattery:
                if !dev.isCharging && dev.clampedLevel <= rule.thresholdPercent {
                    if rule.lastTriggeredDate == nil || now.timeIntervalSince(rule.lastTriggeredDate!) >= cooldown {
                        postLocalNotification(
                            id: "rule-\(rule.id)-\(Int(now.timeIntervalSince1970))",
                            title: "低电量提醒",
                            body: "\(dev.displayName) 当前电量 \(dev.clampedLevel)%，已低于 \(rule.thresholdPercent)%。"
                        )
                        rules[idx].lastTriggeredDate = now
                        mutated = true
                    }
                } else if dev.clampedLevel > rule.thresholdPercent + 5 && rule.lastTriggeredDate != nil {
                    // Reset once recovered
                    rules[idx].lastTriggeredDate = nil
                    mutated = true
                }

            case .highBattery:
                if (dev.isCharging || dev.isPluggedIn) && dev.clampedLevel >= rule.thresholdPercent {
                    if rule.lastTriggeredDate == nil || now.timeIntervalSince(rule.lastTriggeredDate!) >= cooldown {
                        postLocalNotification(
                            id: "rule-\(rule.id)-\(Int(now.timeIntervalSince1970))",
                            title: "充电提醒",
                            body: "\(dev.displayName) 电量已充至 \(dev.clampedLevel)%（目标 \(rule.thresholdPercent)%）。"
                        )
                        rules[idx].lastTriggeredDate = now
                        mutated = true
                    }
                } else if dev.clampedLevel < rule.thresholdPercent - 5 && rule.lastTriggeredDate != nil {
                    rules[idx].lastTriggeredDate = nil
                    mutated = true
                }

            case .notChargedLong:
                let referenceDate = dev.lastChargedDate ?? dev.lastUpdated
                let hours = now.timeIntervalSince(referenceDate) / 3600.0
                if !dev.isCharging && hours >= Double(rule.thresholdHours) {
                    if rule.lastTriggeredDate == nil || now.timeIntervalSince(rule.lastTriggeredDate!) >= 3600 * 12 {
                        postLocalNotification(
                            id: "rule-\(rule.id)-\(Int(now.timeIntervalSince1970))",
                            title: "长时间未充电",
                            body: "\(dev.displayName) 已超过 \(Int(hours)) 小时未充电，当前电量 \(dev.clampedLevel)%。"
                        )
                        rules[idx].lastTriggeredDate = now
                        mutated = true
                    }
                }

            case .notUpdatedLong:
                let hours = now.timeIntervalSince(dev.lastUpdated) / 3600.0
                if hours >= Double(rule.thresholdHours) {
                    if rule.lastTriggeredDate == nil || now.timeIntervalSince(rule.lastTriggeredDate!) >= 3600 * 12 {
                        postLocalNotification(
                            id: "rule-\(rule.id)-\(Int(now.timeIntervalSince1970))",
                            title: "设备长时间未更新",
                            body: "\(dev.displayName) 已超过 \(Int(hours)) 小时未同步，上次电量 \(dev.clampedLevel)%。"
                        )
                        rules[idx].lastTriggeredDate = now
                        mutated = true
                    }
                }

            case .scheduledDaily:
                scheduleDailyReminder(rule: rule, device: dev)
            }
        }
        return mutated
    }

    public func scheduleDailyReminder(rule: NotificationRule, device: BatteryDevice) {
        let center = UNUserNotificationCenter.current()
        let reqID = "daily-\(rule.id)"
        center.removePendingNotificationRequests(withIdentifiers: [reqID])
        guard rule.isEnabled else { return }

        let content = UNMutableNotificationContent()
        content.title = "定时电量提醒"
        content.body = "记得检查 \(device.displayName) 的电量（上次记录：\(device.clampedLevel)%）。"
        content.sound = .default
        content.categoryIdentifier = Self.categoryID

        var comps = DateComponents()
        comps.hour = rule.scheduleHour
        comps.minute = rule.scheduleMinute
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
        let request = UNNotificationRequest(identifier: reqID, content: content, trigger: trigger)
        center.add(request)
    }

    public func removeScheduledReminder(ruleID: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["daily-\(ruleID)"])
    }

    private func postLocalNotification(id: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = Self.categoryID

        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: - UNUserNotificationCenterDelegate

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.actionIdentifier == Self.snoozeActionID {
            let orig = response.notification.request.content
            let content = UNMutableNotificationContent()
            content.title = orig.title
            content.body = orig.body
            content.sound = .default
            content.categoryIdentifier = Self.categoryID
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1800, repeats: false)
            let req = UNNotificationRequest(identifier: "snooze-\(UUID().uuidString)", content: content, trigger: trigger)
            center.add(req)
        }
        completionHandler()
    }
}
