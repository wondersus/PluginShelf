import RackCore
import SwiftUI

struct ReceiptView: View {
    @Environment(Model.self) private var m
    @Environment(\.shelfColors) private var colors
    @State private var report = false

    var body: some View {
        Group {
            if m.scanningReceipts {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.regular)
                    ProgressLabel().shelfType(.body).foregroundStyle(colors.muted)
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
                        .frame(minWidth: 252, idealWidth: 268, maxWidth: 344)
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
        @Bindable var m = m
        let receipts = m.visibleReceipts
        return VStack(alignment: .leading, spacing: 8) {
            ShelfSearchField(text: $m.receiptQuery, prompt: "查找安装包", label: "查找安装收据",
                             shortcut: "⌘ F", focusRequest: $m.receiptSearchRequest)
                .padding(.horizontal, 11).padding(.top, 11)
            if receipts.isEmpty {
                ShelfEmptyState(title: m.receiptQuery.isEmpty ? "没有可显示的收据" : "没有匹配的收据", symbol: "doc.text.magnifyingglass")
            } else {
                let choice = Binding<Set<String>>(get: { m.visibleSelectedReceipt.map { [$0.id] } ?? [] },
                                                  set: { m.selectedPackage = $0.first })
                let column = ShelfTableColumn<Receipt>(id: "receipt", title: "安装收据", minWidth: 150, width: 240) { receipt in
                    let details = ["\(receipt.plugins.count) 个插件", receipt.version, receipt.date?.formatted(date: .numeric, time: .omitted)]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                    return ShelfTableCellContent(title: receipt.id, subtitle: details, tooltip: receipt.id, style: .identifier,
                                                 icon: ShelfTableIcon(name: "shippingbox", fill: colors.secondaryContainer,
                                                                      ink: colors.onSecondaryContainer), subtitleHelp: details)
                }
                ShelfNativeTable(rows: receipts, rowOrder: receipts, selection: choice, columns: [column],
                                 colors: colors, protectedPaths: [], label: "安装收据", rowHeight: 48,
                                 multipleSelection: false, menuItems: { _, receipt in
                    guard let receipt else { return [] }
                    return [.item("忽略这张收据", symbol: "eye.slash") { m.ignore(receipt.id, value: true) }]
                }, open: { _ in })
            }
        }.modifier(ShelfCard())
    }

    // A parked page keeps its geometry but should not observe progress ticks.
    private struct ProgressLabel: View {
        @Environment(Model.self) private var model
        var body: some View {
            if model.page == .receipts { Text(model.receiptProgress) }
        }
    }

    @ViewBuilder private var receiptDetail: some View {
        if let id = m.visibleSelectedReceipt?.id {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(id).shelfType(.title).foregroundStyle(colors.ink).textSelection(.enabled)
                        .accessibilityAddTraits(.isHeader)
                    Text("默认勾选插件。预设、设置与独立程序可逐项加入。")
                        .shelfType(.body).foregroundStyle(colors.muted)
                }
                List(m.details.candidates) { candidate in
                    let checked = m.packageSelection.contains(candidate.path)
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
                            Text(m.displayPath(candidate.path)).shelfType(.supporting)
                                .foregroundStyle(colors.rowInk(selected: checked, secondary: true))
                                .lineLimit(2).truncationMode(.middle).help(candidate.path)
                        }
                    }
                    .toggleStyle(.checkbox).disabled(m.locked(candidate.path)).padding(.vertical, 4)
                    .foregroundStyle(colors.rowInk(selected: checked))
                    .shelfCheckBackground(checked, colors: colors)
                }
                .shelfList()
                HStack {
                    ShelfMenu(title: "收据操作", symbol: "ellipsis.circle") {
                        [.action("文件明细", run: { report = true }),
                         .action("核查并移除收据…", run: { m.prepareForget() })]
                    }.fixedSize()
                    Spacer()
                    Button("预览 \(m.packageSelection.count) 项…", systemImage: "list.bullet.rectangle") { m.previewPackage() }
                        .buttonStyle(ShelfButtonStyle(.filled)).disabled(m.packageSelection.isEmpty)
                }
                .shelfActionBar()
            }
        } else {
            ShelfEmptyState(title: "选择一张安装收据", symbol: "doc.text",
                            description: "右侧会显示安装包可处理的文件。")
                .modifier(ShelfCard(toned: true))
        }
    }
}

struct HistoryView: View {
    @Environment(Model.self) private var m
    @Environment(\.shelfColors) private var colors
    let finder: Bool
    @State private var confirm = false

    private var batch: Batch? { m.history.first { $0.id == m.vaultSelectedBatch } ?? m.history.first }

    var body: some View {
        @Bindable var m = m
        if let batch {
            let ids = m.vaultSelectedEntries
            let restorableIDs = Set(batch.entries.filter { [.stored, .organized].contains($0.state) }.map(\.id))
            let allRestorableSelected = !restorableIDs.isEmpty && restorableIDs.isSubset(of: ids)
            let selectedRestorableIDs = ids.intersection(restorableIDs)
            VStack(alignment: .leading, spacing: ShelfMetrics.gap) {
                ShelfMenu(title: (batch.hostSession == nil ? "" : "宿主隐藏 · ") + batch.date.formatted(date: .abbreviated, time: .shortened) + " · \(batch.entries.count + (batch.hostSession?.extensions.count ?? 0)) 项",
                          symbol: "calendar") {
                    ShelfMenuItem.choices(m.history.map { entryBatch in
                        let prefix = entryBatch.hostSession == nil ? "" : "宿主隐藏 · "
                        let date = entryBatch.date.formatted(date: .abbreviated, time: .standard)
                        let count = entryBatch.entries.count + (entryBatch.hostSession?.extensions.count ?? 0)
                        return ("\(prefix)\(date) · \(count) 项", entryBatch.id)
                    }, selection: Binding(get: { batch.id }, set: {
                        m.vaultSelectedBatch = $0
                        m.vaultSelectedEntries = []
                    }))
                }
                .fixedSize()
                .accessibilityLabel("操作批次")

                List(selection: $m.vaultSelectedEntries) {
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

                if batch.hostSession == nil && restorableIDs.isEmpty {
                    completedActions(batch)
                } else {
                    HStack(spacing: 8) {
                        ShelfBadge(title: "已选 \(ids.intersection(batch.entries.map(\.id)).count) 项",
                                   fill: colors.primaryContainer, ink: colors.onPrimaryContainer)
                        Button(allRestorableSelected ? "取消全选" : "全选可恢复项") {
                            m.vaultSelectedEntries = allRestorableSelected ? [] : restorableIDs
                        }
                        .buttonStyle(ShelfButtonStyle(.quiet))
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
                    .shelfActionBar()
                }
            }
            .confirmationDialog("将选中的 \(stored(batch).count) 项移至 Finder 废纸篓？", isPresented: $confirm) {
                Button("移至废纸篓", role: .destructive) { m.finish(batch, ids: stored(batch), trash: true, finder: false) }
            } message: { Text("移入后无法从恢复区还原。部分插件会连同专属暂存文件夹一起移入废纸篓。") }
        } else {
            ShelfEmptyState(title: "恢复区是空的", symbol: "archivebox", description: "在插件库选择「停用或删除…」并停用插件，就可以在这里恢复原位。")
                .modifier(ShelfCard())
        }
    }

    private func completedActions(_ batch: Batch) -> some View {
        let trashed = batch.entries.filter { $0.state == .trashed }
        let paths = trashed.compactMap(\.trashPath)
        let restored = batch.entries.count { $0.state == .restored }
        return HStack(spacing: 8) {
            if !trashed.isEmpty {
                Label("已移至废纸篓 \(trashed.count) 项", systemImage: "trash")
                    .shelfType(.label).foregroundStyle(colors.muted)
            } else if restored > 0 {
                Label("已恢复原位 \(restored) 项", systemImage: "checkmark.circle")
                    .shelfType(.label).foregroundStyle(colors.muted)
            }
            Spacer()
            if !paths.isEmpty {
                Button("在废纸篓中显示") { m.reveal(paths) }
                    .buttonStyle(ShelfButtonStyle(.outlined))
            }
            Button("返回插件库", systemImage: "arrow.left") { m.page = .library }
                .buttonStyle(ShelfButtonStyle(.filled))
        }
        .shelfActionBar()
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
        let selected = m.vaultSelectedEntries.contains(entry.id)
        let secondary = colors.rowInk(selected: selected, secondary: true)
        return HStack(spacing: 11) {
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
        Set(batch.entries.filter { m.vaultSelectedEntries.contains($0.id) && $0.state == .stored }.map(\.id))
    }
}

struct SnapshotView: View {
    @Environment(Model.self) private var m
    @Environment(\.shelfColors) private var colors
    @State private var replace = false

    var body: some View {
        @Bindable var m = m
        let changes = m.preparedSnapshotDifferences
        VStack(alignment: .leading, spacing: ShelfMetrics.gap) {
            HStack(spacing: 8) {
                Button(m.baseline == nil ? "记录当前清单" : "更新基准…", systemImage: "camera") {
                    if m.baseline == nil { m.record() }
                    else { replace = true }
                }.buttonStyle(ShelfButtonStyle(.filled))
                Button("导出当前清单…", systemImage: "square.and.arrow.up") { m.export() }
                    .buttonStyle(ShelfButtonStyle(.tonal))
                Spacer(minLength: 0)
                if let base = m.baseline {
                    Text("基准 · " + base.date.formatted(date: .abbreviated, time: .shortened))
                        .shelfType(.label).foregroundStyle(colors.muted)
                        .lineLimit(1).help(base.date.formatted())
                }
            }
            .shelfGlassGroup()
            if m.baseline == nil {
                ShelfEmptyState(title: "先记录安装前的清单", symbol: "square.stack.3d.up",
                                description: "安装完成后按 ⌘R 刷新，即可查看变化。")
                    .modifier(ShelfCard())
            } else if let changes, !changes.isEmpty {
                Table(changes, selection: $m.snapshotSelectedPath) {
                    TableColumn("清单变化") { change in
                        changeRow(change).modifier(ShelfRowSelection(selected: m.snapshotSelectedPath == change.id))
                    }
                }
                .tableStyle(.inset)
                .tableColumnHeaders(.hidden)
                .alternatingRowBackgrounds(.disabled)
                .scrollContentBackground(.hidden)
                .accessibilityLabel("清单变化")
                .modifier(ShelfCard())
            } else if changes == nil {
                ProgressView("正在比较清单")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .modifier(ShelfCard())
            } else {
                ShelfEmptyState(title: "相对基准没有变化", symbol: "equal.circle")
                    .modifier(ShelfCard())
            }
        }
        .confirmationDialog("用当前扫描覆盖旧基准？", isPresented: $replace) {
            Button("更新基准") { m.record() }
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
            appearance = ("变更", "arrow.left.arrow.right", colors.primaryContainer, colors.onPrimaryContainer, "\(from) → \(to)")
        }
        let selected = m.snapshotSelectedPath == change.id
        return HStack(spacing: 11) {
            ShelfSymbol(name: appearance.icon, fill: appearance.fill, ink: appearance.ink)
            VStack(alignment: .leading, spacing: 4) {
                Text(URL(fileURLWithPath: change.path).lastPathComponent).shelfType(.body, weight: .medium)
                Text(m.displayPath(change.path)).shelfType(.supporting)
                    .foregroundStyle(colors.rowInk(selected: selected, secondary: true))
                    .help(change.path).textSelection(.enabled)
                if let version = appearance.version {
                    Text(version).shelfType(.label)
                        .foregroundStyle(colors.rowInk(selected: selected, secondary: true)).monospacedDigit()
                }
            }
            Spacer()
            ShelfBadge(title: appearance.title, fill: appearance.fill, ink: appearance.ink)
        }.padding(.vertical, 5)
    }
}
