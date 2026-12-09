import SwiftUI

/// Cyberduck 风格「打开连接」弹窗（⌘O）：不强制填名称，粘贴完整 URL 自动拆分，默认匿名登录
struct OpenConnectionSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var scheme: WebDAVScheme = .http
    @State private var host: String = ""
    @State private var portText: String = "80"
    @State private var anonymous: Bool = true
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var saveToKeychain: Bool = true
    @State private var showMoreOptions: Bool = false
    @State private var initialPath: String = "/"
    @State private var validationError: String?

    private var previewURL: String {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty else { return "\(scheme.rawValue)://" }
        let port = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? scheme.defaultPort
        let hostPart = port == scheme.defaultPort ? cleanHost : "\(cleanHost):\(port)"
        let pathPart = WebDAVClient.normalizeDirPath(initialPath)
        return "\(scheme.rawValue)://\(hostPart)\(pathPart)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "network")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                Text("打开连接")
                    .font(.headline)
            }

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text("协议")
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                    Picker("", selection: $scheme) {
                        ForEach(WebDAVScheme.allCases) { item in
                            Text(item.label).tag(item)
                        }
                    }
                    .labelsHidden()
                    .onChange(of: scheme) { oldValue, newValue in
                        if portText == "\(oldValue.defaultPort)" || portText.isEmpty {
                            portText = "\(newValue.defaultPort)"
                        }
                    }
                }

                GridRow {
                    Text("服务器")
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        TextField("例如：webdav.example.com（可直接粘贴完整地址）", text: $host)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: host) { _, newValue in
                                autoParseIfFullURL(newValue)
                            }
                        Text("端口")
                            .foregroundStyle(.secondary)
                        TextField("80", text: $portText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 64)
                    }
                }

                GridRow {
                    Text("URL")
                        .foregroundStyle(.secondary)
                    Text(previewURL)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }

                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    Toggle("匿名登录", isOn: $anonymous)
                }

                if !anonymous {
                    GridRow {
                        Text("用户名")
                            .foregroundStyle(.secondary)
                        TextField("", text: $username)
                            .textFieldStyle(.roundedBorder)
                    }

                    GridRow {
                        Text("密码")
                            .foregroundStyle(.secondary)
                        SecureField("", text: $password)
                            .textFieldStyle(.roundedBorder)
                    }

                    GridRow {
                        Color.clear.frame(width: 1, height: 1)
                        Toggle("将密码保存到钥匙串", isOn: $saveToKeychain)
                            .font(.callout)
                    }
                }
            }

            DisclosureGroup("更多选项", isExpanded: $showMoreOptions) {
                HStack(spacing: 10) {
                    Text("初始路径")
                        .foregroundStyle(.secondary)
                    TextField("/", text: $initialPath)
                        .textFieldStyle(.roundedBorder)
                }
                .padding(.top, 6)
            }
            .font(.callout)

            if let validationError {
                Text(validationError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("连接") { connectNow() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 470)
    }

    private func autoParseIfFullURL(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("://") || trimmed.contains(":") || trimmed.contains("/") else { return }
        guard let parsed = ServerProfile.parseURLString(trimmed) else { return }
        scheme = parsed.scheme
        host = parsed.host
        portText = "\(parsed.port)"
        if parsed.path != "/" {
            initialPath = parsed.path
            showMoreOptions = true
        }
        if let user = parsed.username, !user.isEmpty {
            anonymous = false
            username = user
        }
    }

    private func connectNow() {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty else {
            validationError = "请输入服务器地址"
            return
        }
        let port = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? scheme.defaultPort
        guard (1...65535).contains(port) else {
            validationError = "端口号须在 1–65535 之间"
            return
        }
        if !anonymous && username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            validationError = "请填写用户名，或勾选「匿名登录」"
            return
        }

        let profile = ServerProfile(
            nickname: "",
            scheme: scheme,
            host: cleanHost,
            port: port,
            initialPath: initialPath,
            environment: .none,
            username: anonymous ? "" : username.trimmingCharacters(in: .whitespacesAndNewlines),
            useAuth: !anonymous
        )
        dismiss()
        appState.connect(
            to: profile,
            password: anonymous ? "" : password,
            savePasswordToKeychain: !anonymous && saveToKeychain
        )
    }
}

/// Cyberduck 风格「新建 / 编辑书签」弹窗：昵称与环境色标均选填
struct BookmarkEditorSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let editingBookmark: ServerProfile?

    @State private var scheme: WebDAVScheme = .http
    @State private var nickname: String = ""
    @State private var host: String = ""
    @State private var portText: String = "80"
    @State private var initialPath: String = "/"
    @State private var environment: ServerEnvironment = .none
    @State private var anonymous: Bool = true
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var validationError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(editingBookmark == nil ? "新建书签" : "编辑书签")
                .font(.headline)

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text("协议")
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                    Picker("", selection: $scheme) {
                        ForEach(WebDAVScheme.allCases) { item in
                            Text(item.label).tag(item)
                        }
                    }
                    .labelsHidden()
                    .onChange(of: scheme) { oldValue, newValue in
                        if portText == "\(oldValue.defaultPort)" || portText.isEmpty {
                            portText = "\(newValue.defaultPort)"
                        }
                    }
                }

                GridRow {
                    Text("昵称")
                        .foregroundStyle(.secondary)
                    TextField("选填，留空则显示服务器地址", text: $nickname)
                        .textFieldStyle(.roundedBorder)
                }

                GridRow {
                    Text("服务器")
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        TextField("例如：webdav.example.com（可粘贴完整地址）", text: $host)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: host) { _, newValue in
                                autoParseIfFullURL(newValue)
                            }
                        Text("端口")
                            .foregroundStyle(.secondary)
                        TextField("80", text: $portText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 64)
                    }
                }

                GridRow {
                    Text("路径")
                        .foregroundStyle(.secondary)
                    TextField("/", text: $initialPath)
                        .textFieldStyle(.roundedBorder)
                }

                GridRow {
                    Text("环境色标")
                        .foregroundStyle(.secondary)
                    Picker("", selection: $environment) {
                        ForEach(ServerEnvironment.allCases) { env in
                            Text(env.shortLabel).tag(env)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    Toggle("匿名登录", isOn: $anonymous)
                }

                if !anonymous {
                    GridRow {
                        Text("用户名")
                            .foregroundStyle(.secondary)
                        TextField("", text: $username)
                            .textFieldStyle(.roundedBorder)
                    }
                    GridRow {
                        Text("密码")
                            .foregroundStyle(.secondary)
                        SecureField("保存在系统钥匙串", text: $password)
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }

            if let validationError {
                Text(validationError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 470)
        .onAppear {
            if let item = editingBookmark {
                scheme = item.scheme
                nickname = item.nickname
                host = item.host
                portText = "\(item.port)"
                initialPath = item.initialPath
                environment = item.environment
                anonymous = !item.useAuth
                username = item.username
                password = item.useAuth ? KeychainStore.loadPassword(for: item.id) : ""
            }
        }
    }

    private func autoParseIfFullURL(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("://") || trimmed.contains(":") || trimmed.contains("/") else { return }
        guard let parsed = ServerProfile.parseURLString(trimmed) else { return }
        scheme = parsed.scheme
        host = parsed.host
        portText = "\(parsed.port)"
        if parsed.path != "/" {
            initialPath = parsed.path
        }
        if let user = parsed.username, !user.isEmpty {
            anonymous = false
            username = user
        }
    }

    private func save() {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty else {
            validationError = "请输入服务器地址"
            return
        }
        let port = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? scheme.defaultPort
        guard (1...65535).contains(port) else {
            validationError = "端口号须在 1–65535 之间"
            return
        }
        if !anonymous && username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            validationError = "请填写用户名，或勾选「匿名登录」"
            return
        }

        let profile = ServerProfile(
            id: editingBookmark?.id ?? UUID(),
            nickname: nickname.trimmingCharacters(in: .whitespacesAndNewlines),
            scheme: scheme,
            host: cleanHost,
            port: port,
            initialPath: initialPath,
            environment: environment,
            username: anonymous ? "" : username.trimmingCharacters(in: .whitespacesAndNewlines),
            useAuth: !anonymous
        )
        appState.store.saveBookmark(profile, password: anonymous ? nil : password)
        if appState.connectedServer?.id == profile.id {
            appState.connect(to: profile, password: anonymous ? "" : password)
        }
        dismiss()
    }
}

/// 新建远程文件夹弹窗
struct NewFolderSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let parentPath: String
    @State private var folderName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("新建文件夹")
                .font(.headline)
            Text("位置：\(parentPath)")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField("文件夹名称", text: $folderName)
                .textFieldStyle(.roundedBorder)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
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
        .padding(16)
        .frame(width: 320)
    }
}
