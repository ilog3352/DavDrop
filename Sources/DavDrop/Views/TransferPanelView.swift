import AppKit
import SwiftUI

/// 文件列表下方的传输卡片：默认只显示当前任务，多个任务时可展开全部
struct TransferPanelView: View {
    @Environment(AppState.self) private var appState
    @State private var showsAll = false

    private var current: TransferBatch? {
        appState.batches.first(where: \.isActive) ?? appState.batches.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsAll && appState.batches.count > 1 {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(appState.batches) { batch in
                            TransferBatchRow(batch: batch)
                        }
                    }
                }
                .frame(height: 164)
            } else if let current {
                TransferBatchRow(batch: current, showsClearButton: appState.batches.count == 1)
            }

            if appState.batches.count > 1 {
                HStack {
                    Button(showsAll ? "收起" : "全部 \(appState.batches.count) 个传输") {
                        showsAll.toggle()
                    }
                    Spacer()
                    if appState.batches.contains(where: { !$0.isActive }) {
                        Button("清除记录") {
                            appState.clearFinishedBatches()
                        }
                        .help("清除已结束的传输记录")
                    }
                }
                .buttonStyle(.borderless)
                .font(.callout)
            }
        }
        .padding(14)
        .frame(maxWidth: 480)
        .floatingCard()
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }
}

private struct TransferBatchRow: View {
    @Environment(AppState.self) private var appState
    let batch: TransferBatch
    /// 只有一条记录时，「清除」直接放在这一行
    var showsClearButton = false
    @State private var showFailedDetails = false

    private var canRetry: Bool {
        !batch.isActive && batch.direction == .upload && !batch.failedFiles.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                statusIcon

                Text(batch.title)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if batch.uploadMode == .safeReplace {
                    Image(systemName: "checkmark.shield")
                        .foregroundStyle(.secondary)
                        .help(UploadMode.safeReplace.helpText)
                        .accessibilityLabel(UploadMode.safeReplace.label)
                }

                Spacer(minLength: 8)

                if showsClearButton && !batch.isActive {
                    Button("清除") {
                        appState.clearFinishedBatches()
                    }
                    .help("清除这条传输记录")
                }
                if batch.isActive {
                    Button("取消") {
                        appState.cancelBatch(batch.id)
                    }
                }
                if !batch.isActive, batch.direction == .download, batch.status == .completed, let url = batch.revealURL {
                    Button("在访达中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
                if canRetry {
                    Button(showFailedDetails ? "收起详情" : "失败详情") {
                        showFailedDetails.toggle()
                    }
                    Button("重试") {
                        appState.retryFailedFiles(in: batch.id)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .controlSize(.small)

            if batch.totalCount > 0 && batch.status != .completed {
                ProgressView(value: batch.progress)
                    .progressViewStyle(.linear)
                    .tint(progressTint)
            }

            HStack(spacing: 12) {
                Text(batch.statusDetail)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(batch.statusDetail)
                Spacer(minLength: 0)
                Text(batch.formattedBytesProgress)
                    .fixedSize()
                if !batch.formattedSpeed.isEmpty {
                    Text(batch.formattedSpeed)
                        .fixedSize()
                }
            }
            .font(.callout)
            .monospacedDigit()
            .foregroundStyle(.secondary)

            if canRetry && showFailedDetails {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(batch.failedFiles) { file in
                            HStack(spacing: 8) {
                                Text(file.displayName)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                if case .failed(let reason) = file.state {
                                    Text(reason)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .help(reason)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.callout)
                .frame(height: 84)
            }
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch batch.status {
        case .preparing, .running, .switching:
            Image(systemName: batch.direction == .upload ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                .foregroundStyle(Color.accentColor)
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
        case .completedWithErrors, .failed: return .red
        case .cancelled: return .secondary
        default: return .accentColor
        }
    }
}
