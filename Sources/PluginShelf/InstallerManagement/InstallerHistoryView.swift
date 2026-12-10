import InstallerShelfCore
import InstallerShelfWorkflow
import SwiftUI

struct InstallerHistoryView: View {
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.shelfColors) private var colors

    var body: some View {
        let batches = (model.snapshot?.history ?? []).sorted(using: model.historySort)
        let selected = batches.first { $0.id == model.selectedBatchID }
        let restorable = selected?.entries.count(where: canRestore) ?? 0
        return GeometryReader { geometry in
            let inspectorWidth = min(270, max(220, geometry.size.width * 0.35))
            VStack(alignment: .leading, spacing: ShelfMetrics.gap) {
                HStack(spacing: ShelfMetrics.gap) {
                    batchTable(batches)
                        .frame(minWidth: 0, maxWidth: .infinity)
                    batchInspector(selected)
                        .frame(width: inspectorWidth)
                }
                .frame(maxHeight: .infinity)
                if let warning = model.snapshot?.journalWarning {
                    Button("整理记录无法读取", systemImage: "exclamationmark.triangle") {
                        model.showIssues("整理记录无法读取", message: warning)
                    }
                    .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
                }
                InstallerFeedback()
                HStack(spacing: 8) {
                    Text("\(batches.count) 批记录").shelfType(.label).foregroundStyle(colors.muted)
                    if restorable > 0 {
                        ShelfBadge(title: "可恢复 \(restorable)", fill: colors.secondaryContainer, ink: colors.onSecondaryContainer)
                    }
                    Spacer()
                    Button("撤销本批", systemImage: "arrow.uturn.backward") {
                        if let selected { model.restore(batchID: selected.id) }
                    }
                    .buttonStyle(ShelfButtonStyle(.filled))
                    .help("将本批仍在归档中的项目恢复到「\(model.folderName)」")
                    .disabled(restorable == 0 || model.busy != nil || model.snapshot?.journalWarning != nil)
                }
                .padding(.leading, 14).padding(.trailing, 7).padding(.vertical, 6)
                .modifier(ShelfCard(toned: true))
            }
        }
        .onChange(of: batches.map(\.id), initial: true) { _, ids in
            if model.selectedBatchID.map(ids.contains) != true { model.selectedBatchID = ids.first }
        }
    }

    private func batchTable(_ batches: [ArchiveBatch]) -> some View {
        Table(batches, selection: $model.selectedBatchID, sortOrder: $model.historySort) {
            TableColumn(Text("整理时间").shelfType(.label), sortUsing: KeyPathComparator(\ArchiveBatch.date, order: .reverse)) { batch in
                HStack(spacing: 9) {
                    ShelfSymbol(name: "archivebox", fill: colors.primaryContainer, ink: colors.onPrimaryContainer, size: 28)
                    Text(batch.date.formatted(date: .numeric, time: .shortened))
                        .shelfType(.control).lineLimit(1)
                }
                .padding(.vertical, 2)
                .modifier(ShelfRowSelection(selected: batch.id == model.selectedBatchID))
            }
            .width(min: 142, ideal: 240)
            TableColumn(Text("项目数量").shelfType(.label), sortUsing: KeyPathComparator(\ArchiveBatch.fileCount, order: .reverse)) { batch in
                countLabel(batch.fileCount, batch: batch)
            }
            .width(min: 60, ideal: 90)
            TableColumn(Text("已恢复").shelfType(.label), sortUsing: KeyPathComparator(\ArchiveBatch.restoredCount, order: .reverse)) { batch in
                countLabel(batch.restoredCount, batch: batch)
            }
            .width(min: 60, ideal: 90)
        }
        .tableStyle(.inset)
        .alternatingRowBackgrounds(.disabled)
        .scrollContentBackground(.hidden)
        .overlay {
            if batches.isEmpty {
                ShelfEmptyState(title: "暂无整理记录", symbol: "clock.arrow.circlepath",
                                description: "归档和移到废纸篓的项目会显示在这里。")
            }
        }
        .modifier(ShelfCard())
    }

    private func countLabel(_ count: Int, batch: ArchiveBatch) -> some View {
        Text("\(count) 项").shelfType(.label).monospacedDigit()
            .foregroundStyle(colors.rowInk(selected: batch.id == model.selectedBatchID, secondary: true))
    }

    private func batchInspector(_ batch: ArchiveBatch?) -> some View {
        InstallerInspectorPanel(title: "本批项目", symbol: "list.bullet.rectangle") {
            if let batch {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(batch.entries) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.originalName).shelfType(.control).foregroundStyle(colors.ink)
                                    .lineLimit(2).truncationMode(.middle)
                                if entry.archivedName != entry.originalName {
                                    Text(entry.archivedName).shelfType(.supporting).foregroundStyle(colors.muted)
                                        .lineLimit(2).truncationMode(.middle).help("归档名称")
                                }
                                Text(entryStatus(entry))
                                    .shelfType(.supporting).foregroundStyle(colors.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .modifier(ShelfCard(radius: ShelfMetrics.insetRadius))
                        }
                    }
                    .padding(13)
                }
            } else {
                ShelfEmptyState(title: "选择一条记录", symbol: "archivebox",
                                description: "在列表中选择一个批次以查看项目。")
            }
        }
    }

    private func canRestore(_ entry: ArchiveEntry) -> Bool {
        model.snapshot?.canRestore(entry) == true
    }

    private func entryStatus(_ entry: ArchiveEntry) -> String {
        if entry.isRestored { return "已恢复" }
        if entry.isTrashed { return "已移到废纸篓" }
        if entry.isTrashing { return "废纸篓移动结果待确认" }
        return canRestore(entry) ? "在归档中" : "当前位置不可用"
    }
}

private extension ArchiveBatch {
    var fileCount: Int { entries.count }
    var restoredCount: Int { entries.count(where: \.isRestored) }
}
