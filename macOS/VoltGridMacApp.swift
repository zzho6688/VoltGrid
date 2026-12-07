import SwiftUI
import AppKit

final class VoltGridMacAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            BatteryHubManager.shared.start()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in the menu bar when the main window is closed
        false
    }
}

@main
struct VoltGridMacApp: App {
    @NSApplicationDelegateAdaptor(VoltGridMacAppDelegate.self) var appDelegate
    @State private var hub = BatteryHubManager.shared

    var body: some Scene {
        Window("VoltGrid 电量中心", id: "main") {
            DashboardView(hub: hub)
                .frame(minWidth: 740, minHeight: 520)
                .onAppear {
                    hub.start()
                }
        }
        .defaultSize(width: 920, height: 640)

        MenuBarExtra {
            MenuBarPopoverView(hub: hub)
        } label: {
            menuBarLabel
        }
        .menuBarExtraStyle(.window)
    }

    @ViewBuilder
    private var menuBarLabel: some View {
        let dev = hub.menuBarDevice
        let level = dev?.clampedLevel ?? -1
        let charging = dev?.isCharging ?? false
        let symbol = batteryBarSymbol(level: level, isCharging: charging)

        HStack(spacing: 4) {
            if hub.syncConfig.menuBarColorfulIcon {
                Image(systemName: symbol)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(
                        VoltTheme.batteryColor(level: level, isCharging: charging),
                        .primary
                    )
            } else {
                Image(systemName: symbol)
            }
            if hub.syncConfig.menuBarShowPercentage && level >= 0 {
                Text("\(level)%")
                    .font(.caption.monospacedDigit().weight(.medium))
            }
        }
    }

    private func batteryBarSymbol(level: Int, isCharging: Bool) -> String {
        if isCharging { return "battery.100percent.bolt" }
        switch level {
        case 88...100: return "battery.100percent"
        case 63..<88: return "battery.75percent"
        case 38..<63: return "battery.50percent"
        case 13..<38: return "battery.25percent"
        default: return "battery.0percent"
        }
    }
}
