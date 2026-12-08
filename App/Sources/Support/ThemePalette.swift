import SwiftUI

/// Color palette aligned 1:1 with Android `muse-launcher` light & dark themes.
struct ThemePalette {
    let isDark: Bool

    var bg: Color { isDark ? Color(hex: 0x0D0E11) : Color(hex: 0xF2F4F7) }
    var chatBg: Color { isDark ? Color(hex: 0x121316) : Color(hex: 0xFCFCFC) }
    var railBg: Color { isDark ? Color(hex: 0x0F1114) : Color(hex: 0xEFF1F5) }
    var drawerBg: Color { isDark ? Color(hex: 0x121419) : Color(hex: 0xF7F8FA) }
    var cardBg: Color { isDark ? Color(hex: 0x1D1F24) : Color(hex: 0xFFFFFF) }
    var textPrimary: Color { isDark ? Color(hex: 0xE9EBEE) : Color(hex: 0x17191E) }
    var textMuted: Color { isDark ? Color(hex: 0x8A9099) : Color(hex: 0x5F6672) }
    var textDim: Color { isDark ? Color(hex: 0x686E78) : Color(hex: 0x8C93A0) }
    var iconPrimary: Color { isDark ? Color(hex: 0xAEB4BD) : Color(hex: 0x4A515C) }
    var blue: Color { isDark ? Color(hex: 0x3D7FFF) : Color(hex: 0x2F7CF6) }
    var green: Color { isDark ? Color(hex: 0x34C759) : Color(hex: 0x28B44D) }
    var line: Color { isDark ? Color(hex: 0x23262D) : Color(hex: 0xDCE1E8) }
    var rowActive: Color { isDark ? Color(hex: 0x1B2740) : Color(hex: 0xE3EEFF) }
    var inputBg: Color { isDark ? Color(hex: 0x0F1114) : Color(hex: 0xFFFFFF) }
    var dotOff: Color { isDark ? Color(hex: 0x4A4F57) : Color(hex: 0xB8BFC9) }
    var tileBg: Color { isDark ? Color(hex: 0x252932) : Color(hex: 0xEBF1FA) }
    var deleteRed: Color { isDark ? Color(hex: 0xC93B44) : Color(hex: 0xD63B46) }
    var fabBg: Color { isDark ? Color(hex: 0x1A1F2A).opacity(0.94) : Color.white.opacity(0.96) }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case zhHans = "zh-Hans"
    case en

    var id: String { rawValue }

    var isChinese: Bool {
        switch self {
        case .zhHans: return true
        case .en: return false
        case .system:
            let preferred = Locale.preferredLanguages.first ?? "en"
            return preferred.lowercased().hasPrefix("zh")
        }
    }

    var webAcceptLanguage: String {
        isChinese ? "zh-CN,zh;q=0.9,en;q=0.8" : "en-US,en;q=0.9"
    }
}

/// Instant live-switching bilingual copy (Simplified Chinese / English) without restarting the app.
struct L10n {
    let zh: Bool

    init(language: AppLanguage) {
        self.zh = language.isChinese
    }

    var appName: String { zh ? "Muse 登录器" : "Muse Launcher" }
    var accountsTitle: String { zh ? "账号列表" : "Accounts" }
    var searchPlaceholder: String { zh ? "按名称或标签搜索..." : "Search by name or tag..." }
    var addAccount: String { zh ? "添加账号" : "Add Account" }
    var addAccountSub: String { zh ? "新建独立隔离环境" : "New isolated profile" }
    var emptyTitle: String { zh ? "还没有账号" : "No accounts yet" }
    var emptySub: String { zh ? "点击下方按钮新建隔离环境并登录 muse.ai" : "Tap below to create an isolated profile for muse.ai" }
    var drawerFootnote: String { zh ? "每账号独立容器与代理 · 零上报" : "Isolated per-account container & proxy · Zero telemetry" }
    var globalSettings: String { zh ? "全局设置" : "Global Settings" }
    var backToMuse: String { zh ? "返回 Muse" : "Back to Muse" }
    var loggedIn: String { zh ? "已登录" : "Signed in" }
    var notLoggedIn: String { zh ? "未登录" : "Not signed in" }
    var proxyBadge: String { zh ? "独立代理" : "Proxy" }
    var deleteAccountTitle: String { zh ? "删除账号" : "Delete Account" }
    var deleteAccountMessage: String { zh ? "将永久清除该账号的所有隔离 Cookie 与本地数据，无法恢复。" : "This permanently erases all isolated cookies and local storage for this account." }
    var cancel: String { zh ? "取消" : "Cancel" }
    var delete: String { zh ? "删除" : "Delete" }
    var save: String { zh ? "保存" : "Save" }
    var done: String { zh ? "完成" : "Done" }
    var close: String { zh ? "关闭" : "Close" }

    // Account Config
    var accountConfigTitle: String { zh ? "账号配置" : "Account Settings" }
    var basicInfoSection: String { zh ? "基本资料" : "Profile" }
    var accountNameLabel: String { zh ? "账号名称" : "Account Name" }
    var avatarTextLabel: String { zh ? "文字头像（1-2字符或Emoji）" : "Text Avatar (1-2 chars or Emoji)" }
    var pickPhotoAvatar: String { zh ? "上传图片头像" : "Choose Image Avatar" }
    var clearPhotoAvatar: String { zh ? "清除图片头像" : "Remove Image Avatar" }
    var tagsLabel: String { zh ? "标签（逗号分隔）" : "Tags (comma separated)" }
    var proxySection: String { zh ? "独立代理（留空跟随系统 VPN）" : "Per-Account Proxy (empty = system VPN)" }
    var proxyPlaceholder: String { "http://user:pass@host:port / socks5://..." }
    var detectLocalProxy: String { zh ? "探测本机端口" : "Detect Local" }
    var testProxy: String { zh ? "测活" : "Test" }
    var testingProxy: String { zh ? "正在测活..." : "Testing..." }
    var proxyTestRequired: String { zh ? "修改代理后需测活通过才可保存" : "Proxy must pass health check before saving" }
    var shortcutSection: String { zh ? "快捷方式与深链接" : "Shortcuts & Deep Link" }
    var copyDeepLink: String { zh ? "复制直达链接（可用于快捷指令添加到主屏幕）" : "Copy Deep Link (use with Apple Shortcuts)" }
    var copied: String { zh ? "已复制" : "Copied" }

    // Global Settings
    var appearanceSection: String { zh ? "外观与语言" : "Appearance & Language" }
    var darkModeLabel: String { zh ? "夜间模式（与网页实时联动）" : "Dark Mode (synced with web)" }
    var languageLabel: String { zh ? "界面语言" : "Language" }
    var langSystem: String { zh ? "跟随系统" : "System" }
    var langZh: String { "简体中文" }
    var langEn: String { "English" }
    var keepAwakeSection: String { zh ? "前台运行" : "Foreground" }
    var keepAwakeLabel: String { zh ? "保持屏幕常亮（适合长任务监控）" : "Keep Screen Awake (for long tasks)" }
    var backupSection: String { zh ? "账号备份（兼容 Android 版 JSON）" : "Account Backup (Android JSON compatible)" }
    var includeProxyCreds: String { zh ? "导出包含代理账密（请妥善保管）" : "Include proxy credentials in export" }
    var exportBackup: String { zh ? "导出账号 JSON" : "Export Accounts JSON" }
    var importBackup: String { zh ? "导入账号 JSON" : "Import Accounts JSON" }
    var updateSection: String { zh ? "版本与更新" : "Version & Updates" }
    var checkUpdate: String { zh ? "检查 GitHub 新版本" : "Check GitHub Releases" }
    var upToDate: String { zh ? "已是最新版本" : "Up to date" }
    var openReleasePage: String { zh ? "打开 Release 页面下载 IPA" : "Open Release Page (.ipa)" }

    // Phase 2-4
    var autoApproveSection: String { zh ? "自动审批助手（iOS 前台模式）" : "Auto-Approve Assistant (iOS Foreground)" }
    var autoApproveOff: String { zh ? "L0 · 关闭" : "L0 · Off" }
    var autoApproveFg: String { zh ? "L1 · 仅当前页" : "L1 · Active Page" }
    var autoApproveMulti: String { zh ? "L2 · 应用内多账号同步" : "L2 · Multi-Account Sync" }
    var taskBoardLabel: String { zh ? "跨账号主任务面板（闲置零轮询）" : "Cross-Account Task Board (zero idle polling)" }
    var tasksTab: String { zh ? "任务" : "Tasks" }
    var clearAllTasks: String { zh ? "清空" : "Clear" }
    var noTasksEmpty: String { zh ? "暂无进行中或待审核任务" : "No active or pending review tasks" }
    var encryptedCredSection: String { zh ? "加密凭证迁移（兼容 Windows .musecred）" : "Encrypted Migration (Windows .musecred)" }
    var exportMuseCred: String { zh ? "导出 .musecred（含登录态）" : "Export .musecred (with sessions)" }
    var importMuseCred: String { zh ? "导入 .musecred" : "Import .musecred" }
    var mergedPoolsTitle: String { zh ? "合并工作组" : "Merged Workgroups" }
    var pluginsTitle: String { zh ? "扩展插件" : "Plugins" }
    var sharedSpaceTitle: String { zh ? "共享空间" : "Shared Space" }
}
