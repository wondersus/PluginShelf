import AppKit
import InstallerShelfCore
import InstallerShelfWorkflow
import SwiftUI

struct InstallerFilesView: View {
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.shelfColors) private var colors
    @AppStorage(ShelfPreference.installerInspector) private var showInspector = true
    @ScaledMetric(relativeTo: .body) private var scaledRowHeight: CGFloat = 44
    let page: ShelfPage

    var body: some View {
        let rows = model.visibleRows
        let order = RowOrder(page: page, generation: model.audioGeneration, ids: model.visibleFileIDs)
        let content = RowContent(revision: model.fileContentRevision, scope: model.scope,
                                 audio: model.format == .audioPlugins, locked: model.checksLocked)
        // Track the cursor even when the inspector is hidden. A keyboard or
        // programmatic selection still has to reach the native table.
        let selectedID = model.selectedItemID
        let selected = showInspector || page == .archive ? selectedID.flatMap { id in
            order.ids.firstIndex(of: id).map { rows[$0].item }
        } : nil
        GeometryReader { geometry in
            let inspectorWidth = min(272, max(202, geometry.size.width * 0.30))
            let inspectorSpace = showInspector ? inspectorWidth + ShelfMetrics.gap : 0
            VStack(alignment: .leading, spacing: ShelfMetrics.gap) {
                commandBar.shelfGlassGroup()
                fileTable(rows, order: order, content: content, compact: geometry.size.width - inspectorSpace < 470)
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.trailing, inspectorSpace)
                    .overlay(alignment: .trailing) {
                        ShelfInspectorPresentation(isVisible: showInspector) {
                            InstallerFileInspector(item: showInspector ? selected : nil, page: page, compact: inspectorWidth < 240)
                                .frame(width: inspectorWidth)
                        }
                    }
                    .overlay(alignment: .bottom) { InstallerFeedback() }
                status
                footer(resultCount: rows.count, selected: selected)
            }
        }
        .onChange(of: order, initial: true) { old, next in
            guard next.page == model.page else { return }
            if old.generation != next.generation, old.page == next.page, old.ids == next.ids { return }
            if model.selectedItemID.map(next.ids.contains) != true { model.selectedItemID = next.ids.first }
        }
    }

    private var commandBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ShelfSearchField(text: $model.query, prompt: "搜索安装包名称", label: "搜索安装包",
                                 shortcut: "⌘ F", focusRequest: $model.searchRequest)
                if model.format.category == .compressed { compressionMenu }
                if page == .inbox && model.format != .audioPlugins {
                    let count = model.count(in: .review)
                    if model.scope == .pending && model.format == .all && count > 0 && model.count(in: .ready) > 0 {
                        Button("待确认 \(count)", systemImage: "questionmark.circle") { model.scope = .review }
                            .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
                            .fixedSize()
                    }
                    ShelfMenu(title: model.scope.rawValue, symbol: model.scope.symbol, active: model.scope != .pending) {
                        ShelfScope.allCases.map { scope in
                            .action("\(scope.rawValue) · \(model.count(in: scope))", symbol: scope.symbol, selected: scope == model.scope,
                                    run: { model.scope = scope })
                        }
                    }
                    .fixedSize()
                    .accessibilityLabel("显示范围").accessibilityValue(model.scope.rawValue)
                }
                Button(showInspector ? "隐藏详情" : "显示详情", systemImage: "sidebar.trailing") {
                    showInspector.toggle()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(ShelfButtonStyle(showInspector ? .tonal : .outlined, compact: true, iconOnly: true))
                .help(showInspector ? "隐藏详情" : "显示详情")
            }

            HStack(spacing: 8) {
                let category = Binding(get: { model.format.category }, set: model.chooseCategory)
                ShelfAdaptiveChoices(selection: category, label: "安装包分类",
                                     choices: ShelfFormat.categories.map { ($0.rawValue, $0) }, pinned: .audioPlugins)
                ShelfMenu(title: model.order.rawValue, symbol: model.fileSort.order == .forward ? "arrow.up" : "arrow.down") {
                    ShelfMenuItem.choices(ShelfOrder.allCases.filter { $0 != .checked || showsChecks }
                        .map { ($0.rawValue, $0) }, selection: $model.order)
                }
                .fixedSize()
                .accessibilityLabel("排序").accessibilityValue(model.order.rawValue)
            }
        }
    }

    private var compressionMenu: some View {
        let all = model.format == .compressed
        return ShelfMenu(title: all ? "全部压缩格式" : model.format.rawValue,
                         symbol: "doc.zipper", active: !all) {
            ShelfMenuItem.choices([("全部压缩格式", .compressed)] + ShelfFormat.compressionFormats
                .map { ($0.rawValue, $0) }, selection: $model.format)
        }
        .fixedSize()
        .accessibilityLabel("压缩包格式").accessibilityValue(all ? "全部压缩格式" : model.format.rawValue)
    }

    private struct RowOrder: Equatable {
        let page: ShelfPage
        let generation: Int
        let ids: [String]
    }

    private struct RowContent: Hashable {
        let revision: UInt
        let scope: ShelfScope
        let audio: Bool
        let locked: Bool
    }

    private func nameCell(_ item: InstallerItem) -> ShelfTableCellContent {
        let audio = model.audioResult(item, on: page)
        let review = page == .inbox && model.scope == .pending && model.format != .audioPlugins && item.needsReview
        let style = colors.kind(item.kind)
        var content = ShelfTableCellContent(title: item.name, tooltip: item.name, style: .filename,
                                            icon: ShelfTableIcon(name: item.kind.symbol, fill: style.fill, ink: style.ink))
        if audio.verdict == .confirmed || audio.verdict == .possible {
            let badge = audio.verdict == .confirmed ? "音频插件" : "疑似插件"
            content.subtitle = badge + (item.isRetained ? " · 已保留" : review ? " · 待确认" : "")
            content.subtitleSymbol = audio.verdict == .confirmed ? "waveform" : "questionmark.circle"
            content.subtitleHelp = ([audio.verdict.rawValue] + audio.evidence.prefix(1)).joined(separator: " · ")
        } else if review {
            content.subtitle = "待确认"
            content.subtitleSymbol = ShelfScope.review.symbol
        }
        return content
    }

    private func fileTable(_ rows: [InstallerFileRow], order: RowOrder, content: RowContent, compact: Bool) -> some View {
        let selected = Binding<Set<String>>(get: { model.selectedItemID.map { [$0] } ?? [] },
                                            set: { model.selectedItemID = $0.first })
        let columns: [ShelfTableColumn<InstallerFileRow>] = [
            ShelfTableColumn(id: "checked", title: "勾选", minWidth: 32, width: 32,
                             sort: ShelfOrder.checked.comparator, hidden: !showsChecks, checkbox: true) { row in
                let item = row.item
                let help = item.isRetained ? "已保留，可在详情中重新纳入整理" : row.isChecked ? "取消勾选" : "勾选以归档"
                return ShelfTableCellContent(title: "归档 \(item.name)", tooltip: help,
                                             check: ShelfTableCheck(checked: row.isChecked, enabled: !item.isRetained && !model.checksLocked) {
                    model.setChecked($0, for: item)
                })
            },
            ShelfTableColumn(id: "name", title: "名称", minWidth: 125, width: compact ? 175 : 325,
                             sort: ShelfOrder.name.comparator) { nameCell($0.item) },
            ShelfTableColumn(id: "format", title: "格式", minWidth: 49, width: 60,
                             sort: ShelfOrder.format.comparator, refreshesWithContent: false) {
                ShelfTableCellContent(title: $0.item.format, secondary: true)
            },
            ShelfTableColumn(id: "size", title: "大小", minWidth: 57, width: 72,
                             sort: ShelfOrder.largest.comparator, hidden: compact, refreshesWithContent: false) {
                ShelfTableCellContent(title: $0.item.displaySize, style: .numeric, secondary: true)
            },
            ShelfTableColumn(id: "date", title: "修改日期", minWidth: 80, width: 96,
                             sort: ShelfOrder.recent.comparator, hidden: compact, refreshesWithContent: false) {
                ShelfTableCellContent(title: $0.item.displayDate, style: .numeric, secondary: true)
            }
        ]
        return ShelfNativeTable(rows: rows, rowOrder: order, selection: selected, sort: $model.fileSort,
                                columns: columns.filter { !$0.checkbox || !$0.hidden }, colors: colors, protectedPaths: [], contentRevision: content,
                                label: page == .inbox ? "待整理安装包" : "已归档安装包", rowHeight: max(44, scaledRowHeight),
                                multipleSelection: false, selectAllChecks: selectAllChecks, keyAction: { event, index in
            guard let action = FileKey(event: event) else { return false }
            return event.isARepeat || handleShortcut(action, at: index, in: rows)
        }, onDisplay: { row in
            model.inspectVisibleRow(row.item, on: page)
        }, menuItems: { _, row in
            guard let row else { return [] }
            return actions(for: row.item)
        }) { ids in
            if let item = rows.first(where: { ids.contains($0.id) })?.item { model.reveal(item, on: page) }
        }
        .overlay { if rows.isEmpty { emptyState } }
        .modifier(ShelfCard())
    }

    private func actions(for item: InstallerItem) -> [ShelfTableAction] {
        var actions: [ShelfTableAction] = [
            .item("在 Finder 中显示", symbol: "folder") { model.reveal(item, on: page) },
            .item("复制文件", symbol: "doc.on.doc") { copyInstallerFile(model.itemURL(item, on: page)) },
            .item("复制路径", symbol: "link") { model.copyPath(item, on: page) },
            .separator
        ]
        let canMove = model.busy == nil && model.snapshot?.journalWarning == nil
        if page == .inbox {
            actions.append(.item(item.isRetained ? "重新纳入" : model.retainAction, symbol: "tray", enabled: canMove) {
                model.toggleRetained(item)
            })
        } else {
            if let origin = item.origin {
                actions.append(.item(model.restoreAction, symbol: "arrow.uturn.backward", enabled: canMove) {
                    model.restore(batchID: origin.batchID, entryID: origin.entryID)
                })
            }
            actions.append(.item("移到废纸篓…", symbol: "trash", enabled: model.canTrash(from: .archive)) {
                model.requestTrash([item], from: .archive)
            })
        }
        return actions
    }

    private func handleShortcut(_ action: FileKey, at index: Int, in rows: [InstallerFileRow]) -> Bool {
        guard model.page == page else { return false }
        if action == .toggleCheck && !showsChecks { return false }
        guard rows.indices.contains(index), rows[index].id == model.selectedItemID else { return true }
        let item = rows[index].item
        switch action {
        case .toggleCheck:
            if !model.checksLocked && !item.isRetained { model.setChecked(!model.isChecked(item), for: item) }
        case .reveal:
            model.reveal(item, on: page)
        case .copyFile:
            copyInstallerFile(model.itemURL(item, on: page))
        case .copyPath:
            model.copyPath(item, on: page)
        case .trash:
            if !item.isRetained { model.requestTrash([item], from: page == .archive ? .archive : .downloads) }
        }
        return true
    }

    private var showsChecks: Bool { page == .inbox && (model.format == .audioPlugins || model.scope != .kept) }

    private var selectAllChecks: (() -> Void)? {
        guard showsChecks, !model.checksLocked, model.visibleCheckAction != nil else { return nil }
        return {
            guard model.page == page else { return }
            model.checkVisible(.selectAll)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.snapshot == nil {
            ProgressView("正在扫描「\(model.folderName)」")
        } else if model.format == .audioPlugins && model.query.isEmpty {
            if model.activeRecognition != nil {
                ProgressView("正在识别音频插件安装包…")
            } else {
                VStack(spacing: 0) {
                    ShelfEmptyState(title: "没有已确认的音频插件安装包", symbol: "waveform",
                                    description: "疑似项目可在识别结果中查看和勾选。").frame(maxHeight: 135)
                    Button("查看识别结果") { model.showPluginRecognition() }
                        .buttonStyle(ShelfButtonStyle(.tonal, compact: true)).disabled(model.busy != nil)
                }
            }
        } else if page == .inbox && model.format != .audioPlugins && model.scope != .pending && model.count(in: .pending) > 0 {
            VStack(spacing: 0) {
                ShelfEmptyState(title: "没有「\(model.scope.rawValue)」项目", symbol: model.scope.symbol).frame(maxHeight: 120)
                Button("显示全部待整理项目") { model.scope = .pending }
                    .buttonStyle(ShelfButtonStyle(.tonal, compact: true))
            }
        } else if page == .inbox && model.format != .audioPlugins && model.count(in: .kept) > 0 {
            VStack(spacing: 0) {
                ShelfEmptyState(title: "匹配的项目都已保留", symbol: "pin").frame(maxHeight: 120)
                Button("查看已保留项目") { model.scope = .kept }
                    .buttonStyle(ShelfButtonStyle(.tonal, compact: true))
            }
        } else if !model.query.isEmpty || model.format != .all || model.excludesAudioPlugins || (page == .inbox && model.scope != .pending) {
            VStack(spacing: 0) {
                ShelfEmptyState(title: "没有匹配的安装包", symbol: "magnifyingglass").frame(maxHeight: 120)
                Button("清除筛选", action: model.clearFilters)
                    .buttonStyle(ShelfButtonStyle(.tonal, compact: true))
            }
        } else if page == .archive {
            ShelfEmptyState(title: "归档为空", symbol: "archivebox", description: "归档后的项目会显示在这里。")
        } else {
            ShelfEmptyState(title: "没有待整理的安装包", symbol: "tray")
        }
    }

    @ViewBuilder
    private var status: some View {
        if let warning = model.snapshot?.journalWarning {
            Button("整理记录无法读取", systemImage: "exclamationmark.triangle") {
                model.showIssues("整理记录无法读取", message: warning)
            }
            .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
        } else if case .unavailable(let message)? = model.snapshot?.availability {
            Button("归档文件夹不可用", systemImage: "exclamationmark.triangle") {
                model.showIssues("归档文件夹不可用", message: message)
            }
            .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
        } else if model.format == .audioPlugins || model.excludesAudioPlugins, let report = model.activeRecognition {
            HStack {
                ProgressView().controlSize(.small)
                Text("正在识别音频插件安装包").shelfType(.supporting)
                Button("停止识别") { model.stopPluginRecognition() }.buttonStyle(.link)
                    .disabled(report.phase == .stopping)
            }
        }
    }

    private func footer(resultCount: Int, selected: InstallerItem?) -> some View {
        let checked = model.visibleCheckedCount
        return HStack(spacing: 8) {
            resultSummary(total: resultCount, checked: checked)
            Spacer(minLength: 0)
            if page == .inbox {
                if let count = model.snapshot?.pendingDownloads, count > 0, model.scope == .pending, model.format == .all {
                    ViewThatFits(in: .horizontal) {
                        Label("跳过 \(count) 项未完成下载", systemImage: "hourglass").fixedSize()
                        Label("\(count)", systemImage: "hourglass").fixedSize()
                        Image(systemName: "hourglass")
                    }
                    .shelfType(.supporting).foregroundStyle(colors.muted)
                    .layoutPriority(-1)
                    .accessibilityLabel("跳过 \(count) 项未完成下载")
                    .help("跳过 \(count) 项未完成下载")
                }
                if showsChecks {
                    checkButtons
                    Button("移到废纸篓…", systemImage: "trash") {
                        model.requestTrash(model.checkedItems, from: .downloads)
                    }
                    .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
                    .fixedSize()
                    .disabled(checked == 0 || !model.canTrash(from: .downloads))
                    .help("将当前勾选的安装包移到系统废纸篓")
                    Button(checked > 0 ? "归档 \(checked) 项" : "归档已勾选项", systemImage: "archivebox") {
                        model.archiveChecked()
                    }
                    .buttonStyle(ShelfButtonStyle(.filled))
                    .fixedSize()
                    .disabled(checked == 0 || !model.canArchive)
                    .help("移动到「\(model.folderName)」里的「\(model.locations.archive.lastPathComponent)」（⇧⌘A）")
                }
            } else if page == .archive {
                Button("移到废纸篓…", systemImage: "trash") {
                    if let selected { model.requestTrash([selected], from: .archive) }
                }
                .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
                .disabled(selected == nil || !model.canTrash(from: .archive))
                .help("将选中的归档项目移到系统废纸篓")
            }
        }
        .shelfActionBar()
    }

    @ViewBuilder private func resultSummary(total: Int, checked: Int) -> some View {
        let results = Text("\(total) 项结果").shelfType(.label).foregroundStyle(colors.muted)
        if checked > 0 {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    results
                    ShelfBadge(title: "已勾选 \(checked)", fill: colors.primaryContainer, ink: colors.onPrimaryContainer)
                }
                .fixedSize()
                ShelfBadge(title: "\(checked) / \(total)", fill: colors.primaryContainer, ink: colors.onPrimaryContainer)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(total) 项结果，已勾选 \(checked) 项")
            .help("\(total) 项结果，已勾选 \(checked) 项")
        } else {
            results.lineLimit(1)
        }
    }

    @ViewBuilder private var checkButtons: some View {
        let action = model.visibleCheckAction
        Group {
            if model.canIncludeReview {
                Button("全选（含待确认）") { model.checkVisible(.includeReview) }
                    .help("勾选当前筛选结果，包括待确认项，不会移动文件")
            }
            Button(action?.title ?? "全选结果") { model.checkVisible(.toggle) }
                .disabled(action == nil)
                .help(action?.hint ?? "没有可勾选的结果")
        }
        .fixedSize()
        .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
        .disabled(model.checksLocked)
    }
}

private extension InstallerCheckAction {
    var title: String {
        switch self {
        case .selectAll: "全选结果"
        case .selectReady: "全选可归档项"
        case .selectReview: "全选待确认项"
        case .clear: "取消全选"
        }
    }

    var hint: String {
        switch self {
        case .clear: "清除当前列表的勾选，保留筛选外的勾选"
        case .selectReady: "⌘A 只补选可归档项，保留手动勾选的待确认项"
        case .selectAll, .selectReview: "⌘A 勾选当前筛选结果，不会移动文件"
        }
    }
}

@MainActor
@discardableResult
func copyInstallerFile(_ url: URL, to pasteboard: NSPasteboard = .general) -> Bool {
    pasteboard.clearContents()
    return pasteboard.writeObjects([url as NSURL])
}

private enum FileKey {
    case toggleCheck, reveal, copyFile, copyPath, trash

    init?(event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .shift, .control])
        switch (modifiers, event.charactersIgnoringModifiers?.lowercased()) {
        case ([], " "): self = .toggleCheck
        case ([], "\r"), ([], "\u{3}"): self = .reveal
        case (.command, "c"): self = .copyFile
        case ([.command, .option], "c"): self = .copyPath
        case (.command, "\u{7f}"): self = .trash
        default:
            guard modifiers == .command, event.specialKey == .downArrow else { return nil }
            self = .reveal
        }
    }
}

private struct AudioRequest: Hashable {
    let item: String
    let page: ShelfPage
    let generation: Int
}

private struct InstallerFileInspector: View {
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.shelfColors) private var colors
    let item: InstallerItem?
    let page: ShelfPage
    let compact: Bool

    var body: some View {
        InstallerInspectorPanel(title: "项目详情", symbol: "sidebar.trailing") {
            if let item {
                ScrollView {
                    details(item)
                        .padding(.horizontal, compact ? 12 : 16)
                        .padding(.vertical, compact ? 8 : 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ShelfEmptyState(title: "选择安装包", symbol: "archivebox", description: "在列表中选择一项以查看详情。")
            }
        }
    }

    private func details(_ item: InstallerItem) -> some View {
        let style = colors.kind(item.kind)
        let kind = item.kind.title
        let subtitle = item.format.isEmpty ? kind : "\(kind) · \(item.format)"
        return VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            ShelfInspectorIdentity(name: item.name, subtitle: subtitle, symbol: item.kind.symbol,
                                   fill: style.fill, ink: style.ink, compact: compact)
            if item.isRetained {
                ShelfBadge(title: "已保留", fill: colors.primaryContainer, ink: colors.onPrimaryContainer)
            } else if item.needsReview {
                ShelfBadge(title: "待确认", fill: colors.roseContainer, ink: colors.onRoseContainer)
            }
            audioDetails(item)
            VStack(alignment: .leading, spacing: 6) {
                if page == .inbox { ShelfInspectorField("识别依据", item.matchText) }
                if let origin = item.origin {
                    ShelfInspectorField("归档日期", origin.date.formatted(date: .numeric, time: .omitted))
                    if origin.originalName != item.name { ShelfInspectorField("原名称", origin.originalName) }
                }
                if item.bytes != nil { ShelfInspectorField("大小", item.displaySize) }
                ShelfInspectorField("修改日期", item.displayDate)
            }
            ShelfInspectorReference(symbol: "folder", title: "安装包路径", value: path(item),
                                    fullValue: model.itemURL(item, on: page).path)

            VStack(spacing: 8) {
                ShelfInspectorFileActions(compact: compact, reveal: { model.reveal(item, on: page) },
                                          copy: { model.copyPath(item, on: page) })
                if page == .inbox {
                    Button {
                        model.toggleRetained(item)
                    } label: {
                        ShelfInspectorActionLabel(title: item.isRetained ? "重新纳入" : model.retainAction,
                                                  symbol: item.isRetained ? "pin.slash" : "pin", compact: false)
                    }
                    .buttonStyle(ShelfButtonStyle(.tonal, compact: true))
                    .disabled(model.busy != nil || model.snapshot?.journalWarning != nil)
                } else if let origin = item.origin {
                    Button {
                        model.restore(batchID: origin.batchID, entryID: origin.entryID)
                    } label: {
                        ShelfInspectorActionLabel(title: model.restoreAction, symbol: "arrow.uturn.backward", compact: false)
                    }
                    .buttonStyle(ShelfButtonStyle(.tonal, compact: true))
                    .disabled(model.busy != nil || model.snapshot?.journalWarning != nil)
                }
            }
            .shelfGlassGroup()
        }
    }

    private func audioDetails(_ item: InstallerItem) -> some View {
        let audio = model.audioResult(item, on: page)
        let checking = model.isCheckingAudio(item, on: page)
        let header = HStack(spacing: 6) {
            Image(systemName: "waveform").foregroundStyle(colors.primary).accessibilityHidden(true)
            Text(checking ? "正在检查音频插件…" : audio.verdict.rawValue)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        .shelfType(compact ? .label : .control).foregroundStyle(colors.ink)
        return VStack(alignment: .leading, spacing: compact ? 4 : 6) {
            if audio.formats.isEmpty {
                header
            } else {
                let formats = ShelfBadge(title: audio.formats.joined(separator: " · "),
                                         fill: colors.secondaryContainer, ink: colors.onSecondaryContainer)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { header; formats }.fixedSize()
                    VStack(alignment: .leading, spacing: 6) { header; formats }
                }
            }
            if !checking {
                ForEach(Array(audio.evidence.enumerated()), id: \.offset) { _, line in
                    Text(line).shelfType(.supporting).foregroundStyle(colors.muted)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            if item.isDiskImage || audio.hasEmbeddedDiskImage {
                let title = item.isDiskImage ? "检查映像内容" : "检查内部映像"
                let scanning = model.activeRecognition != nil
                Button(scanning ? "正在批量识别…" : title, systemImage: "opticaldisc") {
                    Task { await model.checkAudio(item, on: page, includingDiskImage: true) }
                }
                .buttonStyle(ShelfButtonStyle(.outlined, compact: true))
                .disabled(checking || scanning)
                .help(scanning ? "批量识别已包含映像检查，可在上方查看识别进度。" : "只读检查映像内的插件和安装包")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(compact ? 8 : 10)
        .modifier(ShelfCard(radius: ShelfMetrics.insetRadius))
        .task(id: AudioRequest(item: item.id, page: page, generation: model.audioGeneration)) {
            await model.checkAudio(item, on: page)
        }
    }

    private func path(_ item: InstallerItem) -> String {
        let parent = page == .archive ? model.folderName + " / " + model.locations.archive.lastPathComponent : model.folderName
        return parent + " / " + item.name
    }
}

struct InstallerInspectorPanel<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ShelfInspectorHeading(title: title, symbol: symbol)
                .padding(.horizontal, 16)
                .frame(height: 44)
            ShelfInspectorDivider().padding(.horizontal, 16)
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(ShelfCard(toned: true))
    }
}

private extension InstallerKind {
    var title: String {
        switch self {
        case .diskImage: return "磁盘映像"
        case .package: return "安装程序包"
        case .folder: return "安装文件夹"
        case .application: return "macOS 应用"
        case .pluginBundle: return "音频插件包"
        case .compressed: return "压缩包"
        case .other: return "文件"
        }
    }

    var symbol: String {
        switch self {
        case .diskImage: return "opticaldisc"
        case .package: return "shippingbox"
        case .folder: return "folder"
        case .application: return "app"
        case .pluginBundle: return "waveform"
        case .compressed: return "doc.zipper"
        case .other: return "doc"
        }
    }
}

private extension InstallerItem {
    var displayDate: String { modified.formatted(date: .numeric, time: .omitted) }
    var displaySize: String {
        bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
    }
    var matchText: String {
        switch reason {
        case .containsInstaller(let path, _): return "包含 " + path
        case .fileExtension: return "." + format.lowercased()
        case .reviewArchive: return "." + format.lowercased() + "，请确认内容"
        case .reviewPluginBundle: return "可手动安装的插件包"
        case .existingArchiveItem: return "已归档"
        }
    }
}

private extension ShelfColors {
    func kind(_ kind: InstallerKind) -> (fill: Color, ink: Color) {
        switch kind {
        case .diskImage, .application, .pluginBundle: return (secondaryContainer, onSecondaryContainer)
        case .package, .folder: return (primaryContainer, onPrimaryContainer)
        case .compressed: return (roseContainer, onRoseContainer)
        case .other: return (containerHigh, muted)
        }
    }
}
