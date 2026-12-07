# VoltGrid — 多端电量监控与桌面小组件中心（免付费 Apple 开发者账号）

VoltGrid 是一款面向 Apple 生态（macOS + iOS/iPadOS + WidgetKit 桌面/锁屏小组件）的原生 SwiftUI 多设备电量监控应用，完全脱离 App Store 沙盒与每年 99 美元的付费 Apple 开发者账号（CloudKit / App Groups）限制，支持在单台 Mac 上统一查看本机、iPhone/iPad、AirPods 与蓝牙外设的实时电量及健康状态。

---

## 核心特性

- **原厂质感桌面与锁屏小组件（macOS & iOS）**
  - 提供多设备环形网格（Grid）、紧凑列表（Dense）、单设备聚焦（Focus）及交互式翻页小组件，支持右键「编辑小组件」自由勾选需要展示的设备。
  - 针对 macOS 桌面液态玻璃（Liquid Glass）与深浅色模式单独优化矢量渲染与透明容器背景，息屏/二级桌面模式下充电图标清晰可见。
  - **免 App Groups 共享方案**：macOS 桌面小组件通过 `127.0.0.1:18282` 与 AppStorage 直接读取 Mac 主程序最新快照；iOS 端在填写个人开发 Team ID 后可使用 Shared Keychain 实现主 App 与小组件互通。

- **全通道本地电量采集**
  - **Mac 本机深度健康**：读取 `IOPowerSources` 与 `AppleSmartBattery`，实时展示电量、充放电功率（W）、健康度、循环次数、温度与预计时间。
  - **USB / Wi-Fi 直读配对 iPhone / iPad**：动态加载 macOS 原生 `MobileDevice.framework`，通过 USB 与 CoreDevice Wi-Fi 读取已信任配对设备的精确电量（`1%` 精度）。
  - **零证书 iPhone「快捷指令」极速上报（推荐）**：无需在 iPhone 安装任何额外 App、不占用免费个人账号仅有的 3 个开发证书槽位，只需在自带「快捷指令 → 自动化」设置插拔充电器触发，即可 1 秒内向 Mac 上报电量与充电状态。
  - **蓝牙外设与 AirPods**：结合 `IOKit` HID（键鼠/触控板/手柄）、`IOBluetoothDevice`（已连接 AirPods 左/右/充电盒精确电量）与 `CoreBluetooth`（标准 BLE 电量服务 `0x180F`/`0x2A19` 及已配对型号的 AirPods 开盖广播 `0x004C`）。
  - **AirPods 独立拆分**：支持将耳机与充电盒拆分为独立卡片管理。

- **历史记录、智能提醒与跨端同步**
  - 本地 SQLite3 记录电量变化曲线（支持今天 / 近 3 天 / 近 7 天 / 近 30 天）与 CSV 导出。
  - 5 类本地智能通知（低电量、高电量、长时间未充电、长时间未更新、每日定时播报）。
  - 3 种免费同步方式可选：局域网零配置（Bonjour `_voltgrid._tcp.` + 内置 HTTP Hub）、GitHub Private Gist 公网同步、或自定义 Cloudflare Worker（见 [worker/cloudflare-worker.js](worker/cloudflare-worker.js)）。

---

## 快速构建与使用

### 1. macOS 端构建与运行
1. 打开 `VoltGrid.xcodeproj`。
2. 在 Xcode 的 **Signing & Capabilities** 中为你自己的账号选择 **Team**（或在本地使用无签名 / 个人开发证书构建），运行 **`VoltGrid-macOS`** Scheme。
3. 打开桌面右键 → **编辑小组件** → 搜索 **VoltGrid** 添加到桌面，并可右键小组件自定义要显示的设备。

### 2. 零证书方案接入 iPhone / iPad（推荐，免装手机端 App）
如果不希望消耗免费 Apple 个人账号仅有的 3 个应用签名槽位，可直接使用 iOS 自带「快捷指令」向 Mac 本机 Hub（默认端口 `18282`）推送电量：

1. 在 iPhone 打开 **快捷指令 → 所有快捷指令 → `+`**，新建名为 `VoltGrid同步` 的指令：
   - 动作 1：**获取电池状态**
   - 动作 2：**获取 URL 内容**
     - URL：`http://<你的Mac局域网IP或主机名.local>:18282/api/v1/report`
     - 方法：`POST`，请求体：`JSON`
     - 字段：`name`（设备名）、`batteryLevel`（变量：电池电量）、`isCharging`（变量：正在充电）、`category`（`iPhone` 或 `iPad`）
2. 手动运行一次测试并选择 **始终允许** 局域网请求。
3. 切换到 **自动化 → `+` → 充电器**，勾选 **已连接** 与 **已断开**，选择 **立即运行** 并绑定 `VoltGrid同步`。

### 3. 可选：编译安装 iOS 客户端到真机
1. 如需使用 iOS 端 App 与手机桌面小组件，请在 Xcode 中为 `VoltGrid-iOS` 与 `VoltGridWidgets-iOS` 选择你自己的 **Development Team**，并将 `Shared/Storage/SharedKeychainStore.swift` 中的 `YOUR_TEAM_ID` 替换为你的 10 位 Apple Team ID，同时按需调整 `com.voltgrid.*` Bundle ID 前缀。
2. 选择真机目标运行 `VoltGrid-iOS`，首次运行请在手机「设置 → 通用 → VPN 与设备管理」中信任你的开发证书（免费个人账号签名每 7 天需续签一次）。

### 4. 通用 HTTP 上报接口示例
```bash
curl -X POST http://<你的Mac局域网IP>:18282/api/v1/report \
  -H "Content-Type: application/json" \
  -d '{"name":"My iPhone","batteryLevel":85,"isCharging":true,"category":"iPhone"}'
```

---

## 致谢、独立实现说明与免责声明（Acknowledgments & Disclaimer）

- **独立开源实现（Clean-Room Implementation）**：VoltGrid 为独立从零编写的原生 SwiftUI 开源项目。仓库内所有源码、工程脚本与应用图标均为独立创作，**不包含也未使用任何第三方闭源应用的源代码、逆向代码、二进制文件或美术素材**。
- **灵感与参考说明**：本项目在多设备电量聚合展现形式与交互体验上，参考和借鉴了 **Apple 原生「电池」小组件** 以及 **AllMyBatteries** 等同类优秀多端电量管理软件的设计思路；VoltGrid 与上述产品及开发商均**无任何官方关联、从属、合作或背书关系**。
- **适用范围与免责声明**：macOS 端通过本地接口读取已配对设备电量使用了系统私有框架 `MobileDevice.framework`，因此本项目**仅适用于个人学习、技术研究与本地自用，不用于向 Apple App Store 提交分发**。软件按 MIT License「按现状（AS IS）」提供，作者及贡献者不对使用本软件产生的任何直接或间接后果承担责任。
