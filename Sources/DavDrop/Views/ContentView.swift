import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.undoManager) private var undoManager

    /// 书签页搜索/快速连接输入框
    @State private var bookmarkQuery: String = ""
    /// 书签页选中项（单击/↑↓ 移动，⌘ 或 ⇧ 点击多选，双击/↩︎ 连接，⌘⌫ 删除）
    @State private var selectedIDs: Set<UUID> = []
    /// 递增驱动原生 NSSearchField 获取焦点（供 ⌘F 调用）
    @State private var bookmarkSearchFocusID: Int = 0
    @State private var fileSearchFocusID: Int = 0
    /// 筛选框平时收起，点筛选按钮或 ⌘F 展开，Esc 清空并收起
    @State private var isFileSearchPresented: Bool = false
    /// 窄窗口里工具栏只留图标，保证「上传」始终可见
    @State private var isNarrow: Bool = false

    private var isBookmarksMode: Bool {
        appState.viewMode == .bookmarks || appState.connectedServer == nil
    }

    var body: some View {
        @Bindable var state = appState

        VStack(spacing: 0) {
            Group {
                if isBookmarksMode {
                    BookmarksListView(
                        bookmarks: visibleBookmarks,
                        history: visibleHistory,
                        isFiltering: !trimmedQuery.isEmpty,
                        selectedIDs: $selectedIDs
                    )
                } else {
                    VStack(spacing: 0) {
                        if isFileSearchPresented {
                            NativeSearchField(
                                text: $state.searchText,
                                placeholder: "筛选文件",
                                focusRequestID: fileSearchFocusID,
                                onCancel: { closeFileSearch() }
                            )
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                        }
                        BrowserCanvasView()
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if let toast = appState.toast {
                    toastView(toast)
                        .padding(.bottom, 10)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }

            if !appState.batches.isEmpty {
                TransferPanelView()
            }

            if isBookmarksMode {
                BookmarksFooter(selectedIDs: $selectedIDs, enterHint: enterHint)
            } else {
                BrowserFooter()
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onGeometryChange(for: Bool.self) { $0.size.width < 720 } action: { isNarrow = $0 }
        .navigationTitle("")
        .removingToolbarTitle()
        .removingToolbarSeparator()
        .toolbar {
            toolbarContent
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: appState.toast)
        .onChange(of: undoManager, initial: true) { _, manager in
            appState.undoManager = manager
        }
        .onChange(of: bookmarkQuery) { _, _ in
            selectedIDs = []
        }
        .onChange(of: visibleProfiles.map(\.id)) { _, visibleIDs in
            // 条目从列表消失后（如存为书签）不能仍算选中，否则删除会作用到看不见的条目
            selectedIDs.formIntersection(visibleIDs)
        }
        .background {
            Button("") {
                if isBookmarksMode {
                    bookmarkSearchFocusID &+= 1
                } else {
                    openFileSearch()
                }
            }
            .keyboardShortcut("f", modifiers: [.command])
            .opacity(0)
            .frame(width: 0, height: 0)

            if isBookmarksMode, !selectedIDs.isEmpty {
                Button("") {
                    appState.deleteFromHome(selectedIDs)
                    selectedIDs = []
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
            BookmarkEditorSheet(editingBookmark: appState.editingBookmark, initialPassword: appState.editingPassword)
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
            let env = appState.connectedServer?.environment ?? .none
            let prefix = env == .none ? "" : "【\(env.shortLabel)环境】"
            if count == 1, let first = appState.pendingDeleteItems.first {
                Text("永久删除\(prefix)「\(first.name)」？")
            } else {
                Text("永久删除\(prefix)选中的 \(count) 项？")
            }
        }
    }

    // MARK: - 原生系统工具栏（保留原顶栏布局与全部操作功能）

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if isBookmarksMode {
            ToolbarItem(placement: .navigation) {
                if let activeServer = appState.connectedServer {
                    Button {
                        appState.viewMode = .browser
                    } label: {
                        Label("返回远程目录", systemImage: "folder")
                    }
                    .help("返回 \(activeServer.displayName) (⌘B)")
                }
            }

            ToolbarItem(placement: .principal) {
                NativeSearchField(
                    text: $bookmarkQuery,
                    placeholder: "搜索书签，或粘贴地址回车连接",
                    focusRequestID: bookmarkSearchFocusID,
                    onSubmit: { submitBookmarkQuery() },
                    onMoveUp: { moveSelection(by: -1) },
                    onMoveDown: { moveSelection(by: 1) },
                    onCancel: {
                        bookmarkQuery = ""
                        selectedIDs = []
                    }
                )
                .frame(width: isNarrow ? 260 : 360)
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    appState.showOpenConnectionSheet = true
                } label: {
                    // 纯文字按钮的系统内边距偏窄，补足到与带图标的按钮一致
                    Text("打开连接").padding(.horizontal, 6)
                }
                .help("打开连接 (⌘O)")
            }
        } else if let server = appState.connectedServer {
            ToolbarItem(placement: .navigation) {
                Button {
                    appState.viewMode = .bookmarks
                } label: {
                    Label("书签", systemImage: "chevron.left")
                }
                .help("书签 (⌘B)")
            }

            ToolbarItem(placement: .navigation) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        serverMenu(server)
                        EnvironmentTag(environment: server.environment, isProminent: server.environment == .prod)
                    }
                    BreadcrumbBar(server: server, isNarrow: isNarrow)
                }
                .padding(.leading, 4)
            }
            .hidingGlassBackground()

            // 标题区已移除，用弹性间距让按钮固定靠右，不随标题长短移动
            if #available(macOS 26.0, *) {
                ToolbarSpacer(.flexible, placement: .primaryAction)
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    if isFileSearchPresented {
                        closeFileSearch()
                    } else {
                        openFileSearch()
                    }
                } label: {
                    Label("筛选", systemImage: "magnifyingglass")
                }
                .help("筛选文件 (⌘F)")

                Button {
                    appState.presentNewFolderSheet()
                } label: {
                    Label("新建文件夹", systemImage: "folder.badge.plus")
                }
                .help("新建文件夹 (⇧⌘N)")

                Button {
                    appState.downloadItems(appState.selectedItems)
                } label: {
                    Label("下载", systemImage: "arrow.down.to.line")
                }
                .disabled(appState.selectedItems.isEmpty)
                .help("下载 (⇧⌘D)")

                Button {
                    Task { await appState.refresh() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .disabled(appState.isLoading)
                .help("刷新 (⌘R)")
            }

            if #available(macOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }

            ToolbarItem(placement: .primaryAction) {
                // 开启时只让图标和文字变色；系统 Toggle 会填满强调色，和「上传」抢主次
                let isSafe = appState.uploadMode == .safeReplace
                Button {
                    appState.uploadMode = isSafe ? .direct : .safeReplace
                } label: {
                    let label = Label(
                        UploadMode.safeReplace.label,
                        systemImage: isSafe ? "checkmark.shield.fill" : "shield"
                    )
                    .foregroundStyle(isSafe ? Color.accentColor : Color.primary)
                    if isNarrow {
                        label.labelStyle(.iconOnly)
                    } else {
                        label.labelStyle(.titleAndIcon)
                    }
                }
                .accessibilityAddTraits(isSafe ? .isSelected : [])
                .help(appState.uploadMode.helpText)
            }

            if #available(macOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    appState.openUploadPicker()
                } label: {
                    Text("上传").padding(.horizontal, 6)
                }
                .help("上传 (⌘U)")
            }
        }
    }

    private func openFileSearch() {
        isFileSearchPresented = true
        fileSearchFocusID &+= 1
    }

    private func closeFileSearch() {
        appState.searchText = ""
        isFileSearchPresented = false
    }

    /// 标题处的服务器菜单：切换书签、打开连接、存为书签、断开
    private func serverMenu(_ server: ServerProfile) -> some View {
        Menu {
            if !appState.store.bookmarks.isEmpty {
                Section("书签") {
                    ForEach(appState.store.bookmarks) { bookmark in
                        Button {
                            appState.connect(to: bookmark)
                        } label: {
                            let isCurrent = bookmark.connectionSignature == server.connectionSignature
                            let title = bookmark.environment == .none
                                ? bookmark.displayName
                                : "[\(bookmark.environment.shortLabel)] \(bookmark.displayName)"
                            if isCurrent {
                                Label(title, systemImage: "checkmark")
                            } else {
                                Text(title)
                            }
                        }
                    }
                }
                Divider()
            }

            Button {
                appState.showOpenConnectionSheet = true
            } label: {
                Label("打开连接...", systemImage: "network")
            }

            if !appState.store.bookmarks.contains(where: { $0.connectionSignature == server.connectionSignature }) {
                Button {
                    appState.bookmarkCurrentConnection()
                } label: {
                    Label("存为书签...", systemImage: "star")
                }
            }

            Divider()

            Button(role: .destructive) {
                appState.disconnect()
            } label: {
                Label("断开连接", systemImage: "eject")
            }
        } label: {
            Text(server.displayName.middleTruncated(toWidth: isNarrow ? 110 : 170, style: .headline))
                .font(.headline)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .help("\(server.displayName)：切换服务器或连接操作")
    }

    // MARK: - 底部浮动提示

    private func toastView(_ toast: ToastMessage) -> some View {
        HStack(spacing: 8) {
            Image(systemName: toast.isError ? "xmark.octagon.fill" : "checkmark.circle.fill")
                .foregroundStyle(toast.isError ? Color.red : Color.accentColor)
            Text(toast.text)
                .font(.callout)
                .lineLimit(3)
            if let title = toast.actionTitle, let action = toast.action {
                Button(title) {
                    appState.dismissToast()
                    action()
                }
                .buttonStyle(.link)
                .font(.callout.weight(.semibold))
            }
            if toast.isError {
                Button {
                    appState.dismissToast()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .help("关闭")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(toast.isError ? Color.red.opacity(0.35) : Color.primary.opacity(0.12), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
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

    /// 未收藏的最近连接，附在书签下方；书签改过地址后留下的同 ID 旧记录不显示，否则选中或删除它会作用到书签
    private var visibleHistory: [ServerProfile] {
        let sigs = Set(appState.store.bookmarks.map(\.connectionSignature))
        let ids = Set(appState.store.bookmarks.map(\.id))
        return appState.store.history.filter {
            !sigs.contains($0.connectionSignature) && !ids.contains($0.id) && matches($0)
        }
    }

    private var visibleProfiles: [ServerProfile] {
        visibleBookmarks + visibleHistory
    }

    /// 每个窗口只连一个服务器，多选时回车不连接
    private var isMultiSelecting: Bool {
        selectedIDs.count > 1
    }

    private var enterTarget: ServerProfile? {
        if isMultiSelecting { return nil }
        return visibleProfiles.first { selectedIDs.contains($0.id) }
            ?? (trimmedQuery.isEmpty ? nil : visibleProfiles.first)
    }

    private var enterHint: String? {
        if isMultiSelecting { return nil }
        if let target = enterTarget { return target.displayName }
        return trimmedQuery.isEmpty ? nil : trimmedQuery
    }

    private func submitBookmarkQuery() {
        if isMultiSelecting { return }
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
        // 多选时从选区边缘继续移动，并回到单选
        let current = offset > 0
            ? list.lastIndex { selectedIDs.contains($0.id) } ?? -1
            : list.firstIndex { selectedIDs.contains($0.id) } ?? list.count
        let next = min(max(current + offset, 0), list.count - 1)
        selectedIDs = [list[next].id]
    }
}

// MARK: - 原生 AppKit NSSearchField 封装

private struct NativeSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    var focusRequestID: Int = 0
    var onSubmit: (() -> Void)? = nil
    var onMoveUp: (() -> Void)? = nil
    var onMoveDown: (() -> Void)? = nil
    var onCancel: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> FocusableSearchField {
        let field = FocusableSearchField()
        field.placeholderString = placeholder
        field.controlSize = .regular
        field.sendsWholeSearchString = false
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        field.stringValue = text
        return field
    }

    func updateNSView(_ field: FocusableSearchField, context: Context) {
        context.coordinator.parent = self
        if field.placeholderString != placeholder {
            field.placeholderString = placeholder
        }
        if !context.coordinator.isEditingChange && field.stringValue != text {
            field.stringValue = text
        }
        if focusRequestID != context.coordinator.lastFocusRequestID {
            context.coordinator.lastFocusRequestID = focusRequestID
            field.requestFocus()
        }
    }

    /// 筛选框展开时才创建，请求焦点时可能还没挂到窗口上，需等挂载后再聚焦
    final class FocusableSearchField: NSSearchField {
        private var wantsFocus = false

        func requestFocus() {
            wantsFocus = true
            focusIfReady()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            focusIfReady()
        }

        private func focusIfReady() {
            guard wantsFocus, window != nil else { return }
            wantsFocus = false
            DispatchQueue.main.async { [weak self] in
                self?.window?.makeFirstResponder(self)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: NativeSearchField
        var lastFocusRequestID: Int = 0
        var isEditingChange: Bool = false

        init(parent: NativeSearchField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSSearchField else { return }
            isEditingChange = true
            parent.text = field.stringValue
            isEditingChange = false
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)), let onSubmit = parent.onSubmit {
                onSubmit()
                return true
            }
            if commandSelector == #selector(NSResponder.moveUp(_:)), let onMoveUp = parent.onMoveUp {
                onMoveUp()
                return true
            }
            if commandSelector == #selector(NSResponder.moveDown(_:)), let onMoveDown = parent.onMoveDown {
                onMoveDown()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)), let onCancel = parent.onCancel {
                onCancel()
                return true
            }
            return false
        }
    }
}

// MARK: - 书签与最近列表（支持 ⌘ / ⇧ 多选、拖拽排序与拖入网址新建）

private struct BookmarksListView: View {
    @Environment(AppState.self) private var appState

    let bookmarks: [ServerProfile]
    let history: [ServerProfile]
    let isFiltering: Bool
    @Binding var selectedIDs: Set<UUID>

    /// 列表顺序中属于 ids 的条目
    private func profiles(in ids: Set<UUID>) -> [ServerProfile] {
        (bookmarks + history).filter { ids.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 让列表不直接贴着工具栏；贴着时从文件页返回会重复计算顶部留白，多出一块空白
            Color.clear.frame(height: 1)

            ZStack {
                List(selection: $selectedIDs) {
                    if !bookmarks.isEmpty {
                        Section {
                            if !history.isEmpty {
                                sectionTitle("书签")
                            }
                            ForEach(bookmarks) { server in
                                ServerListRow(server: server)
                                    .tag(server.id)
                            }
                            .onMove(perform: isFiltering ? nil : { source, destination in
                                appState.store.moveBookmarks(from: source, to: destination)
                            })
                            .onInsert(of: [UTType.url, UTType.plainText]) { _, providers in
                                _ = handleDroppedURL(providers, appState: appState)
                            }
                        }
                        .listSectionSeparator(.hidden)
                    }

                    if !history.isEmpty {
                        Section {
                            sectionTitle("最近") {
                                Button("清空") {
                                    let shown = Set(history.map(\.id))
                                    selectedIDs.subtract(shown)
                                    // 搜索时只清掉显示出来的记录
                                    if isFiltering {
                                        appState.deleteFromHome(shown)
                                    } else {
                                        appState.clearHistory()
                                    }
                                }
                                .buttonStyle(.borderless)
                                .controlSize(.small)
                            }
                            ForEach(history) { server in
                                ServerListRow(server: server)
                                    .tag(server.id)
                            }
                        }
                        .listSectionSeparator(.hidden)
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .contextMenu(forSelectionType: UUID.self) { ids in
                    if ids.count > 1 {
                        Button("复制 \(ids.count) 个地址") {
                            copyAddresses(profiles(in: ids))
                        }
                        Divider()
                        Button("删除 \(ids.count) 项", role: .destructive) {
                            delete(ids)
                        }
                    } else if let id = ids.first {
                        if let server = bookmarks.first(where: { $0.id == id }) {
                            Button("连接") {
                                appState.connect(to: server)
                            }
                            Button("编辑…") {
                                appState.openBookmarkEditor(server)
                            }
                            Button("复制地址") {
                                copyAddresses([server])
                            }
                            Divider()
                            Button("删除", role: .destructive) {
                                delete(ids)
                            }
                        } else if let server = history.first(where: { $0.id == id }) {
                            Button("连接") {
                                appState.connect(to: server)
                            }
                            Button("存为书签") {
                                _ = appState.store.promoteHistoryToBookmark(server)
                                appState.showToast("已存为书签")
                            }
                            Button("复制地址") {
                                copyAddresses([server])
                            }
                            Divider()
                            Button("移除", role: .destructive) {
                                delete(ids)
                            }
                        }
                    }
                } primaryAction: { ids in
                    // 每个窗口只连一个服务器，多选时双击不连接
                    if ids.count == 1, let server = profiles(in: ids).first {
                        appState.connect(to: server)
                    }
                }
                .onKeyPress(.return) {
                    guard selectedIDs.count == 1, let selected = profiles(in: selectedIDs).first else { return .ignored }
                    appState.connect(to: selected)
                    return .handled
                }

                if bookmarks.isEmpty && history.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "bookmark")
                            .font(.system(size: 22))
                            .foregroundStyle(.tertiary)
                        Text(isFiltering ? "无匹配项，回车按地址连接" : "暂无书签")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .allowsHitTesting(false)
                }
            }
            .onDrop(of: [UTType.url, UTType.plainText], isTargeted: nil) { providers in
                handleDroppedURL(providers, appState: appState)
            }
        }
    }

    /// 分组标题用普通行实现：系统分组标题会吸顶，并自带无法去掉的分隔线
    private func sectionTitle(_ title: String, @ViewBuilder trailing: () -> some View = { EmptyView() }) -> some View {
        HStack {
            Text(title)
                .font(.caption.weight(.medium))
            Spacer()
            trailing()
        }
        .foregroundStyle(.secondary)
        .listRowSeparator(.hidden)
        .selectionDisabled()
    }

    private func delete(_ ids: Set<UUID>) {
        appState.deleteFromHome(ids)
        selectedIDs.subtract(ids)
    }

    private func copyAddresses(_ servers: [ServerProfile]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(servers.map(\.fullURLDisplay).joined(separator: "\n"), forType: .string)
        appState.showToast(servers.count == 1 ? "已复制地址" : "已复制 \(servers.count) 个地址")
    }
}

// MARK: - 书签页底栏（新建 / 编辑 / 删除、书签数或回车目标）

private struct BookmarksFooter: View {
    @Environment(AppState.self) private var appState

    @Binding var selectedIDs: Set<UUID>
    let enterHint: String?

    /// 只选中一项时才可编辑
    private var singleID: UUID? {
        selectedIDs.count == 1 ? selectedIDs.first : nil
    }

    private var selectedBookmark: ServerProfile? {
        appState.store.bookmarks.first { $0.id == singleID }
    }

    private var selectedHistory: ServerProfile? {
        appState.store.history.first { $0.id == singleID }
    }

    private var statusText: String {
        if selectedIDs.count > 1 { return "已选 \(selectedIDs.count) 项" }
        return enterHint.map { "↩︎ 连接 \($0)" } ?? "\(appState.store.bookmarks.count) 个书签"
    }

    var body: some View {
        HStack(spacing: 2) {
            Button {
                appState.openBookmarkEditor(nil)
            } label: {
                Image(systemName: "plus")
                    .frame(width: 26, height: 22)
            }
            .help("新建书签")
            .accessibilityLabel("新建书签")

            Button {
                if let bookmark = selectedBookmark {
                    appState.openBookmarkEditor(bookmark)
                } else if let recent = selectedHistory {
                    var copy = recent
                    copy.id = UUID()
                    let password = recent.useAuth ? KeychainStore.loadPassword(for: recent.id) : ""
                    appState.openBookmarkEditor(copy, password: password)
                }
            } label: {
                Image(systemName: "pencil")
                    .frame(width: 26, height: 22)
            }
            .disabled(singleID == nil)
            .help(selectedBookmark != nil ? "编辑书签" : "编辑并存为书签")
            .accessibilityLabel("编辑书签")

            Button {
                appState.deleteFromHome(selectedIDs)
                selectedIDs = []
            } label: {
                Image(systemName: "minus")
                    .frame(width: 26, height: 22)
            }
            .disabled(selectedIDs.isEmpty)
            .help(selectedIDs.count > 1 ? "删除 \(selectedIDs.count) 项" : selectedBookmark != nil ? "删除书签" : "移除记录")
            .accessibilityLabel("删除")

            Spacer()

            Text(statusText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .buttonStyle(.borderless)
        .padding(.leading, 12)
        .padding(.trailing, 20)
        .frame(height: 34)
    }
}

// MARK: - 书签与历史通用列表行

private struct ServerListRow: View {
    let server: ServerProfile

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "server.rack")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(server.displayName)
                    .fontWeight(.medium)
                    .lineLimit(1)

                Text(server.useAuth ? "\(server.fullURLDisplay) · \(server.username)" : server.fullURLDisplay)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            EnvironmentTag(environment: server.environment)
        }
        .padding(.vertical, 5)
    }
}

// MARK: - 浏览页标题下的路径（可点击返回上级）

private struct BreadcrumbBar: View {
    @Environment(AppState.self) private var appState
    let server: ServerProfile
    let isNarrow: Bool

    var body: some View {
        // 只留根目录和当前目录，中间目录收进「…」菜单，避免把工具栏按钮挤掉
        let folders = Array(appState.breadcrumbs.dropFirst())
        let tail = Array(folders.suffix(1))
        let hidden = Array(folders.dropLast())

        // 没有昵称时标题已是主机名：在根目录不再重复显示，进入子目录后才给出返回入口
        let titleIsHost = server.displayName == server.hostDisplay

        HStack(spacing: 3) {
            if !titleIsHost || !folders.isEmpty {
                crumb(title: titleIsHost ? "根目录" : server.hostDisplay, path: "/")
            }
            if !hidden.isEmpty {
                separator
                Menu("…") {
                    ForEach(hidden, id: \.path) { item in
                        Button(item.title) { appState.navigate(to: item.path) }
                    }
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            ForEach(tail, id: \.path) { item in
                separator
                crumb(title: item.title, path: item.path)
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    private var separator: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 8, weight: .semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func crumb(title: String, path: String) -> some View {
        let maxWidth: CGFloat = (path == "/" ? 84 : 56) + (isNarrow ? 0 : 30)
        let shortTitle = title.middleTruncated(toWidth: maxWidth, style: .callout)
        if path == appState.currentPath {
            Text(shortTitle)
                .foregroundStyle(.primary)
                .help(path)
        } else {
            Button(shortTitle) {
                appState.navigate(to: path)
            }
            .buttonStyle(.plain)
            .help(path)
        }
    }
}

// MARK: - 浏览页底栏（项目数、折叠目录、连接是否加密）

private struct BrowserFooter: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        HStack(spacing: 10) {
            // 加载中或连接失败时还不知道数量，不显示「0 项」
            if appState.errorMessage == nil && !(appState.isLoading && appState.rootItems.isEmpty) {
                Text(
                    appState.selectedItems.isEmpty
                        ? "\(appState.rootItems.count) 项"
                        : "\(appState.rootItems.count) 项 · 已选 \(appState.selectedItems.count) 项"
                )
                .monospacedDigit()
            }

            Spacer()

            if !appState.expandedPaths.isEmpty {
                Button {
                    appState.collapseAllExpanded()
                } label: {
                    Image(systemName: "rectangle.compress.vertical")
                }
                .buttonStyle(.borderless)
                .help("折叠全部展开目录 (⌥⌘E)")
                .accessibilityLabel("折叠全部展开目录")
            }

            if let server = appState.connectedServer {
                let isSecure = server.scheme == .https
                Label(isSecure ? "HTTPS 已加密" : "HTTP 未加密", systemImage: isSecure ? "lock.fill" : "lock.open")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20)
        .frame(height: 34)
    }
}

/// 解析外部拖入的网址或纯文本并新建书签
private func handleDroppedURL(_ providers: [NSItemProvider], appState: AppState) -> Bool {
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
        Task { @MainActor in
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

// MARK: - 远程文件画布

private struct BrowserCanvasView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(spacing: 0) {
            if let operationError = appState.operationError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(operationError)
                        .font(.callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        appState.operationError = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                    .help("关闭")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.red.opacity(0.1))
                Divider()
            }

            content
        }
    }

    @ViewBuilder
    private var content: some View {
        if let error = appState.errorMessage {
            VStack(spacing: 12) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 26))
                    .foregroundStyle(.red)
                Text("连接失败")
                    .font(.headline)
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
                HStack(spacing: 8) {
                    Button("重试") {
                        Task { await appState.refresh() }
                    }
                    .buttonStyle(.borderedProminent)
                    Button("重新连接") {
                        appState.showOpenConnectionSheet = true
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if appState.isLoading && appState.rootItems.isEmpty {
            VStack(spacing: 10) {
                ProgressView()
                Text("加载中...")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ZStack {
                OutlineFileTableView(
                    appState: appState,
                    treeRevision: appState.treeRevision,
                    searchText: appState.searchText,
                    sortKey: appState.sortKey,
                    sortAscending: appState.sortAscending
                )

                // 仅在文件夹为空且未筛选时，在列表中央提示拖拽或 ⌘V 上传
                if appState.rootItems.isEmpty && appState.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "folder")
                            .font(.system(size: 24))
                            .foregroundStyle(.tertiary)
                        Text("文件夹为空")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text("拖拽文件到此处或按 ⌘V 上传")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .allowsHitTesting(false)
                }

                if let target = appState.uploadDropTarget {
                    uploadDropOverlay(target: target)
                }
            }
        }
    }

    /// 从访达拖入文件时说明会传到哪里；目标是当前目录时整个列表加底色，是子文件夹时由系统高亮那一行
    private func uploadDropOverlay(target: String) -> some View {
        let name = target.split(separator: "/").last.map(String.init) ?? "根目录"
        return Color.accentColor
            .opacity(target == appState.currentPath ? 0.1 : 0)
            .overlay(alignment: .bottom) {
                Text("上传到「\(name)」")
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.accentColor, in: Capsule())
                    .padding(16)
            }
            .allowsHitTesting(false)
    }
}
