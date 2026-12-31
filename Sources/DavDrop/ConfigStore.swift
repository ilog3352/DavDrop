import AppKit
import Observation

/// 持久化配置结构（书签、历史记录、全局偏好设置；零内网硬编码）
struct PersistedConfig: Codable, Sendable {
    var servers: [ServerProfile]
    var history: [ServerProfile]?
    var lastServerId: UUID?
    var uploadMode: String?
    var preferences: AppPreferences?
    /// 已删除、密码还没从钥匙串清理的条目；没有正常退出时，留到下次启动清理
    var removedIDs: [UUID]?
}

enum ConfigStore {
    static var configURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("DavDrop", isDirectory: true)
            .appendingPathComponent("config.json")
    }

    static func load() -> PersistedConfig {
        let url = configURL
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(PersistedConfig.self, from: data)
        {
            return decoded
        }
        return PersistedConfig(
            servers: [],
            history: [],
            lastServerId: nil,
            uploadMode: UploadMode.direct.rawValue,
            preferences: AppPreferences()
        )
    }

    static func save(_ config: PersistedConfig) {
        let url = configURL
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(config)
            try data.write(to: url, options: .atomic)
        } catch {
            // 配置写入失败不阻塞主流程
        }
    }
}

/// 跨多窗口共享的书签、连接历史与偏好设置存储
@MainActor
@Observable
final class BookmarkStore {
    var bookmarks: [ServerProfile] = []
    var history: [ServerProfile] = []
    var preferences: AppPreferences = AppPreferences()
    var lastServerId: UUID?
    /// 本次运行中删除的条目；密码留到退出时再清理，撤销才能完整恢复
    @ObservationIgnored private var removedSignatures: [UUID: String] = [:]

    init() {
        let config = ConfigStore.load()
        self.bookmarks = config.servers
        // 旧版本可能留下 ID 相同的记录，选中或删除时会互相影响，只保留最近的一条
        var seen: Set<UUID> = []
        self.history = (config.history ?? []).filter { seen.insert($0.id).inserted }
        self.preferences = config.preferences ?? AppPreferences()
        self.lastServerId = config.lastServerId
        dropOutdatedHistory()
        purgeRemovedPasswords(Set(config.removedIDs ?? []))

        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.purgeRemovedPasswords(Set(self.removedSignatures.keys))
            }
        }
    }

    /// 清理已删除且没有撤销的条目留在钥匙串里的密码
    private func purgeRemovedPasswords(_ removedIDs: Set<UUID>) {
        guard !removedIDs.isEmpty else { return }
        let kept = Set((bookmarks + history).map(\.id))
        for id in removedIDs.subtracting(kept) {
            KeychainStore.deletePassword(for: id)
        }
        removedSignatures.removeAll()
        persist()
    }

    func persist() {
        dropOutdatedHistory()
        ConfigStore.save(PersistedConfig(
            servers: bookmarks,
            history: history,
            lastServerId: lastServerId,
            uploadMode: preferences.defaultUploadMode.rawValue,
            preferences: preferences,
            removedIDs: removedSignatures.isEmpty ? nil : Array(removedSignatures.keys)
        ))
    }

    @discardableResult
    func saveBookmark(
        _ profile: ServerProfile, password: String?,
        replacing original: ServerProfile? = nil, loadedPassword: String? = nil
    ) -> Bool {
        // 旧窗口的表单不能把已经换过地址或账号的书签改回去并沿用新密码。
        if let original {
            guard let current = bookmarks.first(where: { $0.id == original.id }),
                  current.connectionSignature == original.connectionSignature else { return false }
            // 另一个窗口仅改了密码时，不能把未在表单显示的新密码带去别的地址。
            if profile.connectionSignature != original.connectionSignature,
               profile.useAuth, password == nil, KeychainStore.loadPassword(for: original.id) != loadedPassword {
                return false
            }
        }
        if let idx = bookmarks.firstIndex(where: { $0.id == profile.id }) {
            bookmarks[idx] = profile
        } else {
            bookmarks.append(profile)
        }
        if profile.useAuth {
            if let password {
                KeychainStore.savePassword(password, for: profile.id)
            }
        } else {
            KeychainStore.deletePassword(for: profile.id)
        }
        persist()
        return true
    }

    /// 登录成功后更新书签的账号；昵称和环境保留，书签地址已经改过则不动
    private func updateBookmarkAccount(from profile: ServerProfile) {
        guard let index = bookmarks.firstIndex(where: { $0.id == profile.id }) else { return }
        var bookmark = bookmarks[index]
        bookmark.username = profile.username
        bookmark.useAuth = profile.useAuth
        guard bookmark.connectionSignature == profile.connectionSignature else { return }
        bookmarks[index] = bookmark
    }

    /// 书签改了地址或账号后，同 ID 的旧记录会配上书签现在的密码，不能再留
    private func dropOutdatedHistory() {
        let signatures = Dictionary(bookmarks.map { ($0.id, $0.connectionSignature) }, uniquingKeysWith: { first, _ in first })
        history.removeAll { item in
            signatures[item.id].map { $0 != item.connectionSignature } ?? false
        }
    }

    func deleteBookmark(_ profile: ServerProfile) {
        bookmarks.removeAll { $0.id == profile.id }
        removedSignatures[profile.id] = profile.connectionSignature
        if lastServerId == profile.id {
            lastServerId = bookmarks.first?.id
        }
        persist()
    }

    func moveBookmarks(from source: IndexSet, to destination: Int) {
        bookmarks.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    /// 撤销删除：书签放回原位置
    func restoreBookmark(_ profile: ServerProfile, at index: Int) {
        guard !bookmarks.contains(where: { $0.id == profile.id }) else { return }
        bookmarks.insert(profile, at: min(index, bookmarks.count))
        persist()
    }

    /// 撤销移除：最近记录放回，仍按连接时间从新到旧；期间又连过同一地址时，保留新的记录
    func restoreHistoryItem(_ item: ServerProfile, at index: Int) {
        // 清空后书签可能先改了地址再被删除，此时钥匙串已属于新地址。
        if let signature = removedSignatures[item.id], signature != item.connectionSignature { return }
        guard !history.contains(where: { $0.id == item.id || $0.connectionSignature == item.connectionSignature })
        else { return }
        history.insert(item, at: min(index, history.count))
        history.sort { ($0.lastConnectedAt ?? .distantPast) > ($1.lastConnectedAt ?? .distantPast) }
        persist()
    }

    /// 连接成功后记录到最近（自动去重并保留最近 20 条），返回记录的 ID。
    /// 优先沿用同一连接的书签或最近记录。重试时只读复用同一连接已删除的凭证。
    @discardableResult
    func recordHistory(_ profile: ServerProfile, password: String?) -> UUID {
        var entry = profile
        entry.lastConnectedAt = Date()
        let sig = entry.connectionSignature
        if password != nil { updateBookmarkAccount(from: profile) }
        let bookmark = bookmarks.first { $0.id == profile.id }
        if bookmark?.connectionSignature != sig {
            if let existing = history.first(where: { $0.connectionSignature == sig }) {
                entry.id = existing.id
            } else if bookmark != nil || password != nil || removedSignatures[profile.id] != sig {
                // 原 ID 可能仍可撤销，不能向它写入新密码或让其他连接读取它的密码。
                entry.id = UUID()
            }
        }
        for old in history where old.connectionSignature == sig && old.id != entry.id {
            removedSignatures[old.id] = old.connectionSignature
        }
        history.removeAll { $0.connectionSignature == sig || $0.id == entry.id }
        history.insert(entry, at: 0)
        if history.count > 20 {
            for old in history.dropFirst(20) {
                removedSignatures[old.id] = old.connectionSignature
            }
            history = Array(history.prefix(20))
        }
        if entry.useAuth, let password {
            KeychainStore.savePassword(password, for: entry.id)
        }
        lastServerId = entry.id
        persist()
        return entry.id
    }

    func removeHistoryItem(_ item: ServerProfile) {
        history.removeAll { $0.id == item.id }
        removedSignatures[item.id] = item.connectionSignature
        persist()
    }

    func clearHistory() {
        for item in history {
            removedSignatures[item.id] = item.connectionSignature
        }
        history.removeAll()
        persist()
    }

    /// 将历史连接一键保存为书签
    func promoteHistoryToBookmark(_ item: ServerProfile) -> ServerProfile {
        if let existing = bookmarks.first(where: { $0.connectionSignature == item.connectionSignature }) {
            return existing
        }
        let password = item.useAuth ? KeychainStore.loadPassword(for: item.id) : nil
        var bookmark = item
        bookmark.id = UUID()
        saveBookmark(bookmark, password: password)
        return bookmark
    }
}
