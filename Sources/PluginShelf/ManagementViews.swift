import RackCore
import SwiftUI

struct ReceiptView: View {
    @EnvironmentObject private var m: Model
    @Environment(\.shelfColors) private var colors
    @State private var find = ""
    @State private var report = false

    var body: some View {
        Group {
            if m.scanningReceipts {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.regular)
                    Text(m.receiptProgress).shelfType(.body).foregroundStyle(colors.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(ShelfCard())
            } else if m.receipts.isEmpty {
                ShelfEmptyState(title: "没有识别到音频安装收据", symbol: "doc.text.magnifyingglass",
                                description: "拖放安装的插件可在插件库管理。")
                    .modifier(ShelfCard())
            } else {
                HSplitView {
                    receiptIndex
                        .frame(minWidth: 200, idealWidth: 268, maxWidth: 344)
                        .padding(.trailing, 5)
                    receiptDetail
                        .frame(minWidth: 285, maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.leading, 5)
                        .layoutPriority(1)
                }
            }
        }
        .onChange(of: m.selectedPackage) { _, id in m.showPackage(id) }
        .confirmationDialog("移除系统安装收据？", isPresented: Binding(
            get: { m.forgetConfirm != nil },
            set: { if !$0 { m.forgetConfirm = nil } }
        ), presenting: m.forgetConfirm) { receipt in
            Button("请求管理员授权", role: .destructive) { m.forget(receipt) }
        } message: { receipt in
            Text(receipt.id + "\n这会永久移除 Installer 对此包的登记。重新运行原安装器可以创建新的收据。")
        }
        .sheet(isPresented: $report) {
            TextReport(title: "安装包文件明细", lines: m.details.retained + m.details.files.map { "收据记录  " + $0 })
        }
    }

    private var receiptIndex: some View {
        let query = find.trimmingCharacters(in: .whitespacesAndNewlines)
        let receipts = m.receipts.filter {
            !m.ignored.contains($0.id) && $0.matchesSearch(query)
        }
        return VStack(alignment: .leading, spacing: 8) {
            ShelfSearchField(text: $find, prompt: "包标识或插件名", label: "查找安装收据")
                .padding(.horizontal, 11).padding(.top, 11)
            if receipts.isEmpty {
                ShelfEmptyState(title: query.isEmpty ? "没有可显示的收据" : "没有匹配的收据", symbol: "doc.text.magnifyingglass")
            } else {
                List(receipts, selection: $m.selectedPackage) { receipt in
                    let selected = m.selectedPackage == receipt.id
                    HStack(alignment: .top, spacing: 8) {
                        ShelfSymbol(name: "shippingbox", fill: colors.secondaryContainer,
                                    ink: colors.onSecondaryContainer, size: 28)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(receipt.id).shelfType(.label).lineLimit(2).help(receipt.id)
                            Text([receipt.version, receipt.date?.formatted(date: .numeric, time: .omitted),
                                  "\(receipt.plugins.count) 个插件"].compactMap { $0 }.filter { !$0.isEmpty }
                                .joined(separator: " · "))
                                .shelfType(.supporting).foregroundStyle(colors.rowInk(selected: selected, secondary: true))
                        }
                    }
                    .padding(.vertical, 4)
                    .modifier(ShelfRowSelection(selected: selected))
                    .tag(receipt.id)
                    .contextMenu { Button("忽略这张收据") { m.ignore(receipt.id, value: true) } }
                }
                .listStyle(.inset).scrollContentBackground(.hidden)
            }
        }
        .modifier(ShelfCard())
        .onChange(of: query) { _, _ in
            if let selected = m.selectedPackage, !receipts.contains(where: { $0.id == selected }) {
                m.selectedPackage = nil
            }
        }
    }

    @ViewBuilder private var receiptDetail: some View {
        if let id = m.selectedPackage {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(id).shelfType(.title).foregroundStyle(colors.ink).textSelection(.enabled)
                        .accessibilityAddTraits(.isHeader)
                    Text("默认勾选插件。预设、设置与独立程序可逐项加入。")
                        .shelfType(.body).foregroundStyle(colors.muted)
                }
                List(m.details.candidates) { candidate in
                    Toggle(isOn: Binding(
                        get: { m.packageSelection.contains(candidate.path) },
                        set: { value in
                            if value { m.packageSelection.insert(candidate.path) }
                            else { m.packageSelection.remove(candidate.path) }
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(candidate.role.rawValue + " · " + URL(fileURLWithPath: candidate.path).lastPathComponent)
                                .shelfType(.body, weight: .medium)
                            Text(m.displayPath(candidate.path)).shelfType(.supporting).foregroundStyle(ShelfRowSecondary())
                                .lineLimit(2).truncationMode(.middle).help(candidate.path)
                        }
                    }.toggleStyle(.checkbox).disabled(m.locked(candidate.path)).padding(.vertical, 4)
                }
                .shelfList()
                HStack {
                    ShelfMenu(title: "收据操作", symbol: "ellipsis.circle") {
                        Button("文件明细") { report = true }
                        Button("核查并移除收据…") { m.prepareForget() }
                    }.fixedSize()
                    Spacer()
                    Button("预览 \(m.packageSelection.count) 项…", systemImage: "list.bullet.rectangle") { m.previewPackage() }
                        .buttonStyle(ShelfButtonStyle(.filled)).disabled(m.packageSelection.isEmpty)
                }
            }
            .padding(16)
            .modifier(ShelfCard(toned: true))
        } else {
            ShelfEmptyState(title: "选择一张安装收据", symbol: "doc.text",
                            description: "右侧会显示安装包可处理的文件。")
                .modifier(ShelfCard(toned: true))
        }
    }
}

struct HistoryView: View {
    @EnvironmentObject private var m: Model
    @Environment(\.shelfColors) private var colors
    let finder: Bool
    @State private var batchID: UUID?
    @State private var ids = Set<UUID>()
    @State private var confirm = false

    private var batch: Batch? { m.history.first { $0.id == batchID } ?? m.history.first }

    var body: some View {
        let unreadableCount = m.historyWarnings.count
        let hasUnreadableRecords = unreadableCount > 0
        if let batch {
            let restorableIDs = Set(batch.entries.filter { [.stored, .organized].contains($0.state) }.map(\.id))
            let allRestorableSelected = !restorableIDs.isEmpty && restorableIDs.isSubset(of: ids)
            let selectedRestorableIDs = ids.intersection(restorableIDs)
            VStack(alignment: .leading, spacing: ShelfMetrics.gap) {
                ShelfMenu(title: (batch.hostSession == nil ? "" : "宿主隐藏 · ") + batch.date.formatted(date: .abbreviated, time: .shortened) + " · \(batch.entries.count + (batch.hostSession?.extensions.count ?? 0)) 项",
                          symbol: "calendar") {
                    Picker("操作批次", selection: Binding(get: { batch.id }, set: { batchID = $0; ids = [] })) {
                        ForEach(m.history) { entryBatch in
                            Text((entryBatch.hostSession == nil ? "" : "宿主隐藏 · ") + entryBatch.date.formatted(date: .abbreviated, time: .standard) + " · \(entryBatch.entries.count + (entryBatch.hostSession?.extensions.count ?? 0)) 项")
                                .tag(entryBatch.id)
                        }
                    }.pickerStyle(.inline)
                }
                .fixedSize()
                .accessibilityLabel("操作批次")

                if hasUnreadableRecords {
                    Label("有 \(unreadableCount) 个操作批次无法读取", systemImage: "exclamationmark.triangle")
                        .shelfType(.supporting).foregroundStyle(colors.error)
                }

                List(selection: $ids) {
                    ForEach(batch.entries) { entry in
                        historyRow(entry)
                            .tag(entry.id)
                            .contextMenu {
                                if entry.state == .organized, let path = entry.organizedPath {
                                    Button("查看整理后的位置") { m.reveal([path]) }
                                } else if entry.state == .stored {
                                    Button("查看暂存文件") { m.reveal([Vault(m.layout).payload(batch.id, entry).path]) }
                                } else if entry.state == .trashed, let path = entry.trashPath {
                                    Button("在废纸篓中显示") { m.reveal([path]) }
                                } else if entry.state == .restored {
                                    Button("查看已恢复文件") { m.reveal([entry.original]) }
                                }
                            }
                    }
                    if let session = batch.hostSession {
                        ForEach(Array(session.extensions.enumerated()), id: \.offset) { _, change in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("AUv3 · " + change.unit.id).shelfType(.label)
                                Text(change.unit.path).shelfType(.supporting).textSelection(.enabled)
                                Text(change.note.isEmpty ? extensionStatus(change.state) : change.note)
                                    .shelfType(.supporting).foregroundStyle(colors.muted)
                            }
                        }
                    }
                }
                .shelfList()

                HStack(spacing: 8) {
                    Text("已选 \(ids.intersection(batch.entries.map(\.id)).count) 项")
                        .shelfType(.label).foregroundStyle(colors.muted)
                    Button(allRestorableSelected ? "取消全选" : "全选可恢复项") {
                        ids = allRestorableSelected ? [] : restorableIDs
                    }
                    .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
                    .disabled(restorableIDs.isEmpty)
                    Spacer()
                    if batch.hostSession == nil {
                        Button("移至废纸篓…", systemImage: "trash") { confirm = true }
                            .buttonStyle(ShelfButtonStyle(.outlined)).disabled(stored(batch).isEmpty)
                    }
                    if batch.hostRecoveryCount > 0, m.hostBatch?.id == batch.id {
                        Button("恢复整批宿主可见", systemImage: "eye") { m.changeHostVisibility(restoring: true) }
                            .buttonStyle(ShelfButtonStyle(.outlined))
                    }
                    Button("恢复原位", systemImage: "arrow.uturn.backward") {
                        m.finish(batch, ids: selectedRestorableIDs, trash: false, finder: finder)
                    }
                    .buttonStyle(ShelfButtonStyle(.filled)).disabled(selectedRestorableIDs.isEmpty)
                }
                .padding(.leading, 14).padding(.trailing, 7).padding(.vertical, 6)
                .modifier(ShelfCard(toned: true))
            }
            .confirmationDialog("将选中的 \(stored(batch).count) 项移至 Finder 废纸篓？", isPresented: $confirm) {
                Button("移至废纸篓", role: .destructive) { m.finish(batch, ids: stored(batch), trash: true, finder: false) }
            } message: { Text("此后由 Finder 管理这些文件。清空废纸篓后才能释放磁盘空间。") }
        } else {
            ShelfEmptyState(title: hasUnreadableRecords ? "恢复记录无法读取" : "恢复区是空的",
                            symbol: hasUnreadableRecords ? "exclamationmark.triangle" : "archivebox",
                            description: hasUnreadableRecords ? "查看下方的扫描提示，了解需要核查的批次。" : "停用和目录整理记录会按批次显示。")
                .modifier(ShelfCard())
        }
    }

    private func extensionStatus(_ state: HostExtensionRecord.State) -> String {
        switch state {
        case .hidden: return "已停用"
        case .restored: return "已恢复原设置"
        case .pending: return "待核对系统设置"
        case .unchanged: return "保留原设置"
        }
    }

    private func historyRow(_ entry: Entry) -> some View {
        let tone = status(entry.state)
        let selected = ids.contains(entry.id)
        let secondary = colors.rowInk(selected: selected, secondary: true)
        return HStack(alignment: .top, spacing: 11) {
            ShelfSymbol(name: tone.symbol, fill: tone.fill, ink: tone.ink)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(URL(fileURLWithPath: entry.original).lastPathComponent)
                        .shelfType(.body, weight: .medium)
                    Spacer()
                    ShelfBadge(title: entry.state.rawValue, fill: tone.fill, ink: tone.ink)
                }
                Text(m.displayPath(entry.original)).shelfType(.supporting).foregroundStyle(secondary)
                    .help(entry.original).textSelection(.enabled)
                if let path = entry.organizedPath, entry.state == .organized {
                    Text("→ " + m.displayPath(path)).shelfType(.supporting).foregroundStyle(secondary)
                        .help(path).textSelection(.enabled)
                }
                if !entry.note.isEmpty {
                    Text(entry.note).shelfType(.supporting).foregroundStyle(colors.error).textSelection(.enabled)
                }
            }
        }
        .padding(.vertical, 5)
        .modifier(ShelfRowSelection(selected: selected))
    }

    private func status(_ state: Entry.State) -> (symbol: String, fill: Color, ink: Color) {
        switch state {
        case .stored: return ("pause.circle", colors.primaryContainer, colors.onPrimaryContainer)
        case .organized: return ("folder", colors.tertiaryContainer, colors.onTertiaryContainer)
        case .restored: return ("checkmark", colors.tertiaryContainer, colors.onTertiaryContainer)
        case .trashed: return ("trash", colors.secondaryContainer, colors.onSecondaryContainer)
        case .planned: return ("clock", colors.secondaryContainer, colors.onSecondaryContainer)
        case .failed, .missing: return ("exclamationmark", colors.errorContainer, colors.onErrorContainer)
        }
    }

    private func stored(_ batch: Batch) -> Set<UUID> {
        Set(batch.entries.filter { ids.contains($0.id) && $0.state == .stored }.map(\.id))
    }
}

struct SnapshotView: View {
    @EnvironmentObject private var m: Model
    @Environment(\.shelfColors) private var colors
    @State private var replace = false

    var body: some View {
        let changes = m.differences
        let unreadable = m.baselineReadError != nil
        let hasBaseline = m.baseline != nil || unreadable
        let replaceTitle = unreadable ? "替换基准" : "更新基准"
        VStack(alignment: .leading, spacing: ShelfMetrics.gap) {
            HStack(spacing: 8) {
                Button(hasBaseline ? replaceTitle + "…" : "记录当前清单", systemImage: "camera") {
                    if hasBaseline { replace = true }
                    else { m.record() }
                }
                .buttonStyle(ShelfButtonStyle(.filled))
                .disabled(!m.canRecordSnapshot)
                Button("导出当前清单…", systemImage: "square.and.arrow.up") { m.export() }
                    .buttonStyle(ShelfButtonStyle(.tonal))
                    .disabled(!m.canExportSnapshot)
                Spacer(minLength: 0)
                if let base = m.baseline {
                    Text("基准 · " + base.date.formatted(date: .abbreviated, time: .shortened))
                        .shelfType(.label).foregroundStyle(colors.muted)
                        .lineLimit(1).help(base.date.formatted())
                }
            }
            if !m.canExportSnapshot {
                ProgressView(m.busy ?? "正在扫描插件目录")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .modifier(ShelfCard())
            } else if !m.canRecordSnapshot {
                ShelfEmptyState(title: "插件清单扫描不完整", symbol: "exclamationmark.triangle",
                                description: "请查看扫描提示并刷新插件库，再对比或记录基准。当前扫描结果仍可导出。")
                    .modifier(ShelfCard())
            } else if let reason = m.baselineReadError {
                ShelfEmptyState(title: "基准清单无法读取", symbol: "exclamationmark.triangle",
                                description: reason + "\n可导出当前清单，或确认后以当前扫描替换基准。")
                    .modifier(ShelfCard())
            } else if m.baseline == nil {
                ShelfEmptyState(title: "先记录安装前的清单", symbol: "square.stack.3d.up",
                                description: "安装完成后按 ⌘R 刷新，即可查看变化。")
                    .modifier(ShelfCard())
            } else if changes.isEmpty {
                ShelfEmptyState(title: "相对基准没有变化", symbol: "equal.circle")
                    .modifier(ShelfCard())
            } else {
                let counts = changes.reduce(into: (added: 0, removed: 0, modified: 0)) { counts, change in
                    switch change.kind {
                    case .added: counts.added += 1
                    case .removed: counts.removed += 1
                    case .modified: counts.modified += 1
                    }
                }
                Text("新增 \(counts.added) · 移除 \(counts.removed) · 变更 \(counts.modified)")
                    .shelfType(.label).foregroundStyle(colors.muted).monospacedDigit()
                List(changes) { change in
                    changeRow(change)
                }.shelfList()
            }
        }
        .confirmationDialog(unreadable ? "用当前扫描替换无法读取的基准？" : "用当前扫描覆盖旧基准？",
                            isPresented: $replace, titleVisibility: .visible) {
            Button(replaceTitle, role: unreadable ? .destructive : nil) { m.record(replacingUnreadable: unreadable) }
                .disabled(!m.canRecordSnapshot)
            Button("取消", role: .cancel) {}
        }
    }

    private func changeRow(_ change: Snapshot.Change) -> some View {
        let appearance: (title: String, icon: String, fill: Color, ink: Color, version: String?)
        switch change.kind {
        case .added:
            appearance = ("新增", "plus", colors.tertiaryContainer, colors.onTertiaryContainer, nil)
        case .removed:
            appearance = ("移除", "minus", colors.secondaryContainer, colors.onSecondaryContainer, nil)
        case .modified(let from, let to):
            let version = from == to ? nil : "\(from) → \(to)"
            appearance = ("变更", "arrow.left.arrow.right", colors.primaryContainer, colors.onPrimaryContainer, version)
        }
        return HStack(alignment: .top, spacing: 11) {
            ShelfSymbol(name: appearance.icon, fill: appearance.fill, ink: appearance.ink)
            VStack(alignment: .leading, spacing: 4) {
                Text(URL(fileURLWithPath: change.path).lastPathComponent).shelfType(.body, weight: .medium)
                Text(m.displayPath(change.path)).shelfType(.supporting).foregroundStyle(colors.muted)
                    .help(change.path).textSelection(.enabled)
                if !change.fields.isEmpty {
                    let fields = change.fields.map(\.rawValue).joined(separator: "、")
                    let detail = [fields, appearance.version].compactMap { $0 }.joined(separator: " · ")
                    Text(detail).shelfType(.label).foregroundStyle(colors.muted).monospacedDigit()
                }
            }
            Spacer()
            ShelfBadge(title: appearance.title, fill: appearance.fill, ink: appearance.ink)
        }.padding(.vertical, 5)
    }
}
