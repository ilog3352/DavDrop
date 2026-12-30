import Foundation
import Observation

/// 持久化配置结构（书签、历史记录、全局偏好设置；零内网硬编码）
struct PersistedConfig: Codable, Sendable {
    var servers: [ServerProfile]
    var history: [ServerProfile]?
    var lastServerId: UUID?
    var uploadMode: String?
    var preferences: AppPreferences?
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

    init() {
        let config = ConfigStore.load()
        self.bookmarks = config.servers
        self.history = config.history ?? []
        self.preferences = config.preferences ?? AppPreferences()
        self.lastServerId = config.lastServerId
    }

    func persist() {
        ConfigStore.save(PersistedConfig(
            servers: bookmarks,
            history: history,
            lastServerId: lastServerId,
            uploadMode: preferences.defaultUploadMode.rawValue,
            preferences: preferences
        ))
    }

    func saveBookmark(_ profile: ServerProfile, password: String?) {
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
    }

    func deleteBookmark(_ profile: ServerProfile) {
        bookmarks.removeAll { $0.id == profile.id }
        KeychainStore.deletePassword(for: profile.id)
        if lastServerId == profile.id {
            lastServerId = bookmarks.first?.id
        }
        persist()
    }

    func moveBookmarks(from source: IndexSet, to destination: Int) {
        bookmarks.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    /// 撤销删除：书签放回原位置，并恢复删除前的钥匙串密码
    func restoreBookmark(_ profile: ServerProfile, at index: Int, password: String?) {
        bookmarks.insert(profile, at: min(index, bookmarks.count))
        if let password {
            KeychainStore.savePassword(password, for: profile.id)
        }
        persist()
    }

    /// 撤销移除：最近记录放回原位置，并恢复移除前的钥匙串密码
    func restoreHistoryItem(_ item: ServerProfile, at index: Int, password: String?) {
        history.insert(item, at: min(index, history.count))
        if let password {
            KeychainStore.savePassword(password, for: item.id)
        }
        persist()
    }

    /// 每次成功发起连接时记录到历史记录（自动去重并保留最近 20 条）
    func recordHistory(_ profile: ServerProfile, password: String?) {
        var entry = profile
        entry.lastConnectedAt = Date()
        let sig = entry.connectionSignature
        history.removeAll { $0.connectionSignature == sig }
        history.insert(entry, at: 0)
        if history.count > 20 {
            let dropped = history.suffix(from: 20)
            for old in dropped where !bookmarks.contains(where: { $0.id == old.id }) {
                KeychainStore.deletePassword(for: old.id)
            }
            history = Array(history.prefix(20))
        }
        if entry.useAuth, let password {
            KeychainStore.savePassword(password, for: entry.id)
        }
        lastServerId = entry.id
        persist()
    }

    func removeHistoryItem(_ item: ServerProfile) {
        history.removeAll { $0.id == item.id }
        if !bookmarks.contains(where: { $0.id == item.id }) {
            KeychainStore.deletePassword(for: item.id)
        }
        persist()
    }

    func clearHistory() {
        for item in history where !bookmarks.contains(where: { $0.id == item.id }) {
            KeychainStore.deletePassword(for: item.id)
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
