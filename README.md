# VoltGrid — 多端电量监控与原生液态玻璃桌面小组件

<p align="center">
  <img src="./Shared/Assets.xcassets/AppIcon.appiconset/icon_128.png" width="108" alt="VoltGrid Icon" />
</p>

<p align="center">
  <b>Native SwiftUI multi-device battery monitor &amp; Apple-style desktop widgets for macOS and iOS (no paid developer account required).</b><br/>
  <sub>🤖 本项目代码架构、macOS 桌面小组件 1:1 视觉精修、蓝牙防误连及零证书快捷指令接入方案，由作者调用 AI 编程助手 <b>AGY（Antigravity）</b> 协助设计、修缮并调试完工。</sub>
</p>

<p align="center">
  <a href="https://github.com/zzho6688/VoltGrid/releases/latest"><b>📦 下载 macOS 成品安装包 (Releases)</b></a> ·
  <a href="#快速安装与使用">使用教程</a> ·
  <a href="#致谢独立实现说明与免责声明acknowledgments--disclaimer">致谢与声明</a>
</p>

---

## 界面预览（Screenshots）

<p align="center">
  <img src="./img/preview_widgets.png" width="840" alt="VoltGrid Liquid Glass Desktop Widgets" />
</p>

<p align="center">
  <img src="./img/preview_dashboard.png" width="800" alt="VoltGrid macOS Dashboard" />
</p>

---

## 核心特性（Features）

- **1:1 原生质感桌面与锁屏小组件（macOS & iOS）**
  - 提供多设备环形网格（Grid，4 槽位苹果风圆环）、紧凑列表（Dense，等高分行与 Ⓛ/Ⓡ 角标）、单设备聚焦（Focus）及交互式翻页小组件，支持桌面右键 **「编辑小组件」** 自由勾选展示设备。
  - 专为 macOS 桌面 **液态玻璃（Liquid Glass）** 与二级息屏模式定制透明容器与纯矢量闪电镂空，息屏不丢充电指示。
  - **免 App Groups 共享**：macOS 桌面小组件通过 `127.0.0.1:18282` 与主程序同步；iOS 端在填写个人开发 Team ID 后可通过 Shared Keychain 互通。

- **全通道电量采集与防误收保护**
  - **Mac 本机深度健康**：读取 `IOPowerSources` 与 `AppleSmartBattery`，实时显示电量、充放电功率（W）、健康度、循环次数、温度与剩余时间。
  - **USB / Wi-Fi 直读配对 iPhone / iPad**：动态加载 macOS 原生 `MobileDevice.framework`，通过有线与 CoreDevice Wi-Fi 读取已信任设备的 `1%` 精确电量。
  - **零证书 iPhone「快捷指令」秒级推送（推荐）**：无需在 iPhone 安装任何额外 App、**不占用苹果免费个人账号仅有的 3 个开发证书槽位**，利用 iOS 自带「快捷指令 → 自动化」在插拔充电器时毫秒级向 Mac 上报电量与充电状态；即使后续蓝牙继续更新电量，也会智能保留充电状态不被抹掉。
  - **蓝牙外设与 AirPods**：结合 `IOKit` HID、`IOBluetoothDevice`（AirPods 左/右/充电盒精确电量）与 `CoreBluetooth`（仅主动连接用户手动点「追踪」或已知名称的设备，绝不在后台乱连陌生邻居蓝牙并弹窗）。
  - **超时离线提醒**：设备超过 15 分钟未更新时自动变暗并标记橙色警示图标 `⚠️`，一眼区分实时电量与旧记录。

- **历史曲线、智能提醒与免费跨端同步**
  - 本地 SQLite3 记录电量曲线（今天 / 近 3 天 / 近 7 天 / 近 30 天）与 CSV 导出。
  - 5 类本地通知提醒与 3 种免费同步方式（局域网零配置 Bonjour、GitHub Private Gist、Cloudflare Worker 见 [worker/cloudflare-worker.js](worker/cloudflare-worker.js)）。

---

## 快速安装与使用

### 方式一：直接下载 macOS 成品压缩包（免编译，适合普通用户）
1. 前往本仓库右侧 **[Releases 页面](https://github.com/zzho6688/VoltGrid/releases/latest)** 下载最新版 `VoltGrid-macOS.zip`，解压后将 `VoltGrid.app` 拖入「应用程序」。
2. **首次打开说明**：由于本项目为免费开源且未使用每年 99 美元的付费 Apple 开发者公证证书（采用无个人信息的通用 ad-hoc 签名），首次打开若系统提示“无法验证开发者”或“已损坏”，请任选以下一种方式放行即可：
   - 在访达中按住 `Control` 键点击 `VoltGrid.app` → **打开**（或在「系统设置 → 隐私与安全性」点击 **仍要打开**）；
   - 或在终端执行一次移除隔离属性命令：
     ```bash
     xattr -cr /Applications/VoltGrid.app
     ```
3. 打开后建议在右上角 **「设置」→ 开启「开机自动启动 VoltGrid」**，平时点击窗口红叉关闭即可在后台持续为桌面小组件提供数据；在桌面右键 → **编辑小组件** → 搜索 **VoltGrid** 添加小组件。

### 方式二：接入 iPhone / iPad 零证书快捷指令（免装手机 App）
不消耗免费个人账号宝贵的 3 个应用签名槽位，在 iPhone 自带 **快捷指令** App 中新建指令 `VoltGrid同步`：
1. 动作 1：**获取电池状态**
2. 动作 2：**获取 URL 内容**
   - URL：`http://<你的Mac局域网IP或主机名.local>:18282/api/v1/report`
   - 方法：`POST`，请求体：`JSON`
   - 字段：`name`（设备名）、`batteryLevel`（变量：电池电量）、`isCharging`（变量：正在充电）、`category`（`iPhone` 或 `iPad`）
3. 手动试跑一次并点 **始终允许**，再到 **自动化 → `+` → 充电器** 勾选「已连接」和「已断开」（选 **立即运行**）绑定该快捷指令即可。

### 方式三：自行从源码构建（macOS & 可选 iOS 端）
1. 用 Xcode 打开 `VoltGrid.xcodeproj`，为需要编译的 Target 选择你自己的 **Development Team**，运行 **`VoltGrid-macOS`** 即可。
2. 如需编译 iOS 端 App 与手机小组件，请同时将 `Shared/Storage/SharedKeychainStore.swift` 中的 `YOUR_TEAM_ID` 替换为你的 10 位 Apple Team ID，并按需修改 `com.voltgrid.*` Bundle ID 前缀，再选择 **`VoltGrid-iOS`** 运行到真机。

### 通用 HTTP 上报接口示例
```bash
curl -X POST http://<你的Mac局域网IP>:18282/api/v1/report \
  -H "Content-Type: application/json" \
  -d '{"name":"My iPhone","batteryLevel":85,"isCharging":true,"category":"iPhone"}'
```

---

## 致谢、独立实现说明与免责声明（Acknowledgments & Disclaimer）

- **AI 协同设计声明**：本项目代码结构、交互体验修缮、macOS 液态玻璃小组件调优与蓝牙防误连机制均由作者调用 **AGY（Antigravity）** 协同完成设计与修缮。
- **独立开源实现（Clean-Room Implementation）**：VoltGrid 为独立从零编写的原生 SwiftUI 开源项目。仓库内所有源码、工程脚本与应用图标均为独立创作，**不包含也未使用任何第三方闭源应用的源代码、逆向代码、二进制文件或美术素材**。
- **灵感与参考说明**：本项目在多设备电量聚合展现形式与交互体验上，参考和借鉴了 **Apple 原生「电池」小组件** 以及 **AllMyBatteries**（以及开源社区如 **AirBattery**）等同类优秀多端电量管理软件的设计思路；VoltGrid 与上述产品及开发商均**无任何官方关联、从属、合作或背书关系**。
- **适用范围与免责声明**：macOS 端通过本地接口读取已配对设备电量使用了系统私有框架 `MobileDevice.framework`，因此本项目**仅适用于个人学习、技术研究与本地自用，不用于向 Apple App Store 提交分发**。软件按 [MIT License](./LICENSE)「按现状（AS IS）」提供，作者及贡献者不对使用本软件产生的任何直接或间接后果承担责任。
