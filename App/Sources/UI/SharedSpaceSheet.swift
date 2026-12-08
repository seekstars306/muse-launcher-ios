import SwiftUI
import UniformTypeIdentifiers
import MuseCore

struct SharedSpaceSheet: View {
    @ObservedObject var vm: LauncherViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var workspaceName: String = ""
    @State private var selectedAccounts: Set<Int64> = []
    @State private var exportZipDoc: BinaryFileDocument?
    @State private var isExportingZip: Bool = false
    @State private var statusText: String?

    private var l10n: L10n { vm.l10n }
    private var palette: ThemePalette { vm.palette }

    var body: some View {
        NavigationStack {
            List {
                Section(l10n.zh ? "新建本地共享空间（创建后绑定账号不可变更）" : "New Shared Workspace (bound accounts locked on creation)") {
                    TextField(l10n.zh ? "空间名称" : "Workspace Name", text: $workspaceName)
                    ForEach(vm.accounts) { acct in
                        Button {
                            if selectedAccounts.contains(acct.id) {
                                selectedAccounts.remove(acct.id)
                            } else {
                                selectedAccounts.insert(acct.id)
                            }
                        } label: {
                            HStack {
                                Image(systemName: selectedAccounts.contains(acct.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selectedAccounts.contains(acct.id) ? palette.blue : palette.textDim)
                                Text(acct.name)
                                    .foregroundStyle(palette.textPrimary)
                            }
                        }
                    }
                    Button {
                        createWorkspace()
                    } label: {
                        Label(l10n.zh ? "创建共享空间" : "Create Workspace", systemImage: "folder.badge.plus")
                    }
                    .disabled(selectedAccounts.isEmpty)
                }

                Section(l10n.zh ? "共享空间列表 (\(vm.sharedWorkspaces.count))" : "Workspaces (\(vm.sharedWorkspaces.count))") {
                    if vm.sharedWorkspaces.isEmpty {
                        Text(l10n.zh ? "零登录、零服务器的跨账号本地共享区，支持导出 .musespace.zip" : "Zero-server local shared space across bound accounts with .musespace.zip export.")
                            .font(.caption)
                            .foregroundStyle(palette.textMuted)
                    } else {
                        ForEach(vm.sharedWorkspaces) { ws in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(ws.workspaceName).font(.headline)
                                    Spacer()
                                    Text("\(ws.items.count) \(l10n.zh ? "个文件" : "files")")
                                        .font(.caption)
                                        .foregroundStyle(palette.textMuted)
                                }
                                Text(ws.boundAccountNames.joined(separator: " · "))
                                    .font(.caption2)
                                    .foregroundStyle(palette.blue)
                                HStack {
                                    Button(l10n.zh ? "导出 .musespace.zip" : "Export .musespace.zip") {
                                        if let data = try? vm.sharedSpaceStore.exportArchive(workspaceId: ws.workspaceId) {
                                            exportZipDoc = BinaryFileDocument(data: data)
                                            isExportingZip = true
                                        }
                                    }
                                    .font(.caption.weight(.medium))
                                    Spacer()
                                    Button(l10n.delete, role: .destructive) {
                                        vm.sharedSpaceStore.deleteWorkspace(workspaceId: ws.workspaceId)
                                        vm.refreshExtendedStores()
                                    }
                                    .font(.caption)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    if let statusText {
                        Text(statusText).font(.caption).foregroundStyle(palette.green)
                    }
                }
            }
            .navigationTitle(l10n.sharedSpaceTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n.done) { dismiss() }
                }
            }
            .fileExporter(
                isPresented: $isExportingZip,
                document: exportZipDoc,
                contentType: .zip,
                defaultFilename: "workspace.musespace.zip"
            ) { result in
                if case .success = result {
                    statusText = l10n.zh ? "已导出 .musespace.zip" : "Exported .musespace.zip"
                }
            }
        }
    }

    private func createWorkspace() {
        let ids = Array(selectedAccounts).sorted()
        let names = ids.compactMap { id in vm.accounts.first(where: { $0.id == id })?.name }
        if (try? vm.sharedSpaceStore.createWorkspace(name: workspaceName, boundAccountIds: ids, boundAccountNames: names)) != nil {
            workspaceName = ""
            selectedAccounts.removeAll()
            vm.refreshExtendedStores()
        }
    }
}

struct BinaryFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data, .zip] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
