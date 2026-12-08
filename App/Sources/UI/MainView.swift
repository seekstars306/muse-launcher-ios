import SwiftUI
import MuseCore

struct MainView: View {
    @ObservedObject var vm: LauncherViewModel
    @State private var deleteCandidate: Account?
    @State private var backBtnOffset: CGSize = .zero
    @State private var showingTasksTab: Bool = false

    private var palette: ThemePalette { vm.palette }
    private var l10n: L10n { vm.l10n }

    var body: some View {
        ZStack(alignment: .leading) {
            palette.bg.ignoresSafeArea()

            HStack(spacing: 0) {
                if !vm.isFullscreen {
                    leftRail
                        .transition(.move(edge: .leading))
                }
                mainWebArea
            }

            // Fullscreen edge-reveal handle
            if vm.isFullscreen && !vm.isDrawerOpen {
                fullscreenRevealHandle
            }

            // Drawer dim backdrop & panel
            if vm.isDrawerOpen {
                Color.black.opacity(0.42)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.2)) {
                            vm.isDrawerOpen = false
                        }
                    }

                drawerPanel
                    .transition(.move(edge: .leading))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: vm.isFullscreen)
        .animation(.easeInOut(duration: 0.2), value: vm.isDrawerOpen)
        .sheet(item: $vm.editingAccount) { account in
            AccountConfigSheet(vm: vm, account: account)
        }
        .sheet(isPresented: $vm.isGlobalSettingsPresented) {
            GlobalSettingsSheet(vm: vm)
        }
        .sheet(isPresented: $vm.isMergedPoolSheetPresented) {
            MergedPoolSheet(vm: vm)
        }
        .sheet(isPresented: $vm.isPluginsSheetPresented) {
            PluginsSheet(vm: vm)
        }
        .sheet(isPresented: $vm.isSharedSpaceSheetPresented) {
            SharedSpaceSheet(vm: vm)
        }
        .sheet(isPresented: Binding(
            get: { vm.activePluginController != nil },
            set: { if !$0 { vm.activePluginController = nil } }
        )) {
            if let ctrl = vm.activePluginController {
                PluginRuntimeSheet(controller: ctrl, title: vm.activePluginTitle) {
                    vm.activePluginController = nil
                }
            }
        }
        .alert(
            l10n.zh ? "周额已耗尽 · 确认消耗余额" : "Weekly Quota Exhausted",
            isPresented: Binding(
                get: { vm.pendingBalanceApprovalPool != nil },
                set: { if !$0 { vm.pendingBalanceApprovalPool = nil } }
            ),
            presenting: vm.pendingBalanceApprovalPool
        ) { _ in
            Button(l10n.cancel, role: .cancel) { vm.pendingBalanceApprovalPool = nil }
            Button(l10n.zh ? "允许使用余额" : "Use Balance") {
                vm.approvePendingBalancePool()
            }
        } message: { pool in
            Text(l10n.zh
                 ? "合并工作组「\(pool.name)」全员周额已耗尽，是否切换到有余额的成员继续对话（至周额重置自动复原）？"
                 : "All weekly quotas in \"\(pool.name)\" are exhausted. Switch to a member with paid balance until weekly reset?")
        }
        .sheet(isPresented: Binding(
            get: { vm.activePopupWebView != nil },
            set: { if !$0 { vm.activePopupWebView = nil } }
        )) {
            if let popup = vm.activePopupWebView {
                PopupWebViewSheet(webView: popup, title: l10n.appName) {
                    vm.activePopupWebView = nil
                }
            }
        }
        .alert(
            l10n.deleteAccountTitle,
            isPresented: Binding(
                get: { deleteCandidate != nil },
                set: { if !$0 { deleteCandidate = nil } }
            ),
            presenting: deleteCandidate
        ) { target in
            Button(l10n.cancel, role: .cancel) {}
            Button(l10n.delete, role: .destructive) {
                vm.deleteAccount(id: target.id)
            }
        } message: { _ in
            Text(l10n.deleteAccountMessage)
        }
    }

    // MARK: - Left Narrow Avatar Rail

    private var leftRail: some View {
        VStack(spacing: 12) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    vm.isDrawerOpen = true
                }
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(palette.iconPrimary)
                    .frame(width: 38, height: 38)
            }
            .padding(.top, 6)

            Divider().background(palette.line)

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 12) {
                    ForEach(vm.filteredAccounts) { acct in
                        HStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(acct.id == vm.activeAccountId ? palette.blue : Color.clear)
                                .frame(width: 3, height: 22)

                            Button {
                                vm.selectAccount(id: acct.id)
                            } label: {
                                AccountAvatarView(
                                    account: acct,
                                    avatarStore: vm.avatarStore,
                                    palette: palette,
                                    size: 36,
                                    isActive: acct.id == vm.activeAccountId
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Button {
                        vm.addAccount()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(palette.iconPrimary)
                            .frame(width: 36, height: 36)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                                    .foregroundStyle(palette.line)
                            )
                    }
                    .padding(.top, 4)
                }
                .padding(.vertical, 4)
            }

            Spacer(minLength: 4)

            Divider().background(palette.line)

            VStack(spacing: 10) {
                Button {
                    vm.toggleDarkMode()
                } label: {
                    Image(systemName: vm.isDarkMode ? "sun.max.fill" : "moon.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(palette.iconPrimary)
                        .frame(width: 36, height: 32)
                }

                Button {
                    withAnimation { vm.isFullscreen = true }
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 16))
                        .foregroundStyle(palette.iconPrimary)
                        .frame(width: 36, height: 32)
                }
            }
            .padding(.bottom, 8)
        }
        .frame(width: 54)
        .background(palette.railBg.ignoresSafeArea(edges: .vertical))
        .overlay(alignment: .trailing) {
            Rectangle().fill(palette.line).frame(width: 0.5).ignoresSafeArea(edges: .vertical)
        }
    }

    // MARK: - Main Web Area

    private var mainWebArea: some View {
        ZStack {
            palette.chatBg.ignoresSafeArea()

            if vm.accounts.isEmpty {
                emptyStateView
            } else {
                AccountWebViewContainer(webView: vm.activeWebView)
                    .ignoresSafeArea(edges: vm.isFullscreen ? .all : .bottom)
            }

            // Top loading progress bar
            if vm.loadProgress > 0.01 && vm.loadProgress < 0.99 {
                VStack {
                    ProgressView(value: vm.loadProgress)
                        .tint(palette.blue)
                        .scaleEffect(x: 1, y: 0.6, anchor: .top)
                    Spacer()
                }
            }

            // Floating draggable "Back to Muse" button on external URLs
            if vm.isShowingExternalPage {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            vm.backToMuse()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.uturn.backward")
                                    .font(.system(size: 13, weight: .semibold))
                                Text(l10n.backToMuse)
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .foregroundStyle(palette.textPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(palette.fabBg)
                            .clipShape(Capsule())
                            .overlay(Capsule().strokeBorder(palette.blue, lineWidth: 1.2))
                            .shadow(color: .black.opacity(0.22), radius: 8, y: 4)
                        }
                        .offset(backBtnOffset)
                        .gesture(
                            DragGesture()
                                .onChanged { val in
                                    backBtnOffset = val.translation
                                }
                        )
                        .padding(.trailing, 16)
                        .padding(.bottom, 24)
                    }
                }
            }

            // Download progress banner
            if let dl = vm.activeDownload {
                VStack {
                    downloadBanner(dl)
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(palette.tileBg)
                    .frame(width: 72, height: 72)
                Text("m")
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .foregroundStyle(palette.blue)
            }
            Text(l10n.emptyTitle)
                .font(.title3.weight(.semibold))
                .foregroundStyle(palette.textPrimary)
            Text(l10n.emptySub)
                .font(.subheadline)
                .foregroundStyle(palette.textMuted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button {
                vm.addAccount()
            } label: {
                Label(l10n.addAccount, systemImage: "plus")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .background(palette.blue)
                    .clipShape(Capsule())
            }
            .padding(.top, 6)
        }
    }

    private var fullscreenRevealHandle: some View {
        VStack {
            Spacer()
            Button {
                withAnimation { vm.isFullscreen = false }
            } label: {
                RoundedRectangle(cornerRadius: 4)
                    .fill(palette.iconPrimary.opacity(0.45))
                    .frame(width: 6, height: 48)
                    .padding(.vertical, 16)
                    .padding(.horizontal, 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .gesture(
            DragGesture(minimumDistance: 16)
                .onEnded { val in
                    if val.translation.width > 24 {
                        withAnimation { vm.isFullscreen = false }
                    }
                }
        )
    }

    private func downloadBanner(_ dl: ActiveDownloadState) -> some View {
        HStack(spacing: 10) {
            Image(systemName: dl.isCompleted ? "checkmark.circle.fill" : (dl.errorMessage != nil ? "exclamationmark.triangle.fill" : "arrow.down.circle.fill"))
                .foregroundStyle(dl.isCompleted ? palette.green : (dl.errorMessage != nil ? palette.deleteRed : palette.blue))
                .font(.system(size: 18))

            VStack(alignment: .leading, spacing: 2) {
                Text(dl.fileName)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                if let err = dl.errorMessage {
                    Text(err)
                        .font(.caption2)
                        .foregroundStyle(palette.deleteRed)
                        .lineLimit(1)
                } else if let loc = dl.savedLocation {
                    Text(loc)
                        .font(.caption2)
                        .foregroundStyle(palette.textMuted)
                }
            }
            Spacer()
            if !dl.isCompleted && dl.errorMessage == nil {
                Button(l10n.cancel) {
                    vm.webPool.cancelCurrentDownload()
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.deleteRed)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(palette.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(palette.line, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
    }

    // MARK: - Slide-Over Account Drawer

    private var drawerPanel: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text(l10n.accountsTitle)
                    .font(.headline)
                    .foregroundStyle(palette.textPrimary)
                Text("(\(vm.accounts.count))")
                    .font(.subheadline)
                    .foregroundStyle(palette.textMuted)
                Spacer()
                Button {
                    vm.toggleDarkMode()
                } label: {
                    Image(systemName: vm.isDarkMode ? "sun.max.fill" : "moon.fill")
                        .foregroundStyle(palette.iconPrimary)
                        .frame(width: 32, height: 32)
                }
                Button {
                    withAnimation { vm.isDrawerOpen = false }
                } label: {
                    Image(systemName: "chevron.left")
                        .foregroundStyle(palette.iconPrimary)
                        .frame(width: 32, height: 32)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 10)

            // Search box
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(palette.textDim)
                    .font(.system(size: 14))
                TextField(l10n.searchPlaceholder, text: $vm.searchQuery)
                    .font(.subheadline)
                    .foregroundStyle(palette.textPrimary)
                    .autocorrectionDisabled()
                if !vm.searchQuery.isEmpty {
                    Button {
                        vm.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(palette.textDim)
                            .font(.system(size: 14))
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(palette.inputBg)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(palette.line, lineWidth: 0.8)
            )
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            // Optional Accounts / Tasks segmented switch when Task Board is enabled
            if vm.taskBoardEnabled {
                HStack(spacing: 6) {
                    Button {
                        showingTasksTab = false
                    } label: {
                        Text(l10n.accountsTitle)
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(!showingTasksTab ? palette.blue.opacity(0.18) : palette.cardBg)
                            .foregroundStyle(!showingTasksTab ? palette.blue : palette.textMuted)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    Button {
                        showingTasksTab = true
                    } label: {
                        HStack(spacing: 4) {
                            Text(l10n.tasksTab)
                            if vm.taskSnapshot.activeCount > 0 {
                                Text("\(vm.taskSnapshot.activeCount)")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(palette.blue)
                                    .foregroundStyle(.white)
                                    .clipShape(Capsule())
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(showingTasksTab ? palette.blue.opacity(0.18) : palette.cardBg)
                        .foregroundStyle(showingTasksTab ? palette.blue : palette.textMuted)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }

            if vm.taskBoardEnabled && showingTasksTab {
                drawerTaskBoardList
            } else {
            // Account list with drag-to-reorder
            List {
                ForEach(vm.filteredAccounts) { acct in
                    drawerAccountRow(acct)
                        .listRowInsets(EdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                .onMove { from, to in
                    if vm.searchQuery.isEmpty {
                        vm.moveAccounts(fromOffsets: from, toOffset: to)
                    }
                }

                // Add Account Card
                Button {
                    vm.addAccount()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(palette.blue)
                            .frame(width: 36, height: 36)
                            .background(palette.tileBg)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n.addAccount)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.textPrimary)
                            Text(l10n.addAccountSub)
                                .font(.caption)
                                .foregroundStyle(palette.textMuted)
                        }
                        Spacer()
                    }
                    .padding(10)
                    .background(palette.cardBg)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                            .foregroundStyle(palette.line)
                    )
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 6, leading: 10, bottom: 8, trailing: 10))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            }

            Divider().background(palette.line)

            // Bottom Extended Tools, Global Settings & Footnote
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    drawerToolPill(icon: "link", title: l10n.mergedPoolsTitle) {
                        vm.isMergedPoolSheetPresented = true
                    }
                    drawerToolPill(icon: "puzzlepiece.extension", title: l10n.pluginsTitle) {
                        vm.isPluginsSheetPresented = true
                    }
                    drawerToolPill(icon: "folder.badge.person.crop", title: l10n.sharedSpaceTitle) {
                        vm.isSharedSpaceSheetPresented = true
                    }
                }
                Button {
                    vm.isGlobalSettingsPresented = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "gearshape.fill")
                            .foregroundStyle(palette.iconPrimary)
                        Text(l10n.globalSettings)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.textPrimary)
                        Spacer()
                        if vm.latestRelease != nil {
                            Circle()
                                .fill(palette.deleteRed)
                                .frame(width: 8, height: 8)
                        }
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(palette.textDim)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(palette.cardBg)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)

                HStack(spacing: 5) {
                    Image(systemName: "lock.shield")
                        .font(.caption2)
                    Text(l10n.drawerFootnote)
                        .font(.caption2)
                }
                .foregroundStyle(palette.textDim)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(width: 296)
        .background(palette.drawerBg.ignoresSafeArea(edges: .vertical))
        .overlay(alignment: .trailing) {
            Rectangle().fill(palette.line).frame(width: 0.5).ignoresSafeArea(edges: .vertical)
        }
    }

    private var drawerTaskBoardList: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(l10n.tasksTab) (\(vm.taskSnapshot.totalCount))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.textMuted)
                Spacer()
                if vm.taskSnapshot.totalCount > 0 {
                    Button(l10n.clearAllTasks) {
                        vm.clearAllTasks()
                    }
                    .font(.caption)
                    .foregroundStyle(palette.deleteRed)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 6)

            if vm.taskSnapshot.tasks.isEmpty {
                Spacer()
                Text(l10n.noTasksEmpty)
                    .font(.caption)
                    .foregroundStyle(palette.textMuted)
                    .multilineTextAlignment(.center)
                    .padding()
                Spacer()
            } else {
                List(vm.taskSnapshot.tasks) { brief in
                    Button {
                        vm.openTask(brief)
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(brief.state == .needsReview ? Color.orange : (brief.state == .running ? palette.blue : palette.green))
                                .frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(brief.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)
                                if let name = vm.accounts.first(where: { $0.id == brief.accountId })?.name {
                                    Text(name)
                                        .font(.caption2)
                                        .foregroundStyle(palette.textMuted)
                                }
                            }
                            Spacer()
                        }
                        .padding(8)
                        .background(palette.cardBg)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 3, leading: 10, bottom: 3, trailing: 10))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private func drawerToolPill(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.blue)
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(palette.cardBg)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func drawerAccountRow(_ acct: Account) -> some View {
        let isActive = acct.id == vm.activeAccountId
        return HStack(spacing: 10) {
            AccountAvatarView(
                account: acct,
                avatarStore: vm.avatarStore,
                palette: palette,
                size: 38,
                isActive: isActive
            )

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(acct.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    if !acct.proxy.isEmpty {
                        Text(l10n.proxyBadge)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(palette.blue)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(palette.blue.opacity(0.14))
                            .clipShape(Capsule())
                    }
                }

                HStack(spacing: 6) {
                    Text(acct.logged ? l10n.loggedIn : l10n.notLoggedIn)
                        .font(.caption2)
                        .foregroundStyle(acct.logged ? palette.green : palette.textDim)
                    if !acct.tags.isEmpty {
                        Text("· " + acct.tags.joined(separator: " / "))
                            .font(.caption2)
                            .foregroundStyle(palette.textMuted)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 4)

            Button {
                vm.editingAccount = acct
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 14))
                    .foregroundStyle(palette.iconPrimary)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)

            Button {
                deleteCandidate = acct
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 14))
                    .foregroundStyle(palette.deleteRed.opacity(0.85))
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(isActive ? palette.rowActive : palette.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            vm.selectAccount(id: acct.id)
            withAnimation { vm.isDrawerOpen = false }
        }
    }
}
