import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 书签页搜索/快速连接输入框
    @State private var bookmarkQuery: String = ""
    /// 书签页选中项（单击/↑↓ 移动，双击/↩︎ 连接，⌘⌫ 删除）
    @State private var selectedBookmarkID: UUID?
    /// 递增驱动原生 NSSearchField 获取焦点（供 ⌘F 调用）
    @State private var bookmarkSearchFocusID: Int = 0
    @State private var fileSearchFocusID: Int = 0

    private var isBookmarksMode: Bool {
        appState.viewMode == .bookmarks || appState.connectedServer == nil
    }

    var body: some View {
        @Bindable var state = appState

        VStack(spacing: 0) {
            secondaryContextRow

            if !isBookmarksMode, let server = appState.connectedServer, let envColor = server.environment.color {
                environmentAccentBar(environment: server.environment, color: envColor)
            } else {
                Divider()
            }

            if isBookmarksMode {
                BookmarksListView(
                    bookmarks: visibleBookmarks,
                    history: visibleHistory,
                    isFiltering: !trimmedQuery.isEmpty,
                    selectedID: $selectedBookmarkID
                )
            } else {
                BrowserCanvasView()
                Divider()
                TransferPanelView()
            }

            if isBookmarksMode && !appState.batches.isEmpty {
                Divider()
                TransferPanelView()
            }
        }
        .navigationTitle(isBookmarksMode ? "书签" : "")
        .toolbar {
            toolbarContent
        }
        .overlay(alignment: .bottom) {
            if let toast = appState.toast {
                toastView(toast)
                    .padding(.bottom, appState.isTransferExpanded ? 196 : 38)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: appState.toast)
        .onChange(of: bookmarkQuery) { _, _ in
            selectedBookmarkID = nil
        }
        .background {
            Button("") {
                if isBookmarksMode {
                    bookmarkSearchFocusID &+= 1
                } else {
                    fileSearchFocusID &+= 1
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

            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    appState.showOpenConnectionSheet = true
                } label: {
                    Label("打开连接", systemImage: "network")
                }
                .help("打开连接 (⌘O)")
            }
        } else if let server = appState.connectedServer {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    appState.viewMode = .bookmarks
                } label: {
                    Label("书签", systemImage: "chevron.left")
                }
                .help("书签 (⌘B)")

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
                    HStack(spacing: 5) {
                        Text(server.displayName)
                            .lineLimit(1)
                        if let color = server.environment.color {
                            Text(server.environment.shortLabel)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(color)
                        }
                    }
                }
                .help("切换服务器或连接操作")
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    appState.downloadItems(appState.selectedItems)
                } label: {
                    Label("下载", systemImage: "arrow.down.to.line")
                }
                .disabled(appState.selectedItems.isEmpty)
                .help("下载 (⇧⌘D)")

                Button {
                    appState.presentNewFolderSheet()
                } label: {
                    Label("新建文件夹", systemImage: "folder.badge.plus")
                }
                .help("新建文件夹 (⇧⌘N)")

                Toggle(isOn: Binding(
                    get: { appState.uploadMode == .safeReplace },
                    set: { isOn in
                        appState.uploadMode = isOn ? .safeReplace : .direct
                        appState.showToast(appState.uploadMode.label)
                    }
                )) {
                    Label(
                        appState.uploadMode.label,
                        systemImage: appState.uploadMode == .safeReplace ? "shield.lefthalf.filled" : "shield"
                    )
                }
                .help(appState.uploadMode.label)

                Button {
                    Task { await appState.refresh() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .disabled(appState.isLoading)
                .help("刷新 (⌘R)")

                Button {
                    appState.openUploadPicker()
                } label: {
                    Label("上传", systemImage: "arrow.up")
                }
                .help("上传 (⌘U)")
            }
        }
    }

    // MARK: - 第二层上下文条（原生搜索框 / 原生上一级 + 面包屑 + 文件筛选）

    private var secondaryContextRow: some View {
        @Bindable var state = appState

        return HStack(spacing: 8) {
            if isBookmarksMode {
                NativeSearchField(
                    text: $bookmarkQuery,
                    placeholder: "搜索书签，或粘贴地址回车连接",
                    focusRequestID: bookmarkSearchFocusID,
                    onSubmit: { submitBookmarkQuery() },
                    onMoveUp: { moveSelection(by: -1) },
                    onMoveDown: { moveSelection(by: 1) },
                    onCancel: {
                        bookmarkQuery = ""
                        selectedBookmarkID = nil
                    }
                )
                .frame(maxWidth: .infinity)

                if let hint = enterHint {
                    Text("↩︎ \(hint)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(-1)
                }
            } else {
                NativeSearchField(
                    text: $state.searchText,
                    placeholder: "筛选文件",
                    focusRequestID: fileSearchFocusID,
                    onCancel: {
                        appState.searchText = ""
                    }
                )
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    // MARK: - 浏览页环境区分条（正式环境显眼红色提示，测试/预发对应蓝/橙区分条）

    @ViewBuilder
    private func environmentAccentBar(environment: ServerEnvironment, color: Color) -> some View {
        VStack(spacing: 0) {
            if environment == .prod {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                    Text("正式环境")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                    Text("上传、覆盖与删除将直接作用于线上目录")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Color.red.opacity(0.08))
                Rectangle()
                    .fill(Color.red.opacity(0.35))
                    .frame(height: 1)
            } else {
                Rectangle()
                    .fill(color.opacity(0.75))
                    .frame(height: 2)
            }
        }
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

    /// 未收藏的最近连接，附在书签下方
    private var visibleHistory: [ServerProfile] {
        let sigs = Set(appState.store.bookmarks.map(\.connectionSignature))
        return appState.store.history.filter { !sigs.contains($0.connectionSignature) && matches($0) }
    }

    private var visibleProfiles: [ServerProfile] {
        visibleBookmarks + visibleHistory
    }

    private var selectedProfile: ServerProfile? {
        visibleProfiles.first { $0.id == selectedBookmarkID }
    }

    private var enterTarget: ServerProfile? {
        selectedProfile ?? (trimmedQuery.isEmpty ? nil : visibleProfiles.first)
    }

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

    private func deleteFromBookmarksPage(_ profile: ServerProfile) {
        if appState.store.bookmarks.contains(where: { $0.id == profile.id }) {
            appState.deleteBookmark(profile)
        } else {
            appState.store.removeHistoryItem(profile)
        }
        selectedBookmarkID = nil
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

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = placeholder
        field.controlSize = .regular
        field.sendsWholeSearchString = false
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        field.stringValue = text
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if field.placeholderString != placeholder {
            field.placeholderString = placeholder
        }
        if !context.coordinator.isEditingChange && field.stringValue != text {
            field.stringValue = text
        }
        if focusRequestID != context.coordinator.lastFocusRequestID {
            context.coordinator.lastFocusRequestID = focusRequestID
            DispatchQueue.main.async {
                field.window?.makeFirstResponder(field)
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

// MARK: - 书签与最近列表（原生隔行列表、支持拖拽排序与拖入网址新建、底部 + ✎ −）

private struct BookmarksListView: View {
    @Environment(AppState.self) private var appState

    let bookmarks: [ServerProfile]
    let history: [ServerProfile]
    let isFiltering: Bool
    @Binding var selectedID: UUID?

    private var selectedBookmark: ServerProfile? {
        bookmarks.first { $0.id == selectedID }
    }

    private var selectedHistory: ServerProfile? {
        history.first { $0.id == selectedID }
    }

    private var selectedProfile: ServerProfile? {
        selectedBookmark ?? selectedHistory
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                List(selection: $selectedID) {
                    if !bookmarks.isEmpty {
                        Section {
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
                        } header: {
                            if !history.isEmpty {
                                Text("书签")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    if !history.isEmpty {
                        Section {
                            ForEach(history) { server in
                                ServerListRow(server: server)
                                    .tag(server.id)
                            }
                        } header: {
                            HStack {
                                Text("最近")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("清空") {
                                    appState.store.clearHistory()
                                    if selectedHistory != nil { selectedID = nil }
                                }
                                .buttonStyle(.borderless)
                                .controlSize(.small)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .environment(\.defaultMinListHeaderHeight, 22)
                .contextMenu(forSelectionType: UUID.self) { ids in
                    if let id = ids.first {
                        if let server = bookmarks.first(where: { $0.id == id }) {
                            Button("连接") {
                                appState.connect(to: server)
                            }
                            Button("编辑…") {
                                appState.editingBookmark = server
                                appState.showBookmarkEditor = true
                            }
                            Button("复制地址") {
                                copyAddress(server)
                            }
                            Divider()
                            Button("删除", role: .destructive) {
                                appState.deleteBookmark(server)
                                if selectedID == server.id { selectedID = nil }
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
                                copyAddress(server)
                            }
                            Divider()
                            Button("移除", role: .destructive) {
                                appState.store.removeHistoryItem(server)
                                if selectedID == server.id { selectedID = nil }
                            }
                        }
                    }
                } primaryAction: { ids in
                    if let id = ids.first,
                       let server = bookmarks.first(where: { $0.id == id }) ?? history.first(where: { $0.id == id })
                    {
                        appState.connect(to: server)
                    }
                }
                .onKeyPress(.return) {
                    guard let selected = selectedProfile else { return .ignored }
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

            Divider()

            // 底部「+ ✎ −」操作条
            HStack(spacing: 2) {
                Button {
                    appState.editingBookmark = nil
                    appState.showBookmarkEditor = true
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 26, height: 22)
                }
                .buttonStyle(.borderless)
                .help("新建书签")
                .accessibilityLabel("新建书签")

                Button {
                    if let bookmark = selectedBookmark {
                        appState.editingBookmark = bookmark
                        appState.showBookmarkEditor = true
                    } else if let recent = selectedHistory {
                        var copy = recent
                        copy.id = UUID()
                        appState.editingBookmark = copy
                        appState.showBookmarkEditor = true
                    }
                } label: {
                    Image(systemName: "pencil")
                        .frame(width: 26, height: 22)
                }
                .buttonStyle(.borderless)
                .disabled(selectedProfile == nil)
                .help(selectedBookmark != nil ? "编辑书签" : "编辑并存为书签")
                .accessibilityLabel("编辑书签")

                Button {
                    if let bookmark = selectedBookmark {
                        appState.deleteBookmark(bookmark)
                        selectedID = nil
                    } else if let recent = selectedHistory {
                        appState.store.removeHistoryItem(recent)
                        selectedID = nil
                    }
                } label: {
                    Image(systemName: "minus")
                        .frame(width: 26, height: 22)
                }
                .buttonStyle(.borderless)
                .disabled(selectedProfile == nil)
                .help(selectedBookmark != nil ? "删除书签" : "移除记录")
                .accessibilityLabel("删除")

                Spacer()

                Text("\(appState.store.bookmarks.count) 个书签")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 4)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
        }
    }

    private func copyAddress(_ server: ServerProfile) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(server.fullURLDisplay, forType: .string)
        appState.showToast("已复制地址")
    }
}

// MARK: - 书签与历史通用列表行（原生隔行风格 + macOS 原生网络图标）

private struct ServerListRow: View {
    let server: ServerProfile

    private static let nativeNetworkIcon: NSImage = {
        let raw = NSImage(named: NSImage.networkName) ?? NSWorkspace.shared.icon(for: .folder)
        let copy = (raw.copy() as? NSImage) ?? raw
        copy.size = NSSize(width: 22, height: 22)
        return copy
    }()

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: Self.nativeNetworkIcon)
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 6) {
                    Text(server.displayName)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)

                    if let color = server.environment.color {
                        Text(server.environment.shortLabel)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(color)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }

                HStack(spacing: 5) {
                    Text(server.fullURLDisplay)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if server.useAuth && !server.username.isEmpty {
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text(server.username)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 4)
        }
        .padding(.vertical, 2)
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
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .allowsHitTesting(false)
                }
            }
        }
    }
}
