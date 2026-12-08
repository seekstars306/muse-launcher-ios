import SwiftUI
import MuseCore

struct MergedPoolSheet: View {
    @ObservedObject var vm: LauncherViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var newPoolName: String = ""
    @State private var selectedMemberIds: Set<Int64> = []
    @State private var errorMsg: String?

    private var l10n: L10n { vm.l10n }
    private var palette: ThemePalette { vm.palette }

    var body: some View {
        NavigationStack {
            List {
                Section(l10n.zh ? "新建合并工作组（至少选 2 个账号）" : "Create Merged Workgroup (2+ accounts)") {
                    TextField(l10n.zh ? "工作组名称" : "Workgroup Name", text: $newPoolName)

                    ForEach(vm.accounts) { acct in
                        Button {
                            if selectedMemberIds.contains(acct.id) {
                                selectedMemberIds.remove(acct.id)
                            } else {
                                selectedMemberIds.insert(acct.id)
                            }
                        } label: {
                            HStack {
                                Image(systemName: selectedMemberIds.contains(acct.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selectedMemberIds.contains(acct.id) ? palette.blue : palette.textDim)
                                Text(acct.name)
                                    .foregroundStyle(palette.textPrimary)
                                Spacer()
                                if acct.logged {
                                    Circle().fill(palette.green).frame(width: 7, height: 7)
                                }
                            }
                        }
                    }

                    Button {
                        createPool()
                    } label: {
                        Label(l10n.zh ? "创建合并工作组" : "Create Workgroup", systemImage: "link.badge.plus")
                            .font(.subheadline.weight(.semibold))
                    }
                    .disabled(selectedMemberIds.count < 2)

                    if let errorMsg {
                        Text(errorMsg).font(.caption).foregroundStyle(palette.deleteRed)
                    }
                }

                Section(l10n.zh ? "已有合并工作组 (\(vm.mergedPools.count))" : "Workgroups (\(vm.mergedPools.count))") {
                    if vm.mergedPools.isEmpty {
                        Text(l10n.zh ? "暂无合并工作组，周额优先自动无感切号" : "No workgroups yet. Automatically rotates weekly quota first.")
                            .font(.caption)
                            .foregroundStyle(palette.textMuted)
                    } else {
                        ForEach(vm.mergedPools) { pool in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("\(pool.avatar) \(pool.name)")
                                        .font(.headline)
                                    Spacer()
                                    Text("\(pool.memberAccountIds.count) \(l10n.zh ? "成员" : "members")")
                                        .font(.caption)
                                        .foregroundStyle(palette.textMuted)
                                }
                                let decision = vm.mergedPoolStore.evaluateQuotaDecision(poolId: pool.id)
                                Text(l10n.zh
                                     ? "周额可用：\(decision.weeklyAvailableCount) · 余额可用：\(decision.balanceAvailableCount)"
                                     : "Weekly available: \(decision.weeklyAvailableCount) · Balance available: \(decision.balanceAvailableCount)")
                                    .font(.caption)
                                    .foregroundStyle(palette.blue)

                                HStack(spacing: 12) {
                                    Button(l10n.zh ? "切入工作组" : "Open Active") {
                                        vm.selectAccount(id: pool.activeAccountId)
                                        dismiss()
                                    }
                                    .font(.caption.weight(.semibold))

                                    Spacer()

                                    Button(l10n.delete, role: .destructive) {
                                        vm.mergedPoolStore.deletePool(id: pool.id)
                                        vm.refreshExtendedStores()
                                    }
                                    .font(.caption)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle(l10n.mergedPoolsTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n.done) { dismiss() }
                }
            }
        }
    }

    private func createPool() {
        errorMsg = nil
        do {
            _ = try vm.mergedPoolStore.createPool(
                name: newPoolName,
                memberAccountIds: Array(selectedMemberIds).sorted()
            )
            newPoolName = ""
            selectedMemberIds.removeAll()
            vm.refreshExtendedStores()
        } catch {
            errorMsg = error.localizedDescription
        }
    }
}
