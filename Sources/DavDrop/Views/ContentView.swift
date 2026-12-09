import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var quickConnectText: String = ""
    @State private var showQuickDropdown: Bool = false
    @State private var showServerPopover: Bool = false
    @FocusState private var isQuickConnectFocused: Bool
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        @Bindable var state = appState

        VStack(spacing: 0) {
            primaryHeaderRow
            secondaryContextRow

            if appState.viewMode == .browser, appState.connectedServer?.environment == .prod {
                Rectangle()
                    .fill(Color.red.opacity(0.78))
                    .frame(height: 2)
            } else {
                Rectangle()
                    .fill(DS.hairline)
                    .frame(height: 1)
            }

            ZStack(alignment: .top) {
                if appState.viewMode == .bookmarks || appState.connectedServer == nil {
                    BookmarksCanvasView()
                } else {
                    BrowserCanvasView()
                }

                // 点击/聚焦快速连接输入框时浮出的历史记录与书签下拉面板
                if showQuickDropdown && (appState.viewMode == .bookmarks || appState.connectedServer == nil) {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture {
                            closeQuickDropdown()
                        }

                    quickConnectDropdownPanel
                        .padding(.horizontal, 14)
                        .padding(.top, 4)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }

            Rectangle()
                .fill(DS.hairline)
                .frame(height: 1)

            TransferPanelView()
        }
        .background(DS.surfaceCanvas)
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .bottom) {
            if let toast = appState.toastMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(DS.accentIndigo)
                    Text(toast)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(DS.inkPrimary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(DS.surfaceElevated, in: Capsule())
                .overlay(Capsule().strokeBorder(DS.hairlineStrong, lineWidth: 1))
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                .padding(.bottom, appState.isTransferExpanded ? 196 : 42)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: appState.toastMessage)
        .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: showQuickDropdown)
        .onChange(of: isQuickConnectFocused) { _, focused in
            if focused && !mergedQuickOptions.isEmpty {
                showQuickDropdown = true
            }
        }
        .background {
            Button("") {
                isSearchFocused = true
            }
            .keyboardShortcut("f", modifiers: [.command])
            .opacity(0)
            .frame(width: 0, height: 0)
        }
        .sheet(isPresented: $state.showOpenConnectionSheet) {
            OpenConnectionSheet()
        }
        .sheet(isPresented: $state.showBookmarkEditor) {
            BookmarkEditorSheet(editingBookmark: appState.editingBookmark)
        }
        .sheet(isPresented: $state.showNewFolderSheet) {
            NewFolderSheet(parentPath: appState.newFolderTargetPath)
        }
        .alert("确认删除？", isPresented: $state.showDeleteConfirm) {
            Button("取消", role: .cancel) {
                appState.pendingDeleteItems = []
            }
            Button("删除", role: .destructive) {
                Task { await appState.confirmDelete() }
            }
        } message: {
            let count = appState.pendingDeleteItems.count
            let prefix = appState.connectedServer?.environment == .prod ? "【正式】" : ""
            if count == 1, let first = appState.pendingDeleteItems.first {
                Text("永久删除\(prefix)「\(first.name)」？")
            } else {
                Text("永久删除\(prefix)选中的 \(count) 项？")
            }
        }
    }

    // MARK: - 合并后的快速连接下拉选项（历史优先 + 书签去重 + 输入实时过滤）

    private struct QuickOption: Identifiable {
        let profile: ServerProfile
        let isBookmarked: Bool
        let isHistory: Bool
        var id: String { profile.connectionSignature }
    }

    private var mergedQuickOptions: [QuickOption] {
        let bookmarkSigs = Set(appState.store.bookmarks.map(\.connectionSignature))
        var seen = Set<String>()
        var result: [QuickOption] = []

        // 先放最近连接过的历史记录（若已存书签则带上书签标签）
        for item in appState.store.history {
            let sig = item.connectionSignature
            if seen.insert(sig).inserted {
                let matchedBookmark = appState.store.bookmarks.first { $0.connectionSignature == sig }
                result.append(QuickOption(
                    profile: matchedBookmark ?? item,
                    isBookmarked: bookmarkSigs.contains(sig),
                    isHistory: true
                ))
            }
        }
        // 再补充尚未在历史里的书签
        for item in appState.store.bookmarks {
            let sig = item.connectionSignature
            if seen.insert(sig).inserted {
                result.append(QuickOption(profile: item, isBookmarked: true, isHistory: false))
            }
        }

        let keyword = quickConnectText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !keyword.isEmpty else { return result }
        return result.filter {
            $0.profile.displayName.lowercased().contains(keyword)
                || $0.profile.fullURLDisplay.lowercased().contains(keyword)
        }
    }

    private func closeQuickDropdown() {
        showQuickDropdown = false
        isQuickConnectFocused = false
    }

    // MARK: - 第一层顶栏

    private var primaryHeaderRow: some View {
        HStack(spacing: 6) {
            Color.clear
                .frame(width: 76, height: 1)

            if appState.viewMode == .bookmarks || appState.connectedServer == nil {
                Text("书签")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(DS.inkPrimary)

                if let activeServer = appState.connectedServer {
                    ChromeIconButton(
                        systemImage: "folder",
                        title: "返回目录",
                        trailingImage: "chevron.right",
                        help: "返回 \(activeServer.displayName) (⌘B)"
                    ) {
                        closeQuickDropdown()
                        appState.viewMode = .browser
                    }
                }

                Spacer()

                HStack(spacing: 6) {
                    ChromeIconButton(
                        systemImage: "network",
                        title: "连接",
                        help: "打开连接 (⌘O)"
                    ) {
                        closeQuickDropdown()
                        appState.showOpenConnectionSheet = true
                    }

                    PrimaryPillButton(
                        systemImage: "plus",
                        title: "书签",
                        help: "新建书签"
                    ) {
                        closeQuickDropdown()
                        appState.editingBookmark = nil
                        appState.showBookmarkEditor = true
                    }
                }
            } else if let server = appState.connectedServer {
                ChromeIconButton(
                    systemImage: "chevron.left",
                    help: "书签 (⌘B)"
                ) {
                    appState.viewMode = .bookmarks
                }

                Button {
                    showServerPopover.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(server.environment.color ?? Color(red: 0.13, green: 0.72, blue: 0.45))
                            .frame(width: 6.5, height: 6.5)
                        Text(server.displayName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(DS.inkPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let color = server.environment.color {
                            SubtleBadge(text: server.environment.shortLabel, color: color)
                        }
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(DS.inkMuted)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .background(DS.surfaceElevated, in: RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous)
                            .strokeBorder(DS.hairlineStrong, lineWidth: 0.85)
                    )
                    .shadow(color: .black.opacity(0.03), radius: 2, y: 1)
                }
                .buttonStyle(TactileButtonStyle())
                .fixedSize(horizontal: true, vertical: false)
                .popover(isPresented: $showServerPopover, arrowEdge: .bottom) {
                    serverPopoverContent(current: server)
                }

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    PrimaryPillButton(
                        systemImage: "arrow.up",
                        title: "上传",
                        help: "上传 (⌘U)"
                    ) {
                        appState.openUploadPicker()
                    }

                    ChromeIconButton(
                        systemImage: "arrow.down.to.line",
                        isDisabled: appState.selectedItems.isEmpty,
                        help: "下载 (⇧⌘D)"
                    ) {
                        appState.downloadItems(appState.selectedItems)
                    }

                    ChromeIconButton(
                        systemImage: "folder.badge.plus",
                        help: "新建文件夹 (⇧⌘N)"
                    ) {
                        appState.presentNewFolderSheet()
                    }

                    ChromeIconButton(
                        systemImage: appState.uploadMode == .safeReplace ? "shield.lefthalf.filled" : "shield",
                        tint: appState.uploadMode == .safeReplace ? .orange : DS.inkPrimary,
                        isActive: appState.uploadMode == .safeReplace,
                        help: appState.uploadMode.label
                    ) {
                        appState.uploadMode = appState.uploadMode == .direct ? .safeReplace : .direct
                        appState.showToast(appState.uploadMode.label)
                    }

                    ChromeIconButton(
                        systemImage: "arrow.clockwise",
                        isDisabled: appState.isLoading,
                        help: "刷新 (⌘R)"
                    ) {
                        Task { await appState.refresh() }
                    }
                }
            }
        }
        .padding(.trailing, 14)
        .frame(height: 46)
        .background(DS.surfaceChrome)
    }

    // MARK: - 第二层上下文条（快速连接下拉框 + 筛选 / 面包屑 + 筛选）

    private var secondaryContextRow: some View {
        HStack(spacing: 8) {
            if appState.viewMode == .bookmarks || appState.connectedServer == nil {
                // 带历史记录下拉选项的快速连接框
                HStack(spacing: 7) {
                    Image(systemName: "bolt.horizontal.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DS.accentIndigo)

                    TextField("输入地址回车连接", text: $quickConnectText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .foregroundStyle(DS.inkPrimary)
                        .focused($isQuickConnectFocused)
                        .onSubmit {
                            let url = quickConnectText.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !url.isEmpty else { return }
                            closeQuickDropdown()
                            appState.quickConnect(urlString: url)
                        }
                        .onExitCommand {
                            closeQuickDropdown()
                        }

                    if !quickConnectText.isEmpty {
                        Button {
                            quickConnectText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(DS.inkMuted)
                        }
                        .buttonStyle(.plain)

                        Button {
                            closeQuickDropdown()
                            appState.quickConnect(urlString: quickConnectText)
                        } label: {
                            Text("连接")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(DS.primaryActionFg)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(DS.primaryActionBg, in: Capsule())
                        }
                        .buttonStyle(TactileButtonStyle())
                    }

                    if !mergedQuickOptions.isEmpty {
                        Button {
                            showQuickDropdown.toggle()
                        } label: {
                            Image(systemName: showQuickDropdown ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(DS.inkMuted)
                                .frame(width: 20, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("历史记录与书签")
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .frame(maxWidth: .infinity)
                .background(DS.surfaceField, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isQuickConnectFocused || showQuickDropdown ? DS.accentIndigo.opacity(0.45) : DS.hairlineStrong, lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.025), radius: 2, y: 1)

                searchFieldPill(placeholder: "筛选", width: 120)
            } else {
                HStack(spacing: 6) {
                    Button {
                        appState.goUp()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(appState.currentPath == "/" ? DS.inkMuted.opacity(0.4) : DS.inkSecondary)
                            .frame(width: 24, height: 24)
                            .background(DS.surfaceElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(DS.hairline, lineWidth: 0.85))
                    }
                    .buttonStyle(TactileButtonStyle())
                    .disabled(appState.currentPath == "/")
                    .help("上一级 (⌘↑)")

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(Array(appState.breadcrumbs.enumerated()), id: \.offset) { idx, crumb in
                                if idx > 0 {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(DS.inkMuted.opacity(0.65))
                                }
                                let isLast = idx == appState.breadcrumbs.count - 1
                                Button {
                                    appState.navigate(to: crumb.path)
                                } label: {
                                    HStack(spacing: 4) {
                                        if idx == 0 {
                                            Image(systemName: "folder")
                                                .font(.system(size: 11))
                                                .foregroundStyle(DS.inkMuted)
                                        }
                                        Text(idx == 0 ? "根目录" : crumb.title)
                                            .font(.system(size: 12, weight: isLast ? .semibold : .medium))
                                            .foregroundStyle(isLast ? DS.inkPrimary : DS.inkSecondary)
                                    }
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 2)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                searchFieldPill(placeholder: "筛选", width: 132)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 9)
        .padding(.top, 1)
        .background(DS.surfaceChrome)
    }

    // MARK: - 快速连接下拉选项面板（历史记录 + 书签合一）

    private var quickConnectDropdownPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("最近与书签")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DS.inkMuted)
                Spacer()
                if !appState.store.history.isEmpty {
                    Button("清空历史") {
                        appState.store.clearHistory()
                        if mergedQuickOptions.isEmpty {
                            showQuickDropdown = false
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DS.inkSecondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Rectangle()
                .fill(DS.hairline)
                .frame(height: 1)

            if mergedQuickOptions.isEmpty {
                Text("无匹配项")
                    .font(.system(size: 12))
                    .foregroundStyle(DS.inkMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(mergedQuickOptions) { option in
                            QuickOptionRow(
                                profile: option.profile,
                                isBookmarked: option.isBookmarked,
                                isHistory: option.isHistory,
                                onSelect: {
                                    quickConnectText = option.profile.fullURLDisplay
                                    closeQuickDropdown()
                                    appState.connect(to: option.profile)
                                },
                                onPromote: option.isBookmarked ? nil : {
                                    _ = appState.store.promoteHistoryToBookmark(option.profile)
                                    appState.showToast("已收藏")
                                },
                                onRemoveHistory: option.isHistory ? {
                                    appState.store.removeHistoryItem(option.profile)
                                    if mergedQuickOptions.isEmpty { showQuickDropdown = false }
                                } : nil
                            )
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 240)
            }
        }
        .background(DS.surfaceElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(DS.hairlineStrong, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.14), radius: 16, y: 6)
    }

    private func searchFieldPill(placeholder: String, width: CGFloat) -> some View {
        @Bindable var state = appState

        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5))
                .foregroundStyle(DS.inkMuted)
            TextField(placeholder, text: $state.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(DS.inkPrimary)
                .focused($isSearchFocused)
                .onExitCommand {
                    appState.searchText = ""
                    isSearchFocused = false
                }
            if !appState.searchText.isEmpty {
                Button {
                    appState.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(DS.inkMuted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .frame(width: width, height: 28)
        .background(DS.surfaceField, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DS.hairlineStrong, lineWidth: 0.85))
    }

    private func serverPopoverContent(current: ServerProfile) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !appState.store.bookmarks.isEmpty {
                Text("书签")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DS.inkMuted)
                    .padding(.horizontal, 8)
                    .padding(.top, 2)

                ForEach(appState.store.bookmarks) { bookmark in
                    let isCurrent = bookmark.connectionSignature == current.connectionSignature
                    Button {
                        showServerPopover = false
                        appState.connect(to: bookmark)
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(bookmark.environment.color ?? DS.inkMuted.opacity(0.45))
                                .frame(width: 6, height: 6)
                            Text(bookmark.displayName)
                                .font(.system(size: 12.5, weight: isCurrent ? .semibold : .regular))
                                .foregroundStyle(DS.inkPrimary)
                                .lineLimit(1)
                            Spacer()
                            if isCurrent {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(DS.inkPrimary)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isCurrent ? DS.surfaceSubtle : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Divider()
                    .padding(.vertical, 4)
            }

            popoverActionButton(icon: "network", title: "打开连接") {
                showServerPopover = false
                appState.showOpenConnectionSheet = true
            }

            if !appState.store.bookmarks.contains(where: { $0.connectionSignature == current.connectionSignature }) {
                popoverActionButton(icon: "star", title: "存为书签") {
                    showServerPopover = false
                    appState.bookmarkCurrentConnection()
                }
            }

            Divider()
                .padding(.vertical, 4)

            popoverActionButton(icon: "eject", title: "断开连接", destructive: true) {
                showServerPopover = false
                appState.disconnect()
            }
        }
        .padding(8)
        .frame(width: 210)
    }

    private func popoverActionButton(icon: String, title: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11.5))
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5))
                Spacer()
            }
            .foregroundStyle(destructive ? Color.red : DS.inkPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct QuickOptionRow: View {
    let profile: ServerProfile
    let isBookmarked: Bool
    let isHistory: Bool
    let onSelect: () -> Void
    let onPromote: (() -> Void)?
    let onRemoveHistory: (() -> Void)?

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isBookmarked ? "bookmark.fill" : "clock")
                .font(.system(size: 11))
                .foregroundStyle(isBookmarked ? DS.accentIndigo : DS.inkMuted)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(profile.displayName)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(DS.inkPrimary)
                        .lineLimit(1)
                    if let color = profile.environment.color {
                        SubtleBadge(text: profile.environment.shortLabel, color: color)
                    }
                }
                Text(profile.fullURLDisplay)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(DS.inkMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 6)

            if isHovered {
                if let onPromote {
                    Button(action: onPromote) {
                        Image(systemName: "star")
                            .font(.system(size: 11))
                            .foregroundStyle(DS.inkSecondary)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help("存为书签")
                }
                if let onRemoveHistory {
                    Button(action: onRemoveHistory) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(DS.inkMuted)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help("移除历史")
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isHovered ? DS.surfaceSubtle : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
    }
}

// MARK: - 合并后的书签主画布（书签优先，未收藏的最近历史直接附在下方）

private struct BookmarksCanvasView: View {
    @Environment(AppState.self) private var appState

    private var filteredBookmarks: [ServerProfile] {
        filterList(appState.store.bookmarks)
    }

    private var unbookmarkedHistory: [ServerProfile] {
        let sigs = Set(appState.store.bookmarks.map(\.connectionSignature))
        return filterList(appState.store.history.filter { !sigs.contains($0.connectionSignature) })
    }

    private func filterList(_ source: [ServerProfile]) -> [ServerProfile] {
        let keyword = appState.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !keyword.isEmpty else { return source }
        return source.filter {
            $0.displayName.lowercased().contains(keyword)
                || $0.fullURLDisplay.lowercased().contains(keyword)
                || $0.username.lowercased().contains(keyword)
        }
    }

    var body: some View {
        Group {
            if filteredBookmarks.isEmpty && unbookmarkedHistory.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "bookmark")
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(DS.inkMuted.opacity(0.65))
                    Text(appState.searchText.isEmpty ? "暂无书签" : "无匹配项")
                        .font(.system(size: 13))
                        .foregroundStyle(DS.inkMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(filteredBookmarks) { server in
                            ServerCardRow(
                                server: server,
                                isHistoryOnly: false,
                                onConnect: { appState.connect(to: server) },
                                onEdit: {
                                    appState.editingBookmark = server
                                    appState.showBookmarkEditor = true
                                },
                                onPromote: nil,
                                onDelete: { appState.store.deleteBookmark(server) }
                            )
                        }

                        if !unbookmarkedHistory.isEmpty {
                            HStack {
                                Text("最近")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(DS.inkMuted)
                                Spacer()
                                Button("清空") {
                                    appState.store.clearHistory()
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 11.5))
                                .foregroundStyle(DS.inkMuted)
                            }
                            .padding(.top, filteredBookmarks.isEmpty ? 0 : 8)
                            .padding(.horizontal, 4)

                            ForEach(unbookmarkedHistory) { server in
                                ServerCardRow(
                                    server: server,
                                    isHistoryOnly: true,
                                    onConnect: { appState.connect(to: server) },
                                    onEdit: nil,
                                    onPromote: {
                                        _ = appState.store.promoteHistoryToBookmark(server)
                                        appState.showToast("已收藏")
                                    },
                                    onDelete: { appState.store.removeHistoryItem(server) }
                                )
                            }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DS.surfaceCanvas)
        .onDrop(of: [UTType.url, UTType.plainText], isTargeted: nil) { providers in
            handleDroppedURL(providers)
        }
    }

    private func handleDroppedURL(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        let typeId = provider.hasItemConformingToTypeIdentifier(UTType.url.identifier)
            ? UTType.url.identifier
            : UTType.plainText.identifier
        provider.loadItem(forTypeIdentifier: typeId, options: nil) { item, _ in
            var raw: String?
            if let url = item as? URL {
                raw = url.absoluteString
            } else if let data = item as? Data {
                raw = String(data: data, encoding: .utf8)
            } else if let str = item as? String {
                raw = str
            }
            guard let raw, let parsed = ServerProfile.parseURLString(raw) else { return }
            DispatchQueue.main.async {
                let profile = ServerProfile(
                    nickname: "",
                    scheme: parsed.scheme,
                    host: parsed.host,
                    port: parsed.port,
                    initialPath: parsed.path,
                    environment: .none,
                    username: parsed.username ?? "",
                    useAuth: !(parsed.username ?? "").isEmpty
                )
                appState.store.saveBookmark(profile, password: nil)
                appState.showToast("已添加书签")
            }
        }
        return true
    }
}

private struct ServerCardRow: View {
    let server: ServerProfile
    let isHistoryOnly: Bool
    let onConnect: () -> Void
    let onEdit: (() -> Void)?
    let onPromote: (() -> Void)?
    let onDelete: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            ServerEmblem(scheme: server.scheme, environment: server.environment, size: 36)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(server.displayName)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(DS.inkPrimary)
                        .lineLimit(1)

                    if let color = server.environment.color {
                        SubtleBadge(text: server.environment.shortLabel, color: color)
                    }
                }

                HStack(spacing: 6) {
                    Text(server.fullURLDisplay)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(DS.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if server.useAuth {
                        Text("·")
                            .foregroundStyle(DS.inkMuted.opacity(0.5))
                        Text(server.username)
                            .font(.system(size: 11.5))
                            .foregroundStyle(DS.inkMuted)
                    }
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                if isHovered {
                    if let onPromote {
                        ChromeIconButton(systemImage: "star", help: "存为书签", action: onPromote)
                    }
                    if let onEdit {
                        ChromeIconButton(systemImage: "pencil", help: "编辑", action: onEdit)
                    }
                    ChromeIconButton(systemImage: "trash", tint: .red, help: "删除", action: onDelete)
                }

                Button(action: onConnect) {
                    Text("连接")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isHovered ? DS.primaryActionFg : DS.inkPrimary)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous)
                                .fill(isHovered ? DS.primaryActionBg : DS.surfaceSubtle)
                        )
                }
                .buttonStyle(TactileButtonStyle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: DS.radiusMedium, style: .continuous)
                .fill(isHovered ? DS.surfaceHover : DS.surfaceElevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.radiusMedium, style: .continuous)
                .strokeBorder(isHovered ? DS.hairlineStrong : DS.hairline, lineWidth: 1)
        )
        .shadow(color: .black.opacity(isHovered ? 0.05 : 0.02), radius: isHovered ? 8 : 3, y: 1)
        .contentShape(RoundedRectangle(cornerRadius: DS.radiusMedium, style: .continuous))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        .onTapGesture(count: 2, perform: onConnect)
        .contextMenu {
            Button("连接", action: onConnect)
            if let onPromote {
                Button("存为书签", action: onPromote)
            }
            if let onEdit {
                Button("编辑", action: onEdit)
            }
            Divider()
            Button("删除", role: .destructive, action: onDelete)
        }
    }
}

// MARK: - 远程文件画布

private struct BrowserCanvasView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Group {
            if let error = appState.errorMessage {
                VStack(spacing: 12) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(.red)
                    Text("连接失败")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(DS.inkPrimary)
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundStyle(DS.inkSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 340)
                    HStack(spacing: 8) {
                        PrimaryPillButton(systemImage: "arrow.clockwise", title: "重试") {
                            Task { await appState.refresh() }
                        }
                        ChromeIconButton(systemImage: "network", title: "重新连接", help: "重新连接") {
                            appState.showOpenConnectionSheet = true
                        }
                    }
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if appState.isLoading && appState.rootItems.isEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("加载中...")
                        .font(.system(size: 12.5))
                        .foregroundStyle(DS.inkSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                OutlineFileTableView(
                    appState: appState,
                    treeRevision: appState.treeRevision,
                    searchText: appState.searchText,
                    sortKey: appState.sortKey,
                    sortAscending: appState.sortAscending
                )
            }
        }
        .background(DS.surfaceCanvas)
    }
}
