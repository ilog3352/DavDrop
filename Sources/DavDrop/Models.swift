import Foundation
import SwiftUI

/// 可选环境色标（默认为无，用户按需为测试/预发/正式标记）
enum ServerEnvironment: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case dev
    case staging
    case prod

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .none: return "无"
        case .dev: return "测试"
        case .staging: return "预发"
        case .prod: return "正式"
        }
    }

    var color: Color? {
        switch self {
        case .none: return nil
        case .dev: return .blue
        case .staging: return .orange
        case .prod: return .red
        }
    }
}

/// WebDAV 传输协议
enum WebDAVScheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case http
    case https

    var id: String { rawValue }

    var label: String {
        switch self {
        case .http: return "WebDAV (HTTP)"
        case .https: return "WebDAV (HTTPS)"
        }
    }

    var defaultPort: Int {
        switch self {
        case .http: return 80
        case .https: return 443
        }
    }
}

/// WebDAV 连接配置（书签与历史记录共用；昵称可留空，默认匿名连接）
struct ServerProfile: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    /// 昵称（选填，留空时界面自动展示主机地址）
    var nickname: String = ""
    var scheme: WebDAVScheme = .http
    var host: String
    var port: Int = 80
    /// 初始工作目录（以 / 开头和结尾）
    var initialPath: String = "/"
    var environment: ServerEnvironment = .none
    var username: String = ""
    var useAuth: Bool = false
    var lastConnectedAt: Date?

    /// 供兼容旧版 config.json（曾使用 name / baseURL 字段）解码
    enum CodingKeys: String, CodingKey {
        case id, nickname, scheme, host, port, initialPath, environment, username, useAuth, lastConnectedAt
        case name, baseURL
    }

    init(
        id: UUID = UUID(),
        nickname: String = "",
        scheme: WebDAVScheme = .http,
        host: String,
        port: Int? = nil,
        initialPath: String = "/",
        environment: ServerEnvironment = .none,
        username: String = "",
        useAuth: Bool = false,
        lastConnectedAt: Date? = nil
    ) {
        self.id = id
        self.nickname = nickname
        self.scheme = scheme
        self.host = host
        self.port = port ?? scheme.defaultPort
        self.initialPath = WebDAVClient.normalizeDirPath(initialPath)
        self.environment = environment
        self.username = username
        self.useAuth = useAuth
        self.lastConnectedAt = lastConnectedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.environment = try c.decodeIfPresent(ServerEnvironment.self, forKey: .environment) ?? .none
        self.username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        self.useAuth = try c.decodeIfPresent(Bool.self, forKey: .useAuth) ?? false
        self.lastConnectedAt = try c.decodeIfPresent(Date.self, forKey: .lastConnectedAt)

        if let host = try c.decodeIfPresent(String.self, forKey: .host), !host.isEmpty {
            let scheme = try c.decodeIfPresent(WebDAVScheme.self, forKey: .scheme) ?? .http
            self.scheme = scheme
            self.host = host
            self.port = try c.decodeIfPresent(Int.self, forKey: .port) ?? scheme.defaultPort
            let rawPath = try c.decodeIfPresent(String.self, forKey: .initialPath) ?? "/"
            self.initialPath = WebDAVClient.normalizeDirPath(rawPath)
            self.nickname = try c.decodeIfPresent(String.self, forKey: .nickname)
                ?? (try c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        } else if let legacyURL = try c.decodeIfPresent(String.self, forKey: .baseURL),
                  let parsed = Self.parseURLString(legacyURL)
        {
            self.scheme = parsed.scheme
            self.host = parsed.host
            self.port = parsed.port
            self.initialPath = parsed.path
            self.nickname = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        } else {
            self.scheme = .http
            self.host = ""
            self.port = 80
            self.initialPath = "/"
            self.nickname = ""
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(nickname, forKey: .nickname)
        try c.encode(scheme, forKey: .scheme)
        try c.encode(host, forKey: .host)
        try c.encode(port, forKey: .port)
        try c.encode(initialPath, forKey: .initialPath)
        try c.encode(environment, forKey: .environment)
        try c.encode(username, forKey: .username)
        try c.encode(useAuth, forKey: .useAuth)
        try c.encodeIfPresent(lastConnectedAt, forKey: .lastConnectedAt)
    }

    /// 显示标题：有昵称用昵称，无昵称自动显示主机与端口
    var displayName: String {
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? hostDisplay : trimmed
    }

    var hostDisplay: String {
        if port == scheme.defaultPort {
            return host
        }
        return "\(host):\(port)"
    }

    /// 服务器根地址（不含 initialPath，始终以 / 结尾）
    var baseURL: String {
        "\(scheme.rawValue)://\(hostDisplay)/"
    }

    /// 完整连接地址（含初始路径）
    var fullURLDisplay: String {
        let normalized = WebDAVClient.normalizeDirPath(initialPath)
        return "\(scheme.rawValue)://\(hostDisplay)\(normalized)"
    }

    var normalizedBaseURL: URL? {
        URL(string: baseURL)
    }

    /// 唯一连接签名（用于历史记录去重）
    var connectionSignature: String {
        "\(scheme.rawValue)|\(host.lowercased())|\(port)|\(WebDAVClient.normalizeDirPath(initialPath))|\(useAuth ? username : "")"
    }

    /// 智能解析用户粘贴或输入的完整 URL（支持 http://host:8080/path 或 host:8080/path）
    static func parseURLString(_ raw: String) -> (scheme: WebDAVScheme, host: String, port: Int, path: String, username: String?)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme: String
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            withScheme = trimmed
        } else if trimmed.lowercased().hasPrefix("dav://") {
            withScheme = "http://" + String(trimmed.dropFirst(6))
        } else if trimmed.lowercased().hasPrefix("davs://") {
            withScheme = "https://" + String(trimmed.dropFirst(7))
        } else {
            withScheme = "http://" + trimmed
        }
        guard let components = URLComponents(string: withScheme),
              let host = components.host, !host.isEmpty
        else { return nil }

        let scheme: WebDAVScheme = components.scheme?.lowercased() == "https" ? .https : .http
        let port = components.port ?? scheme.defaultPort
        let path = components.path.isEmpty ? "/" : WebDAVClient.normalizeDirPath(components.path)
        return (scheme, host, port, path, components.user)
    }
}

/// 应用全局偏好设置（⌘,）
struct AppPreferences: Codable, Equatable, Sendable {
    var maxConcurrency: Int = 8
    var defaultUploadMode: UploadMode = .direct
    var springLoadedFolders: Bool = true
    var ignorePatterns: [String] = [".DS_Store", "._*", "Thumbs.db", ".git"]
}

/// 远程 WebDAV 文件或文件夹条目
struct RemoteItem: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let path: String
    let isDirectory: Bool
    let size: Int64?
    let lastModified: Date?
    let contentType: String?

    var parentPath: String {
        let segments = path.split(separator: "/", omittingEmptySubsequences: true)
        guard segments.count > 1 else { return "/" }
        return "/" + segments.dropLast().joined(separator: "/") + "/"
    }

    var formattedSize: String {
        if isDirectory { return "--" }
        guard let size else { return "--" }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    var formattedDate: String {
        guard let lastModified else { return "--" }
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: Date())
        let itemStart = cal.startOfDay(for: lastModified)
        if let days = cal.dateComponents([.day], from: itemStart, to: todayStart).day {
            switch days {
            case 0:
                return "今天 " + Self.timeFormatter.string(from: lastModified)
            case 1:
                return "昨天 " + Self.timeFormatter.string(from: lastModified)
            case 2:
                return "前天 " + Self.timeFormatter.string(from: lastModified)
            default:
                break
            }
        }
        return Self.dateFormatter.string(from: lastModified)
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy/M/d HH:mm"
        return df
    }()
}

/// 上传覆盖策略
enum UploadMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case direct
    case safeReplace

    var id: String { rawValue }

    var label: String {
        switch self {
        case .direct: return "普通覆盖"
        case .safeReplace: return "安全替换"
        }
    }

    var helpText: String {
        switch self {
        case .direct:
            return "并发直接覆盖上传（速度快，index.html 排在最后）"
        case .safeReplace:
            return "先传远端临时目录再一次性切换，失败自动回滚"
        }
    }
}

/// 单个文件传输记录
struct TransferFileRecord: Identifiable, Sendable {
    enum State: Equatable, Sendable {
        case pending
        case running
        case succeeded
        case failed(String)
    }

    let id: UUID = UUID()
    let localURL: URL
    let remotePath: String
    let displayName: String
    let byteCount: Int64
    var state: State = .pending
}

/// 一次传输批次（实时网速与字节进度）
struct TransferBatch: Identifiable, Sendable {
    enum Direction: Sendable {
        case upload
        case download
    }

    enum Status: Equatable, Sendable {
        case preparing
        case running
        case switching
        case completed
        case completedWithErrors
        case failed(String)
        case cancelled
    }

    let id: UUID = UUID()
    let serverId: UUID
    let serverName: String
    let targetRemoteDir: String
    let direction: Direction
    let uploadMode: UploadMode
    let title: String
    let createdAt: Date = Date()
    var startedAt: Date?
    var status: Status = .preparing
    var statusDetail: String = "正在扫描..."
    var files: [TransferFileRecord] = []
    var totalBytes: Int64 = 0
    var transferredBytes: Int64 = 0
    var bytesPerSecond: Double = 0
    var revealURL: URL?

    var totalCount: Int { files.count }

    var completedCount: Int {
        files.filter {
            if case .succeeded = $0.state { return true }
            return false
        }.count
    }

    var failedFiles: [TransferFileRecord] {
        files.filter {
            if case .failed = $0.state { return true }
            return false
        }
    }

    var finishedCount: Int {
        files.filter {
            switch $0.state {
            case .succeeded, .failed: return true
            default: return false
            }
        }.count
    }

    var progress: Double {
        if status == .completed { return 1 }
        if totalBytes > 0 {
            return min(1, Double(transferredBytes) / Double(totalBytes))
        }
        guard totalCount > 0 else { return 0 }
        return Double(finishedCount) / Double(totalCount)
    }

    var isActive: Bool {
        switch status {
        case .preparing, .running, .switching: return true
        default: return false
        }
    }

    var formattedSpeed: String {
        guard isActive, bytesPerSecond > 1 else { return "" }
        return ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .file) + "/s"
    }

    var formattedBytesProgress: String {
        guard totalBytes > 0 else { return "" }
        let done = ByteCountFormatter.string(fromByteCount: min(transferredBytes, totalBytes), countStyle: .file)
        let total = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        return "\(done) / \(total)"
    }
}

/// 表格排序维度
enum FileSortKey: String, CaseIterable, Sendable {
    case name
    case size
    case date
    case kind
}
