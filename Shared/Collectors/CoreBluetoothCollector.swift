import Foundation
import CoreBluetooth

public struct DiscoveredBLEDevice: Identifiable, Equatable {
    public let id: String
    public var name: String
    public var rssi: Int
    public var batteryLevel: Int?
    public var airPods: AirPodsDetail?
    public var category: DeviceCategory
    public var symbolName: String
    public var lastSeen: Date
}

/// Cross-platform CoreBluetooth collector (macOS + iOS):
/// 1. Reads standard BLE GATT Battery Service (0x180F / Characteristic 0x2A19) and persists tracked UUIDs
/// 2. Parses Apple Proximity Pairing BLE Manufacturer Data (0x004C, Type 0x07) for AirPods/Beats
/// 3. Auto-reconnects to known paired Apple devices (X-Track) even when they don't advertise 0x180F publicly
public final class CoreBluetoothCollector: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    public static let shared = CoreBluetoothCollector()

    private static let batteryServiceUUID = CBUUID(string: "180F")
    private static let batteryLevelCharUUID = CBUUID(string: "2A19")
    private static let persistedTrackedKey = "voltgrid_tracked_ble_uuids_v2"
    private static let legacyTrackedKey = "voltgrid_tracked_ble_uuids_v1"

    private var central: CBCentralManager?
    private var activePeripherals: [UUID: CBPeripheral] = [:]
    private var trackedPeripheralIDs: Set<UUID> = []
    private var probedNoBatteryIDs: [UUID: Date] = [:]
    private var isScanning = false
    private let queue = DispatchQueue(label: "com.voltgrid.ble", qos: .utility)

    public var onDeviceBatteryRead: ((BatteryDevice) -> Void)?
    public var onDiscoveredListChanged: (([DiscoveredBLEDevice]) -> Void)?
    /// Lowercased names of already-known tracked devices (e.g. "my iphone", "my ipad") for automatic BLE GATT reconnection.
    public var knownDeviceNamesProvider: (() -> Set<String>)?

    private var discoveredMap: [String: DiscoveredBLEDevice] = [:]

    private override init() {
        super.init()
        UserDefaults.standard.removeObject(forKey: Self.legacyTrackedKey)
        if let saved = UserDefaults.standard.stringArray(forKey: Self.persistedTrackedKey) {
            self.trackedPeripheralIDs = Set(saved.compactMap(UUID.init(uuidString:)))
        }
    }

    private func persistTrackedIDs() {
        let strings = trackedPeripheralIDs.map(\.uuidString).sorted()
        UserDefaults.standard.set(strings, forKey: Self.persistedTrackedKey)
    }

    public func startIfNeeded() {
        queue.async {
            if self.central == nil {
                self.central = CBCentralManager(
                    delegate: self,
                    queue: self.queue,
                    options: [CBCentralManagerOptionShowPowerAlertKey: false]
                )
            }
        }
    }

    public func registerTrackedPeripheral(uuidString: String) {
        if let u = UUID(uuidString: uuidString) {
            queue.async {
                if self.trackedPeripheralIDs.insert(u).inserted {
                    self.persistTrackedIDs()
                }
            }
        }
    }

    public func isExplicitlyTracked(uuidString: String) -> Bool {
        guard let uuid = UUID(uuidString: uuidString) else { return false }
        return queue.sync { trackedPeripheralIDs.contains(uuid) }
    }

    public func isOSConnected(uuidString: String) -> Bool {
        guard let uuid = UUID(uuidString: uuidString) else { return false }
        return queue.sync {
            guard let central = self.central, central.state == .poweredOn else { return false }
            let connected = central.retrieveConnectedPeripherals(withServices: [Self.batteryServiceUUID])
            return connected.contains { $0.identifier == uuid }
        }
    }

    public func forgetTrackedPeripheral(uuidString: String) {
        guard let uuid = UUID(uuidString: uuidString) else { return }
        queue.async {
            if self.trackedPeripheralIDs.remove(uuid) != nil {
                self.persistTrackedIDs()
            }
            if let p = self.activePeripherals[uuid], p.state == .connected || p.state == .connecting {
                self.central?.cancelPeripheralConnection(p)
            }
            self.discoveredMap.removeValue(forKey: uuidString)
            self.notifyDiscoveredList()
        }
    }

    public func startScan(duration: TimeInterval = 12) {
        startIfNeeded()
        queue.async {
            guard let central = self.central, central.state == .poweredOn else { return }
            self.pollConnectedBatteryPeripherals()
            if !self.isScanning {
                self.isScanning = true
                central.scanForPeripherals(
                    withServices: nil,
                    options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
                )
            }
            self.queue.asyncAfter(deadline: .now() + duration) { [weak self] in
                guard let self else { return }
                if self.isScanning {
                    self.central?.stopScan()
                    self.isScanning = false
                }
            }
        }
    }

    public func stopScan() {
        queue.async {
            if self.isScanning {
                self.central?.stopScan()
                self.isScanning = false
            }
        }
    }

    public func pollConnectedBatteryPeripherals() {
        queue.async {
            guard let central = self.central, central.state == .poweredOn else { return }
            let connected = central.retrieveConnectedPeripherals(withServices: [Self.batteryServiceUUID])
            let known = self.trackedPeripheralIDs.isEmpty
                ? []
                : central.retrievePeripherals(withIdentifiers: Array(self.trackedPeripheralIDs))

            var seen = Set<UUID>()
            for p in connected + known {
                guard seen.insert(p.identifier).inserted else { continue }
                self.activePeripherals[p.identifier] = p
                p.delegate = self
                if p.state == .connected {
                    p.discoverServices([Self.batteryServiceUUID])
                } else if p.state == .disconnected {
                    central.connect(p, options: nil)
                }
            }
        }
    }

    public func connectAndRead(peripheralID: String) {
        guard let uuid = UUID(uuidString: peripheralID) else { return }
        queue.async {
            if self.trackedPeripheralIDs.insert(uuid).inserted {
                self.persistTrackedIDs()
            }
            guard let central = self.central, central.state == .poweredOn else { return }
            if let p = self.activePeripherals[uuid] ?? central.retrievePeripherals(withIdentifiers: [uuid]).first {
                self.activePeripherals[uuid] = p
                p.delegate = self
                if p.state == .connected {
                    p.discoverServices([Self.batteryServiceUUID])
                } else {
                    central.connect(p, options: nil)
                }
            }
        }
    }

    // MARK: - CBCentralManagerDelegate

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            pollConnectedBatteryPeripherals()
        }
    }

    public func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let rssiVal = RSSI.intValue
        guard rssiVal > -92 && rssiVal < 10 else { return }

        // 1. Check Apple Manufacturer Data for AirPods / Beats Proximity Pairing (0x004C, Type 0x07)
        if let mfg = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
           let parsed = Self.parseAppleProximityPairing(mfg) {
            // Require close proximity (>= -65 dBm) so strangers' AirPods across the room aren't mixed in
            guard rssiVal >= -65 else { return }
            let devID = "ble-airpods-\(parsed.modelHex)"
            let displayName = peripheral.name ?? parsed.modelName
            let disc = DiscoveredBLEDevice(
                id: devID,
                name: displayName,
                rssi: rssiVal,
                batteryLevel: parsed.detail.primaryLevel,
                airPods: parsed.detail,
                category: .airPods,
                symbolName: parsed.symbol,
                lastSeen: Date()
            )
            discoveredMap[devID] = disc
            notifyDiscoveredList()

            let localID = SharedKeychainStore.shared.localDeviceID
            let device = BatteryDevice(
                id: devID,
                name: displayName,
                category: .airPods,
                batteryLevel: parsed.detail.primaryLevel,
                isCharging: parsed.detail.anyCharging,
                airPods: parsed.detail,
                source: .airPodsBLE,
                managerDeviceID: localID,
                modelIdentifier: parsed.modelHex,
                symbolName: parsed.symbol,
                lastUpdated: Date()
            )
            onDeviceBatteryRead?(device)
            return
        }

        // 2. Check standard BLE Battery Service advertisement, persisted tracked UUID, or known paired device name
        let advServices = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let advName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        guard let name = advName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return }

        let hasBatterySvc = advServices.contains(Self.batteryServiceUUID)
        let isTracked = trackedPeripheralIDs.contains(peripheral.identifier)
        let matchesKnownName = (knownDeviceNamesProvider?().contains(name.lowercased()) ?? false) && rssiVal >= -80
        let recentlyFailedNoBattery: Bool = {
            if let lastFail = probedNoBatteryIDs[peripheral.identifier] {
                return Date().timeIntervalSince(lastFail) < 600
            }
            return false
        }()

        let idStr = peripheral.identifier.uuidString

        // Surface nearby 0x180F peripherals in the manual scan list only;
        // NEVER auto-connect to unknown peripherals during background scans (avoids macOS pairing prompts & stray devices).
        if hasBatterySvc || isTracked || (matchesKnownName && !recentlyFailedNoBattery) {
            activePeripherals[peripheral.identifier] = peripheral
            let disc = DiscoveredBLEDevice(
                id: idStr,
                name: name,
                rssi: rssiVal,
                batteryLevel: discoveredMap[idStr]?.batteryLevel,
                airPods: nil,
                category: Self.inferCategory(name: name),
                symbolName: Self.inferSymbol(name: name),
                lastSeen: Date()
            )
            discoveredMap[idStr] = disc
            notifyDiscoveredList()

            let shouldAutoConnect = isTracked || (matchesKnownName && !recentlyFailedNoBattery)
            if shouldAutoConnect && peripheral.state == .disconnected {
                peripheral.delegate = self
                central.connect(peripheral, options: nil)
            }
        }
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.delegate = self
        peripheral.discoverServices([Self.batteryServiceUUID])
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        // Ignore silent failure
    }

    // MARK: - CBPeripheralDelegate

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, let services = peripheral.services else { return }
        let batteryServices = services.filter { $0.uuid == Self.batteryServiceUUID }
        if batteryServices.isEmpty {
            probedNoBatteryIDs[peripheral.identifier] = Date()
            if !trackedPeripheralIDs.contains(peripheral.identifier) {
                central?.cancelPeripheralConnection(peripheral)
            }
            return
        }
        for svc in batteryServices {
            peripheral.discoverCharacteristics([Self.batteryLevelCharUUID], for: svc)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard error == nil, let chars = service.characteristics else { return }
        for ch in chars where ch.uuid == Self.batteryLevelCharUUID {
            peripheral.readValue(for: ch)
            if ch.properties.contains(.notify) {
                peripheral.setNotifyValue(true, for: ch)
            }
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil,
              characteristic.uuid == Self.batteryLevelCharUUID,
              let data = characteristic.value,
              let firstByte = data.first else { return }
        let level = min(max(Int(firstByte), 0), 100)
        let idStr = peripheral.identifier.uuidString
        let name = peripheral.name ?? discoveredMap[idStr]?.name ?? "蓝牙设备"

        probedNoBatteryIDs.removeValue(forKey: peripheral.identifier)

        let disc = DiscoveredBLEDevice(
            id: idStr,
            name: name,
            rssi: discoveredMap[idStr]?.rssi ?? -60,
            batteryLevel: level,
            airPods: nil,
            category: Self.inferCategory(name: name),
            symbolName: Self.inferSymbol(name: name),
            lastSeen: Date()
        )
        discoveredMap[idStr] = disc
        notifyDiscoveredList()

        let device = BatteryDevice(
            id: "ble-\(idStr)",
            name: name,
            category: Self.inferCategory(name: name),
            batteryLevel: level,
            source: .coreBluetoothBLE,
            managerDeviceID: SharedKeychainStore.shared.localDeviceID,
            symbolName: Self.inferSymbol(name: name),
            lastUpdated: Date()
        )
        onDeviceBatteryRead?(device)
    }

    private func notifyDiscoveredList() {
        let cutoff = Date().addingTimeInterval(-300)
        let list = discoveredMap.values
            .filter { $0.lastSeen >= cutoff }
            .sorted { $0.rssi > $1.rssi }
        onDiscoveredListChanged?(list)
    }

    // MARK: - Apple Continuity AirPods BLE Parser (0x004C, Type 0x07)

    private struct ParsedAirPods {
        let modelHex: String
        let modelName: String
        let symbol: String
        let detail: AirPodsDetail
    }

    private static func parseAppleProximityPairing(_ data: Data) -> ParsedAirPods? {
        let bytes = [UInt8](data)
        // Minimum: 2 bytes company ID (0x4C, 0x00) + type (0x07) + len (0x19) + payload >= 12 bytes
        guard bytes.count >= 12,
              bytes[0] == 0x4C, bytes[1] == 0x00,
              bytes[2] == 0x07, bytes[3] >= 0x13 else {
            return nil
        }

        let modelHi = bytes[5]
        let modelLo = bytes[6]
        let modelCode = (UInt16(modelHi) << 8) | UInt16(modelLo)
        let modelHex = String(format: "0x%04X", modelCode)

        let statusByte = bytes[7]
        // Apple Continuity 0x07 nibble assignment:
        // When bit 5 (0x20) == 0: upper nibble (rawPod1) is Left, lower nibble (rawPod2) is Right.
        // When bit 5 (0x20) != 0 (flipped): upper nibble (rawPod1) is Right, lower nibble (rawPod2) is Left.
        let flipped = (statusByte & 0x20) != 0

        let podByte = bytes[8]
        let rawPod1 = Int((podByte >> 4) & 0x0F)
        let rawPod2 = Int(podByte & 0x0F)

        let caseAndChargeByte = bytes[9]
        let rawCase = Int(caseAndChargeByte & 0x0F)
        let chargeFlags = (caseAndChargeByte >> 4) & 0x0F

        let leftRaw = flipped ? rawPod2 : rawPod1
        let rightRaw = flipped ? rawPod1 : rawPod2

        func decodeLevel(_ raw: Int) -> Int? {
            guard raw <= 10 else { return nil }
            return min(raw * 10, 100)
        }

        let leftDecoded = decodeLevel(leftRaw)
        let rightDecoded = decodeLevel(rightRaw)
        let caseDecoded = decodeLevel(rawCase)

        let pod1Charging = (chargeFlags & 0x01) != 0
        let pod2Charging = (chargeFlags & 0x02) != 0
        let leftCharging = (leftDecoded != nil) && (flipped ? pod2Charging : pod1Charging)
        let rightCharging = (rightDecoded != nil) && (flipped ? pod1Charging : pod2Charging)
        let caseCharging = (caseDecoded != nil) && ((chargeFlags & 0x04) != 0)
        let lidOpen = (caseDecoded != nil)

        let detail = AirPodsDetail(
            leftLevel: leftDecoded,
            rightLevel: rightDecoded,
            caseLevel: caseDecoded,
            leftCharging: leftCharging,
            rightCharging: rightCharging,
            caseCharging: caseCharging,
            lidOpen: lidOpen,
            caseLastUpdated: caseDecoded != nil ? Date() : nil
        )
        guard detail.primaryLevel >= 0 else { return nil }

        let (name, symbol): (String, String) = {
            switch modelCode {
            case 0x0220: return ("AirPods", "airpods")
            case 0x0F20: return ("AirPods (第 2 代)", "airpods")
            case 0x1320: return ("AirPods (第 3 代)", "airpods.gen3")
            case 0x1920, 0x1B20: return ("AirPods 4", "airpods.gen3")
            case 0x0E20: return ("AirPods Pro", "airpodspro")
            case 0x1420, 0x2420, 0x2720: return ("AirPods Pro 2", "airpodspro")
            case 0x0A20, 0x1F20: return ("AirPods Max", "airpodsmax")
            case 0x0320, 0x0520, 0x0620, 0x0920, 0x0B20, 0x0C20, 0x1020, 0x1120, 0x1220, 0x1620, 0x1720:
                return ("Beats 耳机", "beats.headphones")
            default:
                return ("AirPods", "airpodspro")
            }
        }()

        return ParsedAirPods(modelHex: modelHex, modelName: name, symbol: symbol, detail: detail)
    }

    private static func inferCategory(name: String) -> DeviceCategory {
        let low = name.lowercased()
        if low.contains("iphone") { return .iPhone }
        if low.contains("ipad") { return .iPad }
        if low.contains("watch") { return .appleWatch }
        if low.contains("airpods") || low.contains("beats") { return .airPods }
        if low.contains("pencil") || low.contains("magic") { return .appleAccessory }
        return .bluetooth
    }

    private static func inferSymbol(name: String) -> String {
        let low = name.lowercased()
        if low.contains("iphone") { return "iphone" }
        if low.contains("ipad") { return "ipad" }
        if low.contains("watch") { return "applewatch" }
        if low.contains("airpods max") { return "airpodsmax" }
        if low.contains("airpods pro") { return "airpodspro" }
        if low.contains("airpods") { return "airpods" }
        if low.contains("mouse") || low.contains("鼠标") { return "magicmouse" }
        if low.contains("keyboard") || low.contains("键盘") { return "keyboard" }
        if low.contains("xbox") || low.contains("dualsense") || low.contains("controller") { return "gamecontroller" }
        return "headphones"
    }
}
