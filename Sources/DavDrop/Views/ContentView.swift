import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openSettings) private var openSettings

    /// 书签页唯一输入框：既筛选书签，也可粘贴地址回车直接连接
    @State private var bookmarkQuery: String = ""
    /// 书签页键盘选中项（↑↓ 移动，↩︎ 连接，⌘⌫ 删除）
    @State private var selectedBookmarkID: UUID?
    @State private var showServerPopover: Bool = false
    @FocusState private var isQuickConnectFocused: Bool
    @FocusState private var isSearchFocused: Bool

    private var isBookmarksMode: Bool {
        appState.viewMode == .bookmarks || appState.connectedServer == nil
    }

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

            if isBookmarksMode {
                BookmarksCanvasView(
                    bookmarks: visibleBookmarks,
                    history: visibleHistory,
                    isFiltering: !trimmedQuery.isEmpty,
                    selectedID: $selectedBookmarkID
                )
            } else {
                BrowserCanvasView()
            }

            Rectangle()
                .fill(DS.hairline)
                .frame(height: 1)

            TransferPanelView()
        }
        .background(DS.surfaceCanvas)
        .ignoresSafeArea(.container, edges: .top)
        .navigationTitle(windowTitle)
        .overlay(alignment: .bottom) {
            if let toast = appState.toast {
                toastView(toast)
                    .padding(.bottom, appState.isTransferExpanded ? 196 : 42)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: appState.toast)
        .onChange(of: bookmarkQuery) { _, _ in
            // 输入变化后回车默认连接第一条匹配，清掉旧的键盘选中
            selectedBookmarkID = nil
        }
        .background {
            Button("") {
                if isBookmarksMode {
                    isQuickConnectFocused = true
                } else {
                    isSearchFocused = true
                }
            }
            .keyboardShortcut("f", modifiers: [.command])
            .opacity(0)
            .frame(width: 0, height: 0)

            if isBookmarksMode, let selected = selectedProfile {
                Button("") {
                    deleteFromBookmarksPage(selected)
                }
                .keyboardShortcut(.delete, modifiers: [.command])
                .opacity(0)
                .frame(width: 0, height: 0)
            }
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
        .sheet(isPresented: $state.showLoginSheet) {
            LoginSheet()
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

    /// 窗口标题：浏览时显示「服务器名 — 当前路径」，便于在调度中心与「窗口」菜单里区分多个窗口
    private var windowTitle: String {
        guard !isBookmarksMode, let server = appState.connectedServer else { return "DavDrop" }
        return "\(server.displayName) — \(appState.currentPath)"
    }

    // MARK: - 底部浮动提示

    private func toastView(_ toast: ToastMessage) -> some View {
        HStack(spacing: 8) {
            Image(systemName: toast.isError ? "xmark.octagon.fill" : "checkmark.circle.fill")
                .font(.system(size: 12.5))
                .foregroundStyle(toast.isError ? Color.red : Color.green)
            Text(toast.text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(DS.inkPrimary)
                .lineLimit(3)
            if let title = toast.actionTitle, let action = toast.action {
                Button(title) {
                    appState.dismissToast()
                    action()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            }
            if toast.isError {
                Button {
                    appState.dismissToast()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DS.inkMuted)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("关闭")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(DS.surfaceElevated, in: Capsule())
        .overlay(Capsule().strokeBorder(toast.isError ? Color.red.opacity(0.35) : DS.hairlineStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        .padding(.horizontal, 16)
    }

    // MARK: - 书签页筛选、回车连接与键盘选择

    private var trimmedQuery: String {
        bookmarkQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func matches(_ profile: ServerProfile) -> Bool {
        let keyword = trimmedQuery.lowercased()
        guard !keyword.isEmpty else { return true }
        return profile.displayName.lowercased().contains(keyword)
            || profile.fullURLDisplay.lowercased().contains(keyword)
            || profile.username.lowercased().contains(keyword)
    }

    private var visibleBookmarks: [ServerProfile] {
        appState.store.bookmarks.filter(matches)
    }

    /// 未收藏的最近连接，附在书签下方
    private var visibleHistory: [ServerProfile] {
        let sigs = Set(appState.store.bookmarks.map(\.connectionSignature))
        return appState.store.history.filter { !sigs.contains($0.connectionSignature) && matches($0) }
    }

    /// 与列表显示顺序一致，供 ↑↓ 选择
    private var visibleProfiles: [ServerProfile] {
        visibleBookmarks + visibleHistory
    }

    private var selectedProfile: ServerProfile? {
        visibleProfiles.first { $0.id == selectedBookmarkID }
    }

    /// 回车时连接的目标：键盘选中项优先，其次第一条匹配
    private var enterTarget: ServerProfile? {
        selectedProfile ?? (trimmedQuery.isEmpty ? nil : visibleProfiles.first)
    }

    /// 输入框右侧的「↩︎ 连接「…」」提示文字
    private var enterHint: String? {
        if let target = enterTarget { return target.displayName }
        return trimmedQuery.isEmpty ? nil : trimmedQuery
    }

    private func submitBookmarkQuery() {
        if let target = enterTarget {
            appState.connect(to: target)
        } else if !trimmedQuery.isEmpty {
            appState.quickConnect(urlString: trimmedQuery)
        } else {
            return
        }
        bookmarkQuery = ""
    }

    private func moveSelection(by offset: Int) {
        let list = visibleProfiles
        guard !list.isEmpty else { return }
        let current = list.firstIndex { $0.id == selectedBookmarkID } ?? (offset > 0 ? -1 : list.count)
        let next = min(max(current + offset, 0), list.count - 1)
        selectedBookmarkID = list[next].id
    }

    /// 书签删除可撤销；未收藏的最近连接直接移除
    private func deleteFromBookmarksPage(_ profile: ServerProfile) {
        if appState.store.bookmarks.contains(where: { $0.id == profile.id }) {
            appState.deleteBookmark(profile)
        } else {
            appState.store.removeHistoryItem(profile)
        }
        selectedBookmarkID = nil
    }

    // MARK: - 第一层顶栏

    private var primaryHeaderRow: some View {
        HStack(spacing: 6) {
            Color.clear
                .frame(width: 76, height: 1)

            if isBookmarksMode {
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
                        appState.showOpenConnectionSheet = true
                    }

                    PrimaryPillButton(
                        systemImage: "plus",
                        title: "书签",
                        help: "新建书签"
                    ) {
                        appState.editingBookmark = nil
                        appState.showBookmarkEditor = true
                    }
                }
            } else if let server = appState.connectedServer {
                ChromeIconButton(
                    systemImage: "books.vertical",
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

                    uploadModeMenu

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

    /// 上传按钮旁的上传方式菜单：当前方式直接写在按钮上，安全替换时显示橙色
    private var uploadModeMenu: some View {
        let isSafe = appState.uploadMode == .safeReplace
        return Menu {
            Section("上传方式") {
                ForEach(UploadMode.allCases) { mode in
                    Toggle(isOn: Binding(
                        get: { appState.uploadMode == mode },
                        set: { if $0 { appState.uploadMode = mode } }
                    )) {
                        Text(mode.label)
                        Text(mode.helpText)
                    }
                }
            }
            Divider()
            Button("修改默认方式…") {
                openSettings()
            }
        } label: {
            HStack(spacing: 3) {
                Text(appState.uploadMode.label)
                    .font(.system(size: 12, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
            }
            .foregroundStyle(isSafe ? Color.orange : DS.inkSecondary)
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(
                isSafe ? Color.orange.opacity(0.12) : Color.clear,
                in: RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("上传方式：\(appState.uploadMode.helpText)")
    }

    // MARK: - 第二层上下文条（书签搜索兼地址栏 / 面包屑 + 文件筛选）

    private var secondaryContextRow: some View {
        HStack(spacing: 8) {
            if isBookmarksMode {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundStyle(DS.inkMuted)

                    TextField("搜索书签，或粘贴地址回车连接", text: $bookmarkQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .foregroundStyle(DS.inkPrimary)
                        .focused($isQuickConnectFocused)
                        .onSubmit { submitBookmarkQuery() }
                        .onKeyPress(.upArrow) {
                            moveSelection(by: -1)
                            return .handled
                        }
                        .onKeyPress(.downArrow) {
                            moveSelection(by: 1)
                            return .handled
                        }
                        .onExitCommand {
                            bookmarkQuery = ""
                            selectedBookmarkID = nil
                        }

                    if let hint = enterHint {
                        Text("↩︎ 连接「\(hint)」")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(DS.inkSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(DS.surfaceSubtle, in: Capsule())
                            .layoutPriority(-1)
                    }

                    if !bookmarkQuery.isEmpty {
                        Button {
                            bookmarkQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(DS.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .frame(maxWidth: .infinity)
                .background(DS.surfaceField, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isQuickConnectFocused ? DS.accentIndigo.opacity(0.45) : DS.hairlineStrong, lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.025), radius: 2, y: 1)
                .onAppear {
                    isQuickConnectFocused = true
                }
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

                searchFieldPill(placeholder: "筛选已加载的文件", width: 150)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 9)
        .padding(.top, 1)
        .background(DS.surfaceChrome)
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

// MARK: - 书签主画布（书签在上，可拖动排序；未收藏的最近连接附在下方）

private struct BookmarksCanvasView: View {
    @Environment(AppState.self) private var appState

    let bookmarks: [ServerProfile]
    let history: [ServerProfile]
    let isFiltering: Bool
    @Binding var selectedID: UUID?

    /// 正在拖动排序的书签
    @State private var draggingBookmark: ServerProfile?

    var body: some View {
        VStack(spacing: 0) {
            if bookmarks.isEmpty && history.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "bookmark")
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(DS.inkMuted.opacity(0.65))
                    Text(isFiltering ? "无匹配项，回车按地址连接" : "暂无书签")
                        .font(.system(size: 13))
                        .foregroundStyle(DS.inkMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(bookmarks) { server in
                                ServerCardRow(
                                    server: server,
                                    isBookmark: true,
                                    isSelected: selectedID == server.id,
                                    onSelect: { selectedID = server.id },
                                    onConnect: { appState.connect(to: server) },
                                    onEdit: {
                                        appState.editingBookmark = server
                                        appState.showBookmarkEditor = true
                                    },
                                    onPromote: nil,
                                    onDelete: { appState.deleteBookmark(server) }
                                )
                                .id(server.id)
                                .onDrag {
                                    draggingBookmark = server
                                    return NSItemProvider(object: server.id.uuidString as NSString)
                                }
                                .onDrop(of: [UTType.url, UTType.plainText], delegate: BookmarkReorderDropDelegate(
                                    target: server,
                                    store: appState.store,
                                    dragging: $draggingBookmark,
                                    onExternalDrop: { handleDroppedURL($0) }
                                ))
                            }

                            if !history.isEmpty {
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
                                .padding(.top, bookmarks.isEmpty ? 0 : 8)
                                .padding(.horizontal, 4)

                                ForEach(history) { server in
                                    ServerCardRow(
                                        server: server,
                                        isBookmark: false,
                                        isSelected: selectedID == server.id,
                                        onSelect: { selectedID = server.id },
                                        onConnect: { appState.connect(to: server) },
                                        onEdit: nil,
                                        onPromote: {
                                            _ = appState.store.promoteHistoryToBookmark(server)
                                            appState.showToast("已收藏")
                                        },
                                        onDelete: { appState.store.removeHistoryItem(server) }
                                    )
                                    .id(server.id)
                                }
                            }
                        }
                        .padding(16)
                    }
                    .onChange(of: selectedID) { _, id in
                        if let id {
                            proxy.scrollTo(id)
                        }
                    }
                }
            }

            Text("↑↓ 选择 · ↩︎ 连接 · ⌘⌫ 删除 · 拖动书签可排序")
                .font(.system(size: 11))
                .foregroundStyle(DS.inkMuted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DS.surfaceCanvas)
        .onDrop(of: [UTType.url, UTType.plainText], isTargeted: nil) { providers in
            // 书签拖动排序落在卡片间隙时，只结束排序，不当作拖入地址
            if draggingBookmark != nil {
                draggingBookmark = nil
                return true
            }
            return handleDroppedURL(providers)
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

/// 拖动书签经过其他书签时实时换位，松手即保存；从外部拖入的网址仍按「拖入网址建书签」处理
private struct BookmarkReorderDropDelegate: DropDelegate {
    let target: ServerProfile
    let store: BookmarkStore
    @Binding var dragging: ServerProfile?
    let onExternalDrop: @MainActor ([NSItemProvider]) -> Bool

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging.id != target.id,
              let from = store.bookmarks.firstIndex(where: { $0.id == dragging.id }),
              let to = store.bookmarks.firstIndex(where: { $0.id == target.id })
        else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            store.moveBookmarks(from: IndexSet(integer: from), to: to > from ? to + 1 : to)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        guard dragging != nil else {
            return onExternalDrop(info.itemProviders(for: [UTType.url, UTType.plainText]))
        }
        dragging = nil
        return true
    }
}

private struct ServerCardRow: View {
    @Environment(AppState.self) private var appState

    let server: ServerProfile
    let isBookmark: Bool
    let isSelected: Bool
    let onSelect: () -> Void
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
                Menu {
                    actionMenuItems
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.inkSecondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("更多操作")

                Button(action: onConnect) {
                    Text("连接")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isHovered || isSelected ? DS.primaryActionFg : DS.inkPrimary)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous)
                                .fill(isHovered || isSelected ? DS.primaryActionBg : DS.surfaceSubtle)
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
                .strokeBorder(isSelected ? Color.accentColor : (isHovered ? DS.hairlineStrong : DS.hairline), lineWidth: isSelected ? 1.5 : 1)
        )
        .shadow(color: .black.opacity(isHovered ? 0.05 : 0.02), radius: isHovered ? 8 : 3, y: 1)
        .contentShape(RoundedRectangle(cornerRadius: DS.radiusMedium, style: .continuous))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        .onTapGesture(count: 2, perform: onConnect)
        .onTapGesture(count: 1, perform: onSelect)
        .contextMenu {
            actionMenuItems
        }
    }

    /// 「⋯」菜单与右键菜单共用同一组操作
    @ViewBuilder
    private var actionMenuItems: some View {
        Button("连接", action: onConnect)
        if let onEdit {
            Button("编辑…", action: onEdit)
        }
        if let onPromote {
            Button("存为书签", action: onPromote)
        }
        Button("复制地址") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(server.fullURLDisplay, forType: .string)
            appState.showToast("已复制地址")
        }
        Divider()
        Button(isBookmark ? "删除" : "移除", role: .destructive, action: onDelete)
    }
}

// MARK: - 远程文件画布

private struct BrowserCanvasView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(spacing: 0) {
            // 操作失败只在列表上方提示，文件列表保持可用
            if let operationError = appState.operationError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                    Text(operationError)
                        .font(.system(size: 12))
                        .foregroundStyle(DS.inkPrimary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        appState.operationError = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(DS.inkMuted)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("关闭")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.08))
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(Color.red.opacity(0.2))
                        .frame(height: 1)
                }
            }

            content
        }
        .background(DS.surfaceCanvas)
    }

    @ViewBuilder
    private var content: some View {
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
}
