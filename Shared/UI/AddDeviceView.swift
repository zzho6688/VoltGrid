import SwiftUI

public struct AddDeviceView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var hub: BatteryHubManager

    @State private var selectedTab = 0
    @State private var isScanningBLE = false
    @State private var customName = ""
    @State private var customCategory: DeviceCategory = .custom
    @State private var customSymbol = "car.side.fill"
    @State private var customLevel: Double = 80

    public init(hub: BatteryHubManager) {
        self.hub = hub
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("添加方式", selection: $selectedTab) {
                    Text("蓝牙 / AirPods").tag(0)
                    Text("局域网 / API").tag(1)
                    Text("自定义设备").tag(2)
                }
                .pickerStyle(.segmented)
                .padding()

                TabView(selection: $selectedTab) {
                    bleTab.tag(0)
                    lanTab.tag(1)
                    customTab.tag(2)
                }
                #if os(iOS)
                .tabViewStyle(.page(indexDisplayMode: .never))
                #endif
            }
            .navigationTitle("添加设备")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        CoreBluetoothCollector.shared.stopScan()
                        dismiss()
                    }
                }
            }
        }
        .frame(minWidth: 500, idealWidth: 540, minHeight: 500, idealHeight: 540)
    }

    private var bleTab: some View {
        List {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("扫描附近蓝牙电池设备与开盖 AirPods")
                            .font(.subheadline.weight(.medium))
                        Text("支持标准 BLE 电池服务 (0x180F) 与 Apple AirPods 广播 (0x004C)。已连接 Mac 的蓝牙设备也会在主界面自动出现。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(isScanningBLE ? "扫描中…" : "开始扫描") {
                        isScanningBLE = true
                        CoreBluetoothCollector.shared.startScan(duration: 12)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
                            isScanningBLE = false
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isScanningBLE)
                }
            }

            Section("已发现的附近 BLE 设备（\(hub.discoveredBLE.count)）") {
                if hub.discoveredBLE.isEmpty {
                    Text("点击「开始扫描」，并打开 AirPods 充电盒盖或将蓝牙设备保持连接/广播状态。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(hub.discoveredBLE) { item in
                        HStack {
                            Image(systemName: item.symbolName)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name)
                                    .font(.subheadline.weight(.medium))
                                Text("信号 \(item.rssi) dBm" + (item.batteryLevel.map { " · 电量 \($0)%" } ?? " · 点击「追踪」后读取"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("追踪") {
                                CoreBluetoothCollector.shared.connectAndRead(peripheralID: item.id)
                                if let lvl = item.batteryLevel {
                                    let dev = BatteryDevice(
                                        id: item.id.hasPrefix("ble-") ? item.id : "ble-\(item.id)",
                                        name: item.name,
                                        category: item.category,
                                        batteryLevel: lvl,
                                        airPods: item.airPods,
                                        source: item.airPods != nil ? .airPodsBLE : .coreBluetoothBLE,
                                        managerDeviceID: hub.localDeviceID,
                                        symbolName: item.symbolName
                                    )
                                    hub.updateDevice(dev)
                                }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
        }
    }

    private var lanTab: some View {
        List {
            Section("局域网自动发现（Bonjour）") {
                if hub.discoveredLAN.isEmpty {
                    Text("暂未发现其他局域网 Hub（_voltgrid._tcp）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(hub.discoveredLAN) { ep in
                        HStack {
                            Image(systemName: "desktopcomputer")
                            VStack(alignment: .leading) {
                                Text(ep.name)
                                    .font(.subheadline.weight(.medium))
                                Text(ep.baseURL)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }
                }
            }

            Section("iPhone 快捷指令零证书自动推送（免安装手机 App）") {
                let sampleHost: String = {
                    #if os(macOS)
                    return LANHubServer.localIPAddresses().first ?? "Your-Mac.local"
                    #else
                    return "你的Mac局域网IP"
                    #endif
                }()
                Text("在 iPhone「快捷指令 → 自动化」新建充电器已连接/已断开（开启立即运行）：先「获取电池状态」，再「获取 URL 内容」向下方地址 POST JSON 即可，完全不占手机签名槽位：")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                let shortcutURL = "http://\(sampleHost):\(String(hub.syncConfig.lanServerPort))/api/v1/report"
                Text(shortcutURL)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                let cmd = """
                curl -X POST \(shortcutURL) \\
                  -H "Content-Type: application/json" \\
                  -d '{"name":"My iPhone","batteryLevel":85,"isCharging":true,"category":"iPhone"}'
                """
                Text(cmd)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .padding(.vertical, 4)
            }
        }
    }

    private var customTab: some View {
        Form {
            Section("设备信息") {
                TextField("设备名称", text: $customName, prompt: Text("如：电动车、索尼相机、充电宝"))
                Picker("设备分类", selection: $customCategory) {
                    ForEach(DeviceCategory.allCases) { c in
                        Text(c.displayName).tag(c)
                    }
                }
                HStack {
                    Text("初始电量")
                    Spacer()
                    Text("\(Int(customLevel))%")
                        .font(.headline.monospacedDigit())
                }
                Slider(value: $customLevel, in: 0...100, step: 1)
            }

            Section("选择图标") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72))], spacing: 8) {
                    ForEach(SymbolCatalog.all, id: \.symbol) { item in
                        Button {
                            customSymbol = item.symbol
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: item.symbol)
                                Text(item.name)
                                    .font(.caption2)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(7)
                            .background(
                                customSymbol == item.symbol ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: 8)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Section {
                Button("添加自定义设备") {
                    let trimmed = customName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    hub.addCustomDevice(
                        name: trimmed,
                        category: customCategory,
                        symbol: customSymbol,
                        initialLevel: Int(customLevel)
                    )
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .formStyle(.grouped)
    }
}
