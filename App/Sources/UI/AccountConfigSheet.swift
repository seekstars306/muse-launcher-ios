import SwiftUI
import PhotosUI
import MuseCore

struct AccountConfigSheet: View {
    @ObservedObject var vm: LauncherViewModel
    @Environment(\.dismiss) private var dismiss

    let original: Account

    @State private var name: String
    @State private var avatarText: String
    @State private var tagsText: String
    @State private var proxyText: String
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var pickedImage: UIImage?
    @State private var removeImage: Bool = false

    @State private var isTestingProxy: Bool = false
    @State private var isDetectingProxy: Bool = false
    @State private var lastTestedProxy: String?
    @State private var proxyProbeResult: ProxyProbeResult?
    @State private var copiedDeepLink: Bool = false

    private var l10n: L10n { vm.l10n }
    private var palette: ThemePalette { vm.palette }

    init(vm: LauncherViewModel, account: Account) {
        self.vm = vm
        self.original = account
        _name = State(initialValue: account.name)
        _avatarText = State(initialValue: account.avatar)
        _tagsText = State(initialValue: account.tags.joined(separator: ", "))
        _proxyText = State(initialValue: account.proxy)
    }

    private var normalizedProxy: String {
        let trimmed = proxyText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "" : ProxyParser.normalize(trimmed)
    }

    private var canSave: Bool {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return false }
        // Empty proxy or unchanged proxy is allowed without re-testing;
        // a newly modified non-empty proxy must pass health check before saving.
        if normalizedProxy.isEmpty || normalizedProxy == original.proxy {
            return true
        }
        return lastTestedProxy == normalizedProxy && proxyProbeResult?.success == true
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(l10n.basicInfoSection) {
                    HStack(spacing: 14) {
                        avatarPreview
                        VStack(alignment: .leading, spacing: 8) {
                            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                                Label(l10n.pickPhotoAvatar, systemImage: "photo")
                                    .font(.subheadline)
                            }
                            if (original.hasImage && !removeImage) || pickedImage != nil {
                                Button(l10n.clearPhotoAvatar, role: .destructive) {
                                    pickedImage = nil
                                    removeImage = true
                                }
                                .font(.caption)
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    TextField(l10n.accountNameLabel, text: $name)
                    TextField(l10n.avatarTextLabel, text: $avatarText)
                    TextField(l10n.tagsLabel, text: $tagsText)
                        .autocorrectionDisabled()
                }

                Section(l10n.proxySection) {
                    TextField(l10n.proxyPlaceholder, text: $proxyText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.system(.subheadline, design: .monospaced))

                    HStack(spacing: 12) {
                        Button {
                            detectLocalProxy()
                        } label: {
                            if isDetectingProxy {
                                ProgressView().controlSize(.small)
                            } else {
                                Label(l10n.detectLocalProxy, systemImage: "antenna.radiowaves.left.and.right")
                                    .font(.subheadline)
                            }
                        }
                        .disabled(isDetectingProxy || isTestingProxy)

                        Spacer()

                        Button {
                            testCurrentProxy()
                        } label: {
                            if isTestingProxy {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.small)
                                    Text(l10n.testingProxy)
                                }
                                .font(.subheadline)
                            } else {
                                Label(l10n.testProxy, systemImage: "bolt.horizontal.fill")
                                    .font(.subheadline.weight(.semibold))
                            }
                        }
                        .disabled(normalizedProxy.isEmpty || isTestingProxy)
                    }

                    if let res = proxyProbeResult {
                        HStack(spacing: 8) {
                            Image(systemName: res.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(res.success ? palette.green : palette.deleteRed)
                            if res.success {
                                let ipPart = res.exitIp ?? "-"
                                let locPart = res.country.map { " (\($0))" } ?? ""
                                Text("\(res.latencyMs) ms · \(res.protocolName) · \(ipPart)\(locPart)")
                                    .font(.caption)
                                    .foregroundStyle(palette.green)
                            } else {
                                Text(res.errorMessage ?? "Connection failed")
                                    .font(.caption)
                                    .foregroundStyle(palette.deleteRed)
                            }
                        }
                    } else if !normalizedProxy.isEmpty && normalizedProxy != original.proxy {
                        Text(l10n.proxyTestRequired)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                Section(l10n.shortcutSection) {
                    Button {
                        UIPasteboard.general.string = vm.deepLinkString(for: original)
                        copiedDeepLink = true
                    } label: {
                        HStack {
                            Label(l10n.copyDeepLink, systemImage: "link")
                                .font(.subheadline)
                            Spacer()
                            if copiedDeepLink {
                                Text(l10n.copied)
                                    .font(.caption)
                                    .foregroundStyle(palette.green)
                            }
                        }
                    }
                }
            }
            .navigationTitle(l10n.accountConfigTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n.save) {
                        saveChanges()
                    }
                    .disabled(!canSave)
                }
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        pickedImage = img
                        removeImage = false
                    }
                }
            }
        }
    }

    private var previewAccount: Account {
        var acct = original
        acct.name = name
        acct.avatar = avatarText
        acct.hasImage = original.hasImage && !removeImage
        return acct
    }

    @ViewBuilder
    private var avatarPreview: some View {
        if let pickedImage {
            Image(uiImage: pickedImage)
                .resizable()
                .scaledToFill()
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            AccountAvatarView(
                account: previewAccount,
                avatarStore: vm.avatarStore,
                palette: palette,
                size: 52,
                isActive: true,
                showLoginDot: false
            )
        }
    }

    private func detectLocalProxy() {
        isDetectingProxy = true
        Task {
            defer { isDetectingProxy = false }
            if let found = await ProxyProbe.detectLocalProxy() {
                proxyText = found
                testCurrentProxy()
            } else {
                proxyProbeResult = ProxyProbeResult(
                    success: false,
                    latencyMs: 0,
                    protocolName: "LOCAL",
                    errorMessage: l10n.zh ? "未探测到本机代理端口（若使用系统 VPN 请留空）" : "No local proxy port detected (leave empty for system VPN)"
                )
            }
        }
    }

    private func testCurrentProxy() {
        let target = normalizedProxy
        guard !target.isEmpty else { return }
        isTestingProxy = true
        proxyProbeResult = nil
        Task {
            defer { isTestingProxy = false }
            let res = await ProxyProbe.testProxy(target)
            lastTestedProxy = target
            proxyProbeResult = res
        }
    }

    private func saveChanges() {
        var updated = original
        updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAvatar = avatarText.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.avatar = trimmedAvatar.isEmpty ? String(updated.name.prefix(1)) : String(trimmedAvatar.prefix(2))
        updated.proxy = normalizedProxy
        updated.tags = tagsText
            .split(whereSeparator: { $0 == "," || $0 == "，" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        vm.saveAccountConfig(updated, newAvatarImage: pickedImage, removeAvatarImage: removeImage)
        dismiss()
    }
}
