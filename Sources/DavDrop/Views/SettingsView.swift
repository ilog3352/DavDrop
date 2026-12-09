import SwiftUI

/// 原生 macOS 偏好设置窗口（⌘,）
struct SettingsView: View {
    let store: BookmarkStore
    @State private var ignoreText: String = ""

    private let concurrencyOptions = [2, 4, 8, 12]

    var body: some View {
        Form {
            Section("传输") {
                Picker("并发上传数", selection: Binding(
                    get: { store.preferences.maxConcurrency },
                    set: { value in
                        store.preferences.maxConcurrency = value
                        store.persist()
                    }
                )) {
                    ForEach(concurrencyOptions, id: \.self) { count in
                        Text("\(count) 路并发").tag(count)
                    }
                }

                Picker("默认上传模式", selection: Binding(
                    get: { store.preferences.defaultUploadMode },
                    set: { mode in
                        store.preferences.defaultUploadMode = mode
                        store.persist()
                    }
                )) {
                    ForEach(UploadMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
            }

            Section("浏览器") {
                Toggle("拖拽文件悬停在文件夹上时自动展开（Spring-Loaded）", isOn: Binding(
                    get: { store.preferences.springLoadedFolders },
                    set: { value in
                        store.preferences.springLoadedFolders = value
                        store.persist()
                    }
                ))
            }

            Section("自动忽略的文件名") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("每行一条，支持前缀或后缀 * 通配符")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $ignoreText)
                        .font(.system(.callout, design: .monospaced))
                        .frame(height: 76)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary, lineWidth: 1))
                        .onChange(of: ignoreText) { _, newValue in
                            store.preferences.ignorePatterns = newValue
                                .components(separatedBy: .newlines)
                                .map { $0.trimmingCharacters(in: .whitespaces) }
                                .filter { !$0.isEmpty }
                            store.persist()
                        }
                    HStack {
                        Spacer()
                        Button("恢复默认") {
                            let defaults = AppPreferences().ignorePatterns
                            store.preferences.ignorePatterns = defaults
                            ignoreText = defaults.joined(separator: "\n")
                            store.persist()
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 350)
        .onAppear {
            ignoreText = store.preferences.ignorePatterns.joined(separator: "\n")
        }
    }
}
