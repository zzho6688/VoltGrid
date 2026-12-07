#if os(macOS)
import Foundation
import IOKit
import IOKit.ps

/// Collects local Mac battery percentage, charging state, and deep AppleSmartBattery health metrics.
public final class MacPowerCollector {
    public static let shared = MacPowerCollector()
    private var runLoopSource: CFRunLoopSource?
    private var onPowerChange: (() -> Void)?

    private init() {}

    /// Subscribes to macOS kernel IOPSNotificationCreateRunLoopSource for instant (<1s) battery & AC events.
    public func startObservingPowerChanges(_ handler: @escaping () -> Void) {
        self.onPowerChange = handler
        guard runLoopSource == nil else { return }
        let callback: IOPowerSourceCallbackType = { _ in
            DispatchQueue.main.async {
                MacPowerCollector.shared.onPowerChange?()
            }
        }
        if let unmanaged = IOPSNotificationCreateRunLoopSource(callback, nil) {
            let source = unmanaged.takeRetainedValue()
            self.runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
    }

    public func collectLocalMac(localID: String) -> BatteryDevice? {
        let hostName = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        let modelID = Self.sysctlString("hw.model") ?? "Mac"
        let symbol = Self.macSymbol(for: modelID)

        // 1. IOPowerSources for official percentage, charging, time remaining
        var percent: Int? = nil
        var isCharging = false
        var isPluggedIn = false
        var timeRemaining: Int? = nil
        var sourceDesc: String? = nil

        if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
            for ps in list {
                guard let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any] else { continue }
                let type = desc[kIOPSTypeKey as String] as? String
                if type == (kIOPSInternalBatteryType as String) {
                    if let cur = desc[kIOPSCurrentCapacityKey as String] as? Int,
                       let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int, maxCap > 0 {
                        percent = Int(round(Double(cur) * 100.0 / Double(maxCap)))
                    }
                    isCharging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
                    let powerState = desc[kIOPSPowerSourceStateKey as String] as? String
                    isPluggedIn = (powerState == (kIOPSACPowerValue as String))
                    sourceDesc = isPluggedIn ? "电源适配器" : "电池供电"
                    if isCharging, let ttc = desc[kIOPSTimeToFullChargeKey as String] as? Int, ttc > 0 {
                        timeRemaining = ttc
                    } else if !isPluggedIn, let tte = desc[kIOPSTimeToEmptyKey as String] as? Int, tte > 0 {
                        timeRemaining = tte
                    }
                }
            }
        }

        // 2. AppleSmartBattery IORegistry for deep health & wattage
        var health = BatteryHealthMetrics(timeRemainingMinutes: timeRemaining, powerSourceDescription: sourceDesc)
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if service != 0 {
            defer { IOObjectRelease(service) }
            var propsRef: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let props = propsRef?.takeRetainedValue() as? [String: Any] {

                if percent == nil, let cur = props["CurrentCapacity"] as? Int, let maxC = props["MaxCapacity"] as? Int, maxC > 0 {
                    percent = Int(round(Double(cur) * 100.0 / Double(maxC)))
                }
                if let charging = props["IsCharging"] as? Bool {
                    isCharging = charging
                }
                if let ext = props["ExternalConnected"] as? Bool {
                    isPluggedIn = ext
                }
                health.isFullyCharged = props["FullyCharged"] as? Bool
                health.cycleCount = props["CycleCount"] as? Int

                let batteryData = props["BatteryData"] as? [String: Any]
                let rawMax = (props["AppleRawMaxCapacity"] as? Int)
                    ?? (batteryData?["AppleRawMaxCapacity"] as? Int)
                    ?? (props["NominalChargeCapacity"] as? Int)
                    ?? (batteryData?["NominalChargeCapacity"] as? Int)
                let nominal = (props["NominalChargeCapacity"] as? Int)
                    ?? (batteryData?["NominalChargeCapacity"] as? Int)
                let design = (props["DesignCapacity"] as? Int)
                    ?? (batteryData?["DesignCapacity"] as? Int)
                let rawCur = (props["AppleRawCurrentCapacity"] as? Int)
                    ?? (batteryData?["AppleRawCurrentCapacity"] as? Int)
                health.maxCapacityMah = rawMax
                health.designCapacityMah = design
                health.currentCapacityMah = rawCur
                if let effectiveMax = nominal ?? rawMax, let design, design > 0 {
                    health.healthPercent = min(100.0, (Double(effectiveMax) / Double(design)) * 100.0)
                }

                // Temperature (0.01 Kelvin on Intel / older, or 0.01 °C on Apple Silicon)
                if let tempRaw = (props["Temperature"] as? Int) ?? (props["VirtualTemperature"] as? Int) ?? (batteryData?["Temperature"] as? Int), tempRaw > 0 {
                    let fromKelvin = (Double(tempRaw) / 100.0) - 273.15
                    let fromDeciC = Double(tempRaw) / 100.0
                    if fromKelvin > -10 && fromKelvin < 95 {
                        health.temperatureC = fromKelvin
                    } else if fromDeciC > 0 && fromDeciC < 95 {
                        health.temperatureC = fromDeciC
                    }
                }

                let voltageMV = (props["Voltage"] as? Int) ?? (batteryData?["Voltage"] as? Int)
                let rawAmp = (props["InstantAmperage"] as? Int) ?? (props["Amperage"] as? Int)
                health.voltageMV = voltageMV
                if let rawAmp {
                    // Handle signed 64-bit representation cleanly
                    let signedAmp = Int(Int64(bitPattern: UInt64(bitPattern: Int64(rawAmp))))
                    health.amperageMA = signedAmp
                    if let v = voltageMV {
                        health.powerWatts = (Double(v) * Double(signedAmp)) / 1_000_000.0
                    }
                } else if let battPowerMW = (batteryData?["BatteryPower"] as? Int) {
                    health.powerWatts = Double(battPowerMW) / 1000.0
                }

                if let adapter = props["AdapterDetails"] as? [String: Any],
                   let watts = adapter["Watts"] as? Int {
                    health.adapterWatts = watts
                }

                if health.timeRemainingMinutes == nil,
                   let tr = props["TimeRemaining"] as? Int, tr > 0, tr < 65535 {
                    health.timeRemainingMinutes = tr
                }
            }
        }

        // Desktop Macs without battery (e.g. Mac Studio / Mac mini)
        guard let finalPercent = percent else { return nil }

        return BatteryDevice(
            id: localID,
            name: hostName,
            category: .mac,
            batteryLevel: finalPercent,
            isCharging: isCharging,
            isPluggedIn: isPluggedIn,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            health: health,
            source: .localMac,
            managerDeviceID: localID,
            managerDeviceName: hostName,
            modelIdentifier: modelID,
            symbolName: symbol,
            lastUpdated: Date(),
            lastChargedDate: isCharging ? Date() : nil,
            isPinned: true,
            sortOrder: 0
        )
    }

    private static func sysctlString(_ name: String) -> String? {
        var size: size_t = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf)
    }

    private static func macSymbol(for model: String) -> String {
        let low = model.lowercased()
        if low.contains("macbook") { return "laptopcomputer" }
        if low.contains("imac") { return "desktopcomputer" }
        if low.contains("macmini") { return "macmini" }
        if low.contains("macstudio") { return "macstudio" }
        return "laptopcomputer"
    }
}
#endif
