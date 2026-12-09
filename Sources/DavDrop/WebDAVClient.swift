import Foundation

/// WebDAV 网络与协议错误
enum WebDAVError: LocalizedError, Sendable {
    case invalidBaseURL(String)
    case invalidPath(String)
    case httpStatus(method: String, path: String, statusCode: Int)
    case parseFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL(let url):
            return "无效的服务器地址：\(url)"
        case .invalidPath(let path):
            return "无效的远程路径：\(path)"
        case .httpStatus(let method, let path, let statusCode):
            switch statusCode {
            case 401, 403:
                return "无访问权限（HTTP \(statusCode)），请检查是否需要填写账号密码"
            case 404:
                return "远程路径不存在（HTTP 404）：\(path)"
            case 405:
                return "服务器不支持该操作或目标已存在（HTTP 405）：\(method) \(path)"
            case 409:
                return "操作冲突，请确认父目录存在（HTTP 409）：\(path)"
            default:
                return "\(method) \(path) 失败（HTTP \(statusCode)）"
            }
        case .parseFailed(let detail):
            return "解析远程目录失败：\(detail)"
        }
    }
}

/// 纯原生 URLSession WebDAV 客户端（支持匿名与可选 Basic 认证）
final class WebDAVClient: Sendable {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        config.httpMaximumConnectionsPerHost = 10
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        self.session = URLSession(configuration: config)
    }

    // MARK: - URL 拼装与路径规范化

    /// 规范化目录路径：始终以 / 开头和结尾
    static func normalizeDirPath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "/" { return "/" }
        var normalized = trimmed.hasPrefix("/") ? trimmed : "/" + trimmed
        if !normalized.hasSuffix("/") { normalized += "/" }
        while normalized.contains("//") {
            normalized = normalized.replacingOccurrences(of: "//", with: "/")
        }
        return normalized
    }

    /// 规范化文件路径：以 / 开头，不以 / 结尾
    static func normalizeFilePath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        var normalized = trimmed.hasPrefix("/") ? trimmed : "/" + trimmed
        while normalized.count > 1 && normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        while normalized.contains("//") {
            normalized = normalized.replacingOccurrences(of: "//", with: "/")
        }
        return normalized
    }

    /// 将服务器根地址与相对路径安全拼接并逐段编码（支持中文和空格）
    func buildURL(server: ServerProfile, relativePath: String, isDirectory: Bool) throws -> URL {
        guard let baseURL = server.normalizedBaseURL else {
            throw WebDAVError.invalidBaseURL(server.baseURL)
        }
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw WebDAVError.invalidBaseURL(server.baseURL)
        }

        let baseSegments = baseURL.path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
        let relSegments = relativePath
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)

        let allSegments = baseSegments + relSegments
        let encodedSegments = allSegments.map { encodePathSegment($0) }

        var encodedPath = "/" + encodedSegments.joined(separator: "/")
        if isDirectory && !encodedPath.hasSuffix("/") {
            encodedPath += "/"
        }
        components.percentEncodedPath = encodedPath

        guard let finalURL = components.url else {
            throw WebDAVError.invalidPath(relativePath)
        }
        return finalURL
    }

    private func encodePathSegment(_ segment: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }

    private func makeRequest(
        server: ServerProfile,
        password: String,
        method: String,
        relativePath: String,
        isDirectory: Bool,
        timeout: TimeInterval = 30
    ) throws -> URLRequest {
        let url = try buildURL(server: server, relativePath: relativePath, isDirectory: isDirectory)
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        if server.useAuth && !server.username.isEmpty {
            let token = Data("\(server.username):\(password)".utf8).base64EncodedString()
            request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    // MARK: - WebDAV 核心操作

    /// 列出指定远程目录下的直接子项（PROPFIND Depth: 1）
    func listDirectory(server: ServerProfile, password: String, path: String) async throws -> [RemoteItem] {
        let normalizedDir = Self.normalizeDirPath(path)
        var request = try makeRequest(
            server: server,
            password: password,
            method: "PROPFIND",
            relativePath: normalizedDir,
            isDirectory: true,
            timeout: 30
        )
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("""
            <?xml version="1.0" encoding="utf-8" ?>
            <D:propfind xmlns:D="DAV:">
              <D:prop>
                <D:displayname/>
                <D:getcontentlength/>
                <D:getlastmodified/>
                <D:getcontenttype/>
                <D:resourcetype/>
              </D:prop>
            </D:propfind>
            """.utf8)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw WebDAVError.parseFailed("非 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) || http.statusCode == 207 else {
            throw WebDAVError.httpStatus(method: "PROPFIND", path: normalizedDir, statusCode: http.statusCode)
        }

        let basePath = server.normalizedBaseURL?.path ?? "/"
        let parser = WebDAVXMLParser(basePath: basePath, requestedDirPath: normalizedDir)
        return try parser.parse(data: data)
    }

    /// 创建远程目录（existingOk 为 true 时忽略 405 已存在）
    func createDirectory(
        server: ServerProfile,
        password: String,
        path: String,
        existingOk: Bool = false
    ) async throws {
        let normalizedDir = Self.normalizeDirPath(path)
        var request = try makeRequest(
            server: server,
            password: password,
            method: "MKCOL",
            relativePath: normalizedDir,
            isDirectory: true,
            timeout: 30
        )
        request.setValue("0", forHTTPHeaderField: "Content-Length")

        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { return }
        if (200..<300).contains(http.statusCode) { return }
        if existingOk && (http.statusCode == 405 || http.statusCode == 301) { return }
        throw WebDAVError.httpStatus(method: "MKCOL", path: normalizedDir, statusCode: http.statusCode)
    }

    /// 判断远程文件或目录是否存在（HEAD）
    func exists(server: ServerProfile, password: String, path: String, isDirectory: Bool) async throws -> Bool {
        let normalized = isDirectory ? Self.normalizeDirPath(path) : Self.normalizeFilePath(path)
        let request = try makeRequest(
            server: server,
            password: password,
            method: "HEAD",
            relativePath: normalized,
            isDirectory: isDirectory,
            timeout: 20
        )
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { return false }
        if (200..<300).contains(http.statusCode) { return true }
        if http.statusCode == 404 { return false }
        throw WebDAVError.httpStatus(method: "HEAD", path: normalized, statusCode: http.statusCode)
    }

    /// 上传单个本地文件（支持超时自动重试一次）
    func uploadFile(
        server: ServerProfile,
        password: String,
        localURL: URL,
        remotePath: String
    ) async throws {
        let normalized = Self.normalizeFilePath(remotePath)
        let fileData = try Data(contentsOf: localURL)

        var lastError: Error?
        for attempt in 1...2 {
            try Task.checkCancellation()
            do {
                var request = try makeRequest(
                    server: server,
                    password: password,
                    method: "PUT",
                    relativePath: normalized,
                    isDirectory: false,
                    timeout: 120
                )
                request.setValue("\(fileData.count)", forHTTPHeaderField: "Content-Length")

                let (_, response) = try await session.upload(for: request, from: fileData)
                guard let http = response as? HTTPURLResponse else { return }
                if (200..<300).contains(http.statusCode) { return }
                throw WebDAVError.httpStatus(method: "PUT", path: normalized, statusCode: http.statusCode)
            } catch {
                if error is CancellationError { throw error }
                lastError = error
                let nsError = error as NSError
                let isRetryable = nsError.domain == NSURLErrorDomain
                if !isRetryable || attempt == 2 {
                    throw error
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        if let lastError { throw lastError }
    }

    /// 下载单个远程文件到本地指定路径
    func downloadFile(
        server: ServerProfile,
        password: String,
        remotePath: String,
        to localURL: URL
    ) async throws {
        let normalized = Self.normalizeFilePath(remotePath)
        let request = try makeRequest(
            server: server,
            password: password,
            method: "GET",
            relativePath: normalized,
            isDirectory: false,
            timeout: 120
        )

        let (tempURL, response) = try await session.download(for: request)
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            try? FileManager.default.removeItem(at: tempURL)
            throw WebDAVError.httpStatus(method: "GET", path: normalized, statusCode: http.statusCode)
        }

        let fm = FileManager.default
        try fm.createDirectory(at: localURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: localURL.path) {
            try fm.removeItem(at: localURL)
        }
        try fm.moveItem(at: tempURL, to: localURL)
    }

    /// 移动或重命名远程条目（MOVE）
    func move(
        server: ServerProfile,
        password: String,
        from: String,
        to: String,
        isDirectory: Bool,
        overwrite: Bool = true
    ) async throws {
        let fromPath = isDirectory ? Self.normalizeDirPath(from) : Self.normalizeFilePath(from)
        let toPath = isDirectory ? Self.normalizeDirPath(to) : Self.normalizeFilePath(to)
        let destinationURL = try buildURL(server: server, relativePath: toPath, isDirectory: isDirectory)

        var request = try makeRequest(
            server: server,
            password: password,
            method: "MOVE",
            relativePath: fromPath,
            isDirectory: isDirectory,
            timeout: 60
        )
        request.setValue(destinationURL.absoluteString, forHTTPHeaderField: "Destination")
        request.setValue(overwrite ? "T" : "F", forHTTPHeaderField: "Overwrite")
        request.setValue("0", forHTTPHeaderField: "Content-Length")

        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            throw WebDAVError.httpStatus(method: "MOVE", path: fromPath, statusCode: http.statusCode)
        }
    }

    /// 复制远程条目（COPY）
    func copy(
        server: ServerProfile,
        password: String,
        from: String,
        to: String,
        isDirectory: Bool,
        overwrite: Bool = false,
        missingOk: Bool = false
    ) async throws -> Bool {
        let fromPath = isDirectory ? Self.normalizeDirPath(from) : Self.normalizeFilePath(from)
        let toPath = isDirectory ? Self.normalizeDirPath(to) : Self.normalizeFilePath(to)
        let destinationURL = try buildURL(server: server, relativePath: toPath, isDirectory: isDirectory)

        var request = try makeRequest(
            server: server,
            password: password,
            method: "COPY",
            relativePath: fromPath,
            isDirectory: isDirectory,
            timeout: 60
        )
        request.setValue(destinationURL.absoluteString, forHTTPHeaderField: "Destination")
        request.setValue(overwrite ? "T" : "F", forHTTPHeaderField: "Overwrite")
        request.setValue("0", forHTTPHeaderField: "Content-Length")

        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { return false }
        if (200..<300).contains(http.statusCode) { return true }
        if missingOk && http.statusCode == 404 { return false }
        throw WebDAVError.httpStatus(method: "COPY", path: fromPath, statusCode: http.statusCode)
    }

    /// 删除远程文件或目录（DELETE）
    func delete(
        server: ServerProfile,
        password: String,
        path: String,
        isDirectory: Bool,
        missingOk: Bool = false
    ) async throws {
        let normalized = isDirectory ? Self.normalizeDirPath(path) : Self.normalizeFilePath(path)
        let request = try makeRequest(
            server: server,
            password: password,
            method: "DELETE",
            relativePath: normalized,
            isDirectory: isDirectory,
            timeout: 60
        )
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { return }
        if (200..<300).contains(http.statusCode) { return }
        if missingOk && http.statusCode == 404 { return }
        throw WebDAVError.httpStatus(method: "DELETE", path: normalized, statusCode: http.statusCode)
    }
}

// MARK: - WebDAV PROPFIND XML 解析器

private final class WebDAVXMLParser: NSObject, XMLParserDelegate {
    private let basePath: String
    private let requestedDirPath: String

    private var items: [RemoteItem] = []
    private var parseError: Error?

    // 当前正在解析的 <response> 临时状态
    private var inResponse = false
    private var inResourceType = false
    private var currentElement = ""
    private var currentText = ""

    private var href = ""
    private var displayName = ""
    private var contentLength: Int64?
    private var lastModified: Date?
    private var contentType: String?
    private var isCollection = false

    private let rfc1123Formatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return df
    }()

    private let isoFormatter: ISO8601DateFormatter = {
        let df = ISO8601DateFormatter()
        df.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return df
    }()

    private let isoBasicFormatter = ISO8601DateFormatter()

    init(basePath: String, requestedDirPath: String) {
        self.basePath = WebDAVClient.normalizeDirPath(basePath)
        self.requestedDirPath = WebDAVClient.normalizeDirPath(requestedDirPath)
    }

    func parse(data: Data) throws -> [RemoteItem] {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldProcessNamespaces = false
        let ok = parser.parse()
        if !ok {
            let reason = parseError?.localizedDescription ?? parser.parserError?.localizedDescription ?? "XML 格式异常"
            throw WebDAVError.parseFailed(reason)
        }
        return items
    }

    private func localName(of qualifiedName: String) -> String {
        if let idx = qualifiedName.lastIndex(of: ":") {
            return String(qualifiedName[qualifiedName.index(after: idx)...]).lowercased()
        }
        return qualifiedName.lowercased()
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = localName(of: elementName)
        currentElement = name
        currentText = ""

        if name == "response" {
            inResponse = true
            inResourceType = false
            href = ""
            displayName = ""
            contentLength = nil
            lastModified = nil
            contentType = nil
            isCollection = false
        } else if inResponse && name == "resourcetype" {
            inResourceType = true
        } else if inResourceType && name == "collection" {
            isCollection = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inResponse else { return }
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = localName(of: elementName)
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        if inResponse {
            switch name {
            case "href":
                href = trimmed
            case "displayname":
                if !trimmed.isEmpty { displayName = trimmed }
            case "getcontentlength":
                if let size = Int64(trimmed) { contentLength = size }
            case "getlastmodified":
                if !trimmed.isEmpty {
                    lastModified = rfc1123Formatter.date(from: trimmed)
                        ?? isoFormatter.date(from: trimmed)
                        ?? isoBasicFormatter.date(from: trimmed)
                }
            case "getcontenttype":
                if !trimmed.isEmpty { contentType = trimmed }
            case "resourcetype":
                inResourceType = false
            case "response":
                finalizeCurrentResponse()
                inResponse = false
            default:
                break
            }
        }
        currentText = ""
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        self.parseError = parseError
    }

    private func finalizeCurrentResponse() {
        guard !href.isEmpty else { return }

        // 提取 URL 中的路径部分并还原百分号编码
        let rawPath: String
        if let parsedURL = URL(string: href), parsedURL.scheme != nil {
            rawPath = parsedURL.path
        } else {
            rawPath = href.removingPercentEncoding ?? href
        }

        // 剥离服务器基础路径前缀（当服务器地址本身带子路径时）
        var relativePath = rawPath
        if basePath != "/" {
            let prefixNoSlash = String(basePath.dropLast())
            if relativePath.hasPrefix(basePath) {
                relativePath = "/" + String(relativePath.dropFirst(basePath.count))
            } else if relativePath == prefixNoSlash {
                relativePath = "/"
            }
        }

        let isDir = isCollection || rawPath.hasSuffix("/")
        let normalizedPath = isDir
            ? WebDAVClient.normalizeDirPath(relativePath)
            : WebDAVClient.normalizeFilePath(relativePath)

        // 跳过当前目录自身条目
        if isDir && normalizedPath == requestedDirPath {
            return
        }

        let cleanSegments = normalizedPath.split(separator: "/", omittingEmptySubsequences: true)
        guard let lastSegment = cleanSegments.last else { return }
        let name = displayName.isEmpty || displayName == "/" ? String(lastSegment) : displayName

        items.append(RemoteItem(
            id: normalizedPath,
            name: name,
            path: normalizedPath,
            isDirectory: isDir,
            size: isDir ? nil : contentLength,
            lastModified: lastModified,
            contentType: contentType
        ))
    }
}
