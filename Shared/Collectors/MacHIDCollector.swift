#if os(macOS)
import Foundation
import IOKit

/// Directly reads IORegistry entries exposing `BatteryPercent` (Magic Keyboard/Mouse/Trackpad,
/// Apple Bluetooth HID, Sony/Xbox gamepads, Logitech HID mice/keyboards, etc.) without spawning shells.
public final class MacHIDCollector {
    public static let shared = MacHIDCollector()
    private init() {}

    public func collectAccessories(managerID: String, managerName: String) -> [BatteryDevice] {
        var results: [String: BatteryDevice] = [:]

        // Scan IOService tree for any entry that has a BatteryPercent property
        var iterator: io_iterator_t = 0
        let matching = IOServiceMatching("IOService")
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            defer { IOObjectRelease(service) }

            guard let percentObj = IORegistryEntryCreateCFProperty(service, "BatteryPercent" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else {
                continue
            }
            guard let level = (percentObj as? NSNumber)?.intValue, level >= 0 && level <= 100 else {
                continue
            }

            let product = (IORegistryEntryCreateCFProperty(service, "Product" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let addr = (IORegistryEntryCreateCFProperty(service, "DeviceAddress" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let serial = (IORegistryEntryCreateCFProperty(service, "SerialNumber" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let statusFlags = (IORegistryEntryCreateCFProperty(service, "BatteryStatusFlags" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue ?? 0

            guard let name = product, !name.isEmpty else { continue }
            let stableKey = (addr?.isEmpty == false ? addr! : (serial?.isEmpty == false ? serial! : name))
                .lowercased()
                .replacingOccurrences(of: ":", with: "-")
            let id = "hid-\(stableKey)"

            // Bit 0 or 1 in BatteryStatusFlags typically indicates charging on Apple HID
            let isCharging = (statusFlags & 0x03) != 0
            let (category, symbol) = Self.classifyAccessory(name: name)

            let dev = BatteryDevice(
                id: id,
                name: name,
                category: category,
                batteryLevel: level,
                isCharging: isCharging,
                isPluggedIn: isCharging,
                source: .ioKitHID,
                managerDeviceID: managerID,
                managerDeviceName: managerName,
                symbolName: symbol,
                lastUpdated: Date(),
                lastChargedDate: isCharging ? Date() : nil
            )
            results[id] = dev
        }

        return Array(results.values)
    }

    private static func classifyAccessory(name: String) -> (DeviceCategory, String) {
        let low = name.lowercased()
        if low.contains("trackpad") || low.contains("触控板") {
            return (.appleAccessory, "trackpad")
        }
        if low.contains("mouse") || low.contains("鼠标") {
            return (low.contains("magic") ? .appleAccessory : .bluetooth, "magicmouse")
        }
        if low.contains("keyboard") || low.contains("键盘") {
            return (low.contains("magic") ? .appleAccessory : .bluetooth, "keyboard")
        }
        if low.contains("pencil") {
            return (.appleAccessory, "applepencil")
        }
        if low.contains("dualsense") || low.contains("dualshock") || low.contains("xbox") || low.contains("controller") || low.contains("gamepad") {
            return (.bluetooth, "gamecontroller")
        }
        if low.contains("airpods") || low.contains("beats") {
            return (.airPods, "airpodspro")
        }
        return (.bluetooth, "bolt.batteryblock")
    }
}
#endif
