#if os(iOS)
import Foundation
import UIKit

/// Collects local iPhone / iPad battery state and listens for real-time system battery changes.
@MainActor
public final class IOSBatteryCollector {
    public static let shared = IOSBatteryCollector()

    public var onUpdate: ((BatteryDevice) -> Void)?
    private var isObserving = false

    private init() {}

    public func startObserving() {
        guard !isObserving else { return }
        isObserving = true
        UIDevice.current.isBatteryMonitoringEnabled = true

        NotificationCenter.default.addObserver(
            forName: UIDevice.batteryLevelDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                if let dev = self?.collectCurrentDevice() {
                    self?.onUpdate?(dev)
                }
            }
        }

        NotificationCenter.default.addObserver(
            forName: UIDevice.batteryStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                if let dev = self?.collectCurrentDevice() {
                    self?.onUpdate?(dev)
                }
            }
        }

        NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                if let dev = self?.collectCurrentDevice() {
                    self?.onUpdate?(dev)
                }
            }
        }
    }

    public func collectCurrentDevice() -> BatteryDevice {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let rawLevel = UIDevice.current.batteryLevel
        let percent = rawLevel >= 0 ? Int(round(rawLevel * 100.0)) : -1
        let state = UIDevice.current.batteryState
        let isCharging = (state == .charging)
        let isPlugged = (state == .charging || state == .full)
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let localID = SharedKeychainStore.shared.localDeviceID
        let name = UIDevice.current.name
        let modelID = Self.hardwareIdentifier()

        return BatteryDevice(
            id: localID,
            name: name,
            category: isPad ? .iPad : .iPhone,
            batteryLevel: percent,
            isCharging: isCharging,
            isPluggedIn: isPlugged,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            health: BatteryHealthMetrics(
                isFullyCharged: state == .full,
                powerSourceDescription: isPlugged ? (state == .full ? "已充满" : "正在充电") : "电池供电"
            ),
            source: .localIOS,
            managerDeviceID: localID,
            managerDeviceName: name,
            modelIdentifier: modelID,
            symbolName: isPad ? "ipad" : "iphone",
            lastUpdated: Date(),
            lastChargedDate: isCharging ? Date() : nil,
            isPinned: true,
            sortOrder: 0
        )
    }

    private static func hardwareIdentifier() -> String {
        var sysinfo = utsname()
        uname(&sysinfo)
        let mirror = Mirror(reflecting: sysinfo.machine)
        return mirror.children.reduce("") { acc, elem in
            guard let val = elem.value as? Int8, val != 0 else { return acc }
            return acc + String(UnicodeScalar(UInt8(val)))
        }
    }
}
#endif
