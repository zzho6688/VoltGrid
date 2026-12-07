import SwiftUI
import AppKit

struct MenuBarPopoverView: View {
    @Bindable var hub: BatteryHubManager
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack {
                Label("VoltGrid", systemImage: "bolt.batteryblock.fill")
                    .font(.headline)
                Spacer()
                Button {
                    Task { await hub.refreshAll() }
                } label: {
                    if hub.isRefreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .disabled(hub.isRefreshing)
                .help("立即刷新全部设备")
            }

            // Local Mac quick health strip
            if let mac = hub.localDevice, let health = mac.health {
                HStack(spacing: 10) {
                    if let w = health.powerWatts {
                        Label(String(format: "%+.1fW", w), systemImage: "bolt.fill")
                            .foregroundStyle(w >= 0 ? .green : .orange)
                    }
                    if let hp = health.healthPercent {
                        Text(String(format: "健康 %.0f%%", hp))
                    }
                    if let cyc = health.cycleCount {
                        Text("\(cyc)次循环")
                    }
                    if let temp = health.temperatureC {
                        Text(String(format: "%.1f°C", temp))
                    }
                    Spacer()
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            }

            Divider()

            // Device list
            ScrollView {
                VStack(spacing: 8) {
                    if hub.visibleDevices.isEmpty {
                        Text("正在扫描设备…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 20)
                    } else {
                        ForEach(hub.visibleDevices) { dev in
                            menuBarDeviceRow(dev)
                        }
                    }
                }
            }
            .frame(maxHeight: 320)

            Divider()

            // Footer actions
            HStack {
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                } label: {
                    Label("打开主窗口", systemImage: "macwindow")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)

                Spacer()

                Text(hub.syncStatus.label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("退出 VoltGrid")
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    private func menuBarDeviceRow(_ dev: BatteryDevice) -> some View {
        let accent = VoltTheme.batteryColor(
            level: dev.batteryLevel,
            isCharging: dev.isCharging,
            isLowPower: dev.isLowPowerMode
        )

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: dev.symbolName)
                    .frame(width: 18)
                    .foregroundStyle(.primary)

                VStack(alignment: .leading, spacing: 1) {
                    Text(dev.displayName)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Text("\(dev.source.label) · \(dev.relativeUpdateText)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 3) {
                    if dev.isCharging {
                        Image(systemName: "bolt.fill")
                            .font(.caption2)
                            .foregroundStyle(accent)
                    }
                    Text(dev.batteryLevel >= 0 ? "\(dev.clampedLevel)%" : "--")
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundStyle(accent)
                }
            }

            if let ap = dev.airPods {
                AirPodsMiniPillsView(detail: ap)
                    .padding(.leading, 26)
            } else {
                BatteryBarView(level: dev.batteryLevel, isCharging: dev.isCharging, isLowPower: dev.isLowPowerMode, height: 5)
                    .padding(.leading, 26)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
