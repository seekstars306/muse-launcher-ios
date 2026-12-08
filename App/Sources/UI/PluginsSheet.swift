import SwiftUI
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

    private var l10n: L10n { vm.l10n }
    private var palette: ThemePalette { vm.palette }

    var body: some View {
        NavigationStack {
            List {
                Section(l10n.zh ? "已安装插件 (\(vm.installedPlugins.count))" : "Installed Plugins (\(vm.installedPlugins.count))") {
                    if vm.installedPlugins.isEmpty {
                        Text(l10n.zh ? "暂未安装任何插件，可从下方在线插件库一键安装或导入本地 .zip" : "No plugins installed. Install from the online catalog below or import a local .zip.")
                            .font(.caption)
                            .foregroundStyle(palette.textMuted)
                    } else {
                        ForEach(vm.installedPlugins) { plugin in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(l10n.zh ? plugin.manifest.name : plugin.manifest.nameEn)
                                        .font(.subheadline.weight(.semibold))
                                    Text("v\(plugin.manifest.version) · \(plugin.manifest.id)")
                                        .font(.caption2)
                                        .foregroundStyle(palette.textMuted)
                                }
                                Spacer()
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
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(palette.deleteRed)
                            }
                        }
                    }

                    Button {
                        isImportingZip = true
                    } label: {
                        Label(l10n.zh ? "导入本地插件 .zip" : "Import Local Plugin .zip", systemImage: "doc.zipper")
                    }
                }

                Section(l10n.zh ? "官方在线插件库" : "Official Online Catalog") {
                    Button {
                        fetchCatalog()
                    } label: {
                        HStack {
                            Label(l10n.zh ? "刷新在线插件库" : "Refresh Online Catalog", systemImage: "arrow.clockwise")
                            Spacer()
                            if isLoadingCatalog {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(isLoadingCatalog)

                    ForEach(catalog) { entry in
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.displayName(zh: l10n.zh))
                                    .font(.subheadline.weight(.semibold))
                                Text(entry.displayDescription(zh: l10n.zh))
                                    .font(.caption)
                                    .foregroundStyle(palette.textMuted)
                                    .lineLimit(2)
                                Text("v\(entry.version) · \(entry.id)")
                                    .font(.caption2)
                                    .foregroundStyle(palette.textDim)
                            }
                            Spacer()
                            if installingId == entry.id {
                                ProgressView().controlSize(.small)
                            } else {
                                Button(l10n.zh ? "安装" : "Install") {
                                    installCatalogEntry(entry)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    if let statusMessage {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(palette.blue)
                    }
                }
            }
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
