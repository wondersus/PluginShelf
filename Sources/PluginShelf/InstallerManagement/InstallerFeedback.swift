import InstallerShelfWorkflow
import SwiftUI

struct InstallerFeedback: View {
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.shelfColors) private var colors
    @Environment(\.shelfReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let notice = model.notice {
                capsule(notice)
                    .transition(reduceMotion ? .identity : .offset(y: 5).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : ShelfMotion.effects, value: model.notice != nil)
        .allowsHitTesting(model.notice != nil)
        .padding(.bottom, 8)
    }

    private func capsule(_ notice: ShelfNotice) -> some View {
        let success = notice.issues.isEmpty
        let summary = success ? notice.title : "\(notice.title) · \(notice.issues.count) 项需处理"
        return HStack(spacing: 8) {
            Image(systemName: success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(success ? colors.primary : colors.error)
                .accessibilityHidden(true)
            Text(summary)
                .shelfType(.label).foregroundStyle(colors.ink)
                .lineLimit(1).truncationMode(.middle)
                .help(summary)
            if let batchID = notice.batchID {
                Button("撤销本次", systemImage: "arrow.uturn.backward") { model.restore(batchID: batchID) }
                    .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
                    .fixedSize()
                    .disabled(model.busy != nil || model.snapshot?.journalWarning != nil)
            }
            if !success {
                Button("查看详情") { model.presentedIssues = notice }
                    .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
                    .fixedSize()
            }
            Button("关闭提示", systemImage: "xmark") { model.dismissNotice() }
                .labelStyle(.iconOnly)
                .buttonStyle(ShelfButtonStyle(.quiet, compact: true, iconOnly: true))
                .help("关闭提示")
        }
        .environment(\.shelfSharesSurface, true)
        .padding(.leading, 12).padding(.trailing, 3)
        .frame(minHeight: ShelfMetrics.actionHeight)
        .modifier(ShelfActionSurface(radius: ShelfMetrics.actionHeight / 2))
        .contentShape(Capsule())
    }
}

struct InstallerIssueSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.shelfColors) private var colors
    let notice: ShelfNotice

    var body: some View {
        ShelfSheet(title: notice.title) {
            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    ForEach(notice.issues) { issue in
                        VStack(alignment: .leading, spacing: 3) {
                            if !issue.item.isEmpty { Text(issue.item).shelfType(.control) }
                            Text(issue.message).shelfType(.body).foregroundStyle(colors.muted)
                        }
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .modifier(ShelfCard(radius: ShelfMetrics.insetRadius))
                    }
                }
            }
            .frame(maxHeight: min(320, CGFloat(100 * notice.issues.count)))
            HStack {
                Spacer()
                Button("完成") { dismiss() }.shelfDialogButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
            }
            .shelfSheetActions()
        }
        .frame(width: 498)
    }
}

struct InstallerTrashConfirmationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.shelfColors) private var colors
    @EnvironmentObject private var model: ShelfModel
    let request: InstallerTrashRequest

    var body: some View {
        let source = request.source == .archive ? "已归档" : request.folderName
        ShelfSheet(title: "将 \(request.items.count) 项移到废纸篓？",
                   subtitle: "从「\(source)」移出以下项目。你可以在 Finder 的废纸篓中找回。") {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(request.items) { item in
                        Label(item.name, systemImage: "doc")
                            .shelfType(.body)
                            .foregroundStyle(colors.ink)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(12)
            }
            .frame(maxHeight: min(240, CGFloat(44 * request.items.count)))
            .modifier(ShelfCard())

            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("移到废纸篓", role: .destructive) { model.confirmTrash(request) }
                    .shelfDialogButton(prominent: true).tint(.red)
            }
            .shelfSheetActions()
        }
        .frame(width: 460)
    }
}
