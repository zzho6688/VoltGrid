import SwiftUI
import Charts
import UniformTypeIdentifiers

public struct DeviceDetailView: View {
    @Bindable var hub: BatteryHubManager
    public let deviceID: String

    @State private var selectedRange: HistoryRange = .today
    @State private var showDataPoints = true
    @State private var historyPoints: [BatteryHistoryPoint] = []
    @State private var showingEditSheet = false
    @State private var showingAddRule = false
    @State private var showingManualLevel = false
    @State private var exportedCSVText: String? = nil
    @State private var showingCSVAlert = false

    private var device: BatteryDevice? {
        hub.devices.first(where: { $0.id == deviceID })
    }

    public var body: some View {
        Group {
            if let device {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        heroCard(device)

                        if let ap = device.airPods {
                            airPodsSection(device: device, detail: ap)
                        }

                        if let health = device.health, hasDetailedHealth(health) {
                            macHealthSection(health)
                        }

                        historySection(device)
                        notificationsSection(device)
                        managementSection(device)
                    }
                    .padding()
                }
                .background(VoltTheme.pageBackground)
                .navigationTitle(device.displayName)
                .onAppear { reloadHistory() }
                .onChange(of: selectedRange) { _, _ in reloadHistory() }
                .sheet(isPresented: $showingEditSheet) {
                    EditDeviceSheet(hub: hub, device: device)
                }
                .sheet(isPresented: $showingAddRule) {
                    AddNotificationRuleSheet(hub: hub, deviceID: device.id)
                }
                .sheet(isPresented: $showingManualLevel) {
                    ManualBatteryLevelSheet(hub: hub, device: device)
                }
                .alert("CSV 已导出", isPresented: $showingCSVAlert) {
                    Button("好", role: .cancel) {}
                } message: {
                    Text(exportedCSVText ?? "")
                }
            } else {
                ContentUnavailableView("设备不存在", systemImage: "battery.0percent")
            }
        }
    }

    private func heroCard(_ device: BatteryDevice) -> some View {
        let accent = VoltTheme.batteryColor(
            level: device.batteryLevel,
            isCharging: device.isCharging,
            isLowPower: device.isLowPowerMode
        )

        return HStack(spacing: 20) {
            BatteryRingView(
                level: device.batteryLevel,
                isCharging: device.isCharging,
                isLowPower: device.isLowPowerMode,
                symbolName: device.symbolName,
                size: 86,
                lineWidth: 9
            )

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(device.batteryLevel >= 0 ? "\(device.clampedLevel)%" : "--")
                        .font(.system(size: 38, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(accent)
                    if device.isCharging {
                        Label("充电中", systemImage: "bolt.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                    } else if device.isPluggedIn {
                        Label("外接电源", systemImage: "powerplug.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.blue)
                    }
                }

                Text("来源：\(device.source.label)" + (device.modelIdentifier.map { " · \($0)" } ?? ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    Text("更新：\(device.relativeUpdateText)")
                    if let charged = device.lastChargedDate {
                        Text("上次充电：\(charged.formatted(date: .omitted, time: .shortened))")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(18)
        .background(VoltTheme.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func airPodsSection(device: BatteryDevice, detail: AirPodsDetail) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("分体电量详情", systemImage: "airpodspro")
                    .font(.headline)
                Spacer()
                if device.parentDeviceID == nil {
                    Button("拆分为独立卡片") {
                        hub.splitAirPodsDevice(device)
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                }
            }

            HStack(spacing: 12) {
                airPodCell(title: "左耳", symbol: "earbud.left", level: detail.leftLevel, charging: detail.leftCharging)
                airPodCell(title: "右耳", symbol: "earbud.right", level: detail.rightLevel, charging: detail.rightCharging)
                airPodCell(title: "充电盒", symbol: "airpodspro.chargingcase.wireless.fill", level: detail.caseLevel, charging: detail.caseCharging)
            }
        }
        .padding(16)
        .background(VoltTheme.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func airPodCell(title: String, symbol: String, level: Int?, charging: Bool) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.primary)
            Text(level.map { "\($0)%" } ?? "--")
                .font(.headline.monospacedDigit())
                .foregroundStyle(VoltTheme.batteryColor(level: level ?? -1, isCharging: charging))
            Text(charging ? "\(title) · 充" : title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func hasDetailedHealth(_ h: BatteryHealthMetrics) -> Bool {
        h.cycleCount != nil || h.healthPercent != nil || h.powerWatts != nil || h.temperatureC != nil || h.adapterWatts != nil || h.timeRemainingMinutes != nil
    }

    private func macHealthSection(_ h: BatteryHealthMetrics) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("深度电池健康监控", systemImage: "heart.text.square.fill")
                .font(.headline)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                if let hp = h.healthPercent {
                    metricBox(title: "电池健康度", value: String(format: "%.1f%%", hp), icon: "heart.fill", color: hp >= 80 ? .green : .orange)
                }
                if let cycles = h.cycleCount {
                    metricBox(title: "循环次数", value: "\(cycles) 次", icon: "arrow.triangle.2.circlepath", color: .blue)
                }
                if let w = h.powerWatts {
                    metricBox(title: w >= 0 ? "实时充电功率" : "实时放电功率", value: String(format: "%.1f W", abs(w)), icon: "bolt.circle.fill", color: w >= 0 ? .green : .orange)
                }
                if let temp = h.temperatureC {
                    metricBox(title: "电池温度", value: String(format: "%.1f °C", temp), icon: "thermometer.medium", color: temp > 40 ? .red : .teal)
                }
                if let maxC = h.maxCapacityMah, let des = h.designCapacityMah {
                    metricBox(title: "满充 / 设计容量", value: "\(maxC) / \(des) mAh", icon: "battery.100percent", color: .purple)
                }
                if let aw = h.adapterWatts {
                    metricBox(title: "充电器规格", value: "\(aw) W", icon: "powerplug.fill", color: .indigo)
                }
                if let v = h.voltageMV {
                    metricBox(title: "电池电压", value: String(format: "%.2f V", Double(v) / 1000.0), icon: "waveform.path.ecg", color: .cyan)
                }
                if let mins = h.timeRemainingMinutes {
                    let hrs = mins / 60
                    let rem = mins % 60
                    metricBox(title: "预计剩余时间", value: hrs > 0 ? "\(hrs)h \(rem)m" : "\(rem) 分钟", icon: "clock.fill", color: .mint)
                }
            }
        }
        .padding(16)
        .background(VoltTheme.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func metricBox(title: String, value: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(color)
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func historySection(_ device: BatteryDevice) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("电量历史曲线", systemImage: "chart.xyaxis.line")
                    .font(.headline)
                Spacer()
                Toggle("数据点", isOn: $showDataPoints)
                    .toggleStyle(.switch)
                    .labelsHidden()
                Text("数据点")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Picker("时间范围", selection: $selectedRange) {
                ForEach(HistoryRange.allCases) { r in
                    Text(r.title).tag(r)
                }
            }
            .pickerStyle(.segmented)

            if historyPoints.isEmpty {
                Text("当前时间段暂无记录，保持运行后会自动记录每次电量变化。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                Chart(historyPoints) { pt in
                    AreaMark(
                        x: .value("时间", pt.timestamp),
                        y: .value("电量", pt.level)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.green.opacity(0.28), Color.green.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.catmullRom)

                    LineMark(
                        x: .value("时间", pt.timestamp),
                        y: .value("电量", pt.level)
                    )
                    .foregroundStyle(Color.green)
                    .lineStyle(StrokeStyle(lineWidth: 2.2))
                    .interpolationMethod(.catmullRom)

                    if showDataPoints {
                        PointMark(
                            x: .value("时间", pt.timestamp),
                            y: .value("电量", pt.level)
                        )
                        .foregroundStyle(pt.isCharging ? Color.blue : Color.green)
                        .symbolSize(24)
                    }
                }
                .chartYScale(domain: 0...100)
                .frame(height: 190)
            }

            HStack {
                Toggle("记录此设备电量历史", isOn: Binding(
                    get: { device.historyEnabled },
                    set: { enabled in
                        var copy = device
                        copy.historyEnabled = enabled
                        hub.updateDevice(copy)
                    }
                ))
                .font(.caption)

                Spacer()

                Button {
                    exportCSV(device: device)
                } label: {
                    Label("导出 CSV", systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .disabled(historyPoints.isEmpty)
            }
        }
        .padding(16)
        .background(VoltTheme.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func notificationsSection(_ device: BatteryDevice) -> some View {
        let deviceRules = hub.rules(for: device.id)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("智能通知规则（\(deviceRules.count)）", systemImage: "bell.badge.fill")
                    .font(.headline)
                Spacer()
                Button {
                    showingAddRule = true
                } label: {
                    Label("添加规则", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            if deviceRules.isEmpty {
                Text("尚未设置提醒，可添加低电量、充满、长时间未充电/未更新或每日定时提醒。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(deviceRules) { rule in
                    HStack {
                        Image(systemName: rule.type.systemImage)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.type.title)
                                .font(.subheadline.weight(.medium))
                            Text(rule.humanSummary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { rule.isEnabled },
                            set: { val in
                                var copy = rule
                                copy.isEnabled = val
                                hub.saveRule(copy)
                            }
                        ))
                        .labelsHidden()

                        Button(role: .destructive) {
                            hub.deleteRule(id: rule.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red)
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
        .padding(16)
        .background(VoltTheme.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func managementSection(_ device: BatteryDevice) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("设备管理", systemImage: "slider.horizontal.3")
                .font(.headline)

            HStack(spacing: 10) {
                Button {
                    showingEditSheet = true
                } label: {
                    Label("名称与图标", systemImage: "pencil")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    showingManualLevel = true
                } label: {
                    Label("手动设电量", systemImage: "bolt.badge.a")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    hub.togglePin(deviceID: device.id)
                } label: {
                    Label(device.isPinned ? "取消置顶" : "置顶", systemImage: device.isPinned ? "pin.slash" : "pin")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 10) {
                Button {
                    hub.toggleHidden(deviceID: device.id)
                } label: {
                    Label(device.isHidden ? "取消隐藏" : "隐藏设备", systemImage: device.isHidden ? "eye" : "eye.slash")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button(role: .destructive) {
                    HistoryStore.shared.clearHistory(deviceID: device.id)
                    reloadHistory()
                } label: {
                    Label("清空历史", systemImage: "clock.arrow.circlepath")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .background(VoltTheme.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func reloadHistory() {
        historyPoints = HistoryStore.shared.fetchHistory(deviceID: deviceID, range: selectedRange)
    }

    private func exportCSV(device: BatteryDevice) {
        let csv = HistoryStore.shared.exportCSV(deviceName: device.displayName, points: historyPoints)
        let safeName = device.displayName.replacingOccurrences(of: "/", with: "-")
        let fileName = "VoltGrid-\(safeName)-\(selectedRange.rawValue).csv"
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let url = dir.appendingPathComponent(fileName)
        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
            exportedCSVText = "已保存到：\(url.path)"
        } catch {
            exportedCSVText = "导出失败：\(error.localizedDescription)"
        }
        showingCSVAlert = true
    }
}

private struct EditDeviceSheet: View {
    @Environment(\.dismiss) private var dismiss
    var hub: BatteryHubManager
    let device: BatteryDevice
    @State private var name: String
    @State private var symbol: String

    init(hub: BatteryHubManager, device: BatteryDevice) {
        self.hub = hub
        self.device = device
        _name = State(initialValue: device.customName ?? device.name)
        _symbol = State(initialValue: device.symbolName)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("显示名称") {
                    TextField("设备名称", text: $name)
                }
                Section("选择图标") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72))], spacing: 10) {
                        ForEach(SymbolCatalog.all, id: \.symbol) { item in
                            Button {
                                symbol = item.symbol
                            } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: item.symbol)
                                        .font(.title3)
                                    Text(item.name)
                                        .font(.caption2)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(8)
                                .background(
                                    symbol == item.symbol ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 10)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("编辑设备")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        var copy = device
                        copy.customName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        copy.symbolName = symbol
                        hub.updateDevice(copy)
                        dismiss()
                    }
                }
            }
        }
        .frame(minWidth: 440, minHeight: 460)
    }
}

private struct ManualBatteryLevelSheet: View {
    @Environment(\.dismiss) private var dismiss
    var hub: BatteryHubManager
    let device: BatteryDevice
    @State private var level: Double
    @State private var isCharging: Bool

    init(hub: BatteryHubManager, device: BatteryDevice) {
        self.hub = hub
        self.device = device
        _level = State(initialValue: Double(max(0, device.batteryLevel)))
        _isCharging = State(initialValue: device.isCharging)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("手动更新电量") {
                    HStack {
                        Text("电量")
                        Spacer()
                        Text("\(Int(level))%")
                            .font(.headline.monospacedDigit())
                    }
                    Slider(value: $level, in: 0...100, step: 1)
                    Toggle("正在充电", isOn: $isCharging)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(device.displayName)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("更新") {
                        hub.updateManualLevel(deviceID: device.id, level: Int(level), isCharging: isCharging)
                        dismiss()
                    }
                }
            }
        }
        .frame(minWidth: 380, minHeight: 240)
    }
}
