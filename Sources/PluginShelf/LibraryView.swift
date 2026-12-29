import AppKit
import RackCore
import SwiftUI

struct LibraryView: View {
    @Environment(Model.self) private var m
    @Environment(\.shelfColors) private var colors
    @AppStorage(ShelfPreference.libraryInspector) private var showInspector = true
    @State private var editItem: CatalogItem?
    @State private var familyItem: CatalogItem?
    @State private var saveSearch = false
    @State private var searchHelp = false
    @State private var groupTargets = Set<String>()
    @State private var groupPrompt = false
    @State private var layout = LayoutMode()

    var body: some View {
        let catalog = m.catalogIndex
        let results = m.catalogResults
        let tokens = filterTokens(in: catalog)
        let table = catalogTable(results, catalog: catalog, compact: layout.compactTable, narrow: layout.narrowTable)
        VStack(alignment: .leading, spacing: ShelfMetrics.gap) {
            commandBar(catalog, stacked: layout.stackedFilters).shelfGlassGroup()
            if !tokens.isEmpty { activeFilters(tokens) }
            SelectedRows(results: results) { selected in
                CatalogColumns(showsInspector: showInspector) {
                    table.frame(minWidth: 0, maxWidth: .infinity)
                    ShelfInspectorPresentation(isVisible: showInspector) {
                        inspector(selected, catalog: catalog)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxHeight: .infinity)
                footer(results, selected: selected)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: LayoutMode.self) { geometry in
            let width = geometry.size.width
            let inspectorSpace = showInspector ? CatalogColumns.inspectorWidth(in: width) + ShelfMetrics.gap : 0
            let tableWidth = width - inspectorSpace
            return LayoutMode(stackedFilters: width < 700, compactTable: tableWidth < 716, narrowTable: showInspector && tableWidth < 510)
        } action: { layout = $0 }
        .sheet(item: $editItem) { item in ClassificationSheet(item: item).environment(m) }
        .sheet(item: $familyItem) { item in
            FamilySheet(item: item, rows: catalog.membersOfFamily(item.familyKey)).environment(m)
        }
        .sheet(isPresented: $saveSearch) {
            NameEntrySheet(title: "保存当前检索", field: "名称") { m.saveSearch($0) }
        }
        .sheet(isPresented: $groupPrompt) {
            NameEntrySheet(title: "为 \(groupTargets.count) 个插件设置产品系列", field: "系列名称",
                           description: "同名系列仍按厂商区分。") { m.assignFamily($0, to: groupTargets) }
        }
        .popover(isPresented: $searchHelp) { searchReference }
    }

    // Only the detail pane and action bar read the selected rows. The table owns its binding.
    private struct SelectedRows<Content: View>: View {
        @Environment(Model.self) private var model
        let results: CatalogResults
        @ViewBuilder let content: ([CatalogItem]) -> Content

        var body: some View { content(results.selected(model.selected)) }
    }

    private struct LayoutMode: Equatable {
        var stackedFilters = false
        var compactTable = false
        var narrowTable = false
    }

    private struct CatalogColumns: SwiftUI.Layout {
        let showsInspector: Bool

        static func inspectorWidth(in width: CGFloat) -> CGFloat { min(272, max(202, width * 0.30)) }

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            if let width = proposal.width, let height = proposal.height, width.isFinite, height.isFinite {
                return CGSize(width: width, height: height)
            }
            let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
            let idealWidth = sizes.reduce(0) { $0 + $1.width } + (showsInspector ? ShelfMetrics.gap : 0)
            let idealHeight = sizes.map(\.height).max() ?? 0
            return CGSize(width: proposal.width?.isFinite == true ? proposal.width ?? idealWidth : idealWidth,
                          height: proposal.height?.isFinite == true ? proposal.height ?? idealHeight : idealHeight)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let inspectorWidth = Self.inspectorWidth(in: bounds.width)
            let spacing = showsInspector ? ShelfMetrics.gap + inspectorWidth : 0
            subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                                  proposal: ProposedViewSize(width: max(0, bounds.width - spacing), height: bounds.height))
            subviews.last?.place(at: CGPoint(x: bounds.maxX, y: bounds.minY), anchor: .topTrailing,
                                 proposal: ProposedViewSize(width: inspectorWidth, height: bounds.height))
        }
    }

    private func commandBar(_ catalog: CatalogIndex, stacked: Bool) -> some View {
        @Bindable var m = m
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                             : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 9) {
            layout {
                HStack(spacing: 8) {
                    searchField.frame(minWidth: 160)
                    if stacked && m.hasCatalogFilters { clearFiltersButton }
                }
                filterMenus(catalog.vendors)
            }
            HStack(spacing: 8) {
                ShelfAdaptiveChoices(selection: $m.format, label: "插件格式", choices:
                    [("全部格式", nil as Format?)] + Format.allCases.map { ($0.rawValue, Optional($0)) })
                Button(m.catalogFilter.favoritesOnly ? "仅收藏" : "收藏",
                       systemImage: m.catalogFilter.favoritesOnly ? "star.fill" : "star") {
                    m.catalogFilter.favoritesOnly.toggle()
                }
                .buttonStyle(ShelfButtonStyle(m.catalogFilter.favoritesOnly ? .activeMenu : .outlined, compact: true))
                .accessibilityAddTraits(m.catalogFilter.favoritesOnly ? .isSelected : [])
                .fixedSize()
                ShelfMenu(title: m.catalogOrder.rawValue, symbol: m.catalogSort.order == .forward ? "arrow.up" : "arrow.down") {
                    ShelfMenuItem.choices(CatalogOrder.allCases.map { ($0.rawValue, $0) }, selection: $m.catalogOrder)
                }
                .fixedSize()
                .accessibilityLabel("排序").accessibilityValue(m.catalogOrder.rawValue)
                if !stacked && m.hasCatalogFilters { clearFiltersButton }
            }
        }
    }

    private var clearFiltersButton: some View {
        Button("清除筛选") { m.clearSearch() }
            .buttonStyle(ShelfButtonStyle(.quiet, compact: true)).fixedSize()
    }

    private var searchField: some View {
        @Bindable var m = m
        return ShelfSearchField(text: $m.query, prompt: "搜索名称、厂商、插件 ID", label: "搜索插件库",
                                shortcut: "⌘ F", focusRequest: $m.librarySearchRequest)
    }

    private func filterMenus(_ vendors: [String]) -> some View {
        @Bindable var m = m
        var vendorNames = vendors
        if let vendor = m.catalogFilter.vendor, !vendorNames.contains(vendor) { vendorNames.insert(vendor, at: 0) }
        let inspectorAction = showInspector ? "隐藏插件详情" : "显示插件详情"
        return HStack(spacing: 7) {
            ShelfMenu(title: m.catalogFilter.vendor ?? "所有厂商", symbol: "building.2",
                      active: m.catalogFilter.vendor != nil) {
                ShelfMenuItem.choices([("所有厂商", nil as String?)] + vendorNames.map { ($0, Optional($0)) },
                                      selection: $m.catalogFilter.vendor)
            }
            .frame(maxWidth: 145).fixedSize()
            .accessibilityLabel("厂商").accessibilityValue(m.catalogFilter.vendor ?? "所有厂商")

            ShelfMenu(title: m.catalogFilter.kind?.rawValue ?? "所有类型", symbol: "square.grid.2x2",
                      active: m.catalogFilter.kind != nil) {
                ShelfMenuItem.choices([("所有类型", nil as PluginKind?)] + PluginKind.allCases.map { ($0.rawValue, Optional($0)) },
                                      selection: $m.catalogFilter.kind)
            }
            .fixedSize().accessibilityLabel("类型").accessibilityValue(m.catalogFilter.kind?.rawValue ?? "所有类型")

            ShelfMenu(title: "筛选", symbol: "line.3.horizontal.decrease",
                      active: m.scope != "全部位置" || m.catalogFilter.period != .all || m.catalogFilter.receiptOnly || m.catalogFilter.familiesOnly) {
                [
                    .submenu("安装范围", value: m.scope) {
                        ShelfMenuItem.choices(["全部位置", "全机", "当前用户"].map { ($0, $0) }, selection: $m.scope)
                    },
                    .submenu("日期范围", value: m.catalogFilter.period.rawValue) {
                        ShelfMenuItem.choices(CatalogPeriod.allCases.map { ($0.rawValue, $0) }, selection: $m.catalogFilter.period)
                    },
                    .toggle("只显示有安装收据日期的插件", selection: $m.catalogFilter.receiptOnly),
                    .toggle("只看有多个条目的系列", selection: $m.catalogFilter.familiesOnly),
                    .divider,
                    .action("检索语法…") { searchHelp = true }
                ]
            }.fixedSize()

            ShelfMenu(title: "已存检索", symbol: "bookmark") {
                let presets = m.savedSearches
                let save = ShelfMenuItem.action("保存当前检索…") { saveSearch = true }
                guard !presets.isEmpty else { return [save] }
                return [save, .divider] + presets.map { preset in
                    .action(preset.name) { m.loadSearch(preset) }
                } + [.divider, .submenu("删除已存检索") {
                    presets.map { preset in .action(preset.name, destructive: true) { m.removeSearch(preset.id) } }
                }]
            }.fixedSize()

            Button(inspectorAction, systemImage: "sidebar.trailing") { showInspector.toggle() }
                .labelStyle(.iconOnly)
                .buttonStyle(ShelfButtonStyle(showInspector ? .tonal : .outlined, compact: true, iconOnly: true))
                .help(inspectorAction)
                .accessibilityLabel(inspectorAction)
        }
    }

    private var searchReference: some View {
        ShelfSheet(title: "检索语法", subtitle: "空格分隔的词必须同时匹配。双引号匹配完整短语，减号排除结果。") {
            Text(#"vendor:"Acustica Audio" format:vst3 -version:ZL"#)
                .shelfType(.body).textSelection(.enabled)
                .padding(11).frame(maxWidth: .infinity, alignment: .leading)
                .modifier(ShelfCard(toned: true, radius: ShelfMetrics.insetRadius))
            Text("可用字段：厂商／vendor、类型／type、格式／format、版本／version、产品／family、路径／path、id。日期可用 date:2026-11-30、after: 或 before:。")
                .shelfType(.body).foregroundStyle(colors.muted)
        }.frame(width: 458)
    }

    private struct FilterToken: Identifiable {
        let id: String
        let title: String
        let clear: () -> Void
    }

    private func filterTokens(in catalog: CatalogIndex) -> [FilterToken] {
        var tokens: [FilterToken] = []
        if let vendor = m.catalogFilter.vendor { tokens.append(.init(id: "vendor", title: vendor) { m.catalogFilter.vendor = nil }) }
        if let kind = m.catalogFilter.kind { tokens.append(.init(id: "kind", title: kind.rawValue) { m.catalogFilter.kind = nil }) }
        if m.scope != "全部位置" { tokens.append(.init(id: "scope", title: m.scope) { m.scope = "全部位置" }) }
        if m.catalogFilter.period != .all {
            tokens.append(.init(id: "date", title: m.catalogFilter.period.rawValue) { m.catalogFilter.period = .all })
        }
        if m.catalogFilter.receiptOnly {
            tokens.append(.init(id: "receipt", title: "有收据日期") { m.catalogFilter.receiptOnly = false })
        }
        if m.catalogFilter.familiesOnly {
            tokens.append(.init(id: "family-count", title: "多条目系列") { m.catalogFilter.familiesOnly = false })
        }
        if let key = m.focusedFamily, let item = catalog.firstInFamily(key) {
            tokens.append(.init(id: "family", title: item.family) { m.focusedFamily = nil })
        }
        return tokens
    }

    private func activeFilters(_ tokens: [FilterToken]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(tokens) { token in
                    Button(action: token.clear) {
                        HStack(spacing: 6) {
                            Text(token.title)
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                        }
                    }
                    .buttonStyle(ShelfButtonStyle(.tonal, compact: true))
                    .accessibilityLabel("移除筛选 \(token.title)")
                }
            }
        }.scrollIndicators(.hidden)
    }

    private func catalogTable(_ results: CatalogResults, catalog: CatalogIndex, compact: Bool, narrow: Bool) -> some View {
        @Bindable var m = m
        let columns: [ShelfTableColumn<CatalogItem>] = [
            ShelfTableColumn(id: "name", title: "插件", minWidth: 124, width: compact ? 145 : 212,
                             sort: CatalogOrder.name.comparator) { item in
                let kind = colors.kind(item.kind)
                let locked = m.locked(item.id)
                let symbol = locked ? "lock.fill" : item.favorite ? "star.fill" : item.plugin.link ? "link" : kind.symbol
                let favorite = item.favorite && !locked
                let variant = catalog.familyCount(item.familyKey) > 1 ? item.variant : nil
                return ShelfTableCellContent(title: item.plugin.name, subtitle: variant, tooltip: item.plugin.name,
                                             style: .name, icon: ShelfTableIcon(name: symbol,
                                                fill: favorite ? colors.secondaryContainer : kind.fill,
                                                ink: favorite ? colors.onSecondaryContainer : kind.ink))
            },
            ShelfTableColumn(id: "vendor", title: "厂商", minWidth: 65, width: compact ? 82 : 112,
                             sort: CatalogOrder.vendor.comparator) { item in
                ShelfTableCellContent(title: item.vendor, tooltip: [item.vendor, item.vendorSource?.label].compactMap { $0 }
                    .joined(separator: " · "), style: .body, secondary: true)
            },
            ShelfTableColumn(id: "kind", title: "类型", minWidth: 52, width: compact ? 54 : 64,
                             sort: CatalogOrder.type.comparator) { item in
                ShelfTableCellContent(title: item.kind.rawValue, tooltip: item.kind.rawValue)
            },
            ShelfTableColumn(id: "format", title: "格式", minWidth: 53, width: compact ? 59 : 66,
                             sort: CatalogOrder.format.comparator) { item in
                ShelfTableCellContent(title: item.plugin.format.rawValue, secondary: true)
            },
            ShelfTableColumn(id: "version", title: "版本", minWidth: 55, width: compact ? 59 : 69,
                             sort: CatalogOrder.version.comparator, hidden: narrow) { item in
                ShelfTableCellContent(title: item.plugin.version, tooltip: item.plugin.version, style: .numeric)
            },
            ShelfTableColumn(id: "date", title: "日期", minWidth: 74, width: 83,
                             sort: CatalogOrder.newest.comparator, hidden: narrow) { item in
                ShelfTableCellContent(title: item.date?.formatted(date: .numeric, time: .omitted) ?? "—",
                                      tooltip: item.dateSource, style: .numeric, secondary: true)
            }
        ]
        return ShelfNativeTable(rows: results, rowOrder: results.rowOrder, selection: $m.selected, sort: $m.catalogSort, columns: columns,
                                colors: colors, protectedPaths: m.filters, rowPositions: { results.positions },
                                contentRevision: ObjectIdentifier(catalog), menuItems: catalogActions) { ids in
            m.reveal(Array(ids))
        }
        .overlay {
            if results.isEmpty {
                if !m.inventoryReady {
                    ProgressView("正在读取插件目录").padding(16)
                } else {
                    VStack(spacing: 0) {
                        ShelfEmptyState(title: m.hasCatalogFilters ? "没有匹配的插件" : "插件库为空",
                                        symbol: "magnifyingglass")
                            .frame(maxHeight: 108)
                        if m.hasCatalogFilters {
                            Button("清除筛选") { m.clearSearch() }.buttonStyle(ShelfButtonStyle())
                        } else {
                            Button("安装本地插件…") { m.install() }.buttonStyle(ShelfButtonStyle())
                        }
                    }
                }
            }
        }
        .modifier(ShelfCard())
    }

    private func catalogActions(_ ids: Set<String>, item: CatalogItem?) -> [ShelfTableAction] {
        guard !ids.isEmpty else { return [] }
        let favorited = ids.isSubset(of: m.favorites)
        var actions: [ShelfTableAction] = [
            .item("在 Finder 中显示", symbol: "folder") { m.reveal(Array(ids)) },
            .item(favorited ? "取消收藏" : "加入收藏", symbol: favorited ? "star.slash" : "star") { m.toggleFavorites(ids) },
            .item("复制路径", symbol: "doc.on.doc") { copyPaths(ids) }
        ]
        if ids.count == 1, let item {
            actions.append(.item("编辑分类…", symbol: "pencil") { editItem = item })
            actions.append(.item("查看产品系列…", symbol: "square.stack") { familyItem = item })
        }
        if ids.count > 1 { actions.append(.item("归到同一产品系列…", symbol: "rectangle.stack.badge.plus") { configureGroup(ids) }) }
        actions += [
            .separator,
            .item("保护所选路径", symbol: "lock") { m.protect(Array(ids), add: true) },
            .item("取消保护", symbol: "lock.open") { m.protect(Array(ids), add: false) }
        ]
        if ids.contains(where: { !m.locked($0) }) {
            actions += [.separator, .item("停用或删除…", symbol: "trash") { m.previewLibrary(ids: ids) }]
        }
        return actions
    }

    private func footer(_ rows: CatalogResults, selected: [CatalogItem]) -> some View {
        let allSelected = selected.count == rows.count
        let canManage = selected.contains { !m.locked($0.id) }
        return HStack(spacing: 8) {
            Text("\(rows.count) 项结果").shelfType(.label).foregroundStyle(colors.muted)
            if !selected.isEmpty {
                ShelfBadge(title: canManage ? "已选 \(selected.count)" : "已保护 \(selected.count)",
                           fill: canManage ? colors.primaryContainer : colors.secondaryContainer,
                           ink: canManage ? colors.onPrimaryContainer : colors.onSecondaryContainer)
            }
            Spacer(minLength: 4)
            if !rows.isEmpty {
                Button(allSelected ? "取消全选" : "全选结果") {
                    m.selected = allSelected ? [] : Set(rows.lazy.map(\.id))
                }
                .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
                .help(allSelected ? "清除插件库的选择" : "只选择当前筛选结果")
            }
            organizationMenu(selected: selected)
            Button("安装…", systemImage: "plus") { m.install() }
                .buttonStyle(ShelfButtonStyle(.tonal, compact: true))
                .help("安装本地插件（⌘O）")
            Button("停用或删除…", systemImage: "trash") { m.previewLibrary() }
                .buttonStyle(ShelfButtonStyle(.filled))
                .help("先核对所选插件，再选择移入恢复区或废纸篓。受保护的项目会保留。")
                .disabled(!canManage)
        }
        .shelfActionBar()
    }

    private func organizationMenu(selected: [CatalogItem]) -> some View {
        ShelfMenu(title: "整理目录", symbol: "folder") {
            [.heading("在当前用户的格式目录中整理")] + OrganizationRule.allCases.map { rule in
                .action("按" + rule.rawValue + "整理所选…", enabled: !selected.isEmpty) { m.previewOrganization(rule) }
            } + [
                .divider, .heading("在 Finder 中查看标准目录"),
                .action("打开用户目录") { openRoot(user: true) },
                .action("打开全机目录") { openRoot(user: false) }
            ]
        }.fixedSize()
    }

    private func inspector(_ selected: [CatalogItem], catalog: CatalogIndex) -> some View {
        LibraryInspector(selected: selected, familyCount: selected.first.map { catalog.familyCount($0.familyKey) } ?? 0,
                         edit: { editItem = $0 }, family: { familyItem = $0 },
                         group: configureGroup, copy: copyPaths)
            .environment(m)
    }

    private func configureGroup(_ ids: Set<String>) {
        groupTargets = ids
        groupPrompt = true
    }

    private func copyPaths(_ ids: Set<String>) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ids.sorted().joined(separator: "\n"), forType: .string)
    }

    private func openRoot(user: Bool) {
        let url = m.format.map { m.layout.root($0, user: user) }
            ?? m.layout.root(.vst3, user: user).deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: url.path) { NSWorkspace.shared.open(url) }
        else { m.message = "目录尚未建立：\n" + url.path }
    }
}
