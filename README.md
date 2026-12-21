# Muse Launcher for iOS · Muse 多账号启动器 iOS 版

<p align="center">
  <a href="#简体中文">简体中文</a> · <a href="#english">English</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/iOS-17.0%2B-007AFF" alt="iOS 17.0+">
  <img src="https://img.shields.io/badge/Swift-5.10%20SwiftUI%20%2B%20WKWebView-F05138" alt="SwiftUI + WKWebView">
  <img src="https://img.shields.io/badge/Language-%E4%B8%AD%E6%96%87%20%7C%20English-purple" alt="Bilingual">
</p>

---

<a id="简体中文"></a>
## 简体中文

[muse-launcher](https://github.com/seekstars306/muse-launcher)（Android 版）与 [muse-launcher-windows](https://github.com/seekstars306/muse-launcher-windows)（Windows 版）的 **iOS / iPadOS 原生手机端**。

基于 **iOS 17+ 原生 `WKWebsiteDataStore(forIdentifier:)`** 与 **容器级 `Network.ProxyConfiguration`**，为每个 `muse.ai` 账号提供完全独立的 Cookie / 存储容器与独立代理出口。零第三方广告与统计 SDK、零数据上报。

### ✨ 核心特性（v1.3.0 · 全阶段完成）

| 功能 | 说明 |
|---|---|
| 🔐 多账号原生隔离 | 每账号独立持久化 `WKWebsiteDataStore(forIdentifier:)`，Cookie（含 `httpOnly` `hatch_sess`）、localStorage、IndexedDB 彻底隔离 |
| 🌐 每账号独立代理 | 原生支持 `http` / `https` / `socks5` 与带账密代理（账密存入 iOS Keychain `ThisDeviceOnly`），留空即跟随系统 VPN/TUN |
| 📡 代理测活与端口探测 | 一键测试代理连通性（显示耗时、协议、出口 IP 与国家），测活通过才允许保存；支持扫描常见本机代理端口 |
| 🔗 合并工作组 | 周额最优先自动无感切号（全员周额耗尽前绝不偷偷扣余额，全耗尽后弹窗确认再切余额模式）与 WebSocket 额度信号监听 |
| 🧩 沙箱插件生态（Bridge v1） | 接入官方 `muse-launcher-plugins` 在线插件库与本地 `.zip` 导入；`muse-plugin://` 隔离沙箱 + 同步 Bridge Shim + 原生 `SFSpeechRecognizer` STT 与 `AVSpeechSynthesizer` TTS |
| 🤖 自动审批助手 & 主任务面板 | 支持 L0 / L1 / L2 前台分级自动审批 + 保持屏幕常亮模式；可选跨账号主任务面板（闲置零轮询，点击直达会话） |
| 🔐 `.musecred` 加密迁移 | 与 Windows 版 100% 字节级兼容（PBKDF2-HMAC-SHA256 600,000 次 + AES-256-GCM），支持带 `muse.ai` 登录态跨端迁移，同时兼容 Android JSON 备份 |
| 📂 本地共享空间 & 工作流引擎 | 零服务器跨账号共享空间（`.musespace.zip` 导出）与确定性 DAG 工作流调度引擎（`workflow.json` v1） |
| 📱 手机端交互与桌面小组件 | 左侧窄头像栏 + 抽屉拖动排序/搜索、日夜联动、中英热切、外链浮窗「返回 Muse」、OAuth 弹窗、媒体下载、语音直通、Apple Shortcuts 与 WidgetKit 桌面小组件 |

### 📦 安装方式（面向开源 / 极客用户，系统要求 iOS 17.0+）

> 所有正式版未签名 `.ipa` 与 `.sha256` 校验文件均由 GitHub Actions（`macos-15`）直接从本仓库源码公开构建并发布到 **[GitHub Releases](https://github.com/seekstars306/muse-launcher-ios/releases/latest)**，全程可复现、可校验。

#### 方式 1：SideStore / AltStore 订阅源一键安装与自动更新（推荐）
在手机上的 **SideStore** 或 **AltStore** 中添加本仓库官方源，后续新版本可像 App Store 一样一键升级：
```text
https://raw.githubusercontent.com/seekstars306/muse-launcher-ios/main/altstore-source.json
```
- 快捷添加（iPhone Safari 打开）：[添加到 SideStore](sidestore://source?url=https://raw.githubusercontent.com/seekstars306/muse-launcher-ios/main/altstore-source.json) · [添加到 AltStore](altstore://source?url=https://raw.githubusercontent.com/seekstars306/muse-launcher-ios/main/altstore-source.json)

#### 方式 2：电脑直连签名安装（Sideloadly / PlumeImpactor / 爱思助手）
1. 前往 **[GitHub Releases](https://github.com/seekstars306/muse-launcher-ios/releases/latest)** 下载最新 `MuseLauncher-iOS-v*.ipa`；
2. 用数据线连接 iPhone，在 Windows / macOS / Linux 上使用 **Sideloadly**、**PlumeImpactor** 或 **爱思助手（IPA 签名）** 拖入 `.ipa` 并用自己的 Apple ID 签名安装；
3. 首次打开前在手机 **设置 → 通用 → VPN 与设备管理** 中信任开发者证书（免费 Apple ID 每 7 天续签一次，保留全部账号数据）。

#### 方式 3：巨魔商店 TrollStore / 自签工具（免 7 天续签）
- 直接在 iPhone 浏览器下载 **[GitHub Releases](https://github.com/seekstars306/muse-launcher-ios/releases/latest)** 中的 `.ipa`，分享到 **TrollStore**、**Feather**、**ESign** 或 **轻松签** 即可安装。

### 🛠️ 构建与 CI

本仓库采用 **XcodeGen**（`project.yml`）+ **Swift Package**（`Packages/MuseCore`）管理，并自带 GitHub Actions（`.github/workflows/ios-build.yml`），推送代码或打 `v*` Tag 即可在 `macos-15` 上自动运行单元测试并输出未签名 `.ipa`：

```bash
# 1. 运行核心逻辑单元测试（macOS / Xcode）
cd Packages/MuseCore && swift test

# 2. 生成 Xcode 工程并打开
brew install xcodegen
xcodegen generate
open MuseLauncher.xcodeproj
```

### ⚠️ iOS 平台客观边界说明

- 由于 iOS 系统会在退后台约 5–30 秒后挂起应用进程，本版不提供无限期后台 JS 保活；长任务场景请在「全局设置」中开启「保持屏幕常亮」。

---

<a id="english"></a>
## English

Native **iOS / iPadOS** edition of [muse-launcher](https://github.com/seekstars306/muse-launcher), built with **SwiftUI + WKWebView (iOS 17.0+)**.

Each `muse.ai` account runs in its own persistent `WKWebsiteDataStore(forIdentifier:)` with container-level `Network.ProxyConfiguration` (HTTP / HTTPS / SOCKS5 + Keychain-backed credentials). Zero ads, zero telemetry.

### Highlights (v1.0.0 MVP)

- **True Per-Account Isolation**: Dedicated `WKWebsiteDataStore(forIdentifier:)` per account with `hatch_sess` login state detection.
- **Per-Account Proxy & Health Probe**: Independent HTTP/HTTPS/SOCKS5 proxy per container (credentials stored in iOS Keychain `ThisDeviceOnly`), or leave empty to follow system VPN/TUN.
- **Mobile-First UX**: Narrow left avatar rail, slide-over drawer with search & drag-to-reorder, fullscreen immersive mode, live dark/light theme sync, bilingual Chinese/English UI, OAuth popup sheets, and draggable "Back to Muse" pill.
- **Media, Voice & Backup**: Microphone permission pass-through for voice calls, HTTP(S)/`blob:`/`data:` downloads to Photos or Files (`Muse/`), Android-compatible JSON backup export/import, Apple Shortcuts (`AppIntents`), and Home Screen Quick Actions.
- **Automated IPA Builds**: Includes `project.yml` (XcodeGen) and `.github/workflows/ios-build.yml` to run `MuseCore` unit tests and build unsigned `.ipa` packages on `macos-15`.

### License

[MIT](LICENSE)

---

## 🙏 致谢与相关链接 / Acknowledgements & Links

特别感谢 **[LINUX DO](https://linux.do/)** 社区以及各位佬友在需求讨论、真机测试与问题反馈中给予的支持与建议！

- [LINUX DO](https://linux.do/) — 交流、反馈与灵感的发源社区 / Community & feedback
- [Muse Launcher for Android](https://github.com/seekstars306/muse-launcher) — Android 版
- [Muse Launcher for Windows](https://github.com/seekstars306/muse-launcher-windows) — Windows 桌面版
- [Muse Launcher Plugins Registry](https://github.com/seekstars306/muse-launcher-plugins) — 官方扩展插件商店索引
- [Muse Launcher Plugin Template](https://github.com/seekstars306/muse-plugin-template) — 官方插件开发模板
