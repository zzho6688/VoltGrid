import SwiftUI
import BackgroundTasks

@main
struct VoltGridIOSApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var hub = BatteryHubManager.shared

    static let bgRefreshIdentifier = "com.voltgrid.bgrefresh"

    init() {
        registerBackgroundTasks()
    }

    var body: some Scene {
        WindowGroup {
            DashboardView(hub: hub)
                .onAppear {
                    hub.start()
                    scheduleBackgroundRefresh()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        Task { await hub.refreshAll() }
                    } else if phase == .background {
                        scheduleBackgroundRefresh()
                    }
                }
        }
    }

    private func registerBackgroundTasks() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.bgRefreshIdentifier, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            scheduleBackgroundRefresh()
            let opTask = Task { @MainActor in
                await BatteryHubManager.shared.refreshAll()
                refreshTask.setTaskCompleted(success: true)
            }
            refreshTask.expirationHandler = {
                opTask.cancel()
            }
        }
    }

    private func scheduleBackgroundRefresh() {
        let req = BGAppRefreshTaskRequest(identifier: Self.bgRefreshIdentifier)
        req.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(req)
    }
}
