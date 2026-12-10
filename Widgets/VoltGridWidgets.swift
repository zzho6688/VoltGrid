import SwiftUI
import WidgetKit
import AppIntents

@main
struct VoltGridWidgetBundle: WidgetBundle {
    var body: some Widget {
        VoltGridMultiGridWidget()
        VoltGridDenseWidget()
        VoltGridInteractiveWidget()
        VoltGridFocusWidget()
        #if os(iOS)
        VoltGridLockScreenWidget()
        #endif
    }
}

// MARK: - Shared Apple-Native 1:1 Ring Cell

private enum AppleWidgetPalette {
    static func levelColor(level: Int, isCharging: Bool, isLowPower: Bool) -> Color {
        if isLowPower { return Color(red: 1.00, green: 0.80, blue: 0.00) }
        if isCharging { return Color(red: 0.19, green: 0.84, blue: 0.36) }
        if level < 0 { return .secondary }
        if level <= 20 { return Color(red: 1.00, green: 0.27, blue: 0.23) }
        return Color(red: 0.19, green: 0.84, blue: 0.36)
    }
}

private struct GlassBatteryRingCell: View {
    let item: WidgetBatteryItem
    let ringSize: CGFloat
    let lineWidth: CGFloat
    let showName: Bool

    var body: some View {
        let accent = AppleWidgetPalette.levelColor(
            level: item.batteryLevel,
            isCharging: item.isCharging,
            isLowPower: item.isLowPowerMode
        )

        VStack(spacing: ringSize >= 56 ? 8 : 4) {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.16), lineWidth: lineWidth)

                if item.isCharging {
                    // Apple's iconic 12-o'clock gap in the ring for the lightning bolt
                    Circle()
                        .trim(from: 0.045, to: max(0.045, min(0.955, item.levelFraction)))
                        .stroke(accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .widgetAccentable()

                    Image(systemName: "bolt.fill")
                        .font(.system(size: ringSize * 0.23, weight: .bold))
                        .foregroundStyle(accent)
                        .offset(y: -(ringSize / 2))
                        .widgetAccentable()
                } else {
                    Circle()
                        .trim(from: 0, to: item.levelFraction)
                        .stroke(accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .widgetAccentable()
                }

                Image(systemName: item.symbolName)
                    .font(.system(size: ringSize * 0.37, weight: .regular))
                    .foregroundStyle(.primary)
                    .widgetAccentable()
            }
            .frame(width: ringSize, height: ringSize)

            HStack(spacing: 2.5) {
                if item.isStale {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: ringSize >= 56 ? 9 : 8))
                        .foregroundStyle(.orange)
                }
                Text(item.batteryLevel >= 0 ? "\(item.clampedLevel)%" : "--")
                    .font(.system(size: ringSize >= 56 ? 13.5 : 11, weight: .regular).monospacedDigit())
                    .foregroundStyle(.primary)
            }

            if showName {
                HStack(spacing: 3) {
                    Text(item.name)
                        .font(.system(size: 9.5, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let badge = item.sideBadgeSymbol {
                        Image(systemName: badge)
                            .font(.system(size: 8.5))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .opacity(item.isStale ? 0.65 : 1.0)
        .frame(maxWidth: .infinity)
    }
}

/// Faint empty ring placeholder matching Apple's native Batteries widget when fewer than 4 devices are present.
private struct EmptyBatteryRingCell: View {
    let ringSize: CGFloat
    let lineWidth: CGFloat
    let showName: Bool

    var body: some View {
        VStack(spacing: ringSize >= 56 ? 8 : 4) {
            Circle()
                .stroke(Color.primary.opacity(0.11), lineWidth: lineWidth)
                .frame(width: ringSize, height: ringSize)

            Text(" ")
                .font(.system(size: ringSize >= 56 ? 13.5 : 11, weight: .regular).monospacedDigit())
                .hidden()

            if showName {
                Text(" ")
                    .font(.system(size: 9.5, weight: .regular))
                    .hidden()
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Platform Adaptive Glass Container Background

private extension View {
    @ViewBuilder
    func voltGlassContainerBackground() -> some View {
        #if os(macOS)
        self.containerBackground(.clear, for: .widget)
        #else
        self.containerBackground(.ultraThinMaterial, for: .widget)
        #endif
    }
}

// MARK: - 1. Multi-Device Grid Widget (1:1 Apple Native Batteries Ring Style)

struct VoltGridMultiGridWidget: Widget {
    let kind = "VoltGridMultiGridWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectDevicesWidgetIntent.self, provider: VoltGridMultiIntentProvider()) { entry in
            MultiGridWidgetView(entry: entry)
                .voltGlassContainerBackground()
        }
        .configurationDisplayName("苹果原装风圆环电量")
        .description("1:1 复刻苹果原生电池圆环样式：大圆环 + 顶部闪电缺口 + 右键可自选设备。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .containerBackgroundRemovable(true)
    }
}

struct MultiGridWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: VoltGridWidgetEntry

    var body: some View {
        let allItems = entry.displayItems
        if allItems.isEmpty {
            EmptyWidgetPlaceholderView()
        } else {
            switch family {
            case .systemSmall:
                let items = Array(allItems.prefix(4))
                let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(0..<4, id: \.self) { idx in
                        if idx < items.count {
                            GlassBatteryRingCell(item: items[idx], ringSize: 48, lineWidth: 5, showName: false)
                        } else {
                            EmptyBatteryRingCell(ringSize: 48, lineWidth: 5, showName: false)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .systemMedium:
                // 1:1 Apple Medium Batteries widget: always 4 ring slots in 1 centered row (empty slots show faint ring tracks)
                let items = Array(allItems.prefix(4))
                HStack(spacing: 14) {
                    ForEach(0..<4, id: \.self) { idx in
                        if idx < items.count {
                            GlassBatteryRingCell(item: items[idx], ringSize: 58, lineWidth: 5.6, showName: false)
                        } else {
                            EmptyBatteryRingCell(ringSize: 58, lineWidth: 5.6, showName: false)
                        }
                    }
                }
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            default:
                let items = Array(allItems.prefix(12))
                let cols = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)
                LazyVGrid(columns: cols, spacing: 16) {
                    ForEach(0..<12, id: \.self) { idx in
                        if idx < items.count {
                            GlassBatteryRingCell(item: items[idx], ringSize: 54, lineWidth: 5.5, showName: true)
                        } else {
                            EmptyBatteryRingCell(ringSize: 54, lineWidth: 5.5, showName: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

// MARK: - Classic Apple Battery Capsule Icon (1:1 Native Proportions)

private struct BatteryFillWithBoltCutout: Shape {
    let fillFraction: CGFloat
    let cutOutBolt: Bool

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = max(fillFraction > 0 ? 2.0 : 0, rect.width * fillFraction)
        let fillRect = CGRect(x: 0, y: 0, width: w, height: rect.height)
        p.addRoundedRect(in: fillRect, cornerSize: CGSize(width: 1.4, height: 1.4), style: .continuous)

        if cutOutBolt {
            // Centered Apple-style charging bolt silhouette punched cleanly via eoFill (stays strictly within fillRect height)
            let cx = rect.midX
            let cy = rect.midY
            let bw = rect.height * 0.68
            let bh = rect.height * 0.88
            var bolt = Path()
            bolt.move(to: CGPoint(x: cx + bw * 0.12, y: cy - bh * 0.50))
            bolt.addLine(to: CGPoint(x: cx - bw * 0.48, y: cy + bh * 0.06))
            bolt.addLine(to: CGPoint(x: cx - bw * 0.04, y: cy + bh * 0.06))
            bolt.addLine(to: CGPoint(x: cx - bw * 0.16, y: cy + bh * 0.50))
            bolt.addLine(to: CGPoint(x: cx + bw * 0.48, y: cy - bh * 0.06))
            bolt.addLine(to: CGPoint(x: cx + bw * 0.04, y: cy - bh * 0.06))
            bolt.closeSubpath()
            p.addPath(bolt)
        }
        return p
    }
}

private struct BatteryFillClipShape: Shape {
    let fillFraction: CGFloat

    func path(in rect: CGRect) -> Path {
        let w = max(fillFraction > 0 ? 2.0 : 0, rect.width * fillFraction)
        return Path(roundedRect: CGRect(x: 0, y: 0, width: w, height: rect.height), cornerRadius: 1.4, style: .continuous)
    }
}

private struct AppleBatteryGlyphView: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    let level: Int
    let isCharging: Bool
    let isLowPower: Bool

    private var fillFraction: CGFloat {
        guard level >= 0 else { return 0 }
        return CGFloat(min(max(level, 0), 100)) / 100.0
    }

    private var fillColor: Color {
        AppleWidgetPalette.levelColor(level: level, isCharging: isCharging, isLowPower: isLowPower)
    }

    var body: some View {
        HStack(spacing: 1.2) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .stroke(Color.primary.opacity(0.45), lineWidth: 0.9)

                BatteryFillWithBoltCutout(fillFraction: fillFraction, cutOutBolt: isCharging)
                    .fill(fillColor, style: FillStyle(eoFill: true))
                    .clipShape(BatteryFillClipShape(fillFraction: fillFraction))
                    .padding(1.3)
                    .widgetAccentable()

                if isCharging {
                    if renderingMode == .fullColor {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 7.4, weight: .black))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if level < 48 {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 7.4, weight: .black))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .frame(width: 19.5, height: 9.6)

            UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 1.0,
                topTrailingRadius: 1.0
            )
            .fill(Color.primary.opacity(0.45))
            .frame(width: 1.4, height: 3.4)
        }
    }
}

// MARK: - 2. Apple Native List Widget (1:1 Exact Match to Apple Built-in Batteries List)

struct VoltGridDenseWidget: Widget {
    let kind = "VoltGridDenseWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectDevicesWidgetIntent.self, provider: VoltGridMultiIntentProvider()) { entry in
            DenseWidgetView(entry: entry)
                .voltGlassContainerBackground()
        }
        .configurationDisplayName("苹果原装风电量列表")
        .description("1:1 复刻苹果原生电池列表：等高分行、触边分割线、Ⓛ/Ⓡ 耳机角标与右键自选设备。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
        .containerBackgroundRemovable(true)
    }
}

struct DenseWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: VoltGridWidgetEntry

    private var slotCount: Int {
        switch family {
        case .systemSmall: return 3
        case .systemMedium: return 3
        default: return 6
        }
    }

    private var horizontalInset: CGFloat {
        family == .systemSmall ? 13 : 20
    }

    var body: some View {
        let items = Array(entry.displayItems.prefix(slotCount))
        if items.isEmpty {
            EmptyWidgetPlaceholderView()
        } else {
            VStack(spacing: 0) {
                ForEach(0..<slotCount, id: \.self) { idx in
                    if idx < items.count {
                        appleStyleRow(items[idx])
                    } else {
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if idx < slotCount - 1 {
                        // 1:1 Apple native list divider: starts under text column and extends flush to right card edge
                        Rectangle()
                            .fill(Color.primary.opacity(0.18))
                            .frame(height: 0.5)
                            .padding(.leading, family == .systemSmall ? 13 : (horizontalInset + 34))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func appleStyleRow(_ item: WidgetBatteryItem) -> some View {
        HStack(spacing: family == .systemSmall ? 7 : 14) {
            Image(systemName: item.symbolName)
                .font(.system(size: family == .systemSmall ? 12 : 13.5, weight: .regular))
                .foregroundStyle(.primary)
                .frame(width: family == .systemSmall ? 16 : 20, alignment: .center)
                .widgetAccentable()

            HStack(spacing: 4) {
                Text(item.name)
                    .font(.system(size: family == .systemSmall ? 10.5 : 11, weight: .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if let badge = item.sideBadgeSymbol {
                    Image(systemName: badge)
                        .font(.system(size: family == .systemSmall ? 9 : 10, weight: .regular))
                        .foregroundStyle(.primary.opacity(0.85))
                }
                if item.isStale {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: family == .systemSmall ? 8.5 : 9.5))
                        .foregroundStyle(.orange)
                }
            }

            Spacer(minLength: 6)

            HStack(spacing: 5.5) {
                Text(item.batteryLevel >= 0 ? "\(item.clampedLevel)%" : "--")
                    .font(.system(size: family == .systemSmall ? 10.5 : 11, weight: .regular).monospacedDigit())
                    .foregroundStyle(.primary.opacity(0.82))
                    .fixedSize(horizontal: true, vertical: false)

                AppleBatteryGlyphView(
                    level: item.batteryLevel,
                    isCharging: item.isCharging,
                    isLowPower: item.isLowPowerMode
                )
            }
        }
        .opacity(item.isStale ? 0.62 : 1.0)
        .padding(.horizontal, horizontalInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 3. Interactive Paging + One-Tap Refresh Widget (Liquid Glass, Clean Minimal Controls)

struct VoltGridInteractiveWidget: Widget {
    let kind = "VoltGridInteractiveWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: VoltGridTimelineProvider()) { entry in
            InteractiveWidgetView(entry: entry)
                .voltGlassContainerBackground()
        }
        .configurationDisplayName("交互式翻页与刷新")
        .description("透明玻璃风格，支持直接翻页查看所有设备与 AirPods 分体电量，并可一键刷新。")
        .supportedFamilies([.systemMedium, .systemLarge])
        .containerBackgroundRemovable(true)
    }
}

struct InteractiveWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: VoltGridWidgetEntry

    var body: some View {
        let allItems = entry.displayItems
        let pageSize = family == .systemMedium ? 4 : 8
        let totalPages = max(1, Int(ceil(Double(allItems.count) / Double(pageSize))))
        let safePage = entry.pageIndex % totalPages
        let start = safePage * pageSize
        let end = min(allItems.count, start + pageSize)
        let pageItems = start < end ? Array(allItems[start..<end]) : []

        VStack(spacing: 6) {
            // Minimal floating controls (no app name)
            HStack(spacing: 6) {
                if totalPages > 1 {
                    Text("\(safePage + 1)/\(totalPages)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if totalPages > 1 {
                    Button(intent: WidgetPreviousPageIntent()) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .bold))
                            .padding(5)
                            .background(Color.primary.opacity(0.10), in: Circle())
                    }
                    .buttonStyle(.plain)

                    Button(intent: WidgetNextPageIntent()) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .padding(5)
                            .background(Color.primary.opacity(0.10), in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                Button(intent: RefreshVoltGridWidgetIntent()) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .bold))
                        .padding(5)
                        .background(Color.primary.opacity(0.10), in: Circle())
                }
                .buttonStyle(.plain)
            }

            if pageItems.isEmpty {
                EmptyWidgetPlaceholderView()
            } else {
                let cols = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(pageItems) { item in
                        GlassBatteryRingCell(
                            item: item,
                            ringSize: family == .systemMedium ? 52 : 48,
                            lineWidth: family == .systemMedium ? 5.5 : 5,
                            showName: true
                        )
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - 4. Single Device Focus Widget (Liquid Glass)

struct VoltGridFocusWidget: Widget {
    let kind = "VoltGridFocusWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectFocusDeviceIntent.self, provider: VoltGridFocusIntentProvider()) { entry in
            FocusWidgetView(entry: entry)
                .voltGlassContainerBackground()
        }
        .configurationDisplayName("单设备聚焦卡片")
        .description("透明玻璃风格，支持右键自选盯防设备，放大展示电量、Mac 实时功率或 AirPods 分体电量。")
        .supportedFamilies([.systemSmall, .systemMedium])
        .containerBackgroundRemovable(true)
    }
}

struct FocusWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: VoltGridWidgetEntry

    var body: some View {
        if let dev = entry.devices.first {
            let accent = VoltTheme.batteryColor(level: dev.batteryLevel, isCharging: dev.isCharging, isLowPower: dev.isLowPowerMode)
            if family == .systemSmall {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        BatteryRingView(
                            level: dev.batteryLevel,
                            isCharging: dev.isCharging,
                            isLowPower: dev.isLowPowerMode,
                            symbolName: dev.symbolName,
                            size: 48,
                            lineWidth: 5.5
                        )
                        Spacer()
                        Text("\(dev.clampedLevel)%")
                            .font(.title2.bold().monospacedDigit())
                            .foregroundStyle(.primary)
                    }
                    Spacer(minLength: 0)
                    Text(dev.displayName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if let w = dev.health?.powerWatts {
                        Text(String(format: "%+.1fW · 健康 %.0f%%", w, dev.health?.healthPercent ?? 100))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else if dev.isStale {
                        HStack(spacing: 3) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                            Text("离线 · \(dev.relativeUpdateText)")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    } else {
                        Text(dev.relativeUpdateText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                HStack(spacing: 16) {
                    BatteryRingView(
                        level: dev.batteryLevel,
                        isCharging: dev.isCharging,
                        isLowPower: dev.isLowPowerMode,
                        symbolName: dev.symbolName,
                        size: 74,
                        lineWidth: 7.5
                    )
                    VStack(alignment: .leading, spacing: 5) {
                        Text(dev.displayName)
                            .font(.headline)
                            .lineLimit(1)
                        Text("\(dev.clampedLevel)%" + (dev.isCharging ? " · 充电中" : ""))
                            .font(.title2.bold().monospacedDigit())
                            .foregroundStyle(accent)
                        if let ap = dev.airPods {
                            AirPodsMiniPillsView(detail: ap)
                        } else if let h = dev.health {
                            HStack(spacing: 8) {
                                if let w = h.powerWatts { Text(String(format: "%+.1fW", w)) }
                                if let hp = h.healthPercent { Text(String(format: "健康 %.0f%%", hp)) }
                                if let cyc = h.cycleCount { Text("\(cyc)次循环") }
                            }
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        } else if dev.isStale {
                            HStack(spacing: 4) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                                Text("更新于 \(dev.relativeUpdateText)（可能离线）")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        } else {
                            Text("更新于 \(dev.relativeUpdateText)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
            }
        } else {
            EmptyWidgetPlaceholderView()
        }
    }
}

// MARK: - 5. iOS Lock Screen Widget

#if os(iOS)
struct VoltGridLockScreenWidget: Widget {
    let kind = "VoltGridLockScreenWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: VoltGridTimelineProvider()) { entry in
            LockScreenWidgetView(entry: entry)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("锁屏多设备电量")
        .description("在 iPhone 锁屏界面快速查看同账户设备及 AirPods 左右耳电量。")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct LockScreenWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: VoltGridWidgetEntry

    var body: some View {
        let items = Array(entry.displayItems.prefix(3))
        switch family {
        case .accessoryCircular:
            if let item = items.first {
                Gauge(value: item.levelFraction) {
                    Image(systemName: item.symbolName)
                } currentValueLabel: {
                    Text("\(item.clampedLevel)")
                        .font(.caption2.bold().monospacedDigit())
                }
                .gaugeStyle(.accessoryCircular)
            } else {
                Image(systemName: "battery.100percent")
            }

        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                ForEach(items) { item in
                    HStack(spacing: 4) {
                        Image(systemName: item.symbolName)
                            .font(.caption2)
                            .frame(width: 14)
                        Text(item.name)
                            .font(.caption2)
                            .lineLimit(1)
                        Spacer()
                        Text("\(item.clampedLevel)%")
                            .font(.caption2.bold().monospacedDigit())
                    }
                }
            }

        default:
            if let item = items.first {
                Label("\(item.name) \(item.clampedLevel)%", systemImage: item.symbolName)
            } else {
                Text("电量")
            }
        }
    }
}
#endif

private struct EmptyWidgetPlaceholderView: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "bolt.batteryblock")
                .font(.title3)
                .foregroundStyle(.secondary)
            Text("等待设备同步")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
