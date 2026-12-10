import AppKit
import InstallerShelfCore
import InstallerShelfWorkflow
import SwiftUI

struct InstallerFilesView: View {
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.shelfColors) private var colors
    @AppStorage("showInstallerInspector") private var showInspector = true
    let page: ShelfPage

    var body: some View {
        let rows = model.visibleRows
        let selected = showInspector || page == .archive ? model.selectedItemID.flatMap { id in
            rows.first { $0.id == id }?.item
        } : nil
        GeometryReader { geometry in
            let inspectorWidth = min(272, max(202, geometry.size.width * 0.30))
            let inspectorSpace = showInspector ? inspectorWidth + ShelfMetrics.gap : 0
            VStack(alignment: .leading, spacing: ShelfMetrics.gap) {
                commandBar
                fileTable(rows, compact: geometry.size.width - inspectorSpace < 470)
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.trailing, inspectorSpace)
                    .overlay(alignment: .trailing) {
                        ShelfInspectorPresentation(isVisible: showInspector) {
                            InstallerFileInspector(item: showInspector ? selected : nil, page: page, compact: inspectorWidth < 240)
                                .frame(width: inspectorWidth)
                        }
                    }
                status
                InstallerFeedback()
                footer(resultCount: rows.count, selected: selected)
            }
        }
        .onChange(of: model.visibleFileIDs, initial: true) { _, ids in
            if model.selectedItemID.map(ids.contains) != true { model.selectedItemID = ids.first }
        }
    }

    private var commandBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ShelfSearchField(text: $model.query, prompt: "搜索安装包名称", label: "搜索安装包",
                                 shortcut: "⌘ F", focusRequest: $model.searchRequest)
                if model.format.category == .compressed { compressionMenu }
                if page == .inbox && model.format != .audioPlugins {
                    ShelfMenu(title: scopeTitle(model.scope), symbol: model.scope.symbol, active: model.scope != .ready) {
                        Picker("显示范围", selection: $model.scope) {
                            ForEach(ShelfScope.allCases) { scope in
                                Label(scopeTitle(scope), systemImage: scope.symbol).tag(scope)
                            }
                        }
                        .pickerStyle(.inline)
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
                if page == .inbox && model.scope == .ready && model.format != .audioPlugins {
                    let count = model.count(in: .review)
                    if count > 0 {
                        Button("待确认 \(count)", systemImage: "questionmark.circle") { model.scope = .review }
                            .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
                            .fixedSize()
                    }
                }
                ShelfMenu(title: model.order.rawValue, symbol: model.fileSort.order == .forward ? "arrow.up" : "arrow.down") {
                    Picker("排序", selection: $model.order) {
                        ForEach(ShelfOrder.allCases.filter { $0 != .checked || showsChecks }, id: \.self) { Text($0.rawValue) }
                    }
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
            Picker("压缩包格式", selection: $model.format) {
                Text("全部压缩格式").tag(ShelfFormat.compressed)
                ForEach(ShelfFormat.compressionFormats, id: \.self) { format in
                    Text(format.rawValue).tag(format)
                }
            }
            .pickerStyle(.inline)
        }
        .fixedSize()
        .accessibilityLabel("压缩包格式").accessibilityValue(all ? "全部压缩格式" : model.format.rawValue)
    }

    private func scopeTitle(_ scope: ShelfScope) -> String {
        if scope != .ready { return "\(scope.rawValue) · \(model.count(in: scope))" }
        return scope.rawValue
    }

    private func fileTable(_ rows: [InstallerFileRow], compact: Bool) -> some View {
        Table(rows, selection: $model.selectedItemID, sortOrder: $model.fileSort.tableSortOrder) {
            if showsChecks {
                TableColumn(Text("勾选").shelfType(.label), sortUsing: ShelfOrder.checked.comparator) { row in
                    let item = row.item
                    Toggle("归档 \(item.name)", isOn: Binding(get: { row.isChecked },
                        set: { model.setChecked($0, for: item) }))
                        .labelsHidden()
                        .toggleStyle(.checkbox)
                        .tint(colors.primary)
                        .accessibilityLabel("归档 \(item.name)")
                        .disabled(item.isRetained || selectionLocked)
                        .help(item.isRetained ? "已保留，可在详情中重新纳入整理" : model.isChecked(item) ? "取消勾选" : "勾选以归档")
                }
                .width(32)
            }
            TableColumn(Text("名称").shelfType(.label), sortUsing: ShelfOrder.name.comparator) { row in
                let item = row.item
                let style = colors.kind(item.kind)
                HStack(spacing: 9) {
                    ShelfSymbol(name: item.kind.symbol, fill: style.fill, ink: style.ink, size: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name).shelfType(.control)
                            .lineLimit(1).truncationMode(.middle)
                        let audio = model.audioResult(item, on: page)
                        if audio.verdict == .confirmed || audio.verdict == .possible {
                            let badge = audio.verdict == .confirmed ? "音频插件" : "疑似插件"
                            Label(model.format == .audioPlugins && item.isRetained ? badge + " · 已保留" : badge,
                                  systemImage: audio.verdict == .confirmed ? "waveform" : "questionmark.circle")
                                .shelfType(.supporting)
                                .foregroundStyle(colors.rowInk(selected: item.id == model.selectedItemID, secondary: true))
                                .help(([audio.verdict.rawValue] + audio.evidence.prefix(1)).joined(separator: " · "))
                        }
                    }
                }
                .task(id: AudioRequest(item: item.id, page: page, generation: model.audioGeneration)) {
                    await model.checkAudio(item, on: page)
                }
                .padding(.vertical, 2)
                .help(item.name)
                .modifier(ShelfRowSelection(selected: item.id == model.selectedItemID))
            }
            .width(min: 125, ideal: compact ? 175 : 325)
            TableColumn(Text("格式").shelfType(.label), sortUsing: ShelfOrder.format.comparator) { row in
                let item = row.item
                rowValue(item.format, item)
            }
            .width(min: 49, ideal: 60)
            if !compact {
                TableColumn(Text("大小").shelfType(.label), sortUsing: ShelfOrder.largest.comparator) { row in
                    let item = row.item
                    rowValue(item.displaySize, item)
                }
                .width(min: 57, ideal: 72)
                TableColumn(Text("修改日期").shelfType(.label), sortUsing: ShelfOrder.recent.comparator) { row in
                    let item = row.item
                    rowValue(item.displayDate, item)
                }
                .width(min: 80, ideal: 96)
            }
        }
        .tableStyle(.inset)
        .alternatingRowBackgrounds(.disabled)
        .scrollContentBackground(.hidden)
        .background {
            InstallerFileKeyboard { action, index in
                handleShortcut(action, at: index, in: rows)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .overlay {
            if rows.isEmpty { emptyState }
        }
        .modifier(ShelfCard())
        .contextMenu(forSelectionType: String.self) { ids in
            if let item = rows.first(where: { ids.contains($0.id) })?.item {
                Button("在 Finder 中显示") { model.reveal(item, on: page) }
                Button("复制文件") { copyInstallerFile(model.itemURL(item, on: page)) }
                Button("复制路径") { model.copyPath(item, on: page) }
                if page == .inbox {
                    Divider()
                    Button(item.isRetained ? "重新纳入" : model.retainAction) { model.toggleRetained(item) }
                        .disabled(model.busy != nil || model.snapshot?.journalWarning != nil)
                } else {
                    Divider()
                    if let origin = item.origin {
                        Button(model.restoreAction) { model.restore(batchID: origin.batchID, entryID: origin.entryID) }
                            .disabled(model.busy != nil || model.snapshot?.journalWarning != nil)
                    }
                    Button("移到废纸篓…", role: .destructive) { model.requestTrash([item], from: .archive) }
                        .disabled(!model.canTrash(from: .archive))
                }
            }
        } primaryAction: { ids in
            if let item = rows.first(where: { ids.contains($0.id) })?.item { model.reveal(item, on: page) }
        }
    }

    private func handleShortcut(_ action: InstallerFileKeyboard.Action, at index: Int, in rows: [InstallerFileRow]) -> Bool {
        guard model.page == page else { return false }
        if action == .checkAll {
            guard showsChecks else { return false }
            if !selectionLocked && model.visibleCheckedCount < model.visibleEligibleCount {
                model.toggleAll(model.visibleItems)
            }
            return true
        }
        if action == .toggleCheck && !showsChecks { return false }
        guard rows.indices.contains(index), rows[index].id == model.selectedItemID else { return true }
        let item = rows[index].item
        switch action {
        case .checkAll: break
        case .toggleCheck:
            if !selectionLocked && !item.isRetained { model.setChecked(!model.isChecked(item), for: item) }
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

    private func rowValue(_ value: String, _ item: InstallerItem) -> some View {
        Text(value).shelfType(.label).monospacedDigit().lineLimit(1)
            .foregroundStyle(colors.rowInk(selected: item.id == model.selectedItemID, secondary: true))
    }

    private var selectionLocked: Bool {
        model.busy != nil && (model.format != .audioPlugins || model.activeRecognition == nil)
    }

    private var showsChecks: Bool { page == .inbox && (model.format == .audioPlugins || model.scope != .kept) }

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
                    Button("查看识别结果") { model.startPluginRecognition() }
                        .buttonStyle(ShelfButtonStyle(.tonal, compact: true)).disabled(model.busy != nil)
                }
            }
        } else if !model.query.isEmpty || model.format != .all {
            VStack(spacing: 0) {
                ShelfEmptyState(title: "没有匹配的安装包", symbol: "magnifyingglass").frame(maxHeight: 120)
                Button("清除筛选") {
                    model.query = ""
                    model.format = .all
                }
                .buttonStyle(ShelfButtonStyle(.tonal, compact: true))
            }
        } else if page == .archive {
            ShelfEmptyState(title: "归档为空", symbol: "archivebox", description: "归档后的项目会显示在这里。")
        } else {
            let title = model.scope == .kept ? "暂无保留项目"
                : model.scope == .review ? "没有待确认项目" : "没有待归档的安装包"
            VStack(spacing: 0) {
                ShelfEmptyState(title: title, symbol: model.scope.symbol).frame(maxHeight: 123)
                if model.scope == .ready && model.count(in: .review) > 0 {
                    Button("查看待确认项目", systemImage: "questionmark.circle") { model.scope = .review }
                        .buttonStyle(ShelfButtonStyle(.tonal, compact: true))
                }
            }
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
        } else if model.format == .audioPlugins, let report = model.activeRecognition {
            HStack {
                ProgressView().controlSize(.small)
                Text("正在识别音频插件安装包").shelfType(.supporting)
                Button("停止识别") { model.stopPluginRecognition() }.buttonStyle(.link)
                    .disabled(report.phase == .stopping)
            }
        } else if page == .inbox && model.scope == .review && model.format != .audioPlugins {
            Label("核对识别依据后，手动勾选需要归档的项目。", systemImage: "info.circle")
                .shelfType(.supporting).foregroundStyle(colors.muted)
        }
    }

    private func footer(resultCount: Int, selected: InstallerItem?) -> some View {
        let checked = model.visibleCheckedCount
        let eligible = model.visibleEligibleCount
        return HStack(spacing: 8) {
            Text("\(resultCount) 项结果").shelfType(.label).foregroundStyle(colors.muted)
            if checked > 0 {
                ShelfBadge(title: "已勾选 \(checked)", fill: colors.roseContainer, ink: colors.onRoseContainer)
            }
            Spacer(minLength: 0)
            if page == .inbox {
                if let count = model.snapshot?.pendingDownloads, count > 0, model.scope == .ready, model.format != .audioPlugins {
                    Label("跳过 \(count) 项未完成下载", systemImage: "hourglass")
                        .shelfType(.supporting).foregroundStyle(colors.muted)
                        .lineLimit(1)
                }
                if eligible > 0 && (model.scope == .ready || model.format == .audioPlugins) {
                    Button(checked == eligible ? "取消全选" : "全选结果") { model.toggleAll(model.visibleItems) }
                        .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
                        .disabled(selectionLocked)
                        .help("只影响当前列表中的勾选项，按 ⌘A 全选可整理的结果")
                }
                if showsChecks {
                    Button("移到废纸篓…", systemImage: "trash") {
                        model.requestTrash(model.checkedItems, from: .downloads)
                    }
                    .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
                    .disabled(checked == 0 || !model.canTrash(from: .downloads))
                    .help("将当前勾选的安装包移到系统废纸篓")
                    Button(checked > 0 ? "归档 \(checked) 项" : "归档已勾选项", systemImage: "archivebox") {
                        model.archiveChecked()
                    }
                    .buttonStyle(ShelfButtonStyle(.filled))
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
        .padding(.leading, 14).padding(.trailing, 7).padding(.vertical, 6)
        .frame(minHeight: 50)
        .modifier(ShelfCard(toned: true))
    }
}

@MainActor
@discardableResult
func copyInstallerFile(_ url: URL, to pasteboard: NSPasteboard = .general) -> Bool {
    pasteboard.clearContents()
    return pasteboard.writeObjects([url as NSURL])
}

private struct InstallerFileKeyboard: NSViewRepresentable {
    enum Action {
        case checkAll, toggleCheck, reveal, copyFile, copyPath, trash

        init?(event: NSEvent) {
            let modifiers = event.modifierFlags.intersection([.command, .option, .shift, .control])
            switch (modifiers, event.charactersIgnoringModifiers?.lowercased()) {
            case (.command, "a"): self = .checkAll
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

    let invoke: (Action, Int) -> Bool

    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ anchor: Anchor, context: Context) { anchor.invoke = invoke }

    static func dismantleNSView(_ anchor: Anchor, coordinator: ()) { anchor.stopMonitoring() }

    final class Anchor: NSView {
        var invoke: ((Action, Int) -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.handle(event) == true ? nil : event
            }
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> Bool {
            // Only the installer file list owns these keys. Field editors and other tables keep their native bindings.
            guard let window, event.window === window, window.attachedSheet == nil,
                  !isHiddenOrHasHiddenAncestor, let action = Action(event: event),
                  let table = window.firstResponder as? NSTableView, table.isEnabled,
                  let scroll = table.enclosingScrollView, !table.isHiddenOrHasHiddenAncestor,
                  convert(bounds, to: nil).insetBy(dx: -2, dy: -2).contains(scroll.convert(scroll.bounds, to: nil))
            else { return false }
            return event.isARepeat || invoke?(action, table.selectedRow) == true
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
                        .padding(15)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ShelfEmptyState(title: "选择安装包", symbol: "archivebox", description: "在列表中选择一项以查看详情。")
            }
        }
    }

    private func details(_ item: InstallerItem) -> some View {
        let style = colors.kind(item.kind)
        return VStack(alignment: .leading, spacing: compact ? 9 : 13) {
            HStack(alignment: .top, spacing: 10) {
                ShelfSymbol(name: item.kind.symbol, fill: style.fill, ink: style.ink, size: compact ? 34 : 39)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name).shelfType(compact ? .title : .prominentTitle).foregroundStyle(colors.ink)
                        .lineLimit(3).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Text(item.kind == .compressed && item.format != "ISO" ? "\(item.format) 压缩包" : item.kind.title)
                        .shelfType(.body).foregroundStyle(colors.muted)
                }
            }
            if !compact || item.isRetained || item.needsReview {
                HStack(spacing: 5) {
                    if !compact {
                        ShelfBadge(title: item.format, fill: colors.panel, ink: colors.muted)
                    }
                    if item.isRetained {
                        ShelfBadge(title: "已保留", fill: colors.primaryContainer, ink: colors.onPrimaryContainer)
                    } else if item.needsReview {
                        ShelfBadge(title: "待确认", fill: colors.roseContainer, ink: colors.onRoseContainer)
                    }
                }
            }
            audioDetails(item)
            VStack(alignment: .leading, spacing: 9) {
                if page == .inbox { attribute("识别依据", item.matchText) }
                if let origin = item.origin {
                    attribute("归档日期", origin.date.formatted(date: .numeric, time: .omitted))
                    if origin.originalName != item.name { attribute("原名称", origin.originalName) }
                }
                if item.bytes != nil { attribute("大小", item.displaySize) }
                attribute("修改日期", item.displayDate)
            }
            .padding(11)
            .modifier(ShelfCard(radius: ShelfMetrics.insetRadius))

            Text(path(item))
                .shelfType(.data).foregroundStyle(colors.muted)
                .lineLimit(3).truncationMode(.middle)
                .textSelection(.enabled)
                .help(model.itemURL(item, on: page).path)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Button { model.reveal(item, on: page) } label: { actionLabel("Finder", symbol: "folder") }
                        .help("在 Finder 中显示").accessibilityLabel("在 Finder 中显示")
                    Button { model.copyPath(item, on: page) } label: { actionLabel("复制路径", symbol: "document.on.document") }
                }
                .buttonStyle(ShelfButtonStyle(.outlined, compact: true))
                if page == .inbox {
                    Button(item.isRetained ? "重新纳入" : model.retainAction, systemImage: item.isRetained ? "pin.slash" : "pin") {
                        model.toggleRetained(item)
                    }
                    .buttonStyle(ShelfButtonStyle(.tonal, compact: true))
                    .disabled(model.busy != nil || model.snapshot?.journalWarning != nil)
                } else if let origin = item.origin {
                    Button(model.restoreAction, systemImage: "arrow.uturn.backward") {
                        model.restore(batchID: origin.batchID, entryID: origin.entryID)
                    }
                    .buttonStyle(ShelfButtonStyle(.tonal, compact: true))
                    .disabled(model.busy != nil || model.snapshot?.journalWarning != nil)
                }
            }
        }
    }

    private func audioDetails(_ item: InstallerItem) -> some View {
        let audio = model.audioResult(item, on: page)
        let checking = model.isCheckingAudio(item, on: page)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "waveform")
                Text(checking ? "正在检查音频插件…" : audio.verdict.rawValue)
                    .accessibilityAddTraits(.isHeader)
            }
            .shelfType(.control).foregroundStyle(colors.ink)
            if !audio.formats.isEmpty {
                ShelfBadge(title: audio.formats.joined(separator: " · "),
                           fill: colors.secondaryContainer, ink: colors.onSecondaryContainer)
            }
            if !checking {
                ForEach(Array(audio.evidence.enumerated()), id: \.offset) { _, line in
                    Text(line).shelfType(.supporting).foregroundStyle(colors.muted)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            if item.isDiskImage || audio.hasEmbeddedDiskImage {
                Button(item.isDiskImage ? "检查映像内容" : "检查内部映像", systemImage: "opticaldisc") {
                    Task { await model.checkAudio(item, on: page, includingDiskImage: true) }
                }
                .buttonStyle(ShelfButtonStyle(.outlined, compact: true))
                .disabled(checking)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .modifier(ShelfCard(radius: ShelfMetrics.insetRadius))
        .task(id: AudioRequest(item: item.id, page: page, generation: model.audioGeneration)) {
            await model.checkAudio(item, on: page)
        }
    }

    @ViewBuilder
    private func actionLabel(_ title: String, symbol: String) -> some View {
        if compact { Text(title) }
        else { Label(title, systemImage: symbol) }
    }

    private func path(_ item: InstallerItem) -> String {
        let parent = page == .archive ? model.folderName + " / " + model.locations.archive.lastPathComponent : model.folderName
        return parent + " / " + item.name
    }

    private func attribute(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).foregroundStyle(colors.muted).fixedSize()
            Spacer(minLength: 0)
            Text(value).foregroundStyle(colors.ink).multilineTextAlignment(.trailing)
                .textSelection(.enabled).lineLimit(3)
        }
        .shelfType(.label)
    }
}

struct InstallerInspectorPanel<Content: View>: View {
    @Environment(\.shelfColors) private var colors
    let title: String
    let symbol: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label(title, systemImage: symbol)
                .shelfType(.label).foregroundStyle(colors.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 16)
                .frame(height: 42)
            Rectangle().fill(colors.divider).frame(height: ShelfMetrics.borderWidth).accessibilityHidden(true)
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
        case .compressed: return "压缩包或映像"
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
