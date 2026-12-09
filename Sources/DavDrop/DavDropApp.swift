import AppKit
import SwiftUI

private struct ActiveSessionKey: FocusedValueKey {
    typealias Value = AppState
}

extension FocusedValues {
    var activeSession: AppState? {
        get { self[ActiveSessionKey.self] }
        set { self[ActiveSessionKey.self] = newValue }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct DavDropApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var bookmarkStore = BookmarkStore()

    var body: some Scene {
        WindowGroup("DavDrop") {
            WindowSessionRoot(store: bookmarkStore)
                .frame(minWidth: 600, minHeight: 380)
        }
        .defaultSize(width: 780, height: 520)
        .windowToolbarStyle(.unified)
        .commands {
            DavDropMenuCommands()
        }

        Settings {
            SettingsView(store: bookmarkStore)
        }
    }
}

/// 每个独立浏览器窗口拥有各自的 AppState 会话，共享全局 BookmarkStore
private struct WindowSessionRoot: View {
    @State private var session: AppState

    init(store: BookmarkStore) {
        _session = State(initialValue: AppState(store: store))
    }

    var body: some View {
        ContentView()
            .environment(session)
            .focusedSceneValue(\.activeSession, session)
    }
}

private struct DavDropMenuCommands: Commands {
    @FocusedValue(\.activeSession) private var session

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("打开连接...") {
                session?.showOpenConnectionSheet = true
            }
            .keyboardShortcut("o", modifiers: [.command])
            .disabled(session == nil)

            Button("新建文件夹...") {
                session?.presentNewFolderSheet()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(session?.viewMode != .browser || session?.connectedServer == nil)

            Divider()

            Button("上传...") {
                session?.openUploadPicker()
            }
            .keyboardShortcut("u", modifiers: [.command])
            .disabled(session?.viewMode != .browser || session?.connectedServer == nil)

            Button("粘贴上传剪贴板文件") {
                session?.pasteFilesFromClipboard()
            }
            .keyboardShortcut("v", modifiers: [.command, .shift])
            .disabled(session?.viewMode != .browser || session?.connectedServer == nil)
        }

        CommandMenu("书签") {
            Button(session?.viewMode == .bookmarks ? "返回远程目录" : "显示书签") {
                guard let session else { return }
                if session.viewMode == .bookmarks, session.connectedServer != nil {
                    session.viewMode = .browser
                } else {
                    session.viewMode = .bookmarks
                }
            }
            .keyboardShortcut("b", modifiers: [.command])
            .disabled(session == nil)

            Button("新建书签...") {
                session?.editingBookmark = nil
                session?.showBookmarkEditor = true
            }
            .disabled(session == nil)

            Button("将当前连接加入书签...") {
                session?.bookmarkCurrentConnection()
            }
            .keyboardShortcut("b", modifiers: [.command, .shift])
            .disabled(session?.connectedServer == nil)
        }

        CommandMenu("前往") {
            Button("刷新") {
                guard let session else { return }
                Task { await session.refresh() }
            }
            .keyboardShortcut("r", modifiers: [.command])
            .disabled(session?.viewMode != .browser || session?.connectedServer == nil)

            Button("上一级目录") {
                session?.goUp()
            }
            .keyboardShortcut(.upArrow, modifiers: [.command])
            .disabled(session?.viewMode != .browser || session?.currentPath == "/")

            Button("折叠全部展开目录") {
                session?.collapseAllExpanded()
            }
            .keyboardShortcut("e", modifiers: [.command, .option])
            .disabled(session?.viewMode != .browser || (session?.expandedPaths.isEmpty ?? true))

            Divider()

            Button("下载选中项...") {
                if let session {
                    session.downloadItems(session.selectedItems)
                }
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])
            .disabled(session?.viewMode != .browser || (session?.selectedItems.isEmpty ?? true))

            Button("断开连接") {
                session?.disconnect()
            }
            .disabled(session?.connectedServer == nil)
        }
    }
}
