import Foundation
import WidgetKit
#if os(iOS)
import UIKit
#endif

/// Represents one visual battery ring / row in a Widget.
/// Regular devices map 1:1; connected AirPods automatically expand into Left / Right / Charging Case rings,
/// matching Apple's native Batteries widget.
public struct WidgetBatteryItem: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let sideBadgeSymbol: String?   // e.g. "l.circle.fill" or "r.circle.fill" matching Apple's Ⓛ / Ⓡ
    public let batteryLevel: Int
    public let isCharging: Bool
    public let isLowPowerMode: Bool
    public let symbolName: String
    public let subtitle: String?
    public let isStale: Bool

    public init(
        id: String,
        name: String,
        sideBadgeSymbol: String? = nil,
        batteryLevel: Int,
        isCharging: Bool,
        isLowPowerMode: Bool,
        symbolName: String,
        subtitle: String? = nil,
        isStale: Bool = false
    ) {
        self.id = id
        self.name = name
        self.sideBadgeSymbol = sideBadgeSymbol
        self.batteryLevel = batteryLevel
        self.isCharging = isCharging
        self.isLowPowerMode = isLowPowerMode
        self.symbolName = symbolName
        self.subtitle = subtitle
        self.isStale = isStale
    }

    public var clampedLevel: Int { min(max(batteryLevel, 0), 100) }
    public var levelFraction: Double { batteryLevel >= 0 ? Double(clampedLevel) / 100.0 : 0 }
}

public struct VoltGridWidgetEntry: TimelineEntry {
    public let date: Date
    public let devices: [BatteryDevice]
    public let pageIndex: Int

    public init(date: Date = Date(), devices: [BatteryDevice], pageIndex: Int = 0) {
        self.date = date
        self.devices = devices
        self.pageIndex = pageIndex
    }

    /// Expands AirPods into separate active Left / Right / Case items just like Apple's native Batteries widget.
    public var displayItems: [WidgetBatteryItem] {
        var out: [WidgetBatteryItem] = []
        let manuallySplitParents = Set(devices.compactMap(\.parentDeviceID))

        for dev in devices {
            if let ap = dev.airPods, dev.parentDeviceID == nil, !manuallySplitParents.contains(dev.id) {
                let modelLow = dev.modelIdentifier?.lowercased() ?? ""
                let proModels: Set<String> = ["0x200e", "0x0e20", "0x2014", "0x1420", "0x2024", "0x2420", "0x2027", "0x2720"]
                let gen3Models: Set<String> = ["0x2013", "0x1320", "0x2019", "0x1920", "0x201b", "0x1b20"]
                let isPro = dev.symbolName.contains("pro") || proModels.contains(modelLow)
                let isGen3 = dev.symbolName.contains("gen3") || gen3Models.contains(modelLow)

                let leftSym = isPro ? "airpodpro.left" : (isGen3 ? "airpod.gen3.left" : "airpod.left")
                let rightSym = isPro ? "airpodpro.right" : (isGen3 ? "airpod.gen3.right" : "airpod.right")
                let pairSym = isPro ? "airpodspro" : (isGen3 ? "airpods.gen3" : "airpods")
                let caseSym = isPro ? "airpodspro.chargingcase.wireless.fill" : (isGen3 ? "airpods.gen3.chargingcase.wireless.fill" : "airpods.chargingcase.fill")

                var addedPart = false
                let hasLeft = (ap.leftLevel ?? -1) >= 0
                let hasRight = (ap.rightLevel ?? -1) >= 0

                if hasLeft && hasRight {
                    let l = ap.leftLevel!
                    let r = ap.rightLevel!
                    // Match Apple's native Batteries widget: only combine into 1 pair when charging state matches AND levels are within 5%
                    if ap.leftCharging == ap.rightCharging && abs(l - r) <= 5 {
                        out.append(WidgetBatteryItem(
                            id: "\(dev.id)-LR",
                            name: dev.displayName,
                            batteryLevel: min(l, r),
                            isCharging: ap.leftCharging || ap.rightCharging,
                            isLowPowerMode: false,
                            symbolName: pairSym,
                            subtitle: dev.displayName
                        ))
                        addedPart = true
                    } else {
                        out.append(WidgetBatteryItem(
                            id: "\(dev.id)-L",
                            name: dev.displayName,
                            sideBadgeSymbol: "l.circle.fill",
                            batteryLevel: l,
                            isCharging: ap.leftCharging,
                            isLowPowerMode: false,
                            symbolName: leftSym,
                            subtitle: dev.displayName
                        ))
                        out.append(WidgetBatteryItem(
                            id: "\(dev.id)-R",
                            name: dev.displayName,
                            sideBadgeSymbol: "r.circle.fill",
                            batteryLevel: r,
                            isCharging: ap.rightCharging,
                            isLowPowerMode: false,
                            symbolName: rightSym,
                            subtitle: dev.displayName
                        ))
                        addedPart = true
                    }
                } else if hasLeft {
                    out.append(WidgetBatteryItem(
                        id: "\(dev.id)-L",
                        name: dev.displayName,
                        sideBadgeSymbol: "l.circle.fill",
                        batteryLevel: ap.leftLevel!,
                        isCharging: ap.leftCharging,
                        isLowPowerMode: false,
                        symbolName: leftSym,
                        subtitle: dev.displayName
                    ))
                    addedPart = true
                } else if hasRight {
                    out.append(WidgetBatteryItem(
                        id: "\(dev.id)-R",
                        name: dev.displayName,
                        sideBadgeSymbol: "r.circle.fill",
                        batteryLevel: ap.rightLevel!,
                        isCharging: ap.rightCharging,
                        isLowPowerMode: false,
                        symbolName: rightSym,
                        subtitle: dev.displayName
                    ))
                    addedPart = true
                }

                let caseIsFresh: Bool = {
                    if let ts = ap.caseLastUpdated {
                        return Date().timeIntervalSince(ts) <= 60
                    }
                    return Date().timeIntervalSince(dev.lastUpdated) <= 60 && ap.lidOpen
                }()
                if let caseLvl = ap.caseLevel, caseLvl >= 0, caseIsFresh {
                    out.append(WidgetBatteryItem(
                        id: "\(dev.id)-C",
                        name: "\(dev.displayName) 充电盒",
                        batteryLevel: caseLvl,
                        isCharging: ap.caseCharging,
                        isLowPowerMode: false,
                        symbolName: caseSym,
                        subtitle: dev.displayName
                    ))
                    addedPart = true
                }
                if addedPart { continue }
            }

            out.append(WidgetBatteryItem(
                id: dev.id,
                name: dev.displayName,
                batteryLevel: dev.batteryLevel,
                isCharging: dev.isCharging,
                isLowPowerMode: dev.isLowPowerMode,
                symbolName: dev.symbolName,
                subtitle: dev.source.label,
                isStale: dev.isStale
            ))
        }
        return out
    }

    public static var sampleDevices: [BatteryDevice] {
        [
            BatteryDevice(
                id: "sample-mac",
                name: "MacBook Pro",
                category: .mac,
                batteryLevel: 100,
                source: .localMac,
                symbolName: "laptopcomputer"
            ),
            BatteryDevice(
                id: "sample-iphone1",
                name: "iPhone 16 Pro",
                category: .iPhone,
                batteryLevel: 80,
                source: .mobileDeviceUSB,
                symbolName: "iphone"
            ),
            BatteryDevice(
                id: "sample-iphone2",
                name: "iPhone",
                category: .iPhone,
                batteryLevel: 92,
                source: .mobileDeviceUSB,
                symbolName: "iphone"
            ),
            BatteryDevice(
                id: "sample-airpods",
                name: "AirPods",
                category: .airPods,
                batteryLevel: 100,
                airPods: AirPodsDetail(leftLevel: nil, rightLevel: 100, caseLevel: 81),
                source: .spBluetooth,
                symbolName: "airpods.gen3"
            )
        ]
    }
}

public enum WidgetDataLoader {
    public static func loadCachedDevices(
        selectedIDs: [String]? = nil,
        hideOfflineAccessories: Bool = true
    ) -> [BatteryDevice] {
        let snap = SharedKeychainStore.shared.loadSnapshot()
        let cached = snap?.devices ?? []
        let mode = snap?.sortMode ?? SharedKeychainStore.shared.loadSortMode()
        return filterAndSort(
            cached,
            sortMode: mode,
            selectedIDs: selectedIDs,
            hideOfflineAccessories: hideOfflineAccessories
        )
    }

    public static func loadLiveDevices(
        selectedIDs: [String]? = nil,
        hideOfflineAccessories: Bool = true
    ) async -> [BatteryDevice] {
        let cfg = SharedKeychainStore.shared.loadSyncConfig()
        let cachedSnap = SharedKeychainStore.shared.loadSnapshot()
        var current = cachedSnap?.devices ?? []
        var sortMode = cachedSnap?.sortMode ?? SharedKeychainStore.shared.loadSortMode()

        if let remoteSnap = await SyncEngine.shared.fetchLatestSnapshotForWidget(config: cfg), !remoteSnap.devices.isEmpty {
            // Authoritative snapshot from Mac Hub / Cloud prevents stale deleted/charging items
            current = SyncEngine.deduplicate(remoteSnap.devices)
            if let remoteMode = remoteSnap.sortMode {
                sortMode = remoteMode
            }
        }

        // On iOS, overlay fresh local device battery reading on top of remote snapshot
        #if os(iOS)
        let localIOS = await MainActor.run { () -> BatteryDevice in
            UIDevice.current.isBatteryMonitoringEnabled = true
            let raw = UIDevice.current.batteryLevel
            let lvl = raw >= 0 ? Int(round(raw * 100)) : -1
            let state = UIDevice.current.batteryState
            let isPad = UIDevice.current.userInterfaceIdiom == .pad
            return BatteryDevice(
                id: SharedKeychainStore.shared.localDeviceID,
                name: UIDevice.current.name,
                category: isPad ? .iPad : .iPhone,
                batteryLevel: lvl,
                isCharging: state == .charging,
                isPluggedIn: state == .charging || state == .full,
                isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                source: .localIOS,
                symbolName: isPad ? "ipad" : "iphone",
                lastUpdated: Date(),
                isPinned: true,
                sortOrder: 0
            )
        }
        if localIOS.batteryLevel >= 0 {
            current = SyncEngine.mergeDevices(local: current, remote: [localIOS])
        }
        #endif

        SharedKeychainStore.shared.saveSnapshot(VoltGridSnapshot(updatedAt: Date(), devices: current, sortMode: sortMode))
        return filterAndSort(
            current,
            sortMode: sortMode,
            selectedIDs: selectedIDs,
            hideOfflineAccessories: hideOfflineAccessories
        )
    }

    private static func isLocalHostDevice(_ dev: BatteryDevice, localID: String) -> Bool {
        if dev.id == localID { return true }
        #if os(macOS)
        return dev.source == .localMac
        #else
        return dev.source == .localIOS
        #endif
    }

    private static func filterAndSort(
        _ list: [BatteryDevice],
        sortMode: DeviceSortMode,
        selectedIDs: [String]? = nil,
        hideOfflineAccessories: Bool = true
    ) -> [BatteryDevice] {
        let localID = SharedKeychainStore.shared.localDeviceID
        let explicitOrder = (selectedIDs?.isEmpty == false) ? selectedIDs! : nil
        let explicitSet = explicitOrder.map(Set.init)

        let filtered = list.filter { dev in
            if let explicitSet {
                return explicitSet.contains(dev.id)
            }
            if dev.isHidden { return false }
            if hideOfflineAccessories {
                let isAccessory = dev.category == .airPods || dev.category == .bluetooth || dev.category == .appleAccessory
                if isAccessory && Date().timeIntervalSince(dev.lastUpdated) > 15 * 60 {
                    return false
                }
            }
            return true
        }

        if let explicitOrder {
            let rank = Dictionary(uniqueKeysWithValues: explicitOrder.enumerated().map { ($1, $0) })
            return filtered.sorted { (rank[$0.id] ?? Int.max) < (rank[$1.id] ?? Int.max) }
        }

        return filtered.sorted { a, b in
            switch sortMode {
            case .custom:
                if a.isPinned != b.isPinned { return a.isPinned && !b.isPinned }
                if a.sortOrder != b.sortOrder { return a.sortOrder < b.sortOrder }
                let aLocal = isLocalHostDevice(a, localID: localID)
                let bLocal = isLocalHostDevice(b, localID: localID)
                if aLocal != bLocal { return aLocal && !bLocal }
                return a.displayName.localizedCompare(b.displayName) == .orderedAscending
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
}

public struct VoltGridTimelineProvider: TimelineProvider {
    public func placeholder(in context: Context) -> VoltGridWidgetEntry {
        VoltGridWidgetEntry(date: Date(), devices: VoltGridWidgetEntry.sampleDevices, pageIndex: 0)
    }

    public func getSnapshot(in context: Context, completion: @escaping (VoltGridWidgetEntry) -> Void) {
        let devs = WidgetDataLoader.loadCachedDevices()
        let list = devs.isEmpty && context.isPreview ? VoltGridWidgetEntry.sampleDevices : devs
        completion(VoltGridWidgetEntry(date: Date(), devices: list, pageIndex: SharedKeychainStore.shared.loadWidgetPage()))
    }

    public func getTimeline(in context: Context, completion: @escaping (Timeline<VoltGridWidgetEntry>) -> Void) {
        Task {
            let live = await WidgetDataLoader.loadLiveDevices()
            let list = live.isEmpty ? WidgetDataLoader.loadCachedDevices() : live
            let page = SharedKeychainStore.shared.loadWidgetPage()
            let entry = VoltGridWidgetEntry(date: Date(), devices: list, pageIndex: page)
            // Fallback periodic refresh every 15 min (budget friendly); real-time changes are pushed by the app via WidgetCenter.reloadAllTimelines()
            let nextRefresh = Date(timeIntervalSinceNow: 15 * 60)
            completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
        }
    }
}

public struct VoltGridMultiIntentProvider: AppIntentTimelineProvider {
    public typealias Entry = VoltGridWidgetEntry
    public typealias Intent = SelectDevicesWidgetIntent

    public func placeholder(in context: Context) -> VoltGridWidgetEntry {
        VoltGridWidgetEntry(date: Date(), devices: VoltGridWidgetEntry.sampleDevices, pageIndex: 0)
    }

    public func snapshot(for configuration: SelectDevicesWidgetIntent, in context: Context) async -> VoltGridWidgetEntry {
        let selectedIDs = configuration.selectedDevices?.map(\.id)
        let devs = WidgetDataLoader.loadCachedDevices(
            selectedIDs: selectedIDs,
            hideOfflineAccessories: configuration.hideOfflineAccessories
        )
        let list = devs.isEmpty && context.isPreview ? VoltGridWidgetEntry.sampleDevices : devs
        return VoltGridWidgetEntry(date: Date(), devices: list, pageIndex: SharedKeychainStore.shared.loadWidgetPage())
    }

    public func timeline(for configuration: SelectDevicesWidgetIntent, in context: Context) async -> Timeline<VoltGridWidgetEntry> {
        let selectedIDs = configuration.selectedDevices?.map(\.id)
        let live = await WidgetDataLoader.loadLiveDevices(
            selectedIDs: selectedIDs,
            hideOfflineAccessories: configuration.hideOfflineAccessories
        )
        let list = live.isEmpty
            ? WidgetDataLoader.loadCachedDevices(
                selectedIDs: selectedIDs,
                hideOfflineAccessories: configuration.hideOfflineAccessories
            )
            : live
        let page = SharedKeychainStore.shared.loadWidgetPage()
        let entry = VoltGridWidgetEntry(date: Date(), devices: list, pageIndex: page)
        let nextRefresh = Date(timeIntervalSinceNow: 15 * 60)
        return Timeline(entries: [entry], policy: .after(nextRefresh))
    }
}

public struct VoltGridFocusIntentProvider: AppIntentTimelineProvider {
    public typealias Entry = VoltGridWidgetEntry
    public typealias Intent = SelectFocusDeviceIntent

    public func placeholder(in context: Context) -> VoltGridWidgetEntry {
        VoltGridWidgetEntry(date: Date(), devices: VoltGridWidgetEntry.sampleDevices, pageIndex: 0)
    }

    public func snapshot(for configuration: SelectFocusDeviceIntent, in context: Context) async -> VoltGridWidgetEntry {
        let selectedIDs = configuration.targetDevice.map { [$0.id] }
        let devs = WidgetDataLoader.loadCachedDevices(selectedIDs: selectedIDs, hideOfflineAccessories: false)
        let list = devs.isEmpty && context.isPreview ? VoltGridWidgetEntry.sampleDevices : devs
        return VoltGridWidgetEntry(date: Date(), devices: list, pageIndex: 0)
    }

    public func timeline(for configuration: SelectFocusDeviceIntent, in context: Context) async -> Timeline<VoltGridWidgetEntry> {
        let selectedIDs = configuration.targetDevice.map { [$0.id] }
        let live = await WidgetDataLoader.loadLiveDevices(selectedIDs: selectedIDs, hideOfflineAccessories: false)
        let list = live.isEmpty
            ? WidgetDataLoader.loadCachedDevices(selectedIDs: selectedIDs, hideOfflineAccessories: false)
            : live
        let entry = VoltGridWidgetEntry(date: Date(), devices: list, pageIndex: 0)
        let nextRefresh = Date(timeIntervalSinceNow: 15 * 60)
        return Timeline(entries: [entry], policy: .after(nextRefresh))
    }
}
