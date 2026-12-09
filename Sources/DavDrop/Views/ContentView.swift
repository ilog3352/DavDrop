import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var state = appState

        VStack(spacing: 0) {
            if appState.viewMode == .bookmarks || appState.connectedServer == nil {
                BookmarksPaneView()
            } else {
                BrowserPaneView()
            }
            Divider()
            TransferPanelView()
        }
        .overlay(alignment: .bottom) {
            if let toast = appState.toastMessage {
                Text(toast)
                    .font(.callout)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.quaternary, lineWidth: 1))
                    .shadow(color: .black.opacity(0.1), radius: 6, y: 2)
                    .padding(.bottom, appState.isTransferExpanded ? 190 : 38)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: appState.toastMessage)
        .navigationTitle(windowTitle)
        .navigationSubtitle(windowSubtitle)
        .searchable(
            text: $state.searchText,
            placement: .toolbar,
            prompt: appState.viewMode == .bookmarks ? "筛选书签" : "筛选文件"
        )
        .toolbar {
            toolbarContent
        }
        .labelStyle(.titleAndIcon)
        .sheet(isPresented: $state.showOpenConnectionSheet) {
            OpenConnectionSheet()
        }
        .sheet(isPresented: $state.showBookmarkEditor) {
            BookmarkEditorSheet(editingBookmark: appState.editingBookmark)
        }
        .sheet(isPresented: $state.showNewFolderSheet) {
            NewFolderSheet(parentPath: appState.newFolderTargetPath)
        }
        .alert("确认删除远程内容？", isPresented: $state.showDeleteConfirm) {
            Button("取消", role: .cancel) {
                appState.pendingDeleteItems = []
            }
            Button("删除", role: .destructive) {
                Task { await appState.confirmDelete() }
            }
        } message: {
            let count = appState.pendingDeleteItems.count
            let prefix = appState.connectedServer?.environment == .prod ? "【正式环境】" : ""
            if count == 1, let first = appState.pendingDeleteItems.first {
                Text("将从\(prefix)永久删除「\(first.name)」，此操作无法撤销。")
            } else {
                Text("将从\(prefix)永久删除选中的 \(count) 项，此操作无法撤销。")
            }
        }
    }

    private var windowTitle: String {
        if appState.viewMode == .bookmarks || appState.connectedServer == nil {
            return appState.bookmarkTab == .bookmarks ? "书签" : "历史记录"
        }
        return appState.connectedServer?.displayName ?? "DavDrop"
    }

    private var windowSubtitle: String {
        if appState.viewMode == .bookmarks || appState.connectedServer == nil {
            let count = appState.bookmarkTab == .bookmarks ? appState.store.bookmarks.count : appState.store.history.count
            return count > 0 ? "\(count) 项" : "DavDrop"
        }
        guard let server = appState.connectedServer else { return "" }
        if let _ = server.environment.color {
            return "\(server.environment.shortLabel) · \(server.hostDisplay)"
        }
        return server.hostDisplay
    }

    // MARK: - Cyberduck 经典精简工具栏

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                appState.showOpenConnectionSheet = true
            } label: {
                Label("打开连接", systemImage: "network")
            }
            .help("输入地址直接连接，无需起名 (⌘O)")

            Button {
                if appState.viewMode == .bookmarks, appState.connectedServer != nil {
                    appState.viewMode = .browser
                } else {
                    appState.viewMode = .bookmarks
                }
            } label: {
                Label(
                    appState.viewMode == .bookmarks && appState.connectedServer != nil ? "目录" : "书签",
                    systemImage: appState.viewMode == .bookmarks && appState.connectedServer != nil ? "folder" : "bookmark"
                )
            }
            .help("在书签与当前远程目录间切换 (⌘B)")
        }

        if appState.viewMode == .browser, appState.connectedServer != nil {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    appState.openUploadPicker()
                } label: {
                    Label("上传", systemImage: "arrow.up.doc")
                }
                .help("上传文件或文件夹，也支持直接拖拽或 ⌘V 粘贴上传 (⌘U)")

                Button {
                    appState.downloadItems(appState.selectedItems)
                } label: {
                    Label("下载", systemImage: "arrow.down.doc")
                }
                .disabled(appState.selectedItems.isEmpty)
                .help("下载选中项 (⇧⌘D)")

                Button {
                    appState.presentNewFolderSheet()
                } label: {
                    Label("新建目录", systemImage: "folder.badge.plus")
                }
                .help("新建远程文件夹 (⇧⌘N)")

                Menu {
                    Picker("上传模式", selection: Binding(
                        get: { appState.uploadMode },
                        set: { appState.uploadMode = $0 }
                    )) {
                        ForEach(UploadMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    Divider()
                    Text(appState.uploadMode.helpText)
                } label: {
                    Label(
                        appState.uploadMode == .safeReplace ? "安全替换" : "普通覆盖",
                        systemImage: appState.uploadMode == .safeReplace ? "shield.lefthalf.filled" : "square.stack.3d.up"
                    )
                }
                .help(appState.uploadMode.helpText)

                Button {
                    Task { await appState.refresh() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .disabled(appState.isLoading)
                .help("刷新当前目录及已展开子目录 (⌘R)")

                Button {
                    appState.disconnect()
                } label: {
                    Label("断开", systemImage: "eject")
                }
                .help("断开当前服务器连接")
            }
        }
    }
}

// MARK: - Cyberduck 风格书签与历史记录页（含快速连接框、拖拽排序与拖入 URL 建书签）

private struct BookmarksPaneView: View {
    @Environment(AppState.self) private var appState
    @State private var selectedId: UUID?
    @State private var quickConnectText: String = ""

    private var displayedBookmarks: [ServerProfile] {
        filterList(appState.store.bookmarks)
    }

    private var displayedHistory: [ServerProfile] {
        filterList(appState.store.history)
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
        @Bindable var state = appState

        VStack(spacing: 0) {
            // 顶部：书签 / 历史记录分段切换 + Cyberduck 快速连接框
            HStack(spacing: 10) {
                Picker("", selection: $state.bookmarkTab) {
                    ForEach(BookmarkTab.allCases) { tab in
                        Text(tab.label).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)

                HStack(spacing: 6) {
                    Image(systemName: "bolt.horizontal.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("快速连接：输入或粘贴 WebDAV 地址后回车", text: $quickConnectText)
                        .textFieldStyle(.plain)
                        .font(.callout)
                        .onSubmit {
                            let url = quickConnectText.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !url.isEmpty else { return }
                            appState.quickConnect(urlString: url)
                        }
                    if !quickConnectText.isEmpty {
                        Button("连接") {
                            appState.quickConnect(urlString: quickConnectText)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary, lineWidth: 1))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            // 主列表
            if appState.bookmarkTab == .bookmarks {
                bookmarksList
            } else {
                historyList
            }

            Divider()
            bottomActionBar
        }
        .onDrop(of: [UTType.url, UTType.plainText], isTargeted: nil) { providers in
            handleDroppedURL(providers)
        }
    }

    @ViewBuilder
    private var bookmarksList: some View {
        if displayedBookmarks.isEmpty {
            ContentUnavailableView {
                Label(
                    appState.store.bookmarks.isEmpty ? "暂无书签" : "没有匹配的书签",
                    systemImage: "bookmark"
                )
            } description: {
                Text(
                    appState.store.bookmarks.isEmpty
                        ? "点顶部「打开连接」直接连服务器，或点左下角 + 保存常用书签"
                        : "尝试调整搜索关键词"
                )
            } actions: {
                if appState.store.bookmarks.isEmpty {
                    HStack(spacing: 8) {
                        Button("打开连接...") {
                            appState.showOpenConnectionSheet = true
                        }
                        .buttonStyle(.borderedProminent)
                        Button("新建书签...") {
                            appState.editingBookmark = nil
                            appState.showBookmarkEditor = true
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(selection: $selectedId) {
                ForEach(displayedBookmarks) { server in
                    BookmarkRowView(server: server, showTimestamp: false)
                        .tag(server.id)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            appState.connect(to: server)
                        }
                        .contextMenu {
                            Button("连接") { appState.connect(to: server) }
                            Button("编辑书签...") {
                                appState.editingBookmark = server
                                appState.showBookmarkEditor = true
                            }
                            Divider()
                            Button("删除", role: .destructive) {
                                appState.store.deleteBookmark(server)
                                if selectedId == server.id { selectedId = nil }
                            }
                        }
                }
                .onMove { source, destination in
                    if appState.searchText.isEmpty {
                        appState.store.moveBookmarks(from: source, to: destination)
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
        }
    }

    @ViewBuilder
    private var historyList: some View {
        if displayedHistory.isEmpty {
            ContentUnavailableView {
                Label("暂无连接历史", systemImage: "clock")
            } description: {
                Text("通过「打开连接」或「快速连接」访问过的服务器会自动记在这里")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(displayedHistory, selection: $selectedId) { server in
                BookmarkRowView(server: server, showTimestamp: true)
                    .tag(server.id)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        appState.connect(to: server)
                    }
                    .contextMenu {
                        Button("连接") { appState.connect(to: server) }
                        Button("保存到书签") {
                            _ = appState.store.promoteHistoryToBookmark(server)
                            appState.showToast("已保存到书签")
                        }
                        Divider()
                        Button("从历史移除", role: .destructive) {
                            appState.store.removeHistoryItem(server)
                            if selectedId == server.id { selectedId = nil }
                        }
                    }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
        }
    }

    private var bottomActionBar: some View {
        HStack(spacing: 6) {
            if appState.bookmarkTab == .bookmarks {
                Button {
                    appState.editingBookmark = nil
                    appState.showBookmarkEditor = true
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help("新建书签")

                Button {
                    if let id = selectedId, let target = appState.store.bookmarks.first(where: { $0.id == id }) {
                        appState.store.deleteBookmark(target)
                        selectedId = nil
                    }
                } label: {
                    Image(systemName: "minus")
                }
                .buttonStyle(.borderless)
                .disabled(selectedId == nil || !appState.store.bookmarks.contains(where: { $0.id == selectedId }))
                .help("删除选中书签")

                Button {
                    if let id = selectedId, let target = appState.store.bookmarks.first(where: { $0.id == id }) {
                        appState.editingBookmark = target
                        appState.showBookmarkEditor = true
                    }
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.borderless)
                .disabled(selectedId == nil || !appState.store.bookmarks.contains(where: { $0.id == selectedId }))
                .help("编辑选中书签")
            } else {
                Button("清空历史") {
                    appState.store.clearHistory()
                    selectedId = nil
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .disabled(appState.store.history.isEmpty)
            }

            Spacer()

            let selectedProfile: ServerProfile? = {
                guard let id = selectedId else { return nil }
                return appState.bookmarkTab == .bookmarks
                    ? appState.store.bookmarks.first(where: { $0.id == id })
                    : appState.store.history.first(where: { $0.id == id })
            }()

            if let profile = selectedProfile {
                if appState.bookmarkTab == .history {
                    Button("存为书签") {
                        _ = appState.store.promoteHistoryToBookmark(profile)
                        appState.showToast("已保存到书签")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Button("连接") {
                    appState.connect(to: profile)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else {
                Text("双击连接 · 支持拖入网址建书签")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(nsColor: .windowBackgroundColor))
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
                appState.showToast("已添加书签：\(profile.hostDisplay)")
            }
        }
        return true
    }
}

private struct BookmarkRowView: View {
    let server: ServerProfile
    let showTimestamp: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(for: .folder))
                .resizable()
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if let color = server.environment.color {
                        Circle()
                            .fill(color)
                            .frame(width: 7, height: 7)
                    }
                    Text(server.displayName)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    if let color = server.environment.color {
                        Text(server.environment.shortLabel)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(color)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(color.opacity(0.14), in: Capsule())
                    }
                }
                Text(server.fullURLDisplay)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(server.useAuth ? server.username : "匿名")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                if showTimestamp, let date = server.lastConnectedAt {
                    Text(date, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 3)
    }
}

// MARK: - Cyberduck 风格文件浏览页（顶部紧凑路径栏 + 原生多列大纲表格）

private struct BrowserPaneView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(spacing: 0) {
            pathControlBar
            Divider()

            if let error = appState.errorMessage {
                ContentUnavailableView {
                    Label("连接失败", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    HStack(spacing: 8) {
                        Button("重试") {
                            Task { await appState.refresh() }
                        }
                        .buttonStyle(.borderedProminent)
                        Button("重新配置连接...") {
                            appState.showOpenConnectionSheet = true
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if appState.isLoading && appState.rootItems.isEmpty {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("正在读取远程目录...")
                        .font(.callout)
                        .foregroundStyle(.secondary)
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

    /// 对齐 Cyberduck 表格正上方的紧凑路径跳转栏（▲ 上一级 + 路径下拉菜单 + 快速切服/收藏）
    private var pathControlBar: some View {
        HStack(spacing: 8) {
            Button {
                appState.goUp()
            } label: {
                Image(systemName: "arrowtriangle.up.fill")
                    .font(.system(size: 10))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(appState.currentPath == "/")
            .help("返回上一级目录 (⌘↑)")

            Menu {
                ForEach(Array(appState.breadcrumbs.reversed().enumerated()), id: \.offset) { _, crumb in
                    Button {
                        appState.navigate(to: crumb.path)
                    } label: {
                        Label(crumb.path, systemImage: "folder")
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(nsImage: NSWorkspace.shared.icon(for: .folder))
                        .resizable()
                        .frame(width: 14, height: 14)
                    Text(appState.currentPath)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.head)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.quaternary, lineWidth: 1))
            }
            .menuStyle(.borderlessButton)
            .frame(maxWidth: .infinity)

            if let server = appState.connectedServer, let color = server.environment.color {
                HStack(spacing: 4) {
                    Circle().fill(color).frame(width: 6, height: 6)
                    Text(server.environment.shortLabel)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(color)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(color.opacity(0.12), in: Capsule())
            }

            if let server = appState.connectedServer,
               !appState.store.bookmarks.contains(where: { $0.connectionSignature == server.connectionSignature })
            {
                Button {
                    appState.bookmarkCurrentConnection()
                } label: {
                    Image(systemName: "star")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("将当前连接保存为书签 (⇧⌘B)")
            }

            if appState.store.bookmarks.count > 1, let current = appState.connectedServer {
                Menu {
                    ForEach(appState.store.bookmarks) { bookmark in
                        Button {
                            appState.connect(to: bookmark)
                        } label: {
                            HStack {
                                Text(bookmark.displayName)
                                if bookmark.connectionSignature == current.connectionSignature {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.caption)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 22)
                .help("快速切换到其他书签")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
