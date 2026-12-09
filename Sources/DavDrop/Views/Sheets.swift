import SwiftUI

/// 弹窗底部大号次要按钮（高 34pt、宽 ≥ 84pt）
private struct DialogSecondaryButton: View {
    let title: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DS.inkPrimary)
                .frame(minWidth: 84, minHeight: 34)
                .padding(.horizontal, 12)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isHovered ? DS.surfaceSubtle : DS.surfaceElevated)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(DS.hairlineStrong, lineWidth: 1)
                )
        }
        .buttonStyle(TactileButtonStyle())
        .onHover { isHovered = $0 }
    }
}

/// 弹窗底部大号主按钮（高 34pt、宽 ≥ 84pt）
private struct DialogPrimaryButton: View {
    let title: String
    var isDisabled: Bool = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isDisabled ? DS.inkMuted : DS.primaryActionFg)
                .frame(minWidth: 84, minHeight: 34)
                .padding(.horizontal, 14)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isDisabled ? DS.surfaceSubtle : DS.primaryActionBg.opacity(isHovered ? 0.86 : 1.0))
                )
        }
        .buttonStyle(TactileButtonStyle())
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
    }
}

/// 极简「打开连接」弹窗（⌘O）：只保留地址 + 匿名登录
struct OpenConnectionSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var address: String = ""
    @State private var anonymous: Bool = true
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var validationError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("打开连接")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.inkPrimary)

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("地址")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DS.inkSecondary)
                    TextField("http://host:port/", text: $address)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13, design: .monospaced))
                }

                Toggle("匿名登录", isOn: $anonymous)
                    .toggleStyle(.switch)
                    .font(.system(size: 13, weight: .medium))

                if !anonymous {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("用户名")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(DS.inkSecondary)
                        TextField("", text: $username)
                            .textFieldStyle(.roundedBorder)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("密码")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(DS.inkSecondary)
                        SecureField("", text: $password)
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }

            if let validationError {
                Text(validationError)
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
            }

            HStack(spacing: 10) {
                Spacer()
                DialogSecondaryButton(title: "取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                DialogPrimaryButton(
                    title: "连接",
                    isDisabled: address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    connectNow()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 380)
        .background(DS.surfaceCanvas)
    }

    private func connectNow() {
        guard let parsed = ServerProfile.parseURLString(address) else {
            validationError = "地址格式无效"
            return
        }
        let resolvedUser = anonymous ? "" : (username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (parsed.username ?? "") : username.trimmingCharacters(in: .whitespacesAndNewlines))
        if !anonymous && resolvedUser.isEmpty {
            validationError = "请输入用户名"
            return
        }

        let profile = ServerProfile(
            nickname: "",
            scheme: parsed.scheme,
            host: parsed.host,
            port: parsed.port,
            initialPath: parsed.path,
            environment: .none,
            username: resolvedUser,
            useAuth: !anonymous
        )
        dismiss()
        appState.connect(to: profile, password: anonymous ? "" : password, savePasswordToKeychain: !anonymous)
    }
}

/// 极简「新建 / 编辑书签」弹窗：只保留地址、昵称、色标与匿名登录
struct BookmarkEditorSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let editingBookmark: ServerProfile?

    @State private var address: String = ""
    @State private var nickname: String = ""
    @State private var environment: ServerEnvironment = .none
    @State private var anonymous: Bool = true
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var validationError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(editingBookmark == nil ? "新建书签" : "编辑书签")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.inkPrimary)

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("地址")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DS.inkSecondary)
                    TextField("http://host:port/", text: $address)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13, design: .monospaced))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("昵称")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DS.inkSecondary)
                    TextField("选填", text: $nickname)
                        .textFieldStyle(.roundedBorder)
                }

                HStack(spacing: 12) {
                    Text("色标")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DS.inkSecondary)
                    PillSegmentControl(
                        options: ServerEnvironment.allCases,
                        selection: $environment,
                        label: \.shortLabel
                    )
                    Spacer()
                }

                Toggle("匿名登录", isOn: $anonymous)
                    .toggleStyle(.switch)
                    .font(.system(size: 13, weight: .medium))

                if !anonymous {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("用户名")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(DS.inkSecondary)
                        TextField("", text: $username)
                            .textFieldStyle(.roundedBorder)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("密码")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(DS.inkSecondary)
                        SecureField("", text: $password)
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }

            if let validationError {
                Text(validationError)
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
            }

            HStack(spacing: 10) {
                Spacer()
                DialogSecondaryButton(title: "取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                DialogPrimaryButton(
                    title: "保存",
                    isDisabled: address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    save()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 380)
        .background(DS.surfaceCanvas)
        .onAppear {
            if let item = editingBookmark {
                address = item.fullURLDisplay
                nickname = item.nickname
                environment = item.environment
                anonymous = !item.useAuth
                username = item.username
                password = item.useAuth ? KeychainStore.loadPassword(for: item.id) : ""
            }
        }
    }

    private func save() {
        guard let parsed = ServerProfile.parseURLString(address) else {
            validationError = "地址格式无效"
            return
        }
        let resolvedUser = anonymous ? "" : (username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (parsed.username ?? "") : username.trimmingCharacters(in: .whitespacesAndNewlines))
        if !anonymous && resolvedUser.isEmpty {
            validationError = "请输入用户名"
            return
        }

        let profile = ServerProfile(
            id: editingBookmark?.id ?? UUID(),
            nickname: nickname.trimmingCharacters(in: .whitespacesAndNewlines),
            scheme: parsed.scheme,
            host: parsed.host,
            port: parsed.port,
            initialPath: parsed.path,
            environment: environment,
            username: resolvedUser,
            useAuth: !anonymous
        )
        appState.store.saveBookmark(profile, password: anonymous ? nil : password)
        if appState.connectedServer?.id == profile.id {
            appState.connect(to: profile, password: anonymous ? "" : password)
        }
        dismiss()
    }
}

/// 极简新建文件夹弹窗
struct NewFolderSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let parentPath: String
    @State private var folderName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("新建文件夹")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.inkPrimary)
                Text(parentPath)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(DS.inkMuted)
                    .lineLimit(1)
                    .truncationMode(.head)
            }

            TextField("文件夹名称", text: $folderName)
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 10) {
                Spacer()
                DialogSecondaryButton(title: "取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                DialogPrimaryButton(
                    title: "创建",
                    isDisabled: folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || folderName.contains("/")
                ) {
                    let target = folderName
                    dismiss()
                    Task { await appState.createFolder(named: target, in: parentPath) }
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 2)
        }
        .padding(20)
        .frame(width: 340)
        .background(DS.surfaceCanvas)
    }
}

/// 服务器返回 401/403 时弹出的登录框：服务器与用户名已带出，只需补密码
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
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("登录 \(appState.connectedServer?.displayName ?? "")")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.inkPrimary)
                Text(appState.connectedServer?.fullURLDisplay ?? "")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(DS.inkMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("用户名")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DS.inkSecondary)
                    TextField("", text: $username)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("密码")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DS.inkSecondary)
                    SecureField("", text: $password)
                        .textFieldStyle(.roundedBorder)
                }

                Toggle(isBookmarked ? "保存到钥匙串（同时更新这个书签的密码）" : "保存到钥匙串", isOn: $saveToKeychain)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12.5))
            }

            HStack(spacing: 10) {
                Spacer()
                DialogSecondaryButton(title: "取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                DialogPrimaryButton(
                    title: "登录",
                    isDisabled: username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    dismiss()
                    appState.login(
                        username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                        password: password,
                        saveToKeychain: saveToKeychain
                    )
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 380)
        .background(DS.surfaceCanvas)
        .onAppear {
            username = appState.connectedServer?.username ?? ""
        }
    }
}
