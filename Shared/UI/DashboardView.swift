import SwiftUI

public struct DashboardView: View {
    @Bindable var hub: BatteryHubManager
    @State private var selectedDeviceID: String? = nil
    @State private var showingAddDevice = false
    @State private var showingSettings = false

    public init(hub: BatteryHubManager = .shared) {
        self.hub = hub
    }

    private let columns = [
        GridItem(.adaptive(minimum: 175, maximum: 260), spacing: 14)
    ]

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    summaryHeader
                    categoryFilterBar

                    if hub.visibleDevices.isEmpty {
                        emptyStateView
                    } else {
                        LazyVGrid(columns: columns, spacing: 14) {
                            ForEach(hub.visibleDevices) { device in
                                NavigationLink(value: device.id) {
                                    DeviceCardView(device: device, ruleCount: hub.rules(for: device.id).count)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button {
                                        hub.togglePin(deviceID: device.id)
                                    } label: {
                                        Label(device.isPinned ? "取消置顶" : "置顶设备", systemImage: device.isPinned ? "pin.slash" : "pin")
                                    }
                                    Button {
                                        hub.toggleHidden(deviceID: device.id)
                                    } label: {
                                        Label(device.isHidden ? "取消隐藏" : "隐藏设备", systemImage: device.isHidden ? "eye" : "eye.slash")
                                    }
                                    if device.airPods != nil && device.parentDeviceID == nil {
                                        Button {
                                            hub.splitAirPodsDevice(device)
                                        } label: {
                                            Label("拆分耳机与充电盒卡片", systemImage: "rectangle.split.2x1")
                                        }
                                    }
                                    Divider()
                                    Button(role: .destructive) {
                                        hub.deleteDevice(id: device.id)
                                    } label: {
                                        Label("删除设备", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
                .padding()
            }
            .background(VoltTheme.pageBackground)
            .navigationTitle("VoltGrid 电量中心")
            .navigationDestination(for: String.self) { devID in
                DeviceDetailView(hub: hub, deviceID: devID)
            }
            .refreshable {
                await hub.refreshAll()
            }
            .toolbar {
                ToolbarItemGroup(placement: .automatic) {
                    Menu {
                        Picker("排序方式", selection: Binding(
                            get: { hub.sortMode },
                            set: { hub.setSortMode($0) }
                        )) {
                            ForEach(DeviceSortMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        Divider()
                        Toggle("显示隐藏设备", isOn: $hub.showHiddenDevices)
                    } label: {
                        Label("排序", systemImage: "arrow.up.arrow.down")
                    }

                    Button {
                        Task { await hub.refreshAll() }
                    } label: {
                        if hub.isRefreshing {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Label("刷新", systemImage: "arrow.clockwise")
                        }
                    }
                    .disabled(hub.isRefreshing)

                    Button {
                        showingAddDevice = true
                    } label: {
                        Label("添加设备", systemImage: "plus")
                    }

                    Button {
                        showingSettings = true
                    } label: {
                        Label("设置", systemImage: "gearshape")
                    }
                }
            }
            .sheet(isPresented: $showingAddDevice) {
                AddDeviceView(hub: hub)
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView(hub: hub)
            }
        }
    }

    private var summaryHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                statPill(
                    title: "已追踪",
                    value: "\(hub.visibleDevices.count)",
                    icon: "square.grid.2x2.fill",
                    color: .blue
                )
                statPill(
                    title: "充电中",
                    value: "\(hub.chargingCount)",
                    icon: "bolt.fill",
                    color: .green
                )
                statPill(
                    title: "低电量",
                    value: "\(hub.lowBatteryCount)",
                    icon: "exclamationmark.triangle.fill",
                    color: hub.lowBatteryCount > 0 ? .red : .secondary
                )
                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(syncDotColor)
                    .frame(width: 7, height: 7)
                Text(hub.syncStatus.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                #if os(macOS)
                if LANHubServer.shared.isRunning {
                    Text("LAN Hub :\(String(hub.syncConfig.lanServerPort))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                }
                #endif
            }
        }
        .padding(14)
        .background(VoltTheme.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var syncDotColor: Color {
        switch hub.syncStatus {
        case .idle: return .secondary
        case .syncing: return .blue
        case .success: return .green
        case .failed: return .orange
        }
    }

    private func statPill(title: String, value: String, icon: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 26, height: 26)
                .background(color.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.headline.monospacedDigit())
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var categoryFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(title: "全部", isSelected: hub.selectedCategory == nil) {
                    hub.selectedCategory = nil
                }
                ForEach(DeviceCategory.allCases) { cat in
                    if hub.devices.contains(where: { $0.category == cat && (hub.showHiddenDevices || !$0.isHidden) }) {
                        filterChip(title: cat.displayName, isSelected: hub.selectedCategory == cat) {
                            hub.selectedCategory = (hub.selectedCategory == cat ? nil : cat)
                        }
                    }
                }
            }
        }
    }

    private func filterChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    isSelected ? Color.accentColor : Color.primary.opacity(0.07),
                    in: Capsule()
                )
                .foregroundStyle(isSelected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "battery.100percent.bolt")
                .font(.system(size: 42))
                .foregroundStyle(.secondary)
            Text("暂无已发现的设备")
                .font(.headline)
            Text("点击右上角刷新或「+」扫描蓝牙/局域网设备，或开启跨设备同步。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("立即扫描刷新") {
                Task { await hub.refreshAll() }
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(40)
        .background(VoltTheme.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

public struct DeviceCardView: View {
    public let device: BatteryDevice
    public let ruleCount: Int

    public var body: some View {
        let accent = VoltTheme.batteryColor(
            level: device.batteryLevel,
            isCharging: device.isCharging,
            isLowPower: device.isLowPowerMode
        )

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                BatteryRingView(
                    level: device.batteryLevel,
                    isCharging: device.isCharging,
                    isLowPower: device.isLowPowerMode,
                    symbolName: device.symbolName,
                    size: 52,
                    lineWidth: 5.5
                )

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(device.batteryLevel >= 0 ? "\(device.clampedLevel)%" : "--")
                        .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(accent)

                    HStack(spacing: 4) {
                        if device.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                        if ruleCount > 0 {
                            Image(systemName: "bell.fill")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if device.isStale {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                        Text(device.relativeUpdateText)
                            .font(.caption2)
                            .foregroundStyle(device.isStale ? .orange : .secondary)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(device.displayName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)

                if let ap = device.airPods {
                    AirPodsMiniPillsView(detail: ap)
                } else if let health = device.health, health.powerWatts != nil || health.healthPercent != nil {
                    HStack(spacing: 6) {
                        if let w = health.powerWatts {
                            Text(String(format: "%+.1fW", w))
                                .font(.caption2.monospacedDigit().weight(.medium))
                                .foregroundStyle(w >= 0 ? .green : .secondary)
                        }
                        if let hp = health.healthPercent {
                            Text(String(format: "健康 %.0f%%", hp))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if let cycles = health.cycleCount {
                            Text("\(cycles) 循环")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                } else {
                    Text(device.source.label + (device.isCharging ? " · 充电中" : ""))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(VoltTheme.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(device.isHidden ? Color.orange.opacity(0.4) : Color.primary.opacity(0.06), lineWidth: 1)
        )
        .opacity(device.isHidden ? 0.65 : (device.isStale ? 0.78 : 1.0))
    }
}
