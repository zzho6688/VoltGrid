#if os(macOS)
import Foundation
import IOBluetooth

/// Reads live connected Bluetooth & AirPods 1%-exact battery levels in-process via `IOBluetoothDevice` (<1ms, zero shell overhead,
/// never reports stale cached levels for disconnected buds/closed case), with fallback to `SPBluetoothDataType` only if needed.
public final class MacSPBluetoothCollector {
    public static let shared = MacSPBluetoothCollector()
    private init() {}

    /// Returns lowercased model hexes (e.g. "0x2013") of all AirPods paired with this Mac, even if currently disconnected.
    public func pairedAirPodsModelIDs() -> Set<String> {
        guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else { return [] }
        var models = Set<String>()
        for dev in paired {
            let pid = Self.readUInt16Selector("productID", on: dev)
            if pid > 0 {
                models.insert(String(format: "0x%04x", pid))
            }
        }
        return models
    }

    public func collectConnectedDevices(managerID: String, managerName: String) async -> [BatteryDevice] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let devices = self.collectNativeIOBluetooth(managerID: managerID, managerName: managerName)
                continuation.resume(returning: devices)
            }
        }
    }

    private func collectNativeIOBluetooth(managerID: String, managerName: String) -> [BatteryDevice] {
        guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else {
            return runSystemProfilerFallback(managerID: managerID, managerName: managerName)
        }

        var devices: [BatteryDevice] = []
        var needsFallback = false

        for dev in paired where dev.isConnected() {
            let name = (dev.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }

            let rawAddr = (dev.addressString ?? name)
                .lowercased()
                .replacingOccurrences(of: ":", with: "-")
            let vendorNum = Self.readUInt16Selector("vendorID", on: dev)
            let productNum = Self.readUInt16Selector("productID", on: dev)
            let vendorHex = vendorNum > 0 ? String(format: "0x%04x", vendorNum) : ""
            let productHex = productNum > 0 ? String(format: "0x%04x", productNum) : ""

            let leftRaw = Int(Self.readUInt8Selector("batteryPercentLeft", on: dev))
            let rightRaw = Int(Self.readUInt8Selector("batteryPercentRight", on: dev))
            let caseRaw = Int(Self.readUInt8Selector("batteryPercentCase", on: dev))
            let singleRaw = Int(Self.readUInt8Selector("batteryPercentSingle", on: dev))
            let combinedRaw = Int(Self.readUInt8Selector("batteryPercentCombined", on: dev))

            // In IOBluetoothDevice, 0 means that component is disconnected / not reporting (e.g. bud inside closed case)
            let left: Int? = (leftRaw > 0 && leftRaw <= 100) ? leftRaw : nil
            let right: Int? = (rightRaw > 0 && rightRaw <= 100) ? rightRaw : nil
            let caseLvl: Int? = (caseRaw > 0 && caseRaw <= 100) ? caseRaw : nil
            let mainLvl: Int? = (singleRaw > 0 && singleRaw <= 100)
                ? singleRaw
                : ((combinedRaw > 0 && combinedRaw <= 100) ? combinedRaw : nil)

            let isApple = vendorNum == 0x004C || Self.readUInt8Selector("isAppleDevice", on: dev) != 0 || name.lowercased().contains("airpods") || name.lowercased().contains("beats")
            let isAirPodsMax = productHex == "0x200a" || productHex == "0x201f" || name.lowercased().contains("airpods max")
            let isAirPodsLike = !isAirPodsMax && ((left != nil || right != nil || caseLvl != nil) || name.lowercased().contains("airpods"))

            guard left != nil || right != nil || caseLvl != nil || mainLvl != nil else {
                // Skip Continuity BLE peer links to iPhones/iPads (classOfDevice == 0); only fallback if an audio/accessory device had 0
                if dev.classOfDevice != 0 && isApple {
                    needsFallback = true
                }
                continue
            }

            var airPodsDetail: AirPodsDetail? = nil
            if isAirPodsLike {
                airPodsDetail = AirPodsDetail(
                    leftLevel: left,
                    rightLevel: right,
                    caseLevel: caseLvl,
                    lidOpen: caseLvl != nil,
                    caseLastUpdated: caseLvl != nil ? Date() : nil
                )
            }

            let level: Int
            if let ap = airPodsDetail, ap.primaryLevel >= 0 {
                level = ap.primaryLevel
            } else if let m = mainLvl {
                level = m
            } else {
                continue
            }

            let (category, symbol) = Self.classify(
                name: name,
                productID: productHex,
                minorType: "",
                isApple: isApple,
                isAirPodsLike: isAirPodsLike
            )

            devices.append(BatteryDevice(
                id: "bt-\(rawAddr)",
                name: name,
                category: category,
                batteryLevel: level,
                airPods: airPodsDetail,
                source: .spBluetooth,
                managerDeviceID: managerID,
                managerDeviceName: managerName,
                modelIdentifier: productHex.isEmpty ? nil : productHex,
                symbolName: symbol,
                lastUpdated: Date()
            ))
        }

        if devices.isEmpty && needsFallback {
            return runSystemProfilerFallback(managerID: managerID, managerName: managerName)
        }
        return devices
    }

    private static func readUInt8Selector(_ name: String, on target: NSObject) -> UInt8 {
        let sel = NSSelectorFromString(name)
        guard target.responds(to: sel), let imp = target.method(for: sel) else { return 0 }
        typealias Fn = @convention(c) (AnyObject, Selector) -> UInt8
        return unsafeBitCast(imp, to: Fn.self)(target, sel)
    }

    private static func readUInt16Selector(_ name: String, on target: NSObject) -> UInt16 {
        let sel = NSSelectorFromString(name)
        guard target.responds(to: sel), let imp = target.method(for: sel) else { return 0 }
        typealias Fn = @convention(c) (AnyObject, Selector) -> UInt16
        return unsafeBitCast(imp, to: Fn.self)(target, sel)
    }

    private func runSystemProfilerFallback(managerID: String, managerName: String) -> [BatteryDevice] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return []
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["SPBluetoothDataType"] as? [[String: Any]] else {
            return []
        }

        var devices: [BatteryDevice] = []
        for entry in entries {
            guard let connected = entry["device_connected"] as? [[String: Any]] else { continue }
            for item in connected {
                for (name, rawInfo) in item {
                    guard let info = rawInfo as? [String: Any] else { continue }
                    let left = Self.parsePercent(info["device_batteryLevelLeft"])
                    let right = Self.parsePercent(info["device_batteryLevelRight"])
                    let caseLvl = Self.parsePercent(info["device_batteryLevelCase"])
                    let mainLvl = Self.parsePercent(info["device_batteryLevelMain"])

                    guard left != nil || right != nil || caseLvl != nil || mainLvl != nil else { continue }

                    let address = (info["device_address"] as? String ?? name)
                        .lowercased()
                        .replacingOccurrences(of: ":", with: "-")
                    let productID = (info["device_productID"] as? String ?? "").lowercased()
                    let minorType = (info["device_minorType"] as? String ?? "").lowercased()
                    let vendorID = (info["device_vendorID"] as? String ?? "").lowercased()

                    let isApple = vendorID.contains("004c") || name.lowercased().contains("airpods") || name.lowercased().contains("beats")
                    let isAirPodsLike = (left != nil || right != nil || caseLvl != nil) || name.lowercased().contains("airpods")

                    var airPodsDetail: AirPodsDetail? = nil
                    if isAirPodsLike {
                        airPodsDetail = AirPodsDetail(
                            leftLevel: left,
                            rightLevel: right,
                            caseLevel: caseLvl,
                            lidOpen: caseLvl != nil,
                            caseLastUpdated: caseLvl != nil ? Date() : nil
                        )
                    }

                    let level: Int
                    if let ap = airPodsDetail, ap.primaryLevel >= 0 {
                        level = ap.primaryLevel
                    } else if let m = mainLvl {
                        level = m
                    } else {
                        continue
                    }

                    let (category, symbol) = Self.classify(name: name, productID: productID, minorType: minorType, isApple: isApple, isAirPodsLike: isAirPodsLike)

                    devices.append(BatteryDevice(
                        id: "bt-\(address)",
                        name: name,
                        category: category,
                        batteryLevel: level,
                        airPods: airPodsDetail,
                        source: .spBluetooth,
                        managerDeviceID: managerID,
                        managerDeviceName: managerName,
                        modelIdentifier: productID.isEmpty ? nil : productID,
                        symbolName: symbol,
                        lastUpdated: Date()
                    ))
                }
            }
        }
        return devices
    }

    private static func parsePercent(_ value: Any?) -> Int? {
        if let num = value as? Int { return num > 0 ? num : nil }
        if let str = value as? String {
            let digits = str.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let v = Int(digits), v > 0 { return v }
        }
        return nil
    }

    private static func classify(name: String, productID: String, minorType: String, isApple: Bool, isAirPodsLike: Bool) -> (DeviceCategory, String) {
        let low = name.lowercased()
        if productID == "0x200a" || productID == "0x201f" || low.contains("airpods max") {
            return (.airPods, "airpodsmax")
        }
        if productID == "0x200e" || productID == "0x2014" || productID == "0x2024" || productID == "0x2027" || low.contains("airpods pro") {
            return (.airPods, "airpodspro")
        }
        if productID == "0x2013" || productID == "0x2019" || productID == "0x201b" {
            return (.airPods, "airpods.gen3")
        }
        if isAirPodsLike {
            return (.airPods, "airpods")
        }
        if minorType.contains("keyboard") || low.contains("keyboard") {
            return (isApple ? .appleAccessory : .bluetooth, "keyboard")
        }
        if minorType.contains("mouse") || low.contains("mouse") {
            return (isApple ? .appleAccessory : .bluetooth, "magicmouse")
        }
        if minorType.contains("trackpad") || low.contains("trackpad") {
            return (isApple ? .appleAccessory : .bluetooth, "trackpad")
        }
        if minorType.contains("headphone") || minorType.contains("headset") || low.contains("beats") || low.contains("sony") || low.contains("bose") {
            return (.bluetooth, "headphones")
        }
        if minorType.contains("speaker") {
            return (.bluetooth, "hifispeaker")
        }
        if minorType.contains("gamepad") || minorType.contains("joystick") {
            return (.bluetooth, "gamecontroller")
        }
        return (.bluetooth, "headphones")
    }
}
#endif
