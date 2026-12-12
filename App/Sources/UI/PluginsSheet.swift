import SwiftUI
import UIKit
import UniformTypeIdentifiers
import MuseCore

struct PluginsSheet: View {
    @ObservedObject var vm: LauncherViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var catalog: [PluginManager.CatalogEntry] = []
    @State private var isLoadingCatalog: Bool = false
    @State private var installingId: String?
    @State private var statusMessage: String?
    @State private var isImportingZip: Bool = false
    @State private var mobileOnlyFilter: Bool = false
    @State private var thumbImages: [String: UIImage] = [:]

    private var l10n: L10n { vm.l10n }
    private var palette: ThemePalette { vm.palette }

    private var filteredCatalog: [PluginManager.CatalogEntry] {
        mobileOnlyFilter ? catalog.filter { $0.isMobileCompatible } : catalog
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Quick Actions Row
                    HStack(spacing: 10) {
                        Button {
                            isImportingZip = true
                        } label: {
                            Label(
                                l10n.zh ? "导入本地 .zip" : "Import .zip",
                                systemImage: "doc.zipper"
                            )
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(palette.blue)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        Button {
                            fetchCatalog()
                        } label: {
                            HStack(spacing: 6) {
                                if isLoadingCatalog {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                }
                                Text(l10n.zh ? "刷新插件库" : "Refresh")
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(palette.cardBg)
                            .foregroundStyle(palette.textPrimary)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(palette.line, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .disabled(isLoadingCatalog)
                    }

                    if let statusMessage {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(palette.blue)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(palette.blue.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    // Installed Section
                    VStack(alignment: .leading, spacing: 10) {
                        Text(l10n.zh ? "已安装插件 (\(vm.installedPlugins.count))" : "Installed Plugins (\(vm.installedPlugins.count))")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(palette.textMuted)

                        if vm.installedPlugins.isEmpty {
                            Text(l10n.zh ? "暂未安装任何插件，可从下方在线插件市场一键安装或导入本地 .zip" : "No plugins installed yet. Install from the market below or import a local .zip.")
                                .font(.caption)
                                .foregroundStyle(palette.textMuted)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(16)
                                .background(palette.cardBg)
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.line, lineWidth: 1))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        } else {
                            ForEach(vm.installedPlugins) { plugin in
                                installedCard(plugin)
                            }
                        }
                    }

                    // Online Market Section
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(l10n.zh ? "官方在线插件市场" : "Official Plugin Market")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(palette.textMuted)
                            Spacer()
                            HStack(spacing: 6) {
                                filterPill(title: l10n.zh ? "全部" : "All", active: !mobileOnlyFilter) {
                                    mobileOnlyFilter = false
                                }
                                filterPill(title: l10n.zh ? "适配手机" : "Mobile Ready", active: mobileOnlyFilter) {
                                    mobileOnlyFilter = true
                                }
                            }
                        }

                        if isLoadingCatalog && catalog.isEmpty {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(l10n.zh ? "正在获取在线插件清单…" : "Fetching plugin catalog…")
                                    .font(.caption)
                                    .foregroundStyle(palette.textMuted)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(20)
                            .background(palette.cardBg)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        } else if filteredCatalog.isEmpty {
                            Text(l10n.zh ? "暂无匹配的在线插件" : "No matching online plugins")
                                .font(.caption)
                                .foregroundStyle(palette.textMuted)
                                .frame(maxWidth: .infinity)
                                .padding(16)
                                .background(palette.cardBg)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        } else {
                            ForEach(filteredCatalog) { entry in
                                catalogCard(entry)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(palette.bg.ignoresSafeArea())
            .navigationTitle(l10n.pluginsTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n.done) { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $isImportingZip,
                allowedContentTypes: [.zip],
                allowsMultipleSelection: false
            ) { result in
                guard case .success(let urls) = result, let url = urls.first else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    let installed = try vm.pluginManager.installFromZipData(data)
                    vm.refreshExtendedStores()
                    statusMessage = (l10n.zh ? "已安装：" : "Installed: ") + installed.manifest.name
                } catch {
                    statusMessage = error.localizedDescription
                }
            }
            .onAppear {
                if catalog.isEmpty { fetchCatalog() }
            }
        }
    }

    @ViewBuilder
    private func installedCard(_ plugin: PluginManager.InstalledPlugin) -> some View {
        let localThumb = vm.pluginManager.installedThumbnailURL(for: plugin)
            .flatMap { UIImage(contentsOfFile: $0.path) }

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 11) {
                Color.clear
                    .frame(width: 92, height: 52)
                    .overlay {
                        ZStack {
                            placeholderGradient(for: plugin.manifest.id)
                            if let localThumb {
                                Image(uiImage: localThumb)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                Text(String(plugin.manifest.name.prefix(1)))
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(.white.opacity(0.45))
                            }
                        }
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 4) {
                    Text(l10n.zh ? plugin.manifest.name : plugin.manifest.nameEn)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        platformBadge(plugin.manifest.platform, overlay: false)
                        Text("v\(plugin.manifest.version)")
                            .font(.caption2)
                            .foregroundStyle(palette.textMuted)
                    }
                }

                Spacer(minLength: 4)

                Button(l10n.zh ? "启动" : "Launch") {
                    dismiss()
                    vm.launchPlugin(plugin)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button(role: .destructive) {
                    vm.pluginManager.uninstall(pluginId: plugin.manifest.id, deleteSaveData: false)
                    vm.refreshExtendedStores()
                } label: {
                    Image(systemName: "trash")
                        .font(.subheadline)
                }
                .buttonStyle(.plain)
                .foregroundStyle(palette.deleteRed)
            }

            let desc = l10n.zh ? plugin.manifest.description : plugin.manifest.descriptionEn
            if !desc.isEmpty {
                Text(desc)
                    .font(.caption)
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(2)
            }
        }
        .padding(12)
        .background(palette.cardBg)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private func catalogCard(_ entry: PluginManager.CatalogEntry) -> some View {
        let installed = vm.installedPlugins.first(where: { $0.manifest.id == entry.id })
        let needsUpdate = installed.map { $0.manifest.version != entry.version } ?? false

        VStack(alignment: .leading, spacing: 10) {
            // 16:9 Rounded Cover Banner (overlay ensures scaledToFill never expands card width)
            Color.clear
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay {
                    ZStack {
                        placeholderGradient(for: entry.id)

                        if let img = thumbImages[entry.thumbnailUrl] {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                        } else {
                            VStack(spacing: 4) {
                                Image(systemName: "puzzlepiece.extension.fill")
                                    .font(.title2)
                                    .foregroundStyle(.white.opacity(0.35))
                                Text(entry.displayName(zh: l10n.zh))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.5))
                            }
                        }

                        LinearGradient(
                            colors: [Color.black.opacity(0.32), .clear, Color.black.opacity(0.45)],
                            startPoint: .top,
                            endPoint: .bottom
                        )

                        VStack {
                            HStack {
                                platformBadge(entry.platform, overlay: true)
                                Spacer()
                                Text("v\(entry.version)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.black.opacity(0.65))
                                    .clipShape(Capsule())
                            }
                            Spacer()
                        }
                        .padding(9)
                    }
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .onAppear {
                    loadThumbnailIfNeeded(entry.thumbnailUrl)
                }

            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.displayName(zh: l10n.zh))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)

                    let metaParts = [entry.author, entry.formattedSize].filter { !$0.isEmpty }
                    if !metaParts.isEmpty {
                        Text(metaParts.joined(separator: " · "))
                            .font(.caption2)
                            .foregroundStyle(palette.textDim)
                    }
                }

                Spacer()

                if installingId == entry.id {
                    ProgressView().controlSize(.small)
                } else if installed == nil || needsUpdate {
                    Button(needsUpdate ? (l10n.zh ? "更新" : "Update") : (l10n.zh ? "安装" : "Install")) {
                        installCatalogEntry(entry)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                } else {
                    Text(l10n.zh ? "已安装" : "Installed")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.textMuted)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(palette.tileBg)
                        .clipShape(Capsule())
                }
            }

            let desc = entry.displayDescription(zh: l10n.zh)
            if !desc.isEmpty {
                Text(desc)
                    .font(.caption)
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(2)
            }

            if !entry.isMobileCompatible {
                Label(
                    l10n.zh ? "主要适配 PC 端，手机端操作体验可能受限" : "Optimized for PC — mobile layout may be cramped",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption2)
                .foregroundStyle(.orange)
            }
        }
        .padding(11)
        .background(palette.cardBg)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private func platformBadge(_ platform: String, overlay: Bool) -> some View {
        let norm = PluginManifest.normalizePlatform(platform)
        let iconName: String = norm == "mobile" ? "iphone" : (norm == "desktop" ? "desktopcomputer" : "laptopcomputer.and.iphone")
        let tint: Color = norm == "mobile" ? .blue : (norm == "desktop" ? .orange : .green)

        HStack(spacing: 4) {
            Image(systemName: iconName)
                .font(.system(size: 10, weight: .semibold))
            Text(PluginManifest.formatPlatformLabel(norm, zh: l10n.zh))
                .font(.system(size: 10.5, weight: .bold))
        }
        .foregroundStyle(overlay ? Color.white : tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(overlay ? tint.opacity(0.86) : tint.opacity(0.16))
        .clipShape(Capsule())
    }

    @ViewBuilder
    private func filterPill(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(active ? .white : palette.textMuted)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? palette.blue : palette.cardBg)
                .overlay(Capsule().stroke(active ? Color.clear : palette.line, lineWidth: 1))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func placeholderGradient(for id: String) -> LinearGradient {
        let hash = abs(id.hashValue)
        let palettes: [(Color, Color)] = [
            (Color(hex: 0x16222E), Color(hex: 0x0E1722)),
            (Color(hex: 0x1B2432), Color(hex: 0x10151F)),
            (Color(hex: 0x1F1D2B), Color(hex: 0x12101A)),
            (Color(hex: 0x152524), Color(hex: 0x0D1717))
        ]
        let pair = palettes[hash % palettes.count]
        return LinearGradient(colors: [pair.0, pair.1], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private func loadThumbnailIfNeeded(_ urlStr: String) {
        guard !urlStr.isEmpty, thumbImages[urlStr] == nil, let url = URL(string: urlStr) else { return }
        let proxy = vm.activeAccount?.proxy
        Task {
            let config = URLSessionConfiguration.ephemeral
            if let proxy, let pCfg = ProxyParser.makeNetworkProxyConfiguration(from: proxy) {
                config.proxyConfigurations = [pCfg]
            }
            config.timeoutIntervalForRequest = 10
            let session = URLSession(configuration: config)
            defer { session.invalidateAndCancel() }
            let raw: Data?
            if let (d, _) = try? await session.data(from: url), d.count <= 512 * 1024 {
                raw = d
            } else if let (d, _) = try? await URLSession.shared.data(from: url), d.count <= 512 * 1024 {
                raw = d
            } else {
                raw = nil
            }
            if let raw, let img = UIImage(data: raw) {
                await MainActor.run {
                    thumbImages[urlStr] = img
                }
            }
        }
    }

    private func fetchCatalog() {
        isLoadingCatalog = true
        statusMessage = nil
        let proxy = vm.activeAccount?.proxy
        Task {
            defer { isLoadingCatalog = false }
            let config = URLSessionConfiguration.ephemeral
            if let proxy, let pCfg = ProxyParser.makeNetworkProxyConfiguration(from: proxy) {
                config.proxyConfigurations = [pCfg]
            }
            config.timeoutIntervalForRequest = 12
            let session = URLSession(configuration: config)
            defer { session.invalidateAndCancel() }
            do {
                let (data, _) = try await session.data(from: PluginManager.defaultCatalogURL)
                let raw = String(data: data, encoding: .utf8) ?? ""
                catalog = PluginManager.parseCatalogJson(raw)
            } catch {
                // Direct fallback if proxy failed
                if let (data, _) = try? await URLSession.shared.data(from: PluginManager.defaultCatalogURL),
                   let raw = String(data: data, encoding: .utf8) {
                    catalog = PluginManager.parseCatalogJson(raw)
                } else {
                    statusMessage = error.localizedDescription
                }
            }
        }
    }

    private func installCatalogEntry(_ entry: PluginManager.CatalogEntry) {
        guard let url = URL(string: entry.downloadUrl) else { return }
        installingId = entry.id
        statusMessage = nil
        let proxy = vm.activeAccount?.proxy
        Task {
            defer { installingId = nil }
            do {
                let config = URLSessionConfiguration.ephemeral
                if let proxy, let pCfg = ProxyParser.makeNetworkProxyConfiguration(from: proxy) {
                    config.proxyConfigurations = [pCfg]
                }
                let session = URLSession(configuration: config)
                defer { session.invalidateAndCancel() }
                let zipData: Data
                if let (d, _) = try? await session.data(from: url) {
                    zipData = d
                } else {
                    let (d, _) = try await URLSession.shared.data(from: url)
                    zipData = d
                }
                let installed = try vm.pluginManager.installFromZipData(zipData, expectedSha256: entry.sha256)
                vm.refreshExtendedStores()
                statusMessage = (l10n.zh ? "已安装：" : "Installed: ") + installed.manifest.name
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }
}
