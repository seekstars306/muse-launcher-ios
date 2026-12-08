import SwiftUI
import UniformTypeIdentifiers
import MuseCore

struct GlobalSettingsSheet: View {
    @ObservedObject var vm: LauncherViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var includeProxyCredentials: Bool = false
    @State private var exportDocument: BackupJsonDocument?
    @State private var isExporting: Bool = false
    @State private var isImporting: Bool = false
    @State private var pendingImportAccounts: [Account]?
    @State private var pendingImportSummary: AccountBackup.ImportSummary?
    @State private var feedbackMessage: String?
    @State private var credPassword: String = ""
    @State private var exportCredDoc: BinaryFileDocument?
    @State private var isExportingCred: Bool = false
    @State private var isImportingCred: Bool = false
    @State private var pendingCredData: Data?
    @State private var showCredImportPasswordPrompt: Bool = false
    @State private var showCredExportPasswordPrompt: Bool = false

    private var l10n: L10n { vm.l10n }
    private var palette: ThemePalette { vm.palette }

    var body: some View {
        NavigationStack {
            Form {
                Section(l10n.appearanceSection) {
                    Toggle(l10n.darkModeLabel, isOn: Binding(
                        get: { vm.isDarkMode },
                        set: { vm.setDarkMode($0) }
                    ))

                    Picker(l10n.languageLabel, selection: Binding(
                        get: { vm.language },
                        set: { vm.setLanguage($0) }
                    )) {
                        Text(l10n.langSystem).tag(AppLanguage.system)
                        Text(l10n.langZh).tag(AppLanguage.zhHans)
                        Text(l10n.langEn).tag(AppLanguage.en)
                    }
                }

                Section(l10n.keepAwakeSection) {
                    Toggle(l10n.keepAwakeLabel, isOn: Binding(
                        get: { vm.keepScreenAwake },
                        set: { vm.setKeepScreenAwake($0) }
                    ))
                    Toggle(l10n.taskBoardLabel, isOn: Binding(
                        get: { vm.taskBoardEnabled },
                        set: { vm.setTaskBoardEnabled($0) }
                    ))
                }

                Section(l10n.autoApproveSection) {
                    Picker(l10n.autoApproveSection, selection: Binding(
                        get: { vm.autoApproveLevel },
                        set: { vm.setAutoApproveLevel($0) }
                    )) {
                        Text(l10n.autoApproveOff).tag(AutoApproveLevel.off)
                        Text(l10n.autoApproveFg).tag(AutoApproveLevel.foreground)
                        Text(l10n.autoApproveMulti).tag(AutoApproveLevel.multiAccount)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section(l10n.encryptedCredSection) {
                    Button {
                        credPassword = ""
                        showCredExportPasswordPrompt = true
                    } label: {
                        Label(l10n.exportMuseCred, systemImage: "lock.doc")
                    }

                    Button {
                        isImportingCred = true
                    } label: {
                        Label(l10n.importMuseCred, systemImage: "key.fill")
                    }
                }

                Section(l10n.backupSection) {
                    Toggle(l10n.includeProxyCreds, isOn: $includeProxyCredentials)

                    Button {
                        if let json = vm.exportBackupJson(includeCredentials: includeProxyCredentials) {
                            exportDocument = BackupJsonDocument(text: json)
                            isExporting = true
                        }
                    } label: {
                        Label(l10n.exportBackup, systemImage: "square.and.arrow.up")
                    }

                    Button {
                        isImporting = true
                    } label: {
                        Label(l10n.importBackup, systemImage: "square.and.arrow.down")
                    }

                    if let feedbackMessage {
                        Text(feedbackMessage)
                            .font(.caption)
                            .foregroundStyle(palette.green)
                    }
                }

                Section(l10n.updateSection) {
                    HStack {
                        Text("Muse Launcher iOS")
                        Spacer()
                        Text("v\(vm.currentAppVersion)")
                            .foregroundStyle(palette.textMuted)
                    }

                    Button {
                        vm.checkForUpdates()
                    } label: {
                        HStack {
                            Label(l10n.checkUpdate, systemImage: "arrow.triangle.2.circlepath")
                            Spacer()
                            if vm.isCheckingUpdate {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(vm.isCheckingUpdate)

                    if let release = vm.latestRelease {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(release.tagName) — \(release.title)")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.blue)
                            Button(l10n.openReleasePage) {
                                UIApplication.shared.open(release.ipaDownloadUrl ?? release.htmlUrl)
                            }
                            .font(.footnote.weight(.medium))
                        }
                    } else if let msg = vm.updateMessage {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(palette.textMuted)
                    }
                }
            }
            .navigationTitle(l10n.globalSettings)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n.done) { dismiss() }
                }
            }
            .fileExporter(
                isPresented: $isExporting,
                document: exportDocument,
                contentType: .json,
                defaultFilename: "muse-accounts-backup.json"
            ) { result in
                if case .success = result {
                    feedbackMessage = l10n.zh ? "导出成功" : "Export completed"
                }
            }
            .fileImporter(
                isPresented: $isImporting,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                guard case .success(let urls) = result, let url = urls.first else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let raw = try? String(contentsOf: url, encoding: .utf8),
                      let parsed = AccountBackup.parseImport(raw) else {
                    feedbackMessage = l10n.zh ? "备份文件格式无效" : "Invalid backup JSON file"
                    return
                }
                pendingImportAccounts = parsed
                pendingImportSummary = AccountBackup.summarize(existing: vm.accounts, imported: parsed)
            }
            .alert(
                l10n.exportMuseCred,
                isPresented: $showCredExportPasswordPrompt
            ) {
                SecureField(l10n.zh ? "设置密码（至少 8 位）" : "Password (8+ chars)", text: $credPassword)
                Button(l10n.cancel, role: .cancel) {}
                Button(l10n.done) {
                    let pwd = credPassword
                    Task {
                        do {
                            let data = try await vm.exportEncryptedCredentials(password: pwd)
                            exportCredDoc = BinaryFileDocument(data: data)
                            isExportingCred = true
                        } catch {
                            feedbackMessage = error.localizedDescription
                        }
                    }
                }
            }
            .alert(
                l10n.importMuseCred,
                isPresented: $showCredImportPasswordPrompt
            ) {
                SecureField(l10n.zh ? "输入 .musecred 密码" : "Enter .musecred password", text: $credPassword)
                Button(l10n.cancel, role: .cancel) { pendingCredData = nil }
                Button(l10n.done) {
                    guard let data = pendingCredData else { return }
                    let pwd = credPassword
                    pendingCredData = nil
                    Task {
                        do {
                            let count = try await vm.importEncryptedCredentials(data: data, password: pwd)
                            feedbackMessage = l10n.zh ? "已导入 \(count) 个加密账号（含登录态）" : "Imported \(count) encrypted accounts"
                        } catch {
                            feedbackMessage = error.localizedDescription
                        }
                    }
                }
            }
            .fileExporter(
                isPresented: $isExportingCred,
                document: exportCredDoc,
                contentType: .data,
                defaultFilename: "muse-accounts.musecred"
            ) { result in
                if case .success = result {
                    feedbackMessage = l10n.zh ? ".musecred 导出成功" : ".musecred exported"
                }
            }
            .fileImporter(
                isPresented: $isImportingCred,
                allowedContentTypes: [.data],
                allowsMultipleSelection: false
            ) { result in
                guard case .success(let urls) = result, let url = urls.first else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    pendingCredData = data
                    credPassword = ""
                    showCredImportPasswordPrompt = true
                }
            }
            .alert(
                l10n.importBackup,
                isPresented: Binding(
                    get: { pendingImportSummary != nil },
                    set: { if !$0 { pendingImportSummary = nil; pendingImportAccounts = nil } }
                ),
                presenting: pendingImportSummary
            ) { _ in
                Button(l10n.cancel, role: .cancel) {}
                Button(l10n.done) {
                    if let list = pendingImportAccounts {
                        let s = vm.importBackupAccounts(list)
                        feedbackMessage = l10n.zh
                            ? "已导入 \(s.total) 个账号（新增 \(s.add) / 更新 \(s.update)）"
                            : "Imported \(s.total) accounts (+\(s.add) added, \(s.update) updated)"
                    }
                }
            } message: { s in
                Text(l10n.zh
                     ? "共识别 \(s.total) 个账号：将新增 \(s.add) 个、按 ID 更新 \(s.update) 个。"
                     : "Found \(s.total) accounts: \(s.add) will be added, \(s.update) updated by ID.")
            }
        }
    }
}

struct BackupJsonDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        if let data = configuration.file.regularFileContents,
           let str = String(data: data, encoding: .utf8) {
            self.text = str
        } else {
            self.text = "[]"
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
