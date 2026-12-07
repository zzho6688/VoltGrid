import Foundation
import SwiftUI
import Observation
import WidgetKit
#if os(macOS)
import AppKit
#endif

/// Thread-safe mirror of widget reload log for the LAN Hub debug endpoint (read off the main actor).
final class WidgetReloadLogBox: @unchecked Sendable {
    static let shared = WidgetReloadLogBox()
    private let lock = NSLock()
    private var items: [String] = []
    func set(_ v: [String]) { lock.lock(); items = v; lock.unlock() }
    func snapshot() -> [String] { lock.lock(); defer { lock.unlock() }; return items }
}

/// Central @Observable state coordinator for both macOS and iOS apps.
@MainActor
@Observable
public final class BatteryHubManager {
    public static let shared = BatteryHubManager()

    public var devices: [BatteryDevice] = []
    public var rules: [NotificationRule] = []
    public var syncConfig: SyncConfig
    public var sortMode: DeviceSortMode
    public var syncStatus: SyncStatus = .idle
    public var isRefreshing = false
    public var showHiddenDevices = false
    public var selectedCategory: DeviceCategory? = nil
    public var discoveredBLE: [DiscoveredBLEDevice] = []
    public var discoveredLAN: [DiscoveredLANEndpoint] = []

    public let localDeviceID: String
    private var refreshTimer: Timer?
    private var bluetoothDebounceWork: DispatchWorkItem?
    private var lastWidgetFingerprint: String = ""
    private var lastWidgetStructureFingerprint: String = ""
    private var lastWidgetReloadDate: Date = .distantPast
    private var pendingWidgetReload: DispatchWorkItem?
    public private(set) var widgetReloadLog: [String] = []
    /// macOS WidgetKit budgets background reloads (~40-70/day). Minor % drifts are coalesced to at most one reload per interval.
    private let minorWidgetReloadInterval: TimeInterval = 10 * 60
    private var isStarted = false

    private init() {
        self.localDeviceID = SharedKeychainStore.shared.localDeviceID
        self.syncConfig = SharedKeychainStore.shared.loadSyncConfig()
        self.sortMode = SharedKeychainStore.shared.loadSortMode()
        self.rules = SharedKeychainStore.shared.loadNotificationRules()
        if let snap = SharedKeychainStore.shared.loadSnapshot() {
            // Drop any stray unpaired nearby BLE AirPods picked up from neighbors
            var cleaned = snap.devices.filter { !($0.id.hasPrefix("ble-airpods-") && $0.source == .airPodsBLE) }
            // One-time cleanup of previously auto-added stranger BLE peripherals (v1.2.1)
            let strayPurgeKey = "voltgrid_purged_stray_ble_v2"
            if !UserDefaults.standard.bool(forKey: strayPurgeKey) {
                cleaned.removeAll { $0.source == .coreBluetoothBLE && $0.id.hasPrefix("ble-") }
                UserDefaults.standard.set(true, forKey: strayPurgeKey)
                let deduped = SyncEngine.deduplicate(cleaned)
                self.devices = deduped
                SharedKeychainStore.shared.saveSnapshot(VoltGridSnapshot(updatedAt: Date(), devices: deduped, sortMode: sortMode))
            } else {
                self.devices = SyncEngine.deduplicate(cleaned)
            }
        }
    }

    // MARK: - Lifecycle

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        NotificationEngine.shared.configure()
        Task { _ = await NotificationEngine.shared.requestAuthorization() }

        // CoreBluetooth callbacks
        CoreBluetoothCollector.shared.knownDeviceNamesProvider = { [weak self] in
            guard let self else { return [] }
            var names = Set<String>()
            for d in self.devices where d.category == .iPhone || d.category == .iPad || d.category == .bluetooth || d.category == .appleAccessory {
                names.insert(d.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
                names.insert(d.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
            }
            return names
        }
        CoreBluetoothCollector.shared.onDeviceBatteryRead = { [weak self] bleDevice in
            Task { @MainActor in
                guard let self else { return }
                // Never auto-add random strangers' nearby AirPods BLE broadcasts; only update an already-paired AirPods with matching model!
                if bleDevice.source == .airPodsBLE {
                    var matchedPaired = self.devices.contains { existing in
                        existing.category == .airPods &&
                        !existing.id.hasPrefix("ble-airpods-") &&
                        Self.airPodsModelMatches(existing.modelIdentifier, bleDevice.modelIdentifier)
                    }
                    #if os(macOS)
                    if !matchedPaired {
                        let systemPairedModels = MacSPBluetoothCollector.shared.pairedAirPodsModelIDs()
                        matchedPaired = systemPairedModels.contains { Self.airPodsModelMatches($0, bleDevice.modelIdentifier) }
                    }
                    #endif
                    guard matchedPaired else { return }
                } else if bleDevice.source == .coreBluetoothBLE {
                    // Only ingest standard BLE devices that are explicitly tracked, OS-connected, or match an already-known device.
                    let uuidStr = bleDevice.id.hasPrefix("ble-") ? String(bleDevice.id.dropFirst(4)) : ""
                    let alreadyInList = self.devices.contains { $0.id == bleDevice.id }
                    let explicitlyTracked = !uuidStr.isEmpty && CoreBluetoothCollector.shared.isExplicitlyTracked(uuidString: uuidStr)
                    let osConnected = !uuidStr.isEmpty && CoreBluetoothCollector.shared.isOSConnected(uuidString: uuidStr)
                    let targetLower = bleDevice.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    let matchesKnownName = self.devices.contains {
                        ($0.category == .iPhone || $0.category == .iPad || $0.category == .bluetooth || $0.category == .appleAccessory) &&
                        $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == targetLower
                    }
                    guard alreadyInList || explicitlyTracked || osConnected || matchesKnownName else { return }
                }
                self.ingestDevices([bleDevice], triggerSync: false)
            }
        }
        CoreBluetoothCollector.shared.onDiscoveredListChanged = { [weak self] list in
            Task { @MainActor in
                self?.discoveredBLE = list
            }
        }
        CoreBluetoothCollector.shared.startIfNeeded()

        // Bonjour LAN discovery
        LANDiscoveryClient.shared.onEndpointsChanged = { [weak self] list in
            Task { @MainActor in
                self?.discoveredLAN = list
            }
        }
        if syncConfig.lanAutoDiscovery {
            LANDiscoveryClient.shared.startBrowsing()
        }

        #if os(macOS)
        // Start embedded LAN Hub HTTP server
        LANHubServer.shared.snapshotProvider = { [weak self] in
            let devs = self?.devices ?? (SharedKeychainStore.shared.loadSnapshot()?.devices ?? [])
            let mode = self?.sortMode ?? SharedKeychainStore.shared.loadSortMode()
            return VoltGridSnapshot(updatedAt: Date(), devices: devs, sortMode: mode)
        }
        LANHubServer.shared.secretProvider = { [weak self] in
            self?.syncConfig.apiSecret ?? ""
        }
        LANHubServer.shared.widgetReloadLogProvider = {
            WidgetReloadLogBox.shared.snapshot()
        }
        LANHubServer.shared.onRemoteDevicesReceived = { [weak self] incoming in
            guard let self else { return VoltGridSnapshot(devices: incoming) }
            let merged = SyncEngine.mergeDevices(local: self.devices, remote: incoming)
            Task { @MainActor in
                self.devices = merged
                self.afterDevicesChanged()
            }
            return VoltGridSnapshot(updatedAt: Date(), devices: merged)
        }
        LANHubServer.shared.onRefreshRequested = { [weak self] in
            Task { @MainActor in
                await self?.refreshAll()
            }
        }
        LANHubServer.shared.start(port: syncConfig.lanServerPort)

        // Start MobileDevice USB + Wi-Fi observer
        let hostName = Host.current().localizedName ?? "Mac"
        MacMobileDeviceCollector.shared.onDeviceUpdated = { [weak self] iosDev in
            Task { @MainActor in
                self?.ingestDevices([iosDev], triggerSync: false)
            }
        }
        MacMobileDeviceCollector.shared.onDeviceDisconnected = { [weak self] usbID in
            Task { @MainActor in
                self?.handleUSBDisconnected(deviceID: usbID)
            }
        }
        MacMobileDeviceCollector.shared.startMonitoring(managerID: localDeviceID, managerName: hostName)

        // Real-time kernel power source observer (instant AC plug/unplug & 1% battery drop)
        MacPowerCollector.shared.startObservingPowerChanges { [weak self] in
            Task { @MainActor in
                await self?.refreshAll()
            }
        }

        // Real-time Bluetooth connection state change observer (instant AirPods / accessory updates)
        let btNotifNames = [
            "com.apple.Bluetooth.status",
            "IOBluetoothDeviceConnectedNotification",
            "IOBluetoothDeviceDisconnectedNotification"
        ]
        for notif in btNotifNames {
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(notif),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.scheduleBluetoothRefresh()
                }
            }
        }

        // Self-heal wireless & Bluetooth collectors after macOS wakes from sleep
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let host = Host.current().localizedName ?? "Mac"
                MacMobileDeviceCollector.shared.resubscribe(managerID: self.localDeviceID, managerName: host)
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                CoreBluetoothCollector.shared.startScan(duration: 8)
                await self.refreshAll()
            }
        }
        #else
        IOSBatteryCollector.shared.onUpdate = { [weak self] iosDev in
            Task { @MainActor in
                self?.ingestDevices([iosDev], triggerSync: true)
            }
        }
        IOSBatteryCollector.shared.startObserving()
        #endif

        // Initial immediate refresh
        Task { await refreshAll() }

        // Fast 15-second poll timer on macOS (30s on foreground iOS).
        // WidgetKit timelines only reload when battery fingerprint actually changes, preserving daily budget.
        refreshTimer?.invalidate()
        #if os(macOS)
        let interval: TimeInterval = 15
        #else
        let interval: TimeInterval = 30
        #endif
        refreshTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshAll()
            }
        }
    }

    // MARK: - Computed Views

    public var visibleDevices: [BatteryDevice] {
        let filtered = devices.filter { dev in
            if !showHiddenDevices && dev.isHidden { return false }
            if let cat = selectedCategory, dev.category != cat { return false }
            return true
        }
        return sortDevices(filtered)
    }

    public var localDevice: BatteryDevice? {
        devices.first(where: { $0.id == localDeviceID })
    }

    public var lowBatteryCount: Int {
        devices.filter { !$0.isHidden && $0.batteryLevel >= 0 && $0.batteryLevel <= 20 && !$0.isCharging }.count
    }

    public var chargingCount: Int {
        devices.filter { !$0.isHidden && $0.isCharging }.count
    }

    public var menuBarDevice: BatteryDevice? {
        if let pinnedID = syncConfig.menuBarPinnedDeviceID,
           let pinned = devices.first(where: { $0.id == pinnedID }) {
            return pinned
        }
        return localDevice ?? visibleDevices.first
    }

    private func sortDevices(_ list: [BatteryDevice]) -> [BatteryDevice] {
        list.sorted { a, b in
            if sortMode == .custom {
                if a.isPinned != b.isPinned { return a.isPinned && !b.isPinned }
                if a.sortOrder != b.sortOrder { return a.sortOrder < b.sortOrder }
                let aIsLocal = (a.id == localDeviceID)
                let bIsLocal = (b.id == localDeviceID)
                if aIsLocal != bIsLocal { return aIsLocal && !bIsLocal }
                return a.displayName.localizedCompare(b.displayName) == .orderedAscending
            }
            switch sortMode {
            case .custom:
                return a.sortOrder < b.sortOrder
            case .batteryAsc:
                return a.clampedLevel < b.clampedLevel
            case .batteryDesc:
                return a.clampedLevel > b.clampedLevel
            case .recentlyUpdated:
                return a.lastUpdated > b.lastUpdated
            case .leastRecentlyUpdated:
                return a.lastUpdated < b.lastUpdated
            case .recentlyCharged:
                return (a.lastChargedDate ?? .distantPast) > (b.lastChargedDate ?? .distantPast)
            }
        }
    }

    // MARK: - Full Refresh & Sync

    public func refreshAll() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        syncStatus = .syncing
        defer { isRefreshing = false }

        var freshLocal: [BatteryDevice] = []

        #if os(macOS)
        let hostName = Host.current().localizedName ?? "Mac"
        if let macDev = MacPowerCollector.shared.collectLocalMac(localID: localDeviceID) {
            freshLocal.append(macDev)
        }
        let hidDevs = MacHIDCollector.shared.collectAccessories(managerID: localDeviceID, managerName: hostName)
        freshLocal.append(contentsOf: hidDevs)

        async let spBT = MacSPBluetoothCollector.shared.collectConnectedDevices(managerID: localDeviceID, managerName: hostName)
        async let mobileDevs = MacMobileDeviceCollector.shared.pollDevices(managerID: localDeviceID, managerName: hostName)
        let (btList, iosList) = await (spBT, mobileDevs)
        freshLocal.append(contentsOf: btList)
        freshLocal.append(contentsOf: iosList)

        // Clear stale charging state if a previously USB/Wi-Fi connected iOS device is no longer actively reporting charging
        let activeIOSIDs = Set(iosList.map(\.id))
        for idx in devices.indices {
            if (devices[idx].source == .mobileDeviceUSB || devices[idx].source == .mobileDeviceWiFi) && !activeIOSIDs.contains(devices[idx].id) {
                if devices[idx].isCharging || devices[idx].isPluggedIn {
                    devices[idx].isCharging = false
                    devices[idx].isPluggedIn = false
                    devices[idx].health?.powerSourceDescription = "电池供电"
                    devices[idx].lastUpdated = Date()
                }
            }
        }
        #else
        let iosDev = IOSBatteryCollector.shared.collectCurrentDevice()
        freshLocal.append(iosDev)
        #endif

        // Poll connected BLE GATT 0x180F devices + brief passive AirPods 0x004C BLE scan (reads charging flags & case level!)
        CoreBluetoothCollector.shared.pollConnectedBatteryPeripherals()
        CoreBluetoothCollector.shared.startScan(duration: 4)

        // Update split AirPods child cards if parent AirPods updated
        freshLocal = appendSplitAirPodsUpdates(freshLocal)

        devices = SyncEngine.mergeDevices(local: devices, remote: freshLocal)

        // Bidirectional LAN + Cloud sync
        let result = await SyncEngine.shared.sync(localDevices: devices, config: syncConfig)
        devices = result.devices
        syncStatus = result.status

        afterDevicesChanged()
    }

    private func handleUSBDisconnected(deviceID: String) {
        var changed = false
        for idx in devices.indices {
            if devices[idx].id == deviceID || (devices[idx].source == .mobileDeviceUSB && devices[idx].isCharging) {
                devices[idx].isCharging = false
                devices[idx].isPluggedIn = false
                devices[idx].lastUpdated = Date()
                changed = true
            }
        }
        if changed {
            afterDevicesChanged()
        }
    }

    private func ingestDevices(_ incoming: [BatteryDevice], triggerSync: Bool) {
        let withSplit = appendSplitAirPodsUpdates(incoming)
        devices = SyncEngine.mergeDevices(local: devices, remote: withSplit)
        afterDevicesChanged()
        if triggerSync {
            Task {
                let res = await SyncEngine.shared.sync(localDevices: devices, config: syncConfig)
                devices = res.devices
                syncStatus = res.status
                afterDevicesChanged()
            }
        }
    }

    private func appendSplitAirPodsUpdates(_ incoming: [BatteryDevice]) -> [BatteryDevice] {
        var out = incoming
        let existingSplitChildren = devices.filter { $0.parentDeviceID != nil }
        for parent in incoming {
            guard let ap = parent.airPods else { continue }
            for child in existingSplitChildren where child.parentDeviceID == parent.id {
                var updated = child
                if child.id.hasSuffix("-case"), let c = ap.caseLevel {
                    updated.batteryLevel = c
                    updated.isCharging = ap.caseCharging
                    updated.lastUpdated = parent.lastUpdated
                    out.append(updated)
                } else if child.id.hasSuffix("-buds") {
                    let buds = [ap.leftLevel, ap.rightLevel].compactMap { $0 }
                    if let minBud = buds.min() {
                        updated.batteryLevel = minBud
                        updated.isCharging = ap.leftCharging || ap.rightCharging
                        updated.airPods = AirPodsDetail(
                            leftLevel: ap.leftLevel,
                            rightLevel: ap.rightLevel,
                            caseLevel: nil,
                            leftCharging: ap.leftCharging,
                            rightCharging: ap.rightCharging
                        )
                        updated.lastUpdated = parent.lastUpdated
                        out.append(updated)
                    }
                }
            }
        }
        return out
    }

    /// Matches SPBluetooth productID (e.g. "0x2013") with byte-swapped Apple BLE modelID (e.g. "0x1320").
    private static func airPodsModelMatches(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b else { return false }
        let ca = a.lowercased().replacingOccurrences(of: "0x", with: "")
        let cb = b.lowercased().replacingOccurrences(of: "0x", with: "")
        if ca == cb { return true }
        if ca.count == 4 && cb.count == 4 {
            let swapped = String(ca.suffix(2)) + String(ca.prefix(2))
            return swapped == cb
        }
        return false
    }

    private func scheduleBluetoothRefresh() {
        bluetoothDebounceWork?.cancel()
        // Immediately listen for AirPods BLE Proximity Pairing packets (carrying charging flags & case level!)
        CoreBluetoothCollector.shared.startScan(duration: 8)
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                await self?.refreshAll()
            }
        }
        bluetoothDebounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    private func widgetFingerprint(for list: [BatteryDevice]) -> String {
        list.filter { !$0.isHidden }
            .sorted { $0.id < $1.id }
            .map { d in
                let ap = d.airPods.map { "\($0.leftLevel ?? -1),\($0.rightLevel ?? -1),\($0.caseLevel ?? -1),\($0.leftCharging),\($0.rightCharging),\($0.caseCharging)" } ?? ""
                return "\(d.id):\(d.displayName):\(d.batteryLevel):\(d.isCharging):\(d.isLowPowerMode):\(d.symbolName):\(ap)"
            }
            .joined(separator: "|")
    }

    private func afterDevicesChanged() {
        for dev in devices {
            HistoryStore.shared.record(device: dev)
        }
        let rulesChanged = NotificationEngine.shared.evaluate(
            devices: devices,
            rules: &rules,
            localDeviceID: localDeviceID
        )
        if rulesChanged {
            SharedKeychainStore.shared.saveNotificationRules(rules)
        }
        SharedKeychainStore.shared.saveSnapshot(VoltGridSnapshot(updatedAt: Date(), devices: devices, sortMode: sortMode))

        // Budget-aware WidgetKit reloads: structural changes (charging/plug/device set/order) reload immediately,
        // minor percentage drift is coalesced to at most one reload per `minorWidgetReloadInterval`.
        let fp = "\(sortMode.rawValue)|" + widgetFingerprint(for: devices)
        let structFP = "\(sortMode.rawValue)|" + widgetStructureFingerprint(for: devices)
        if fp != lastWidgetFingerprint {
            let structural = structFP != lastWidgetStructureFingerprint
            let elapsed = Date().timeIntervalSince(lastWidgetReloadDate)
            if structural || elapsed >= minorWidgetReloadInterval {
                performWidgetReload(reason: structural ? "structure" : "level")
                lastWidgetFingerprint = fp
                lastWidgetStructureFingerprint = structFP
            } else if pendingWidgetReload == nil {
                let work = DispatchWorkItem { [weak self] in
                    Task { @MainActor in
                        guard let self else { return }
                        self.pendingWidgetReload = nil
                        self.lastWidgetFingerprint = "\(self.sortMode.rawValue)|" + self.widgetFingerprint(for: self.devices)
                        self.lastWidgetStructureFingerprint = "\(self.sortMode.rawValue)|" + self.widgetStructureFingerprint(for: self.devices)
                        self.performWidgetReload(reason: "deferred-level")
                    }
                }
                pendingWidgetReload = work
                DispatchQueue.main.asyncAfter(deadline: .now() + (minorWidgetReloadInterval - elapsed), execute: work)
            }
        }
    }

    private func performWidgetReload(reason: String) {
        pendingWidgetReload?.cancel()
        pendingWidgetReload = nil
        lastWidgetReloadDate = Date()
        widgetReloadLog.append("[\(ISO8601DateFormatter().string(from: Date()))] \(reason)")
        if widgetReloadLog.count > 40 { widgetReloadLog.removeFirst(widgetReloadLog.count - 40) }
        WidgetReloadLogBox.shared.set(widgetReloadLog)
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func widgetStructureFingerprint(for list: [BatteryDevice]) -> String {
        list.filter { !$0.isHidden }
            .sorted { $0.id < $1.id }
            .map { d in
                let ap = d.airPods.map { "\($0.leftLevel != nil),\($0.rightLevel != nil),\($0.caseLevel != nil),\($0.anyCharging)" } ?? ""
                let lowBucket = d.batteryLevel <= 10 ? 2 : (d.batteryLevel <= 20 ? 1 : 0)
                return "\(d.id):\(d.displayName):\(d.isCharging):\(d.isPluggedIn):\(d.isLowPowerMode):\(d.isStale):\(d.symbolName):\(lowBucket):\(ap)"
            }
            .joined(separator: "|")
    }

    // MARK: - Device Mutations

    public func updateDevice(_ updated: BatteryDevice) {
        if let idx = devices.firstIndex(where: { $0.id == updated.id }) {
            devices[idx] = updated
        } else {
            devices.append(updated)
        }
        afterDevicesChanged()
    }

    public func deleteDevice(id: String) {
        if id.hasPrefix("ble-") {
            CoreBluetoothCollector.shared.forgetTrackedPeripheral(uuidString: String(id.dropFirst(4)))
        }
        devices.removeAll { $0.id == id }
        rules.removeAll { $0.deviceID == id }
        SharedKeychainStore.shared.saveNotificationRules(rules)
        afterDevicesChanged()
    }

    public func togglePin(deviceID: String) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }) else { return }
        devices[idx].isPinned.toggle()
        afterDevicesChanged()
    }

    public func toggleHidden(deviceID: String) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }) else { return }
        devices[idx].isHidden.toggle()
        afterDevicesChanged()
    }

    public func addCustomDevice(name: String, category: DeviceCategory, symbol: String, initialLevel: Int) {
        let id = "custom-\(UUID().uuidString.prefix(8).lowercased())"
        let dev = BatteryDevice(
            id: id,
            name: name,
            category: category,
            batteryLevel: min(max(initialLevel, 0), 100),
            source: .manual,
            managerDeviceID: localDeviceID,
            symbolName: symbol,
            lastUpdated: Date(),
            sortOrder: devices.count + 10
        )
        devices.append(dev)
        afterDevicesChanged()
    }

    public func updateManualLevel(deviceID: String, level: Int, isCharging: Bool) {
        guard let idx = devices.firstIndex(where: { $0.id == deviceID }) else { return }
        devices[idx].batteryLevel = min(max(level, 0), 100)
        devices[idx].isCharging = isCharging
        devices[idx].isPluggedIn = isCharging
        devices[idx].lastUpdated = Date()
        if isCharging { devices[idx].lastChargedDate = Date() }
        afterDevicesChanged()
        Task { _ = await SyncEngine.shared.sync(localDevices: devices, config: syncConfig) }
    }

    /// Splits an AirPods entry into a dedicated Earphones card and Case card.
    public func splitAirPodsDevice(_ parent: BatteryDevice) {
        guard let ap = parent.airPods else { return }
        let budsID = "\(parent.id)-buds"
        let caseID = "\(parent.id)-case"

        if !devices.contains(where: { $0.id == budsID }) {
            let budsLvl = [ap.leftLevel, ap.rightLevel].compactMap { $0 }.min() ?? parent.clampedLevel
            let budsDev = BatteryDevice(
                id: budsID,
                name: "耳机 — \(parent.displayName)",
                category: .airPods,
                batteryLevel: budsLvl,
                isCharging: ap.leftCharging || ap.rightCharging,
                airPods: AirPodsDetail(
                    leftLevel: ap.leftLevel,
                    rightLevel: ap.rightLevel,
                    caseLevel: nil,
                    leftCharging: ap.leftCharging,
                    rightCharging: ap.rightCharging
                ),
                source: parent.source,
                managerDeviceID: parent.managerDeviceID,
                symbolName: parent.symbolName,
                lastUpdated: parent.lastUpdated,
                parentDeviceID: parent.id
            )
            devices.append(budsDev)
        }

        if let c = ap.caseLevel, !devices.contains(where: { $0.id == caseID }) {
            let caseDev = BatteryDevice(
                id: caseID,
                name: "充电盒 — \(parent.displayName)",
                category: .airPods,
                batteryLevel: c,
                isCharging: ap.caseCharging,
                source: parent.source,
                managerDeviceID: parent.managerDeviceID,
                symbolName: "airpodspro.chargingcase.wireless.fill",
                lastUpdated: parent.lastUpdated,
                parentDeviceID: parent.id
            )
            devices.append(caseDev)
        }
        afterDevicesChanged()
    }

    // MARK: - Rules & Config Mutations

    public func rules(for deviceID: String) -> [NotificationRule] {
        rules.filter { $0.deviceID == deviceID }
    }

    public func saveRule(_ rule: NotificationRule) {
        if let idx = rules.firstIndex(where: { $0.id == rule.id }) {
            rules[idx] = rule
        } else {
            rules.append(rule)
        }
        SharedKeychainStore.shared.saveNotificationRules(rules)
        if rule.type == .scheduledDaily, let dev = devices.first(where: { $0.id == rule.deviceID }) {
            NotificationEngine.shared.scheduleDailyReminder(rule: rule, device: dev)
        }
    }

    public func deleteRule(id: String) {
        rules.removeAll { $0.id == id }
        NotificationEngine.shared.removeScheduledReminder(ruleID: id)
        SharedKeychainStore.shared.saveNotificationRules(rules)
    }

    public func saveSyncConfig(_ config: SyncConfig) {
        let portChanged = config.lanServerPort != syncConfig.lanServerPort
        syncConfig = config
        SharedKeychainStore.shared.saveSyncConfig(config)
        #if os(macOS)
        if portChanged {
            LANHubServer.shared.start(port: config.lanServerPort)
        }
        #endif
        if config.lanAutoDiscovery {
            LANDiscoveryClient.shared.startBrowsing()
        } else {
            LANDiscoveryClient.shared.stopBrowsing()
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    public func setSortMode(_ mode: DeviceSortMode) {
        sortMode = mode
        SharedKeychainStore.shared.saveSortMode(mode)
        afterDevicesChanged()
    }
}
