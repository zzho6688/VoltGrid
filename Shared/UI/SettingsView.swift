import SwiftUI
#if os(macOS)
import ServiceManagement
#endif

public struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var hub: BatteryHubManager

    @State private var draft: SyncConfig
    @State private var isCreatingGist = false
    @State private var feedbackMessage: String? = nil
    #if os(macOS)
    @State private var launchAtLogin = (SMAppService.mainApp.status == .enabled)
    #endif

    public init(hub: BatteryHubManager) {
        self.hub = hub
        _draft = State(initialValue: hub.syncConfig)
    }

    public var body: some View {
        NavigationStack {
            Form {
                #if os(macOS)
                Section("macOS 状态栏与启动") {
                    Toggle("状态栏显示电量百分比", isOn: $draft.menuBarShowPercentage)
                    Toggle("状态栏使用彩色电量图标", isOn: $draft.menuBarColorfulIcon)
                    Picker("状态栏固定显示设备", selection: $draft.menuBarPinnedDeviceID) {
                        Text("自动（本机 Mac）").tag(Optional<String>.none)
                        ForEach(hub.visibleDevices) { dev in
                            Text("\(dev.displayName) (\(dev.clampedLevel)%)").tag(Optional<String>.some(dev.id))
                        }
                    }
                    Toggle("开机自动启动 VoltGrid", isOn: $launchAtLogin)
                        .onChange(of: launchAtLogin) { _, enabled in
                            do {
                                if enabled {
                                    try SMAppService.mainApp.register()
                                } else {
                                    try SMAppService.mainApp.unregister()
                                }
                            } catch {
                                feedbackMessage = "开机启动设置失败（需将 App 放入 /Applications）：\(error.localizedDescription)"
                            }
                        }
                }
                #endif

                Section("局域网零配置同步（Wi-Fi 内毫秒级同步）") {
                    Toggle("自动发现局域网设备（Bonjour）", isOn: $draft.lanAutoDiscovery)
                    #if os(macOS)
                    HStack {
                        Text("本机 Hub 端口")
                            .layoutPriority(1)
                        Spacer()
                        TextField("", value: $draft.lanServerPort, format: .number.grouping(.never), prompt: Text("18282"))
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 96)
                    }
                    let ips = LANHubServer.localIPAddresses()
                    if !ips.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("本机局域网接口地址（供 iPhone / 快捷指令 / Android 上报）：")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ForEach(ips, id: \.self) { ip in
                                Text("http://\(ip):\(String(draft.lanServerPort))")
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    #endif
                    TextField("固定 Mac Hub 地址", text: $draft.manualHubURL, prompt: Text("可选，如 Tailscale / 局域网 IP"))
                    SecureField("接口访问密钥", text: $draft.apiSecret, prompt: Text("可选，X-VoltGrid-Secret"))
                }

                Section("公网跨设备同步（免费，无需 $99 Apple 开发者账号）") {
                    Picker("云端同步方式", selection: $draft.cloudMode) {
                        ForEach(CloudSyncMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }

                    if draft.cloudMode == .githubGist {
                        SecureField("GitHub Token", text: $draft.githubToken, prompt: Text("只需勾选 gist 权限"))
                        TextField("私密 Gist ID", text: $draft.githubGistID, prompt: Text("留空可点下方一键自动创建"))
                        Button {
                            Task { await autoCreateGist() }
                        } label: {
                            if isCreatingGist {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("一键自动创建私密 Gist", systemImage: "wand.and.stars")
                            }
                        }
                        .disabled(draft.githubToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isCreatingGist)

                        Text("两台 iPhone、iPad 与 Mac 填入相同的 Token 和 Gist ID，出门用 5G 也能实时同步全部设备和小组件。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if draft.cloudMode == .customHTTP {
                        TextField("同步 API URL", text: $draft.customSyncURL, prompt: Text("支持项目内置 Cloudflare Worker"))
                        Text("可一键部署项目 worker/cloudflare-worker.js 到 Cloudflare Workers 免费版（每日 10 万次免费请求）。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("本机信息与测试") {
                    HStack(spacing: 12) {
                        Text("本机唯一 ID")
                            .layoutPriority(1)
                        Spacer(minLength: 12)
                        Text(hub.localDeviceID)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                    Button("保存并立即测试同步") {
                        hub.saveSyncConfig(draft)
                        Task {
                            await hub.refreshAll()
                            feedbackMessage = hub.syncStatus.label
                        }
                    }
                    .buttonStyle(.borderedProminent)

                    if let feedbackMessage {
                        Text(feedbackMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("设置与跨端同步")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        hub.saveSyncConfig(draft)
                        dismiss()
                    }
                }
            }
        }
        .frame(minWidth: 540, idealWidth: 580, minHeight: 580, idealHeight: 640)
    }

    private func autoCreateGist() async {
        let token = draft.githubToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        isCreatingGist = true
        defer { isCreatingGist = false }
        do {
            let newID = try await SyncEngine.shared.createPrivateGist(token: token, initialDevices: hub.devices)
            draft.githubGistID = newID
            hub.saveSyncConfig(draft)
            feedbackMessage = "已创建私密 Gist：\(newID)，将同一 Token 和 Gist ID 填入其他设备即可互通。"
        } catch {
            feedbackMessage = "创建 Gist 失败：\(error.localizedDescription)"
        }
    }
}
