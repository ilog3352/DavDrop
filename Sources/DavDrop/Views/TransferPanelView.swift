import AppKit
import SwiftUI

/// 原生底部状态栏 + 可展开传输记录抽屉
struct TransferPanelView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(spacing: 0) {
            statusBar
            if appState.isTransferExpanded && !appState.batches.isEmpty {
                Divider()
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(appState.batches) { batch in
                            TransferBatchRow(batch: batch)
                        }
                    }
                    .padding(10)
                }
                .frame(height: 164)
            }
        }
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            if !appState.batches.isEmpty {
                Button {
                    withAnimation(.snappy(duration: 0.18)) {
                        appState.isTransferExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: appState.isTransferExpanded ? "chevron.down" : "chevron.up")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)

                        if let active = appState.batches.first(where: \.isActive) {
                            ProgressView()
                                .controlSize(.mini)
                            Text(active.title)
                                .font(.callout)
                                .lineLimit(1)
                            Text("\(active.completedCount)/\(active.totalCount)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            if !active.formattedBytesProgress.isEmpty {
                                Text("· \(active.formattedBytesProgress)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            if !active.formattedSpeed.isEmpty {
                                Text(active.formattedSpeed)
                                    .font(.caption.weight(.medium).monospacedDigit())
                                    .foregroundStyle(Color.accentColor)
                            }
                        } else if let latest = appState.batches.first {
                            statusIndicator(for: latest.status)
                            Text(latest.title)
                                .font(.callout)
                                .lineLimit(1)
                            Text("· \(latest.statusDetail)")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else if appState.viewMode == .browser, appState.connectedServer != nil {
                HStack(spacing: 5) {
                    Text("\(appState.rootItems.count) 文件")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if !appState.selectedItems.isEmpty {
                        Text("· 已选 \(appState.selectedItems.count) 项")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()

            if appState.viewMode == .browser && !appState.expandedPaths.isEmpty {
                Button {
                    appState.collapseAllExpanded()
                } label: {
                    Image(systemName: "rectangle.compress.vertical")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("折叠全部展开目录 (⌥⌘E)")
            }

            if appState.batches.contains(where: { !$0.isActive }) {
                Button {
                    appState.clearFinishedBatches()
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("清空传输记录")
            }

            if appState.viewMode == .browser, let server = appState.connectedServer {
                if let envColor = server.environment.color {
                    Text("\(server.environment.shortLabel)环境")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(envColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(envColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }

                let isSecure = server.scheme == .https
                Image(systemName: isSecure ? "lock.fill" : "lock.open")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .help(isSecure ? "HTTPS 加密连接" : "HTTP 未加密连接")
                    .accessibilityLabel(isSecure ? "已加密" : "未加密")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
    }

    @ViewBuilder
    private func statusIndicator(for status: TransferBatch.Status) -> some View {
        switch status {
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .completedWithErrors, .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.red)
        case .cancelled:
            Image(systemName: "minus.circle.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
        default:
            ProgressView().controlSize(.mini)
        }
    }
}

private struct TransferBatchRow: View {
    @Environment(AppState.self) private var appState
    let batch: TransferBatch
    @State private var showFailedDetails = false

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    iconView
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(batch.title)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                            if batch.direction == .upload && batch.uploadMode == .safeReplace {
                                Text("安全替换")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            }
                        }

                        HStack(spacing: 6) {
                            Text(batch.statusDetail)
                            if !batch.formattedBytesProgress.isEmpty {
                                Text(batch.formattedBytesProgress)
                                    .monospacedDigit()
                            }
                            if !batch.formattedSpeed.isEmpty {
                                Text(batch.formattedSpeed)
                                    .monospacedDigit()
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }

                    Spacer()

                    if batch.isActive {
                        Button("取消") {
                            appState.cancelBatch(batch.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else {
                        if batch.direction == .download, batch.status == .completed, let url = batch.revealURL {
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([url])
                            } label: {
                                Image(systemName: "folder")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("在访达中显示")
                        }
                        if !batch.failedFiles.isEmpty && batch.direction == .upload {
                            Button {
                                showFailedDetails.toggle()
                            } label: {
                                Label("\(batch.failedFiles.count)", systemImage: "exclamationmark.circle")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("查看失败详情（\(batch.failedFiles.count) 项）")

                            Button("重试") {
                                appState.retryFailedFiles(in: batch.id)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }

                if batch.totalCount > 0 {
                    ProgressView(value: batch.progress)
                        .progressViewStyle(.linear)
                        .tint(progressTint)
                }

                if showFailedDetails && !batch.failedFiles.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(batch.failedFiles) { file in
                            HStack(spacing: 6) {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                                Text(file.displayName)
                                    .font(.caption.monospaced())
                                    .lineLimit(1)
                                if case .failed(let reason) = file.state {
                                    Text(reason)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
            .padding(2)
        }
    }

    @ViewBuilder
    private var iconView: some View {
        switch batch.status {
        case .preparing, .running, .switching:
            ProgressView()
                .controlSize(.small)
                .frame(width: 16, height: 16)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .completedWithErrors, .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.red)
        case .cancelled:
            Image(systemName: "minus.circle.fill")
                .foregroundStyle(.secondary)
        }
    }

    private var progressTint: Color {
        switch batch.status {
        case .completed: return .green
        case .completedWithErrors, .failed: return .red
        case .cancelled: return .secondary
        default: return .accentColor
        }
    }
}
