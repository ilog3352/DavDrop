import AppKit
import SwiftUI

/// 紧凑底部状态栏 & 实时网速传输面板（空闲时仅 1 行，有传输时自动展开进度、网速和字节数）
struct TransferPanelView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(spacing: 0) {
            compactStatusBar
            if appState.isTransferExpanded && !appState.batches.isEmpty {
                Divider()
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(appState.batches) { batch in
                            TransferBatchRow(batch: batch)
                        }
                    }
                    .padding(8)
                }
                .frame(height: 156)
                .background(Color(nsColor: .controlBackgroundColor))
            }
        }
    }

    private var compactStatusBar: some View {
        HStack(spacing: 10) {
            if !appState.batches.isEmpty {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        appState.isTransferExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: appState.isTransferExpanded ? "chevron.down" : "chevron.up")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)

                        if let active = appState.batches.first(where: \.isActive) {
                            ProgressView()
                                .controlSize(.mini)
                            Text(active.title)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Text("· \(active.completedCount)/\(active.totalCount)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            if !active.formattedBytesProgress.isEmpty {
                                Text("(\(active.formattedBytesProgress))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            if !active.formattedSpeed.isEmpty {
                                Text(active.formattedSpeed)
                                    .font(.caption.monospacedDigit().weight(.medium))
                                    .foregroundStyle(Color.accentColor)
                            }
                        } else if let latest = appState.batches.first {
                            statusDot(for: latest.status)
                            Text(latest.title)
                                .font(.caption)
                                .lineLimit(1)
                            Text("· \(latest.statusDetail)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else if appState.viewMode == .browser, appState.connectedServer != nil {
                Text("\(appState.rootItems.count) 项")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                if !appState.selectedItems.isEmpty {
                    Text("已选 \(appState.selectedItems.count) 项")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("拖放文件或按 ⌘V 粘贴上传")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            if appState.viewMode == .browser && !appState.expandedPaths.isEmpty {
                Button("全部折叠") {
                    appState.collapseAllExpanded()
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .help("折叠所有已展开的子文件夹 (⌥⌘E)")
            }

            if appState.batches.contains(where: { !$0.isActive }) {
                Button("清空记录") {
                    appState.clearFinishedBatches()
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private func statusDot(for status: TransferBatch.Status) -> some View {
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
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                iconView
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(batch.title)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                        if batch.direction == .upload && batch.uploadMode == .safeReplace {
                            Text("安全替换")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.orange.opacity(0.14), in: Capsule())
                        }
                    }

                    HStack(spacing: 8) {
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
                    .controlSize(.mini)
                } else {
                    if batch.direction == .download, batch.status == .completed, let url = batch.revealURL {
                        Button("访达中显示") {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                    if !batch.failedFiles.isEmpty && batch.direction == .upload {
                        Button("失败详情(\(batch.failedFiles.count))") {
                            showFailedDetails.toggle()
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)

                        Button("重试失败") {
                            appState.retryFailedFiles(in: batch.id)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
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
                        HStack(spacing: 5) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(.red)
                            Text(file.displayName)
                                .font(.caption)
                                .lineLimit(1)
                            if case .failed(let reason) = file.state {
                                Text(reason)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(8)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.quaternary, lineWidth: 1))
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
