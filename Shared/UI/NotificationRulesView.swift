import SwiftUI

public struct AddNotificationRuleSheet: View {
    @Environment(\.dismiss) private var dismiss
    var hub: BatteryHubManager
    public let deviceID: String

    @State private var ruleType: NotificationRuleType = .lowBattery
    @State private var thresholdPercent: Double = 20
    @State private var thresholdHours: Int = 24
    @State private var scheduleDate: Date = Calendar.current.date(bySettingHour: 21, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var skipOnTarget = false

    public init(hub: BatteryHubManager, deviceID: String) {
        self.hub = hub
        self.deviceID = deviceID
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("通知类型") {
                    Picker("类型", selection: $ruleType) {
                        ForEach(NotificationRuleType.allCases) { t in
                            Label(t.title, systemImage: t.systemImage).tag(t)
                        }
                    }
                    .onChange(of: ruleType) { _, newType in
                        if newType == .lowBattery { thresholdPercent = 20 }
                        if newType == .highBattery { thresholdPercent = 95 }
                    }
                }

                Section("触发条件") {
                    switch ruleType {
                    case .lowBattery:
                        HStack {
                            Text("低于电量")
                            Spacer()
                            Text("\(Int(thresholdPercent))%")
                                .font(.headline.monospacedDigit())
                        }
                        Slider(value: $thresholdPercent, in: 5...50, step: 5)

                    case .highBattery:
                        HStack {
                            Text("充至电量")
                            Spacer()
                            Text("\(Int(thresholdPercent))%")
                                .font(.headline.monospacedDigit())
                        }
                        Slider(value: $thresholdPercent, in: 60...100, step: 5)

                    case .notChargedLong, .notUpdatedLong:
                        Stepper("超过 \(thresholdHours) 小时", value: $thresholdHours, in: 1...168)

                    case .scheduledDaily:
                        DatePicker("每日提醒时间", selection: $scheduleDate, displayedComponents: .hourAndMinute)
                    }
                }

                Section("附加选项") {
                    Toggle("不在该设备本机推送此通知", isOn: $skipOnTarget)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("添加智能通知")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let comps = Calendar.current.dateComponents([.hour, .minute], from: scheduleDate)
                        let rule = NotificationRule(
                            deviceID: deviceID,
                            type: ruleType,
                            isEnabled: true,
                            thresholdPercent: Int(thresholdPercent),
                            thresholdHours: thresholdHours,
                            scheduleHour: comps.hour ?? 21,
                            scheduleMinute: comps.minute ?? 0,
                            skipOnTargetDevice: skipOnTarget
                        )
                        hub.saveRule(rule)
                        dismiss()
                    }
                }
            }
        }
        .frame(minWidth: 440, minHeight: 380)
    }
}
