import SwiftUI

public enum VoltTheme {
    public static func batteryColor(level: Int, isCharging: Bool, isLowPower: Bool = false) -> Color {
        if isLowPower { return .orange }
        if isCharging { return Color(red: 0.16, green: 0.80, blue: 0.44) }
        if level < 0 { return .secondary }
        if level <= 15 { return Color(red: 0.95, green: 0.26, blue: 0.26) }
        if level <= 25 { return Color(red: 1.00, green: 0.58, blue: 0.14) }
        return Color(red: 0.18, green: 0.78, blue: 0.45)
    }

    public static func batteryGradient(level: Int, isCharging: Bool, isLowPower: Bool = false) -> AngularGradient {
        let base = batteryColor(level: level, isCharging: isCharging, isLowPower: isLowPower)
        return AngularGradient(
            gradient: Gradient(colors: [base.opacity(0.65), base, base]),
            center: .center,
            startAngle: .degrees(0),
            endAngle: .degrees(360)
        )
    }

    public static let cardBackground: Color = {
        #if os(macOS)
        return Color(nsColor: .controlBackgroundColor).opacity(0.75)
        #else
        return Color(uiColor: .secondarySystemGroupedBackground)
        #endif
    }()

    public static let pageBackground: Color = {
        #if os(macOS)
        return Color(nsColor: .windowBackgroundColor)
        #else
        return Color(uiColor: .systemGroupedBackground)
        #endif
    }()
}

public struct BatteryRingView: View {
    public let level: Int
    public let isCharging: Bool
    public let isLowPower: Bool
    public let symbolName: String
    public var size: CGFloat = 58
    public var lineWidth: CGFloat = 6

    public init(
        level: Int,
        isCharging: Bool,
        isLowPower: Bool = false,
        symbolName: String,
        size: CGFloat = 58,
        lineWidth: CGFloat = 6
    ) {
        self.level = level
        self.isCharging = isCharging
        self.isLowPower = isLowPower
        self.symbolName = symbolName
        self.size = size
        self.lineWidth = lineWidth
    }

    private var fraction: Double {
        guard level >= 0 else { return 0 }
        return Double(min(max(level, 0), 100)) / 100.0
    }

    private var accent: Color {
        VoltTheme.batteryColor(level: level, isCharging: isCharging, isLowPower: isLowPower)
    }

    public var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.16), lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: fraction)
                .stroke(accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.45), value: fraction)

            Image(systemName: symbolName)
                .font(.system(size: size * 0.36, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.primary)

            if isCharging {
                Image(systemName: "bolt.fill")
                    .font(.system(size: size * 0.21, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(size * 0.06)
                    .background(Circle().fill(accent))
                    .offset(x: size * 0.34, y: -size * 0.34)
            }
        }
        .frame(width: size, height: size)
    }
}

public struct BatteryBarView: View {
    public let level: Int
    public let isCharging: Bool
    public let isLowPower: Bool
    public var height: CGFloat = 7

    public init(level: Int, isCharging: Bool, isLowPower: Bool = false, height: CGFloat = 7) {
        self.level = level
        self.isCharging = isCharging
        self.isLowPower = isLowPower
        self.height = height
    }

    public var body: some View {
        let accent = VoltTheme.batteryColor(level: level, isCharging: isCharging, isLowPower: isLowPower)
        let frac = level >= 0 ? Double(min(max(level, 0), 100)) / 100.0 : 0
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(accent.opacity(0.18))
                Capsule()
                    .fill(accent)
                    .frame(width: max(height, geo.size.width * frac))
            }
        }
        .frame(height: height)
    }
}

public struct AirPodsMiniPillsView: View {
    public let detail: AirPodsDetail

    public init(detail: AirPodsDetail) {
        self.detail = detail
    }

    public var body: some View {
        HStack(spacing: 6) {
            if let l = detail.leftLevel {
                pill(label: "L", level: l, charging: detail.leftCharging)
            }
            if let r = detail.rightLevel {
                pill(label: "R", level: r, charging: detail.rightCharging)
            }
            if let c = detail.caseLevel {
                pill(label: "盒", level: c, charging: detail.caseCharging)
            }
        }
    }

    private func pill(label: String, level: Int, charging: Bool) -> some View {
        let color = VoltTheme.batteryColor(level: level, isCharging: charging)
        return HStack(spacing: 3) {
            Text(label)
                .font(.caption2.bold())
                .foregroundStyle(.secondary)
            Text("\(level)%")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(color)
            if charging {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(color)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(color.opacity(0.12), in: Capsule())
    }
}

public enum SymbolCatalog {
    public static let all: [(name: String, symbol: String)] = [
        ("MacBook", "laptopcomputer"),
        ("iMac / 台式机", "desktopcomputer"),
        ("Mac mini", "macmini"),
        ("iPhone", "iphone"),
        ("iPad", "ipad"),
        ("Apple Watch", "applewatch"),
        ("AirPods Pro", "airpodspro"),
        ("AirPods", "airpods"),
        ("AirPods 3/4", "airpods.gen3"),
        ("AirPods Max", "airpodsmax"),
        ("充电盒", "airpodspro.chargingcase.wireless.fill"),
        ("头戴耳机", "headphones"),
        ("妙控键盘", "keyboard"),
        ("妙控鼠标", "magicmouse"),
        ("妙控板", "trackpad"),
        ("Apple Pencil", "applepencil"),
        ("游戏手柄", "gamecontroller"),
        ("智能音箱", "hifispeaker"),
        ("电动汽车", "car.side.fill"),
        ("相机", "camera.fill"),
        ("充电宝", "bolt.batteryblock"),
        ("局域网设备", "network")
    ]
}
