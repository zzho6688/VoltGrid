#if os(macOS)
import Foundation
import Darwin

/// Dynamically loads Apple's private `MobileDevice.framework` via `dlopen` to read 1%-exact
/// battery levels & charging status of paired iPhone / iPad devices over USB and CoreDevice Wi-Fi (RemoteXPC / USBMux).
/// Zero third-party binaries required; gracefully becomes a no-op if unavailable.
public final class MacMobileDeviceCollector {
    public static let shared = MacMobileDeviceCollector()

    private typealias AMDCreateDeviceListFn = @convention(c) () -> Unmanaged<CFArray>?
    private typealias AMDeviceGetInterfaceTypeFn = @convention(c) (UnsafeRawPointer) -> Int32
    private typealias AMDeviceConnectFn = @convention(c) (UnsafeRawPointer) -> Int32
    private typealias AMDeviceIsPairedFn = @convention(c) (UnsafeRawPointer) -> Int32
    private typealias AMDeviceValidatePairingFn = @convention(c) (UnsafeRawPointer) -> Int32
    private typealias AMDeviceStartSessionFn = @convention(c) (UnsafeRawPointer) -> Int32
    private typealias AMDeviceStopSessionFn = @convention(c) (UnsafeRawPointer) -> Int32
    private typealias AMDeviceDisconnectFn = @convention(c) (UnsafeRawPointer) -> Int32
    private typealias AMDeviceCopyValueFn = @convention(c) (UnsafeRawPointer, CFString?, CFString?) -> Unmanaged<CFTypeRef>?
    private typealias AMDeviceCopyDeviceIdentifierFn = @convention(c) (UnsafeRawPointer) -> Unmanaged<CFString>?

    private struct CallbackInfo {
        var device: UnsafeRawPointer
        var message: UInt32
    }
    private typealias NotificationCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void
    private typealias AMDeviceNotificationSubscribeWithOptionsFn = @convention(c) (
        NotificationCallback,
        UInt32,
        UInt32,
        UnsafeMutableRawPointer?,
        UnsafeMutablePointer<UnsafeMutableRawPointer?>?,
        CFDictionary?
    ) -> Int32
    private typealias AMDeviceNotificationUnsubscribeFn = @convention(c) (UnsafeMutableRawPointer) -> Int32

    private var handle: UnsafeMutableRawPointer?
    private var createDeviceList: AMDCreateDeviceListFn?
    private var getInterfaceType: AMDeviceGetInterfaceTypeFn?
    private var connectFn: AMDeviceConnectFn?
    private var isPairedFn: AMDeviceIsPairedFn?
    private var validatePairingFn: AMDeviceValidatePairingFn?
    private var startSessionFn: AMDeviceStartSessionFn?
    private var stopSessionFn: AMDeviceStopSessionFn?
    private var disconnectFn: AMDeviceDisconnectFn?
    private var copyValueFn: AMDeviceCopyValueFn?
    private var copyUDIDFn: AMDeviceCopyDeviceIdentifierFn?
    private var subscribeWithOptionsFn: AMDeviceNotificationSubscribeWithOptionsFn?
    private var unsubscribeFn: AMDeviceNotificationUnsubscribeFn?

    private let lock = NSLock()
    /// Accessed exclusively on `workQueue` to avoid retain/release data races with `queryDevice`.
    private var knownPointers: [UInt: UnsafeRawPointer] = [:]
    private var pointerToDeviceID: [UInt: String] = [:]
    private var deviceIDToPointerKey: [String: UInt] = [:]
    private var failureCounts: [UInt: Int] = [:]

    private var subscriptionHandle: UnsafeMutableRawPointer?
    private var startedSubscription = false
    private let workQueue = DispatchQueue(label: "com.voltgrid.mobiledevice", qos: .utility)

    public var onDeviceUpdated: ((BatteryDevice) -> Void)?
    public var onDeviceDisconnected: ((String) -> Void)?
    public private(set) var debugLogs: [String] = []

    private func log(_ msg: String) {
        let ts = ISO8601DateFormatter().string(from: Date())
        lock.lock()
        debugLogs.append("[\(ts)] \(msg)")
        if debugLogs.count > 80 { debugLogs.removeFirst(debugLogs.count - 80) }
        lock.unlock()
    }

    private init() {
        loadFramework()
    }

    private func loadFramework() {
        let paths = [
            "/System/Library/PrivateFrameworks/MobileDevice.framework/MobileDevice",
            "/Library/Apple/System/Library/PrivateFrameworks/MobileDevice.framework/MobileDevice"
        ]
        for path in paths {
            if let h = dlopen(path, RTLD_LAZY) {
                handle = h
                break
            }
        }
        guard let h = handle else { return }
        func sym<T>(_ name: String, as type: T.Type) -> T? {
            guard let p = dlsym(h, name) else { return nil }
            return unsafeBitCast(p, to: type)
        }
        createDeviceList = sym("AMDCreateDeviceList", as: AMDCreateDeviceListFn.self)
        getInterfaceType = sym("AMDeviceGetInterfaceType", as: AMDeviceGetInterfaceTypeFn.self)
        connectFn = sym("AMDeviceConnect", as: AMDeviceConnectFn.self)
        isPairedFn = sym("AMDeviceIsPaired", as: AMDeviceIsPairedFn.self)
        validatePairingFn = sym("AMDeviceValidatePairing", as: AMDeviceValidatePairingFn.self)
        startSessionFn = sym("AMDeviceStartSession", as: AMDeviceStartSessionFn.self)
        stopSessionFn = sym("AMDeviceStopSession", as: AMDeviceStopSessionFn.self)
        disconnectFn = sym("AMDeviceDisconnect", as: AMDeviceDisconnectFn.self)
        copyValueFn = sym("AMDeviceCopyValue", as: AMDeviceCopyValueFn.self)
        copyUDIDFn = sym("AMDeviceCopyDeviceIdentifier", as: AMDeviceCopyDeviceIdentifierFn.self)
        subscribeWithOptionsFn = sym("AMDeviceNotificationSubscribeWithOptions", as: AMDeviceNotificationSubscribeWithOptionsFn.self)
        unsubscribeFn = sym("AMDeviceNotificationUnsubscribe", as: AMDeviceNotificationUnsubscribeFn.self)
    }

    public func startMonitoring(managerID: String, managerName: String) {
        guard !startedSubscription, let subscribe = subscribeWithOptionsFn else { return }
        startedSubscription = true

        // Enable BOTH USBMux and RemoteXPC (CoreDevice iOS 17+ wireless tunnel discovery)
        let options: [String: Any] = [
            "NotificationOptionSearchForPairedDevices": true,
            "NotificationOptionSearchForWiFiPairableDevices": true,
            "NotificationOptionEnableUSBMux": true,
            "NotificationOptionEnableRemoteXPC": true
        ]
        var ref: UnsafeMutableRawPointer?
        let cb: NotificationCallback = { infoPtr, _ in
            guard let infoPtr else { return }
            let info = infoPtr.assumingMemoryBound(to: CallbackInfo.self).pointee
            let devPtr = info.device
            let key = UInt(bitPattern: devPtr)
            let msg = info.message
            let iface = MacMobileDeviceCollector.shared.getInterfaceType?(devPtr) ?? -1
            MacMobileDeviceCollector.shared.log("event msg=\(msg) iface=\(iface) ptr=\(key)")

            if msg == 1 {
                // Retain synchronously on callback thread before handing off to workQueue
                _ = Unmanaged<AnyObject>.fromOpaque(devPtr).retain()
                MacMobileDeviceCollector.shared.workQueue.async {
                    let collector = MacMobileDeviceCollector.shared
                    if collector.knownPointers[key] != nil {
                        // Already tracked under this exact pointer; balance the extra retain
                        Unmanaged<AnyObject>.fromOpaque(devPtr).release()
                    } else {
                        collector.knownPointers[key] = devPtr
                    }
                    collector.failureCounts[key] = 0

                    if let dev = collector.queryDevice(
                        devPtr,
                        managerID: SharedKeychainStore.shared.localDeviceID,
                        managerName: Host.current().localizedName ?? "Mac"
                    ) {
                        if let prevKey = collector.deviceIDToPointerKey[dev.id], prevKey != key {
                            collector.releaseStoredPointer(forKey: prevKey)
                        }
                        collector.pointerToDeviceID[key] = dev.id
                        collector.deviceIDToPointerKey[dev.id] = key
                        collector.onDeviceUpdated?(dev)
                    }
                }
            } else if msg == 2 || msg == 3 {
                MacMobileDeviceCollector.shared.workQueue.async {
                    let collector = MacMobileDeviceCollector.shared
                    let disconnectedID = collector.pointerToDeviceID[key]
                    collector.releaseStoredPointer(forKey: key)
                    if iface == 1, let disconnectedID {
                        collector.onDeviceDisconnected?(disconnectedID)
                    }
                }
            }
        }

        let rc = subscribe(cb, 0, 0, nil, &ref, options as CFDictionary)
        subscriptionHandle = ref
        log("subscribed RemoteXPC+USBMux rc=\(rc)")
    }

    /// Re-establishes RemoteXPC + USBMux subscription after macOS wakes from sleep.
    public func resubscribe(managerID: String, managerName: String) {
        DispatchQueue.main.async {
            if let sub = self.subscriptionHandle {
                _ = self.unsubscribeFn?(sub)
                self.subscriptionHandle = nil
            }
            self.workQueue.async {
                let keys = Array(self.knownPointers.keys)
                for k in keys {
                    self.releaseStoredPointer(forKey: k)
                }
            }
            self.startedSubscription = false
            self.startMonitoring(managerID: managerID, managerName: managerName)
        }
    }

    /// Must be called on `workQueue`.
    private func releaseStoredPointer(forKey key: UInt) {
        if let devID = pointerToDeviceID.removeValue(forKey: key),
           deviceIDToPointerKey[devID] == key {
            deviceIDToPointerKey.removeValue(forKey: devID)
        }
        failureCounts.removeValue(forKey: key)
        if let old = knownPointers.removeValue(forKey: key) {
            Unmanaged<AnyObject>.fromOpaque(old).release()
        }
    }

    public func pollDevices(managerID: String, managerName: String) async -> [BatteryDevice] {
        await withCheckedContinuation { cont in
            workQueue.async {
                var collected: [String: BatteryDevice] = [:]

                // 1. Query USB devices via AMDCreateDeviceList
                if let listFn = self.createDeviceList,
                   let arr = listFn()?.takeRetainedValue() {
                    let count = CFArrayGetCount(arr)
                    for i in 0..<count {
                        if let raw = CFArrayGetValueAtIndex(arr, i),
                           let dev = self.queryDevice(raw, managerID: managerID, managerName: managerName) {
                            collected[dev.id] = dev
                        }
                    }
                }

                // 2. Query subscribed RemoteXPC Wi-Fi / USB devices
                let snapshot = Array(self.knownPointers)
                for (key, ptr) in snapshot {
                    if let dev = self.queryDevice(ptr, managerID: managerID, managerName: managerName) {
                        self.failureCounts[key] = 0
                        self.pointerToDeviceID[key] = dev.id
                        self.deviceIDToPointerKey[dev.id] = key
                        // Prefer USB reading if both USB and Wi-Fi pointers exist simultaneously
                        if let existing = collected[dev.id], existing.source == .mobileDeviceUSB && dev.source != .mobileDeviceUSB {
                            continue
                        }
                        collected[dev.id] = dev
                    } else {
                        let fails = (self.failureCounts[key] ?? 0) + 1
                        self.failureCounts[key] = fails
                        if fails >= 4 {
                            self.log("evicting stale device ptr=\(key) after \(fails) failed polls")
                            self.releaseStoredPointer(forKey: key)
                        }
                    }
                }

                cont.resume(returning: Array(collected.values))
            }
        }
    }

    private func queryDevice(_ dev: UnsafeRawPointer, managerID: String, managerName: String) -> BatteryDevice? {
        guard let connect = connectFn,
              let isPaired = isPairedFn,
              let validate = validatePairingFn,
              let startSession = startSessionFn,
              let stopSession = stopSessionFn,
              let disconnect = disconnectFn,
              let copyValue = copyValueFn else {
            return nil
        }

        let iface = getInterfaceType?(dev) ?? 1 // 1 = USB, 2 = Wi-Fi / RemoteXPC
        let connRC = connect(dev)
        guard connRC == 0 else {
            log("queryDevice iface=\(iface) connect failed rc=\(connRC)")
            return nil
        }
        defer { _ = disconnect(dev) }

        let paired = isPaired(dev)
        let valRC = validate(dev)
        let sessRC = startSession(dev)
        guard paired != 0, valRC == 0, sessRC == 0 else {
            log("queryDevice iface=\(iface) paired=\(paired) val=\(valRC) sess=\(sessRC)")
            return nil
        }
        defer { _ = stopSession(dev) }

        let udid = (copyUDIDFn?(dev)?.takeRetainedValue() as String?)
            ?? (copyValue(dev, nil, "UniqueDeviceID" as CFString)?.takeRetainedValue() as? String)
            ?? UUID().uuidString

        let name = (copyValue(dev, nil, "DeviceName" as CFString)?.takeRetainedValue() as? String) ?? "iOS 设备"
        let deviceClass = (copyValue(dev, nil, "DeviceClass" as CFString)?.takeRetainedValue() as? String) ?? "iPhone"
        let productType = copyValue(dev, nil, "ProductType" as CFString)?.takeRetainedValue() as? String

        guard let batteryDict = copyValue(dev, "com.apple.mobile.battery" as CFString, nil)?.takeRetainedValue() as? [String: Any],
              let capacity = (batteryDict["BatteryCurrentCapacity"] as? NSNumber)?.intValue else {
            log("queryDevice \(name) iface=\(iface) missing batteryDict")
            return nil
        }

        let isCharging = ((batteryDict["BatteryIsCharging"] as? NSNumber)?.boolValue)
            ?? (batteryDict["BatteryIsCharging"] as? Bool)
            ?? false
        let externalConnected = ((batteryDict["ExternalConnected"] as? NSNumber)?.boolValue)
            ?? (batteryDict["ExternalConnected"] as? Bool)
            ?? isCharging
        let fullyCharged = ((batteryDict["FullyCharged"] as? NSNumber)?.boolValue)
            ?? (batteryDict["FullyCharged"] as? Bool)
            ?? false
        log("queryDevice OK name=\(name) iface=\(iface) cap=\(capacity) chg=\(isCharging) ext=\(externalConnected) full=\(fullyCharged)")

        let isIPad = deviceClass.lowercased().contains("ipad")
        let category: DeviceCategory = isIPad ? .iPad : .iPhone
        let symbol = isIPad ? "ipad" : "iphone"
        let source: BatteryDataSource = (iface == 1) ? .mobileDeviceUSB : .mobileDeviceWiFi

        let powerDesc: String
        if isCharging {
            powerDesc = (iface == 1) ? "USB 充电中" : "无线同步 · 充电中"
        } else if externalConnected {
            powerDesc = fullyCharged ? "已充满（外接电源）" : "外接电源"
        } else {
            powerDesc = (iface == 1) ? "USB 已连接" : "Wi-Fi 无线直读"
        }

        let health = BatteryHealthMetrics(
            isFullyCharged: fullyCharged,
            powerSourceDescription: powerDesc
        )

        return BatteryDevice(
            id: "ios-udid-\(udid)",
            name: name,
            category: category,
            batteryLevel: capacity,
            isCharging: isCharging,
            isPluggedIn: externalConnected,
            health: health,
            source: source,
            managerDeviceID: managerID,
            managerDeviceName: managerName,
            modelIdentifier: productType,
            symbolName: symbol,
            lastUpdated: Date(),
            lastChargedDate: (isCharging || externalConnected) ? Date() : nil,
            isPinned: true,
            sortOrder: 0
        )
    }
}
#endif
