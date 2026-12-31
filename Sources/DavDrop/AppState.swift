import AppKit
import Foundation
import Observation

/// 窗口主模式：书签 vs 远程目录
enum MainViewMode: Equatable, Sendable {
    case bookmarks
    case browser
}

/// 底部浮动提示：成功提示自动消失；失败提示为红色并常驻，需手动关闭；可附带操作按钮（如「撤销」）
struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    var isError = false
    var actionTitle: String?
    var action: (@MainActor () -> Void)?

    static func == (lhs: ToastMessage, rhs: ToastMessage) -> Bool {
        lhs.id == rhs.id
    }
}

/// 单个浏览器窗口的独立会话状态（支持 ⌘N 多窗口各自连接不同服务器）
@MainActor
@Observable
final class AppState {
    let store: BookmarkStore

    // MARK: - 视图与连接状态
    var viewMode: MainViewMode = .bookmarks
    var connectedServer: ServerProfile?
    private var transientPassword: String = ""
    private var canBookmarkPassword = false

    var currentPath: String = "/"
    var childrenByPath: [String: [RemoteItem]] = [:]
    var expandedPaths: Set<String> = []
    var loadingPaths: Set<String> = []
    /// 每次树数据变动递增，驱动原生 NSOutlineView 增量同步
    var treeRevision: Int = 0

    var selectedItems: [RemoteItem] = []
    var searchText: String = ""
    var sortKey: FileSortKey = .name
    var sortAscending: Bool = true
    var uploadMode: UploadMode = .direct

    var isLoading: Bool = false
    /// 目录加载失败（整页「连接失败」）
    var errorMessage: String?
    /// 新建文件夹、删除等操作失败：列表上方的可关闭红色横条，不遮挡文件列表
    var operationError: String?
    var toast: ToastMessage?

    /// 从访达拖入文件时，松手后会上传到的目录；没有拖入时为 nil
    var uploadDropTarget: String?

    // MARK: - 传输队列状态
    var batches: [TransferBatch] = []
    private var activeTasks: [UUID: Task<Void, Never>] = [:]
    private var toastTask: Task<Void, Never>?
    /// 当前连接待写入的记录与密码（nil 为不保存）：连接成功后才写入最近记录、钥匙串和书签，输错时不影响原来的
    private var pendingRecord: (profile: ServerProfile, password: String?)?

    // MARK: - 弹窗状态
    var showOpenConnectionSheet: Bool = false
    var showBookmarkEditor: Bool = false
    private(set) var editingBookmark: ServerProfile?
    /// 由其他条目生成的新书签要带入的密码；编辑已有书签时为 nil，由编辑窗口读取
    private(set) var editingPassword: String?
    /// 当前窗口的撤销管理器，用于 ⌘Z 恢复删除的书签
    @ObservationIgnored weak var undoManager: UndoManager?
    var showNewFolderSheet: Bool = false
    var newFolderTargetPath: String = "/"
    var pendingDeleteItems: [RemoteItem] = []
    var showDeleteConfirm: Bool = false
    /// 服务器返回 401/403 时弹出的登录框
    var showLoginSheet: Bool = false

    private let client = WebDAVClient()

    init(store: BookmarkStore) {
        self.store = store
        self.uploadMode = store.preferences.defaultUploadMode
        // 启动时默认展示书签与最近连接
        self.viewMode = .bookmarks
    }

    // MARK: - 计算属性

    var hasActiveTransfers: Bool {
        batches.contains(where: \.isActive)
    }

    var activeTargetDirectory: String {
        if selectedItems.count == 1, let first = selectedItems.first, first.isDirectory {
            return first.path
        }
        return currentPath
    }

    var rootItems: [RemoteItem] {
        childrenByPath[currentPath] ?? []
    }

    var breadcrumbs: [(title: String, path: String)] {
        var result: [(String, String)] = [("/", "/")]
        let segments = currentPath.split(separator: "/", omittingEmptySubsequences: true)
        var acc = "/"
        for segment in segments {
            acc += segment + "/"
            result.append((String(segment), acc))
        }
        return result
    }

    private func currentPassword(for server: ServerProfile) -> String {
        server.useAuth ? transientPassword : ""
    }

    func showToast(_ message: String, actionTitle: String? = nil, action: (@MainActor () -> Void)? = nil) {
        toastTask?.cancel()
        toast = ToastMessage(text: message, actionTitle: actionTitle, action: action)
        // 带「撤销」等操作的提示多停留一会，给用户反应时间
        let seconds: Double = action == nil ? 2.2 : 5
        toastTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled {
                toast = nil
            }
        }
    }

    /// 失败提示不自动消失，避免用户还没看清就没了
    func showError(_ message: String) {
        toastTask?.cancel()
        toast = ToastMessage(text: message, isError: true)
    }

    func dismissToast() {
        toastTask?.cancel()
        toast = nil
    }

    // MARK: - 连接、快速连接与断开

    func connect(to profile: ServerProfile, password: String? = nil, savePasswordToKeychain: Bool = true) {
        let sameServer = connectedServer?.connectionSignature == profile.connectionSignature
        connectedServer = profile
        // 窗口只使用连接时取得的密码，其他窗口可能随后改掉这个 ID 对应的地址或账号。
        transientPassword = password ?? (profile.useAuth ? KeychainStore.loadPassword(for: profile.id) : "")
        canBookmarkPassword = password == nil
        viewMode = .browser

        if !sameServer {
            currentPath = WebDAVClient.normalizeDirPath(profile.initialPath)
            childrenByPath.removeAll()
            expandedPaths.removeAll()
            loadingPaths.removeAll()
            selectedItems.removeAll()
            searchText = ""
            operationError = nil
            treeRevision &+= 1
        }
        pendingRecord = (profile, savePasswordToKeychain && password?.isEmpty == false ? password : nil)
        Task { await refresh() }
    }

    func quickConnect(urlString: String) {
        guard let parsed = ServerProfile.parseURLString(urlString) else {
            showError("地址格式无效，请输入如 http://host:port/")
            return
        }
        // 已有匹配的书签或最近记录时，直接复用其配置与已存凭证；地址里写了别的用户名则不复用。
        // 与书签同 ID 的最近记录可能是书签改地址前的，密码却是书签现在的，不能复用
        let bookmarkIDs = Set(store.bookmarks.map(\.id))
        let candidates = store.bookmarks + store.history.filter { !bookmarkIDs.contains($0.id) }
        if let existing = candidates.first(where: {
            (parsed.username == nil || parsed.username == $0.username)
                && $0.scheme == parsed.scheme
                && $0.host.caseInsensitiveCompare(parsed.host) == .orderedSame
                && $0.port == parsed.port
                && WebDAVClient.normalizeDirPath($0.initialPath) == parsed.path
        }) {
            connect(to: existing)
            return
        }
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
        connect(to: profile)
    }

    func disconnect() {
        connectedServer = nil
        transientPassword = ""
        canBookmarkPassword = false
        currentPath = "/"
        childrenByPath.removeAll()
        expandedPaths.removeAll()
        loadingPaths.removeAll()
        selectedItems.removeAll()
        errorMessage = nil
        operationError = nil
        pendingRecord = nil
        viewMode = .bookmarks
        treeRevision &+= 1
    }

    /// 登录框提交：用新账号密码重连；仅在连接验证成功后再写入钥匙串与更新书签
    func login(username: String, password: String, saveToKeychain: Bool) {
        guard var profile = connectedServer else { return }
        // 书签还在才沿用 ID，登录成功后好更新它；已删除的还能撤销，沿用会让它恢复后配上新账号的密码
        if !store.bookmarks.contains(where: { $0.id == profile.id }) {
            profile.id = UUID()
        }
        profile.useAuth = true
        profile.username = username
        let reuseSaved = password.isEmpty && store.bookmarks.contains {
            $0.id == profile.id && $0.connectionSignature == profile.connectionSignature
        }
        connect(to: profile, password: reuseSaved ? nil : password, savePasswordToKeychain: saveToKeychain)
    }

    /// 删除首页选中的书签与最近记录；可点提示里的「撤销」，也可用 ⌘Z 逐次撤销，全部放回原位置
    func deleteFromHome(_ ids: Set<UUID>) {
        typealias Removed = (index: Int, profile: ServerProfile)
        func matching(_ list: [ServerProfile], excluding excluded: Set<UUID> = []) -> [Removed] {
            list.enumerated()
                .filter { ids.contains($0.element.id) && !excluded.contains($0.element.id) }
                .map { ($0.offset, $0.element) }
        }
        let bookmarks = matching(store.bookmarks)
        // 最近记录可能与书签同 ID，此时选中的是书签，记录保留
        let history = matching(store.history, excluding: Set(bookmarks.map(\.profile.id)))
        let count = bookmarks.count + history.count
        guard let first = bookmarks.first ?? history.first else { return }

        history.forEach { store.removeHistoryItem($0.profile) }
        bookmarks.forEach { store.deleteBookmark($0.profile) }

        let subject = count == 1 ? "「\(first.profile.displayName)」" : " \(count) 项"
        offerUndo(ofRemoving: subject) { store in
            // 按原顺序从前往后插回，位置才能对上
            bookmarks.forEach { store.restoreBookmark($0.profile, at: $0.index) }
            history.forEach { store.restoreHistoryItem($0.profile, at: $0.index) }
        }
    }

    /// 清空最近记录，可撤销
    func clearHistory() {
        let removed = store.history
        store.clearHistory()
        offerUndo(ofRemoving: "最近记录") { store in
            for (index, item) in removed.enumerated() {
                store.restoreHistoryItem(item, at: index)
            }
        }
    }

    /// 提示已删除并登记撤销。每次删除单独登记，点提示里的「撤销」时只移除对应的那一步
    private func offerUndo(ofRemoving subject: String, _ putBack: @escaping @MainActor (BookmarkStore) -> Void) {
        let restore: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            putBack(store)
            showToast("已恢复\(subject)")
        }
        let step = NSObject()
        undoManager?.registerUndo(withTarget: step) { [step] _ in
            _ = step
            MainActor.assumeIsolated { restore() }
        }
        undoManager?.setActionName("删除\(subject)")
        showToast("已删除\(subject)", actionTitle: "撤销") { [weak undoManager] in
            undoManager?.removeAllActions(withTarget: step)
            restore()
        }
    }

    /// 打开书签编辑窗口。由最近记录或当前连接生成的书签用的是新 ID，密码要一并带入，否则会存成空密码
    func openBookmarkEditor(_ profile: ServerProfile?, password: String? = nil) {
        // 编辑窗口已打开时不换内容，否则正在填的表单会存到另一个书签上
        guard !showBookmarkEditor else { return }
        editingBookmark = profile
        editingPassword = password
        showBookmarkEditor = true
    }

    func bookmarkCurrentConnection() {
        guard let server = connectedServer else { return }
        if store.bookmarks.contains(where: { $0.connectionSignature == server.connectionSignature }) {
            showToast("当前连接已在书签中")
            return
        }
        var copy = server
        copy.id = UUID()
        copy.initialPath = currentPath
        openBookmarkEditor(copy, password: canBookmarkPassword ? transientPassword : "")
    }

    // MARK: - 目录导航与原地展开树

    func navigate(to dirPath: String) {
        let normalized = WebDAVClient.normalizeDirPath(dirPath)
        guard normalized != currentPath else {
            Task { await refresh() }
            return
        }
        currentPath = normalized
        selectedItems.removeAll()
        searchText = ""
        treeRevision &+= 1
        Task { await refresh() }
    }

    func goUp() {
        guard currentPath != "/" else { return }
        let segments = currentPath.split(separator: "/", omittingEmptySubsequences: true)
        if segments.count <= 1 {
            navigate(to: "/")
        } else {
            navigate(to: "/" + segments.dropLast().joined(separator: "/") + "/")
        }
    }

    func sortedChildren(of dirPath: String) -> [RemoteItem] {
        let normalized = WebDAVClient.normalizeDirPath(dirPath)
        return sortItems(childrenByPath[normalized] ?? [])
    }

    func sortItems(_ list: [RemoteItem]) -> [RemoteItem] {
        list.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }
            let result: ComparisonResult
            switch sortKey {
            case .name:
                result = lhs.name.localizedStandardCompare(rhs.name)
            case .date:
                let lDate = lhs.lastModified ?? .distantPast
                let rDate = rhs.lastModified ?? .distantPast
                result = lDate.compare(rDate)
            case .size:
                let lSize = lhs.size ?? -1
                let rSize = rhs.size ?? -1
                result = lSize == rSize
                    ? lhs.name.localizedStandardCompare(rhs.name)
                    : (lSize < rSize ? .orderedAscending : .orderedDescending)
            case .kind:
                let lKind = FileIconCache.shared.kindDescription(for: lhs)
                let rKind = FileIconCache.shared.kindDescription(for: rhs)
                let cmp = lKind.localizedStandardCompare(rKind)
                result = cmp == .orderedSame ? lhs.name.localizedStandardCompare(rhs.name) : cmp
            }
            return sortAscending ? (result == .orderedAscending) : (result == .orderedDescending)
        }
    }

    func handleDirectoryExpanded(_ dirPath: String) {
        let normalized = WebDAVClient.normalizeDirPath(dirPath)
        expandedPaths.insert(normalized)
        if childrenByPath[normalized] == nil {
            Task { await loadChildren(for: normalized, showSpinner: true) }
        }
    }

    func handleDirectoryCollapsed(_ dirPath: String) {
        expandedPaths.remove(WebDAVClient.normalizeDirPath(dirPath))
    }

    func collapseAllExpanded() {
        expandedPaths.removeAll()
        treeRevision &+= 1
    }

    func loadChildren(for dirPath: String, showSpinner: Bool = false) async {
        guard let server = connectedServer else { return }
        let sig = server.connectionSignature
        let normalized = WebDAVClient.normalizeDirPath(dirPath)
        let password = currentPassword(for: server)

        if showSpinner {
            loadingPaths.insert(normalized)
            treeRevision &+= 1
        }
        defer {
            if loadingPaths.remove(normalized) != nil {
                treeRevision &+= 1
            }
        }

        do {
            let fetched = try await client.listDirectory(server: server, password: password, path: normalized)
            guard connectedServer?.connectionSignature == sig else { return }
            childrenByPath[normalized] = fetched
            treeRevision &+= 1
        } catch {
            guard connectedServer?.connectionSignature == sig else { return }
            if normalized == currentPath {
                errorMessage = error.localizedDescription
            } else {
                expandedPaths.remove(normalized)
                showError("展开失败：\(error.localizedDescription)")
            }
            treeRevision &+= 1
        }
    }

    func refresh() async {
        guard let server = connectedServer else {
            childrenByPath.removeAll()
            errorMessage = nil
            treeRevision &+= 1
            return
        }
        let sig = server.connectionSignature
        let rootPath = currentPath
        let password = currentPassword(for: server)

        isLoading = true
        errorMessage = nil
        do {
            let fetchedRoot = try await client.listDirectory(server: server, password: password, path: rootPath)
            guard connectedServer?.connectionSignature == sig && currentPath == rootPath else { return }
            // 只写入这次请求验证过的密码
            if let pending = pendingRecord, pending.profile.connectionSignature == sig,
               pending.password == nil || pending.password == password
            {
                pendingRecord = nil
                connectedServer?.id = store.recordHistory(pending.profile, password: pending.password)
                if pending.password != nil { canBookmarkPassword = true }
            }
            childrenByPath[rootPath] = fetchedRoot
            isLoading = false
            treeRevision &+= 1

            let expandedUnderRoot = expandedPaths.filter { $0 != rootPath && $0.hasPrefix(rootPath) }
            if !expandedUnderRoot.isEmpty {
                let clientRef = client
                await withTaskGroup(of: (String, [RemoteItem]?).self) { group in
                    for subPath in expandedUnderRoot {
                        group.addTask {
                            let items = try? await clientRef.listDirectory(server: server, password: password, path: subPath)
                            return (subPath, items)
                        }
                    }
                    for await (subPath, fetchedSub) in group {
                        guard connectedServer?.connectionSignature == sig else { continue }
                        if let fetchedSub {
                            childrenByPath[subPath] = fetchedSub
                        } else {
                            childrenByPath.removeValue(forKey: subPath)
                            expandedPaths.remove(subPath)
                        }
                    }
                }
                treeRevision &+= 1
            }
        } catch {
            guard connectedServer?.connectionSignature == sig && currentPath == rootPath else { return }
            errorMessage = error.localizedDescription
            childrenByPath.removeValue(forKey: rootPath)
            isLoading = false
            treeRevision &+= 1
            // 账号密码不对或缺失时直接弹登录框，不必回书签页重新编辑
            if case WebDAVError.httpStatus(_, _, let statusCode) = error, statusCode == 401 || statusCode == 403 {
                showLoginSheet = true
            }
        }
    }

    // MARK: - 远程文件操作（新建/原地重命名/服务器内移动复制/删除/粘贴上传）

    func presentNewFolderSheet(in parentDir: String? = nil) {
        newFolderTargetPath = WebDAVClient.normalizeDirPath(parentDir ?? activeTargetDirectory)
        showNewFolderSheet = true
    }

    func createFolder(named rawName: String, in parentDir: String) async {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), let server = connectedServer else { return }
        let password = currentPassword(for: server)
        let parent = WebDAVClient.normalizeDirPath(parentDir)
        let newPath = WebDAVClient.normalizeDirPath(parent + name)
        do {
            try await client.createDirectory(server: server, password: password, path: newPath)
            if parent != currentPath {
                expandedPaths.insert(parent)
            }
            showToast("已新建文件夹：\(name)")
            await loadChildren(for: parent)
        } catch {
            operationError = "新建文件夹失败：\(error.localizedDescription)"
        }
    }

    func rename(item: RemoteItem, to rawName: String) async {
        let newName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty, !newName.contains("/"), newName != item.name, let server = connectedServer else { return }
        let password = currentPassword(for: server)
        let parent = item.parentPath
        let targetPath = item.isDirectory
            ? WebDAVClient.normalizeDirPath(parent + newName)
            : WebDAVClient.normalizeFilePath(parent + newName)
        do {
            try await client.move(
                server: server,
                password: password,
                from: item.path,
                to: targetPath,
                isDirectory: item.isDirectory,
                overwrite: false
            )
            if item.isDirectory && expandedPaths.contains(item.path) {
                expandedPaths.remove(item.path)
                expandedPaths.insert(targetPath)
            }
            showToast("已重命名为：\(newName)")
            await loadChildren(for: parent)
        } catch {
            showError("重命名失败：\(error.localizedDescription)")
            treeRevision &+= 1
        }
    }

    /// 列表内拖拽：直接通过 WebDAV MOVE / COPY 在服务端移动或复制文件/文件夹
    func moveOrCopyRemoteItems(_ items: [RemoteItem], to destinationDir: String, isCopy: Bool) async {
        guard let server = connectedServer, !items.isEmpty else { return }
        let password = currentPassword(for: server)
        let destDir = WebDAVClient.normalizeDirPath(destinationDir)
        var affectedDirs = Set<String>([destDir])
        var succeededCount = 0
        var lastError: String?

        for item in items {
            // 禁止把目录拖进自身或其子目录
            if item.isDirectory && destDir.hasPrefix(item.path) { continue }
            if !isCopy && item.parentPath == destDir { continue }

            let destPath = item.isDirectory
                ? WebDAVClient.normalizeDirPath(destDir + item.name)
                : WebDAVClient.normalizeFilePath(destDir + item.name)

            do {
                if isCopy {
                    _ = try await client.copy(
                        server: server,
                        password: password,
                        from: item.path,
                        to: destPath,
                        isDirectory: item.isDirectory,
                        overwrite: true
                    )
                } else {
                    try await client.move(
                        server: server,
                        password: password,
                        from: item.path,
                        to: destPath,
                        isDirectory: item.isDirectory,
                        overwrite: true
                    )
                    affectedDirs.insert(item.parentPath)
                    if item.isDirectory {
                        expandedPaths = expandedPaths.filter { !$0.hasPrefix(item.path) }
                        childrenByPath = childrenByPath.filter { !$0.key.hasPrefix(item.path) }
                    }
                }
                succeededCount += 1
            } catch {
                lastError = error.localizedDescription
            }
        }

        if succeededCount > 0 {
            showToast(isCopy ? "已复制 \(succeededCount) 项到 \(destDir)" : "已移动 \(succeededCount) 项到 \(destDir)")
            for dir in affectedDirs {
                await loadChildren(for: dir)
            }
        } else if let lastError {
            showError((isCopy ? "复制失败：" : "移动失败：") + lastError)
        }
    }

    /// 支持在访达 ⌘C 复制文件后，切到 DavDrop 按 ⌘V 直接粘贴上传
    func pasteFilesFromClipboard(targetDir: String? = nil) {
        guard viewMode == .browser, connectedServer != nil else { return }
        let pb = NSPasteboard.general
        guard let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty
        else {
            showToast("剪贴板中没有可上传的本地文件")
            return
        }
        startUpload(localURLs: urls, targetDir: targetDir ?? activeTargetDirectory)
    }

    func requestDelete(_ targetItems: [RemoteItem]) {
        guard !targetItems.isEmpty else { return }
        pendingDeleteItems = targetItems
        showDeleteConfirm = true
    }

    func confirmDelete() async {
        guard let server = connectedServer, !pendingDeleteItems.isEmpty else { return }
        let targets = pendingDeleteItems
        pendingDeleteItems = []
        let password = currentPassword(for: server)

        var affectedParents = Set<String>()
        var failed: [String] = []
        for item in targets {
            do {
                try await client.delete(server: server, password: password, path: item.path, isDirectory: item.isDirectory)
                affectedParents.insert(item.parentPath)
                if item.isDirectory {
                    expandedPaths = expandedPaths.filter { !$0.hasPrefix(item.path) }
                    childrenByPath = childrenByPath.filter { !$0.key.hasPrefix(item.path) }
                }
            } catch {
                failed.append("\(item.name)：\(error.localizedDescription)")
            }
        }
        selectedItems.removeAll()
        if failed.isEmpty {
            showToast("已删除 \(targets.count) 项")
        } else {
            operationError = "部分删除失败：\n" + failed.joined(separator: "\n")
        }
        for parent in affectedParents {
            await loadChildren(for: parent)
        }
    }

    func copyFullURL(for item: RemoteItem) {
        guard let server = connectedServer,
              let url = try? client.buildURL(server: server, relativePath: item.path, isDirectory: item.isDirectory)
        else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        showToast("已复制远程地址")
    }

    // MARK: - 并发上传引擎（带实时网速、字节进度、普通覆盖 & 安全替换）

    func openUploadPicker(targetDir: String? = nil) {
        let dest = WebDAVClient.normalizeDirPath(targetDir ?? activeTargetDirectory)
        let panel = NSOpenPanel()
        panel.title = "上传到 \(dest)"
        panel.prompt = "开始上传"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        startUpload(localURLs: panel.urls, targetDir: dest)
    }

    func startUpload(localURLs: [URL], targetDir: String? = nil) {
        guard let server = connectedServer, !localURLs.isEmpty else { return }
        let password = currentPassword(for: server)
        let destDir = WebDAVClient.normalizeDirPath(targetDir ?? currentPath)
        let mode = uploadMode
        let concurrency = max(1, min(16, store.preferences.maxConcurrency))
        let ignorePatterns = store.preferences.ignorePatterns

        let title = localURLs.count == 1
            ? "上传 \(localURLs[0].lastPathComponent) → \(destDir)"
            : "上传 \(localURLs.count) 项 → \(destDir)"

        let batch = TransferBatch(
            serverId: server.id,
            serverName: server.displayName,
            targetRemoteDir: destDir,
            direction: .upload,
            uploadMode: mode,
            title: title
        )
        batches.insert(batch, at: 0)

        let batchId = batch.id
        let task = Task {
            await executeUploadBatch(
                batchId: batchId,
                server: server,
                password: password,
                targetDir: destDir,
                localURLs: localURLs,
                mode: mode,
                concurrency: concurrency,
                ignorePatterns: ignorePatterns
            )
            activeTasks[batchId] = nil
        }
        activeTasks[batchId] = task
    }

    private func executeUploadBatch(
        batchId: UUID,
        server: ServerProfile,
        password: String,
        targetDir: String,
        localURLs: [URL],
        mode: UploadMode,
        concurrency: Int,
        ignorePatterns: [String]
    ) async {
        let scanResult: (directories: [String], files: [TransferFileRecord])
        do {
            scanResult = try await Task.detached(priority: .userInitiated) {
                try Self.scanLocalItems(localURLs: localURLs, ignorePatterns: ignorePatterns)
            }.value
        } catch {
            updateBatch(batchId) {
                $0.status = .failed("扫描失败：\(error.localizedDescription)")
                $0.statusDetail = error.localizedDescription
            }
            return
        }

        guard !scanResult.files.isEmpty || !scanResult.directories.isEmpty else {
            updateBatch(batchId) {
                $0.status = .completed
                $0.statusDetail = "无可上传文件（已过滤隐藏文件）"
            }
            return
        }

        let orderedFiles = orderFilesWithIndexLast(scanResult.files)
        let totalBytes = orderedFiles.reduce(Int64(0)) { $0 + $1.byteCount }
        updateBatch(batchId) {
            $0.files = orderedFiles
            $0.totalBytes = totalBytes
            $0.startedAt = Date()
            $0.status = .running
            $0.statusDetail = mode == .safeReplace
                ? "安全替换：准备远端临时目录..."
                : "正在上传 0/\(orderedFiles.count)"
        }

        if mode == .safeReplace {
            await runSafeReplaceUpload(
                batchId: batchId,
                server: server,
                password: password,
                targetDir: targetDir,
                relativeDirectories: scanResult.directories,
                files: orderedFiles,
                concurrency: concurrency
            )
        } else {
            await runDirectUpload(
                batchId: batchId,
                server: server,
                password: password,
                targetDir: targetDir,
                relativeDirectories: scanResult.directories,
                files: orderedFiles,
                concurrency: concurrency
            )
        }

        if connectedServer?.connectionSignature == server.connectionSignature {
            if targetDir == currentPath || expandedPaths.contains(targetDir) || childrenByPath[targetDir] != nil {
                await loadChildren(for: targetDir)
            }
        }
    }

    private func runDirectUpload(
        batchId: UUID,
        server: ServerProfile,
        password: String,
        targetDir: String,
        relativeDirectories: [String],
        files: [TransferFileRecord],
        concurrency: Int
    ) async {
        for relDir in relativeDirectories {
            if Task.isCancelled {
                markBatchCancelled(batchId)
                return
            }
            let fullDir = WebDAVClient.normalizeDirPath(targetDir + relDir)
            do {
                try await client.createDirectory(server: server, password: password, path: fullDir, existingOk: true)
            } catch {
                updateBatch(batchId) {
                    $0.status = .failed("创建目录失败：\(error.localizedDescription)")
                    $0.statusDetail = error.localizedDescription
                }
                return
            }
        }

        let hadFailure = await uploadFilesConcurrently(
            batchId: batchId,
            server: server,
            password: password,
            files: files,
            concurrency: concurrency,
            remotePathBuilder: { WebDAVClient.normalizeFilePath(targetDir + $0.remotePath) }
        )

        if Task.isCancelled {
            markBatchCancelled(batchId)
            return
        }

        updateBatch(batchId) { batch in
            batch.bytesPerSecond = 0
            if hadFailure {
                batch.status = .completedWithErrors
                batch.statusDetail = "完成 \(batch.completedCount)/\(batch.totalCount)，\(batch.failedFiles.count) 个失败"
            } else {
                batch.status = .completed
                batch.transferredBytes = batch.totalBytes
                batch.statusDetail = "已完成 \(batch.totalCount) 个文件"
            }
        }
    }

    private func runSafeReplaceUpload(
        batchId: UUID,
        server: ServerProfile,
        password: String,
        targetDir: String,
        relativeDirectories: [String],
        files: [TransferFileRecord],
        concurrency: Int
    ) async {
        let stageDir = WebDAVClient.normalizeDirPath(targetDir + ".davdrop-stage-\(UUID().uuidString.lowercased())/")
        let nextDir = WebDAVClient.normalizeDirPath(stageDir + "next/")
        let backupDir = WebDAVClient.normalizeDirPath(stageDir + "previous/")
        var stageCreated = false
        var keepBackup = false

        defer {
            if stageCreated && !keepBackup {
                let cleanupClient = client
                Task {
                    try? await cleanupClient.delete(server: server, password: password, path: stageDir, isDirectory: true, missingOk: true)
                }
            }
        }

        do {
            try await client.createDirectory(server: server, password: password, path: stageDir)
            stageCreated = true
            try await client.createDirectory(server: server, password: password, path: nextDir)
            try await client.createDirectory(server: server, password: password, path: backupDir)
            for relDir in relativeDirectories {
                try Task.checkCancellation()
                try await client.createDirectory(server: server, password: password, path: WebDAVClient.normalizeDirPath(nextDir + relDir), existingOk: true)
                try await client.createDirectory(server: server, password: password, path: WebDAVClient.normalizeDirPath(backupDir + relDir), existingOk: true)
            }
        } catch is CancellationError {
            markBatchCancelled(batchId)
            return
        } catch {
            updateBatch(batchId) {
                $0.status = .failed("准备临时目录失败：\(error.localizedDescription)")
                $0.statusDetail = error.localizedDescription
            }
            return
        }

        let hadFailure = await uploadFilesConcurrently(
            batchId: batchId,
            server: server,
            password: password,
            files: files,
            concurrency: concurrency,
            remotePathBuilder: { WebDAVClient.normalizeFilePath(nextDir + $0.remotePath) }
        )

        if Task.isCancelled {
            markBatchCancelled(batchId)
            return
        }

        if hadFailure {
            updateBatch(batchId) { batch in
                batch.bytesPerSecond = 0
                batch.status = .completedWithErrors
                batch.statusDetail = "临时目录有 \(batch.failedFiles.count) 个失败，线上原文件未改动"
            }
            return
        }

        updateBatch(batchId) {
            $0.status = .switching
            $0.bytesPerSecond = 0
            $0.statusDetail = "正在备份并切换文件..."
        }

        var movedChanges: [(destination: String, backup: String, hadOriginal: Bool)] = []
        do {
            for relDir in relativeDirectories {
                try Task.checkCancellation()
                try await client.createDirectory(server: server, password: password, path: WebDAVClient.normalizeDirPath(targetDir + relDir), existingOk: true)
            }

            for file in files {
                try Task.checkCancellation()
                let dest = WebDAVClient.normalizeFilePath(targetDir + file.remotePath)
                let src = WebDAVClient.normalizeFilePath(nextDir + file.remotePath)
                let backup = WebDAVClient.normalizeFilePath(backupDir + file.remotePath)

                let hadOriginal = try await client.copy(
                    server: server,
                    password: password,
                    from: dest,
                    to: backup,
                    isDirectory: false,
                    overwrite: true,
                    missingOk: true
                )
                movedChanges.append((destination: dest, backup: backup, hadOriginal: hadOriginal))
                try await client.move(server: server, password: password, from: src, to: dest, isDirectory: false, overwrite: true)
            }

            try? await client.delete(server: server, password: password, path: stageDir, isDirectory: true, missingOk: true)
            stageCreated = false

            updateBatch(batchId) { batch in
                batch.status = .completed
                batch.transferredBytes = batch.totalBytes
                batch.statusDetail = "安全替换完成（\(batch.totalCount) 个文件）"
            }
        } catch {
            var rollbackFailed = false
            for change in movedChanges.reversed() {
                do {
                    if change.hadOriginal {
                        try await client.move(server: server, password: password, from: change.backup, to: change.destination, isDirectory: false, overwrite: true)
                    } else {
                        try await client.delete(server: server, password: password, path: change.destination, isDirectory: false, missingOk: true)
                    }
                } catch {
                    rollbackFailed = true
                }
            }
            if rollbackFailed {
                keepBackup = true
                updateBatch(batchId) {
                    $0.status = .failed("切换失败且回滚异常，已保留备份 \(backupDir)")
                    $0.statusDetail = error.localizedDescription
                }
            } else {
                updateBatch(batchId) {
                    $0.status = .failed("切换失败已自动回滚：\(error.localizedDescription)")
                    $0.statusDetail = error.localizedDescription
                }
            }
        }
    }

    private func uploadFilesConcurrently(
        batchId: UUID,
        server: ServerProfile,
        password: String,
        files: [TransferFileRecord],
        concurrency: Int,
        remotePathBuilder: @Sendable (TransferFileRecord) -> String
    ) async -> Bool {
        guard !files.isEmpty else { return false }
        let splitIndex = (files.count > 1 && files.last?.remotePath == "index.html") ? files.count - 1 : files.count
        let mainBatch = Array(files[..<splitIndex])
        let tailBatch = Array(files[splitIndex...])

        var anyFailed = await runBoundedUploads(
            batchId: batchId,
            server: server,
            password: password,
            files: mainBatch,
            concurrency: concurrency,
            remotePathBuilder: remotePathBuilder
        )
        if !anyFailed && !Task.isCancelled && !tailBatch.isEmpty {
            let tailFailed = await runBoundedUploads(
                batchId: batchId,
                server: server,
                password: password,
                files: tailBatch,
                concurrency: concurrency,
                remotePathBuilder: remotePathBuilder
            )
            anyFailed = anyFailed || tailFailed
        }
        return anyFailed
    }

    private func runBoundedUploads(
        batchId: UUID,
        server: ServerProfile,
        password: String,
        files: [TransferFileRecord],
        concurrency: Int,
        remotePathBuilder: @Sendable (TransferFileRecord) -> String
    ) async -> Bool {
        guard !files.isEmpty else { return false }
        let clientRef = client
        var anyFailed = false
        var iterator = files.makeIterator()

        await withTaskGroup(of: (UUID, Int64, Result<Void, Error>).self) { group in
            for _ in 0..<min(concurrency, files.count) {
                guard let next = iterator.next() else { break }
                let fileId = next.id
                let bytes = next.byteCount
                let remotePath = remotePathBuilder(next)
                let localURL = next.localURL
                setFileState(batchId: batchId, fileId: fileId, state: .running)
                group.addTask {
                    do {
                        try await clientRef.uploadFile(server: server, password: password, localURL: localURL, remotePath: remotePath)
                        return (fileId, bytes, .success(()))
                    } catch {
                        return (fileId, bytes, .failure(error))
                    }
                }
            }

            while let (finishedId, bytes, result) = await group.next() {
                switch result {
                case .success:
                    setFileState(batchId: batchId, fileId: finishedId, state: .succeeded)
                    recordTransferredBytes(batchId: batchId, delta: bytes, verb: "正在上传")
                case .failure(let error):
                    if !(error is CancellationError) {
                        anyFailed = true
                        setFileState(batchId: batchId, fileId: finishedId, state: .failed(error.localizedDescription))
                        recordTransferredBytes(batchId: batchId, delta: 0, verb: "正在上传")
                    }
                }

                if !Task.isCancelled, let next = iterator.next() {
                    let fileId = next.id
                    let nextBytes = next.byteCount
                    let remotePath = remotePathBuilder(next)
                    let localURL = next.localURL
                    setFileState(batchId: batchId, fileId: fileId, state: .running)
                    group.addTask {
                        do {
                            try await clientRef.uploadFile(server: server, password: password, localURL: localURL, remotePath: remotePath)
                            return (fileId, nextBytes, .success(()))
                        } catch {
                            return (fileId, nextBytes, .failure(error))
                        }
                    }
                }
            }
        }
        return anyFailed
    }

    // MARK: - 重试与取消

    func retryFailedFiles(in batchId: UUID) {
        guard let batch = batches.first(where: { $0.id == batchId }),
              batch.direction == .upload,
              let server = connectedServer
        else { return }

        let failed = batch.failedFiles
        guard !failed.isEmpty else { return }
        let password = currentPassword(for: server)
        let targetDir = batch.targetRemoteDir
        let concurrency = max(1, min(16, store.preferences.maxConcurrency))

        updateBatch(batchId) { item in
            item.status = .running
            item.startedAt = Date()
            item.statusDetail = "正在重试 \(failed.count) 个失败文件..."
            for idx in item.files.indices {
                if case .failed = item.files[idx].state {
                    item.files[idx].state = .pending
                }
            }
        }

        let task = Task {
            let neededDirs = Set(failed.compactMap { file -> String? in
                let dir = (file.remotePath as NSString).deletingLastPathComponent
                return dir.isEmpty || dir == "." ? nil : dir
            }).sorted { $0.count < $1.count }

            for dir in neededDirs {
                var accum = ""
                for part in dir.split(separator: "/") {
                    accum += part + "/"
                    try? await client.createDirectory(
                        server: server,
                        password: password,
                        path: WebDAVClient.normalizeDirPath(targetDir + accum),
                        existingOk: true
                    )
                }
            }

            let stillFailed = await runBoundedUploads(
                batchId: batchId,
                server: server,
                password: password,
                files: failed,
                concurrency: concurrency,
                remotePathBuilder: { WebDAVClient.normalizeFilePath(targetDir + $0.remotePath) }
            )

            updateBatch(batchId) { item in
                item.bytesPerSecond = 0
                if Task.isCancelled {
                    item.status = .cancelled
                    item.statusDetail = "已取消"
                } else if stillFailed {
                    item.status = .completedWithErrors
                    item.statusDetail = "仍有 \(item.failedFiles.count) 个失败"
                } else {
                    item.status = .completed
                    item.transferredBytes = item.totalBytes
                    item.statusDetail = "全部 \(item.totalCount) 个文件上传成功"
                }
            }

            if connectedServer?.connectionSignature == server.connectionSignature {
                await loadChildren(for: targetDir)
            }
            activeTasks[batchId] = nil
        }
        activeTasks[batchId] = task
    }

    func cancelBatch(_ batchId: UUID) {
        activeTasks[batchId]?.cancel()
        activeTasks[batchId] = nil
        markBatchCancelled(batchId)
    }

    func clearFinishedBatches() {
        batches.removeAll { !$0.isActive }
    }

    // MARK: - 下载

    func downloadItems(_ targetItems: [RemoteItem]) {
        guard let server = connectedServer, !targetItems.isEmpty else { return }
        let password = currentPassword(for: server)
        let concurrency = max(1, min(16, store.preferences.maxConcurrency))

        if targetItems.count == 1, let single = targetItems.first, !single.isDirectory {
            let panel = NSSavePanel()
            panel.title = "保存文件"
            panel.nameFieldStringValue = single.name
            guard panel.runModal() == .OK, let destURL = panel.url else { return }
            startDownloadBatch(
                server: server,
                password: password,
                title: "下载 \(single.name)",
                concurrency: concurrency,
                revealURL: destURL,
                singleFile: (remote: single, localURL: destURL),
                directoryTargets: nil
            )
        } else {
            let panel = NSOpenPanel()
            panel.title = "选择下载位置"
            panel.prompt = "下载到此文件夹"
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            guard panel.runModal() == .OK, let destFolder = panel.url else { return }
            let title = targetItems.count == 1 ? "下载 \(targetItems[0].name)" : "下载 \(targetItems.count) 项"
            startDownloadBatch(
                server: server,
                password: password,
                title: title,
                concurrency: concurrency,
                revealURL: destFolder,
                singleFile: nil,
                directoryTargets: (items: targetItems, destFolder: destFolder)
            )
        }
    }

    private func startDownloadBatch(
        server: ServerProfile,
        password: String,
        title: String,
        concurrency: Int,
        revealURL: URL,
        singleFile: (remote: RemoteItem, localURL: URL)?,
        directoryTargets: (items: [RemoteItem], destFolder: URL)?
    ) {
        var batch = TransferBatch(
            serverId: server.id,
            serverName: server.displayName,
            targetRemoteDir: currentPath,
            direction: .download,
            uploadMode: .direct,
            title: title
        )
        batch.revealURL = revealURL
        batches.insert(batch, at: 0)

        let batchId = batch.id
        let task = Task {
            var records: [TransferFileRecord] = []
            if let singleFile {
                records = [TransferFileRecord(
                    localURL: singleFile.localURL,
                    remotePath: singleFile.remote.path,
                    displayName: singleFile.remote.name,
                    byteCount: singleFile.remote.size ?? 0
                )]
            } else if let directoryTargets {
                do {
                    records = try await collectRemoteFilesForDownload(
                        server: server,
                        password: password,
                        items: directoryTargets.items,
                        destFolder: directoryTargets.destFolder
                    )
                } catch {
                    updateBatch(batchId) {
                        $0.status = .failed("扫描目录失败：\(error.localizedDescription)")
                        $0.statusDetail = error.localizedDescription
                    }
                    activeTasks[batchId] = nil
                    return
                }
            }

            guard !records.isEmpty else {
                updateBatch(batchId) {
                    $0.status = .completed
                    $0.statusDetail = "目标目录为空"
                }
                activeTasks[batchId] = nil
                return
            }

            let totalBytes = records.reduce(Int64(0)) { $0 + $1.byteCount }
            updateBatch(batchId) {
                $0.files = records
                $0.totalBytes = totalBytes
                $0.startedAt = Date()
                $0.status = .running
                $0.statusDetail = "正在下载 0/\(records.count)"
            }

            let clientRef = client
            var anyFailed = false
            var iterator = records.makeIterator()

            await withTaskGroup(of: (UUID, Int64, Result<Void, Error>).self) { group in
                for _ in 0..<min(concurrency, records.count) {
                    guard let next = iterator.next() else { break }
                    setFileState(batchId: batchId, fileId: next.id, state: .running)
                    group.addTask {
                        do {
                            try await clientRef.downloadFile(server: server, password: password, remotePath: next.remotePath, to: next.localURL)
                            return (next.id, next.byteCount, .success(()))
                        } catch {
                            return (next.id, next.byteCount, .failure(error))
                        }
                    }
                }

                while let (finishedId, bytes, result) = await group.next() {
                    switch result {
                    case .success:
                        setFileState(batchId: batchId, fileId: finishedId, state: .succeeded)
                        recordTransferredBytes(batchId: batchId, delta: bytes, verb: "正在下载")
                    case .failure(let error):
                        if !(error is CancellationError) {
                            anyFailed = true
                            setFileState(batchId: batchId, fileId: finishedId, state: .failed(error.localizedDescription))
                            recordTransferredBytes(batchId: batchId, delta: 0, verb: "正在下载")
                        }
                    }

                    if !Task.isCancelled, let next = iterator.next() {
                        setFileState(batchId: batchId, fileId: next.id, state: .running)
                        group.addTask {
                            do {
                                try await clientRef.downloadFile(server: server, password: password, remotePath: next.remotePath, to: next.localURL)
                                return (next.id, next.byteCount, .success(()))
                            } catch {
                                return (next.id, next.byteCount, .failure(error))
                            }
                        }
                    }
                }
            }

            updateBatch(batchId) { batch in
                batch.bytesPerSecond = 0
                if Task.isCancelled {
                    batch.status = .cancelled
                    batch.statusDetail = "已取消"
                } else if anyFailed {
                    batch.status = .completedWithErrors
                    batch.statusDetail = "完成 \(batch.completedCount)/\(batch.totalCount)，\(batch.failedFiles.count) 个失败"
                } else {
                    batch.status = .completed
                    batch.transferredBytes = batch.totalBytes
                    batch.statusDetail = "已下载 \(batch.totalCount) 个文件"
                }
            }
            activeTasks[batchId] = nil
        }
        activeTasks[batchId] = task
    }

    private func collectRemoteFilesForDownload(
        server: ServerProfile,
        password: String,
        items: [RemoteItem],
        destFolder: URL
    ) async throws -> [TransferFileRecord] {
        var result: [TransferFileRecord] = []
        for item in items {
            try Task.checkCancellation()
            let localTarget = destFolder.appendingPathComponent(item.name, isDirectory: item.isDirectory)
            if item.isDirectory {
                try FileManager.default.createDirectory(at: localTarget, withIntermediateDirectories: true)
                let children = try await client.listDirectory(server: server, password: password, path: item.path)
                let nested = try await collectRemoteFilesForDownload(
                    server: server,
                    password: password,
                    items: children,
                    destFolder: localTarget
                )
                result.append(contentsOf: nested)
            } else {
                result.append(TransferFileRecord(
                    localURL: localTarget,
                    remotePath: item.path,
                    displayName: item.name,
                    byteCount: item.size ?? 0
                ))
            }
        }
        return result
    }

    // MARK: - 内部工具

    private func recordTransferredBytes(batchId: UUID, delta: Int64, verb: String) {
        updateBatch(batchId) { batch in
            batch.transferredBytes += delta
            if let started = batch.startedAt {
                let elapsed = max(0.05, Date().timeIntervalSince(started))
                batch.bytesPerSecond = Double(batch.transferredBytes) / elapsed
            }
            batch.statusDetail = "\(verb) \(batch.completedCount)/\(batch.totalCount)"
        }
    }

    private func updateBatch(_ batchId: UUID, mutate: (inout TransferBatch) -> Void) {
        guard let idx = batches.firstIndex(where: { $0.id == batchId }) else { return }
        mutate(&batches[idx])
    }

    private func setFileState(batchId: UUID, fileId: UUID, state: TransferFileRecord.State) {
        guard let bIdx = batches.firstIndex(where: { $0.id == batchId }),
              let fIdx = batches[bIdx].files.firstIndex(where: { $0.id == fileId })
        else { return }
        batches[bIdx].files[fIdx].state = state
    }

    private func markBatchCancelled(_ batchId: UUID) {
        updateBatch(batchId) {
            $0.status = .cancelled
            $0.bytesPerSecond = 0
            $0.statusDetail = "已取消"
        }
    }

    private func orderFilesWithIndexLast(_ files: [TransferFileRecord]) -> [TransferFileRecord] {
        guard let indexFile = files.first(where: { $0.remotePath == "index.html" }) else {
            return files
        }
        return files.filter { $0.id != indexFile.id } + [indexFile]
    }

    nonisolated private static func scanLocalItems(
        localURLs: [URL],
        ignorePatterns: [String]
    ) throws -> (directories: [String], files: [TransferFileRecord]) {
        let fm = FileManager.default
        var directories: [String] = []
        var files: [TransferFileRecord] = []

        func shouldSkip(_ name: String) -> Bool {
            for raw in ignorePatterns {
                let pattern = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if pattern.isEmpty { continue }
                if pattern == name { return true }
                if pattern.hasPrefix("*") && name.hasSuffix(String(pattern.dropFirst())) { return true }
                if pattern.hasSuffix("*") && name.hasPrefix(String(pattern.dropLast())) { return true }
            }
            return false
        }

        func walk(localDir: URL, relativePrefix: String) throws {
            let entries = try fm.contentsOfDirectory(
                at: localDir,
                includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey],
                options: []
            )
            for entry in entries {
                let name = entry.lastPathComponent
                if shouldSkip(name) { continue }
                let values = try entry.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey])
                if values.isDirectory == true {
                    let subRel = relativePrefix + name + "/"
                    directories.append(subRel)
                    try walk(localDir: entry, relativePrefix: subRel)
                } else if values.isRegularFile == true {
                    let relPath = relativePrefix + name
                    files.append(TransferFileRecord(
                        localURL: entry,
                        remotePath: relPath,
                        displayName: relPath,
                        byteCount: Int64(values.fileSize ?? 0)
                    ))
                }
            }
        }

        for url in localURLs {
            let name = url.lastPathComponent
            if shouldSkip(name) { continue }
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey])
            if values.isDirectory == true {
                let subRel = name + "/"
                directories.append(subRel)
                try walk(localDir: url, relativePrefix: subRel)
            } else if values.isRegularFile == true {
                files.append(TransferFileRecord(
                    localURL: url,
                    remotePath: name,
                    displayName: name,
                    byteCount: Int64(values.fileSize ?? 0)
                ))
            }
        }

        directories.sort { lhs, rhs in
            let lDepth = lhs.split(separator: "/").count
            let rDepth = rhs.split(separator: "/").count
            return lDepth == rDepth ? lhs < rhs : lDepth < rDepth
        }

        return (directories, files)
    }
}
