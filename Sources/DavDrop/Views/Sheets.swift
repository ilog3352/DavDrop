import SwiftUI

/// 打开连接与书签编辑共用的连接参数表单（系统分组表单、粘贴完整地址自动拆分）
private struct ConnectionFormFields: View {
    @Binding var scheme: WebDAVScheme
    @Binding var host: String
    @Binding var portText: String
    @Binding var username: String
    @Binding var anonymous: Bool
    @Binding var password: String
    @Binding var path: String
    @Binding var environment: ServerEnvironment
    @Binding var saveToKeychain: Bool

    /// 书签编辑额外项（打开连接弹窗时为 nil）
    var nickname: Binding<String>? = nil

    var body: some View {
        Form {
            Section {
                TextField("服务器", text: $host, prompt: Text("地址，可粘贴完整 URL"))
                    .onChange(of: host) { oldValue, newValue in
                        tryAutoParsePastedURL(oldValue: oldValue, newValue: newValue)
                    }

                Picker("协议", selection: $scheme) {
                    ForEach(WebDAVScheme.allCases) { item in
                        Text(item.label).tag(item)
                    }
                }
                .onChange(of: scheme) { oldScheme, newScheme in
                    let trimmedPort = portText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmedPort.isEmpty || trimmedPort == String(oldScheme.defaultPort) {
                        portText = String(newScheme.defaultPort)
                    }
                }

                TextField("端口", text: $portText)
                TextField("路径", text: $path, prompt: Text("/"))
            } footer: {
                if scheme == .http {
                    Label("HTTP 连接不加密，密码和文件可能被截获", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Toggle("匿名登录", isOn: $anonymous)
                if !anonymous {
                    TextField("用户名", text: $username)
                    SecureField("密码", text: $password)
                    Toggle("保存到钥匙串", isOn: $saveToKeychain)
                }
            }

            Section {
                if let nickname {
                    TextField("昵称", text: nickname, prompt: Text("选填"))
                }
                Picker("环境", selection: $environment) {
                    ForEach(ServerEnvironment.allCases) { env in
                        Text(env.shortLabel).tag(env)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .scrollContentBackground(.hidden)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// 粘贴完整 URL 时自动拆出协议、主机、端口、路径和用户名
    private func tryAutoParsePastedURL(oldValue: String, newValue: String) {
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let looksLikeFullURL = trimmed.contains("://")
            || trimmed.contains("/")
            || (abs(newValue.count - oldValue.count) > 1 && (trimmed.contains(":") || trimmed.contains("@")))
        guard looksLikeFullURL, let parsed = ServerProfile.parseURLString(trimmed) else { return }

        let hasExplicitScheme = trimmed.lowercased().hasPrefix("http://")
            || trimmed.lowercased().hasPrefix("https://")
            || trimmed.lowercased().hasPrefix("dav://")
            || trimmed.lowercased().hasPrefix("davs://")

        if hasExplicitScheme {
            scheme = parsed.scheme
            portText = String(parsed.port)
        } else if trimmed.contains(":") {
            portText = String(parsed.port)
        }

        host = parsed.host
        if trimmed.contains("/") || parsed.path != "/" {
            path = parsed.path
        }
        if let parsedUser = parsed.username, !parsedUser.isEmpty {
            username = parsedUser
            anonymous = false
        }
    }
}

/// 解析表单字段构造 ServerProfile（兼容在服务器框手动输入 host:port 或完整 URL）
private func buildProfileFromForm(
    id: UUID = UUID(),
    nickname: String = "",
    environment: ServerEnvironment = .none,
    scheme: WebDAVScheme,
    rawHost: String,
    rawPort: String,
    rawPath: String,
    anonymous: Bool,
    rawUsername: String
) -> Result<ServerProfile, FormValidationError> {
    let trimmedHost = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedHost.isEmpty else {
        return .failure(FormValidationError("请输入服务器地址"))
    }

    var resolvedScheme = scheme
    var resolvedHost = trimmedHost
    var resolvedPort = Int(rawPort.trimmingCharacters(in: .whitespacesAndNewlines)) ?? scheme.defaultPort
    var resolvedPath = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
    var resolvedUser = rawUsername.trimmingCharacters(in: .whitespacesAndNewlines)

    // 如果用户手输了完整地址或 host:port 且尚未触发拆分，提交时兜底解析
    if trimmedHost.contains("://") || trimmedHost.contains("/") || trimmedHost.contains(":") || trimmedHost.contains("@") {
        if let parsed = ServerProfile.parseURLString(trimmedHost) {
            if trimmedHost.contains("://") {
                resolvedScheme = parsed.scheme
            }
            resolvedHost = parsed.host
            if trimmedHost.contains(":") || trimmedHost.contains("://") {
                resolvedPort = parsed.port
            }
            if resolvedPath.isEmpty || resolvedPath == "/" {
                resolvedPath = parsed.path
            }
            if resolvedUser.isEmpty, let parsedUser = parsed.username {
                resolvedUser = parsedUser
            }
        } else {
            return .failure(FormValidationError("服务器地址格式无效"))
        }
    }

    if !(1...65535).contains(resolvedPort) {
        return .failure(FormValidationError("端口范围应为 1–65535"))
    }

    if !anonymous && resolvedUser.isEmpty {
        return .failure(FormValidationError("请输入用户名"))
    }

    let profile = ServerProfile(
        id: id,
        nickname: nickname.trimmingCharacters(in: .whitespacesAndNewlines),
        scheme: resolvedScheme,
        host: resolvedHost,
        port: resolvedPort,
        initialPath: resolvedPath.isEmpty ? "/" : resolvedPath,
        environment: environment,
        username: anonymous ? "" : resolvedUser,
        useAuth: !anonymous
    )
    return .success(profile)
}

private struct FormValidationError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

/// 打开连接弹窗（⌘O）
struct OpenConnectionSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var scheme: WebDAVScheme = .http
    @State private var host: String = ""
    @State private var portText: String = "80"
    @State private var environment: ServerEnvironment = .none
    @State private var username: String = ""
    @State private var anonymous: Bool = true
    @State private var password: String = ""
    @State private var path: String = ""
    @State private var saveToKeychain: Bool = true
    @State private var validationError: String?

    private var canSubmit: Bool {
        !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("打开连接")
                .font(.headline)
                .padding([.top, .horizontal], 20)

            ConnectionFormFields(
                scheme: $scheme,
                host: $host,
                portText: $portText,
                username: $username,
                anonymous: $anonymous,
                password: $password,
                path: $path,
                environment: $environment,
                saveToKeychain: $saveToKeychain
            )

            HStack(spacing: 10) {
                if let validationError {
                    Text(validationError)
                        .font(.callout)
                        .foregroundStyle(.red)
                }

                Spacer()

                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("存为书签") {
                    saveAsBookmark()
                }
                .disabled(!canSubmit)

                Button("连接") {
                    connectNow()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
            .padding([.bottom, .horizontal], 20)
        }
        .frame(width: 440)
    }

    private func connectNow() {
        switch buildProfileFromForm(
            environment: environment,
            scheme: scheme,
            rawHost: host,
            rawPort: portText,
            rawPath: path,
            anonymous: anonymous,
            rawUsername: username
        ) {
        case .failure(let err):
            validationError = err.message
        case .success(let profile):
            validationError = nil
            dismiss()
            appState.connect(
                to: profile,
                password: anonymous ? "" : password,
                savePasswordToKeychain: !anonymous && saveToKeychain
            )
        }
    }

    private func saveAsBookmark() {
        switch buildProfileFromForm(
            environment: environment,
            scheme: scheme,
            rawHost: host,
            rawPort: portText,
            rawPath: path,
            anonymous: anonymous,
            rawUsername: username
        ) {
        case .failure(let err):
            validationError = err.message
        case .success(let profile):
            validationError = nil
            appState.store.saveBookmark(profile, password: (!anonymous && saveToKeychain) ? password : nil)
            appState.showToast("已存为书签")
        }
    }
}

/// 新建 / 编辑书签弹窗（复用打开连接表单，额外提供昵称与色标）
struct BookmarkEditorSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let editingBookmark: ServerProfile?
    /// 由最近记录或当前连接生成书签时带入的密码；编辑已有书签时为 nil
    let initialPassword: String?
    /// 编辑已有书签时读到的密码，用来判断用户有没有改过
    @State private var loadedPassword: String?

    @State private var scheme: WebDAVScheme = .http
    @State private var host: String = ""
    @State private var portText: String = "80"
    @State private var nickname: String = ""
    @State private var environment: ServerEnvironment = .none
    @State private var anonymous: Bool = true
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var path: String = ""
    @State private var saveToKeychain: Bool = true
    @State private var validationError: String?

    private var canSubmit: Bool {
        !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(editingBookmark == nil ? "新建书签" : "编辑书签")
                .font(.headline)
                .padding([.top, .horizontal], 20)

            ConnectionFormFields(
                scheme: $scheme,
                host: $host,
                portText: $portText,
                username: $username,
                anonymous: $anonymous,
                password: $password,
                path: $path,
                environment: $environment,
                saveToKeychain: $saveToKeychain,
                nickname: $nickname
            )

            HStack(spacing: 10) {
                if let validationError {
                    Text(validationError)
                        .font(.callout)
                        .foregroundStyle(.red)
                }

                Spacer()

                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("保存") {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
            .padding([.bottom, .horizontal], 20)
        }
        .frame(width: 440)
        .onAppear {
            if let item = editingBookmark {
                scheme = item.scheme
                host = item.host
                portText = String(item.port)
                nickname = item.nickname
                environment = item.environment
                anonymous = !item.useAuth
                username = item.username
                if let initialPassword {
                    password = initialPassword
                } else if item.useAuth {
                    password = KeychainStore.loadPassword(for: item.id)
                    loadedPassword = password
                }
                path = item.initialPath == "/" ? "" : item.initialPath
            }
        }
    }

    private func save() {
        switch buildProfileFromForm(
            id: editingBookmark?.id ?? UUID(),
            nickname: nickname,
            environment: environment,
            scheme: scheme,
            rawHost: host,
            rawPort: portText,
            rawPath: path,
            anonymous: anonymous,
            rawUsername: username
        ) {
        case .failure(let err):
            validationError = err.message
        case .success(let profile):
            validationError = nil
            // 没改过密码就不写钥匙串：读取被拒绝时这里是空的，写回去会清掉原密码
            let changedPassword = password == loadedPassword ? nil : password
            // 不保存到钥匙串时存空密码，把以前存的也清掉
            guard appState.store.saveBookmark(
                profile, password: saveToKeychain ? changedPassword : "",
                replacing: initialPassword == nil ? editingBookmark : nil, loadedPassword: loadedPassword
            ) else {
                validationError = "书签已更改或删除，请重新打开。"
                return
            }
            if appState.connectedServer?.id == profile.id {
                appState.connect(
                    to: profile,
                    password: anonymous ? "" : (saveToKeychain ? changedPassword : password),
                    savePasswordToKeychain: !anonymous && saveToKeychain
                )
            }
            dismiss()
        }
    }
}

/// 新建文件夹弹窗
struct NewFolderSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let parentPath: String
    @State private var folderName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("新建文件夹")
                    .font(.headline)
                Text(parentPath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }

            TextField("文件夹名称", text: $folderName)
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 8) {
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("创建") {
                    let target = folderName
                    dismiss()
                    Task { await appState.createFolder(named: target, in: parentPath) }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || folderName.contains("/"))
            }
        }
        .padding(18)
        .frame(width: 340)
    }
}

/// 服务器返回 401/403 时弹出的登录框
struct LoginSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var username: String = ""
    @State private var password: String = ""
    @State private var saveToKeychain: Bool = true

    private var isBookmarked: Bool {
        guard let server = appState.connectedServer else { return false }
        return appState.store.bookmarks.contains(where: { $0.id == server.id })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("登录 \(appState.connectedServer?.displayName ?? "")")
                        .font(.headline)
                    Text(appState.connectedServer?.fullURLDisplay ?? "")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow {
                        Text("用户名:")
                            .fixedSize()
                        TextField("用户名", text: $username)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: .infinity)
                            .gridColumnAlignment(.leading)
                    }
                    GridRow {
                        Text("密码:")
                            .fixedSize()
                        SecureField("密码", text: $password)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: .infinity)
                            .gridColumnAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity)

                Toggle(isBookmarked ? "保存到钥匙串（同时更新这个书签的密码）" : "保存到钥匙串", isOn: $saveToKeychain)
                    .toggleStyle(.checkbox)
            }
            .padding(18)

            Divider()

            HStack(spacing: 8) {
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("登录") {
                    let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
                    dismiss()
                    appState.login(
                        username: trimmedUser,
                        password: password,
                        saveToKeychain: saveToKeychain
                    )
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 380)
        .onAppear {
            username = appState.connectedServer?.username ?? ""
        }
    }
}
