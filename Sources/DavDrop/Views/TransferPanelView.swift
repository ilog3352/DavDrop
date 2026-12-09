import AppKit
import SwiftUI

/// 极简底部状态条 + 可展开现代传输抽屉（空闲时仅 28pt，传输时显示实时网速、字节进度与失败重试）
struct TransferPanelView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(spacing: 0) {
            statusBar
            if appState.isTransferExpanded && !appState.batches.isEmpty {
                Rectangle()
                    .fill(DS.hairline)
                    .frame(height: 1)
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(appState.batches) { batch in
                            TransferBatchCard(batch: batch)
                        }
                    }
                    .padding(10)
                }
                .frame(height: 164)
                .background(DS.surfaceChrome)
            }
        }
        .background(DS.surfaceChrome)
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            if !appState.batches.isEmpty {
                Button {
                    withAnimation(.snappy(duration: 0.18)) {
                        appState.isTransferExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: appState.isTransferExpanded ? "chevron.down" : "chevron.up")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)

                        if let active = appState.batches.first(where: \.isActive) {
                            ProgressView()
                                .controlSize(.mini)
                            Text(active.title)
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                            Text("\(active.completedCount)/\(active.totalCount)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                            if !active.formattedBytesProgress.isEmpty {
                                Text("· \(active.formattedBytesProgress)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            if !active.formattedSpeed.isEmpty {
                                SubtleBadge(text: active.formattedSpeed, color: .accentColor)
                            }
                        } else if let latest = appState.batches.first {
                            statusIndicator(for: latest.status)
                            Text(latest.title)
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                            Text("· \(latest.statusDetail)")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else if appState.viewMode == .browser, appState.connectedServer != nil {
                HStack(spacing: 6) {
                    Text("\(appState.rootItems.count) 项")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    if !appState.selectedItems.isEmpty {
                        Text("·")
                            .foregroundStyle(.quaternary)
                        Text("已选 \(appState.selectedItems.count) 项")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Text("·")
                        .foregroundStyle(.quaternary)
                    Text("拖拽或 ⌘V 上传")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }
            } else {
                Text("\(appState.store.bookmarks.count) 个书签")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            if appState.viewMode == .browser && !appState.expandedPaths.isEmpty {
                Button {
                    appState.collapseAllExpanded()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "rectangle.compress.vertical")
                            .font(.system(size: 10))
                        Text("全部折叠")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("折叠所有已展开的子目录 (⌥⌘E)")
            }

            if appState.batches.contains(where: { !$0.isActive }) {
                Button("清空记录") {
                    appState.clearFinishedBatches()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 28)
    }

    @ViewBuilder
    private func statusIndicator(for status: TransferBatch.Status) -> some View {
        switch status {
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(.green)
        case .completedWithErrors, .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(.red)
        case .cancelled:
            Image(systemName: "minus.circle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        default:
            ProgressView().controlSize(.mini)
        }
    }
}

private struct TransferBatchCard: View {
    @Environment(AppState.self) private var appState
    let batch: TransferBatch
    @State private var showFailedDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                iconView
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(batch.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        if batch.direction == .upload && batch.uploadMode == .safeReplace {
                            SubtleBadge(text: "安全替换", color: .orange)
                        }
                    }

                    HStack(spacing: 8) {
                        Text(batch.statusDetail)
                        if !batch.formattedBytesProgress.isEmpty {
                            Text(batch.formattedBytesProgress)
                                .font(.system(size: 11, design: .monospaced))
                        }
                        if !batch.formattedSpeed.isEmpty {
                            Text(batch.formattedSpeed)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .font(.system(size: 11.5))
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
                        ChromeIconButton(systemImage: "folder", title: "在访达中显示", help: "在访达中定位下载文件") {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                    }
                    if !batch.failedFiles.isEmpty && batch.direction == .upload {
                        Button("失败详情(\(batch.failedFiles.count))") {
                            showFailedDetails.toggle()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)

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
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(batch.failedFiles) { file in
                        HStack(spacing: 6) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(.red)
                            Text(file.displayName)
                                .font(.system(size: 11.5, design: .monospaced))
                                .lineLimit(1)
                            if case .failed(let reason) = file.state {
                                Text(reason)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
        .padding(10)
        .background(DS.surfaceField, in: RoundedRectangle(cornerRadius: DS.radiusMedium, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusMedium, style: .continuous).strokeBorder(DS.hairline, lineWidth: 1))
    }

    @ViewBuilder
    private var iconView: some View {
        switch batch.status {
        case .preparing, .running, .switching:
            ProgressView()
                .controlSize(.small)
                .frame(width: 18, height: 18)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(.green)
        case .completedWithErrors, .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(.red)
        case .cancelled:
            Image(systemName: "minus.circle.fill")
                .font(.system(size: 16))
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
