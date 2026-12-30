import RackCore
import SwiftUI

struct LibraryInspector: View {
    @Environment(Model.self) private var m
    @Environment(\.shelfColors) private var colors
    @Environment(\.shelfReduceMotion) private var reduceMotion
    let selected: CatalogResults
    let familyCount: Int
    let edit: (CatalogItem) -> Void
    let family: (CatalogItem) -> Void
    let group: (Set<String>) -> Void
    let copy: (Set<String>) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ShelfInspectorHeading(title: "插件详情", symbol: "sidebar.trailing")
                Spacer()
                if selected.count == 1, let item = selected.first {
                    Button { m.toggleFavorites([item.id]) } label: {
                        Image(systemName: item.favorite ? "star.fill" : "star")
                            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                            .animation(reduceMotion ? nil : ShelfMotion.effects, value: item.favorite)
                    }
                    .buttonStyle(ShelfButtonStyle(.outlined, compact: true, iconOnly: true))
                    .help(item.favorite ? "取消收藏" : "加入收藏")
                    .accessibilityLabel(item.favorite ? "取消收藏" : "加入收藏")
                }
            }
            .padding(.leading, 16).padding(.trailing, 8).frame(height: 44)
            ShelfInspectorDivider().padding(.horizontal, 16)
            GeometryReader { proxy in
                ScrollView {
                    if selected.isEmpty {
                        VStack(alignment: .leading, spacing: 16) {
                            if m.inventoryReady && m.inventory.plugins.isEmpty {
                                hint("plus", "安装插件", "用「安装…」添加已有的插件文件。")
                                hint("shippingbox", "整理安装包", "下载的 DMG、ISO、PKG 和 ZIP 可在侧栏「安装包」中查看。")
                            } else {
                                hint("cursorarrow.click", "选择插件", "点选查看详情，⌘ 点选多项。")
                                hint("archivebox", "暂时停用", "点「停用或删除」，选择「停用并保留」。可从恢复区还原。")
                                hint("trash", "删除插件", "核对格式和路径后，选择「移至废纸篓」。")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                    } else {
                        let compact = proxy.size.width < 240
                        VStack(alignment: .leading, spacing: 0) {
                            if selected.count == 1, let item = selected.first { single(item, compact: compact) }
                            else { multiple }
                        }
                        .padding(compact ? 12 : 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(ShelfCard(toned: true))
    }

    private func hint(_ symbol: String, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: symbol).shelfType(.label).foregroundStyle(colors.primary)
            Text(detail).shelfType(.supporting).foregroundStyle(colors.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func single(_ item: CatalogItem, compact: Bool) -> some View {
        let kind = colors.kind(item.kind)
        return VStack(alignment: .leading, spacing: compact ? 9 : 14) {
            ShelfInspectorIdentity(name: item.plugin.name, subtitle: item.vendor, symbol: kind.symbol,
                                   fill: kind.fill, ink: kind.ink, compact: compact)

            HStack(spacing: 6) {
                ShelfBadge(title: item.plugin.format.rawValue, fill: colors.panel, ink: colors.muted)
                ShelfBadge(title: item.kind.rawValue, fill: kind.fill, ink: kind.ink)
            }

            VStack(alignment: .leading, spacing: compact ? 6 : 9) {
                if m.locked(item.id) {
                    Label("受保护", systemImage: "lock.fill")
                        .shelfType(.label).foregroundStyle(colors.onSecondaryContainer)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(colors.secondaryContainer, in: Capsule())
                }
                if let source = item.vendorSource { ShelfInspectorField("厂商来源", source.label) }
                ShelfInspectorField("版本", item.plugin.version)
                ShelfInspectorField("位置", item.plugin.scope)
                ShelfInspectorField("日期", item.date?.formatted(date: .numeric, time: .omitted) ?? "—")
                ShelfInspectorField("日期来源", item.dateSource)
                if let variant = item.variant { ShelfInspectorField("变体", variant) }
            }

            ShelfInspectorDivider()
            VStack(alignment: .leading, spacing: 8) {
                if !item.plugin.bundleID.isEmpty {
                    ShelfInspectorReference(symbol: "number", title: "插件 ID", value: item.plugin.bundleID,
                                            fullValue: item.plugin.bundleID, lines: 2)
                }
                ShelfInspectorReference(symbol: "folder", title: "插件路径", value: m.displayPath(item.id), fullValue: item.id)
            }

            VStack(spacing: 8) {
                ShelfInspectorFileActions(compact: compact, reveal: { m.reveal([item.id]) }, copy: { copy([item.id]) })
                HStack(spacing: 8) {
                    if familyCount > 1 {
                        Button { family(item) } label: {
                            ShelfInspectorActionLabel(title: "系列（\(familyCount)）", symbol: "square.stack", compact: compact)
                        }
                        .accessibilityLabel("查看产品系列，\(familyCount) 个文件")
                        .help("查看产品系列，\(familyCount) 个文件")
                    }
                    Button { edit(item) } label: {
                        ShelfInspectorActionLabel(title: "编辑分类", symbol: "tag", compact: compact && familyCount > 1)
                    }
                }
                .buttonStyle(ShelfButtonStyle(.tonal, compact: true))
            }
            .shelfGlassGroup()
        }
    }

    private var multiple: some View {
        let protected = m.filters.isEmpty ? 0 : selected.count { m.locked($0.id) }
        return VStack(alignment: .leading, spacing: 8) {
            Text("已选 \(selected.count) 个插件").shelfType(.title).foregroundStyle(colors.ink)
                .accessibilityAddTraits(.isHeader)
            if protected > 0 {
                ShelfBadge(title: "\(protected) 项受保护", fill: colors.secondaryContainer, ink: colors.onSecondaryContainer)
            }
            ShelfInspectorDivider().padding(.vertical, 6)
            Button { m.reveal(Array(selected.ids)) } label: {
                Label("在 Finder 中显示", systemImage: "folder").frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { copy(selected.ids) } label: {
                Label("复制路径", systemImage: "document.on.document").frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { m.toggleFavorites(selected.ids) } label: {
                Label(selected.allSatisfy(\.favorite) ? "取消收藏" : "批量收藏", systemImage: "star")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { group(selected.ids) } label: {
                Label("归到同一产品系列…", systemImage: "square.stack").frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(ShelfButtonStyle(.outlined, compact: true))
        .shelfGlassGroup()
    }
}

struct ShelfInspectorHeading: View {
    @Environment(\.shelfColors) private var colors
    let title: String
    let symbol: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(colors.primary).accessibilityHidden(true)
            Text(title).foregroundStyle(colors.ink)
        }
        .shelfType(.control)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

struct ShelfInspectorDivider: View {
    @Environment(\.shelfColors) private var colors

    var body: some View {
        Rectangle().fill(colors.divider).frame(height: ShelfMetrics.borderWidth).accessibilityHidden(true)
    }
}

struct ShelfInspectorIdentity: View {
    @Environment(\.shelfColors) private var colors
    let name: String
    let subtitle: String
    let symbol: String
    let fill: Color
    let ink: Color
    let compact: Bool

    var body: some View {
        HStack(alignment: .top, spacing: compact ? 8 : 12) {
            ShelfSymbol(name: symbol, fill: fill, ink: ink, size: compact ? 34 : 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).shelfType(compact ? .title : .prominentTitle)
                    .foregroundStyle(colors.ink).lineLimit(3).truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader).textSelection(.enabled).help(name)
                Text(subtitle).shelfType(compact ? .supporting : .body)
                    .foregroundStyle(colors.muted).lineLimit(2).truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).help(subtitle)
            }
        }
    }
}

struct ShelfInspectorField: View {
    @Environment(\.shelfColors) private var colors
    let label: String
    let value: String

    init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).shelfType(.supporting).foregroundStyle(colors.muted).fixedSize()
            Text(value).shelfType(.label).foregroundStyle(colors.ink)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

struct ShelfInspectorReference: View {
    @Environment(\.shelfColors) private var colors
    let symbol: String
    let title: String
    let value: String
    let fullValue: String
    var lines: Int = 3

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol).frame(width: 14).accessibilityHidden(true)
            Text(value).lineLimit(lines).truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                .accessibilityLabel(title).accessibilityValue(fullValue)
        }
        .shelfType(.data).foregroundStyle(colors.muted).help(fullValue)
    }
}

struct ShelfInspectorActionLabel: View {
    let title: String
    let symbol: String
    let compact: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !compact { Label(title, systemImage: symbol).fixedSize() }
            Text(title)
        }
        .frame(maxWidth: .infinity)
    }
}

struct ShelfInspectorFileActions: View {
    let compact: Bool
    let reveal: () -> Void
    let copy: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: reveal) {
                ShelfInspectorActionLabel(title: "Finder", symbol: "folder", compact: compact)
            }
            .help("在 Finder 中显示").accessibilityLabel("在 Finder 中显示")
            Button(action: copy) {
                ShelfInspectorActionLabel(title: "复制路径", symbol: "document.on.document", compact: compact)
            }
        }
        .buttonStyle(ShelfButtonStyle(.outlined, compact: true))
    }
}
