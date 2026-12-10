import RackCore
import SwiftUI

struct LibraryInspector: View {
    @Environment(Model.self) private var m
    @Environment(\.shelfColors) private var colors
    let selected: [CatalogItem]
    let familyCount: Int
    let edit: (CatalogItem) -> Void
    let family: (CatalogItem) -> Void
    let group: (Set<String>) -> Void
    let copy: (Set<String>) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Label("插件详情", systemImage: "sidebar.trailing")
                    .shelfType(.label).foregroundStyle(colors.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if selected.count == 1, let item = selected.first {
                    Button { m.toggleFavorites([item.id]) } label: {
                        Image(systemName: item.favorite ? "star.fill" : "star")
                    }
                    .buttonStyle(ShelfButtonStyle(.quiet, compact: true, iconOnly: true))
                    .help(item.favorite ? "取消收藏" : "加入收藏")
                    .accessibilityLabel(item.favorite ? "取消收藏" : "加入收藏")
                }
            }
            .padding(.leading, 16).padding(.trailing, 8).frame(height: 42)
            Rectangle().fill(colors.divider).frame(height: ShelfMetrics.borderWidth).accessibilityHidden(true)
            if selected.isEmpty {
                ShelfEmptyState(title: "选择插件", symbol: "waveform", description: "在列表中选择一项以查看详情。")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 13) {
                        if selected.count == 1, let item = selected.first { single(item) }
                        else { multiple }
                    }
                    .padding(15)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(ShelfCard(toned: true))
    }

    private func single(_ item: CatalogItem) -> some View {
        let kind = colors.kind(item.kind)
        return VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top, spacing: 10) {
                ShelfSymbol(name: kind.symbol, fill: kind.fill, ink: kind.ink, size: 39)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.plugin.name).shelfType(.prominentTitle)
                        .foregroundStyle(colors.ink).fixedSize(horizontal: false, vertical: true)
                    Text(item.vendor).shelfType(.body).foregroundStyle(colors.muted).textSelection(.enabled)
                }
            }

            HStack(spacing: 5) {
                ShelfBadge(title: item.plugin.format.rawValue, fill: colors.panel, ink: colors.muted)
                ShelfBadge(title: item.kind.rawValue, fill: kind.fill, ink: kind.ink)
                if m.locked(item.id) {
                    ShelfBadge(title: "受保护", fill: colors.secondaryContainer, ink: colors.onSecondaryContainer)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                if let vendorSource = item.vendorSource { attribute("厂商来源", vendorSource.label) }
                attribute("版本", item.plugin.version)
                attribute("位置", item.plugin.scope)
                attribute("日期", item.date?.formatted(date: .numeric, time: .omitted) ?? "—")
                attribute("日期来源", item.dateSource)
                if let variant = item.variant { attribute("变体", variant) }
            }
            .padding(11)
            .modifier(ShelfCard(radius: ShelfMetrics.insetRadius))

            VStack(alignment: .leading, spacing: 4) {
                if !item.plugin.bundleID.isEmpty {
                    Text(item.plugin.bundleID).lineLimit(2).truncationMode(.middle)
                }
                Text(m.displayPath(item.id)).lineLimit(3).truncationMode(.middle).help(item.id)
            }
            .shelfType(.data)
            .foregroundStyle(colors.muted)
            .textSelection(.enabled)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Button("Finder", systemImage: "folder") { m.reveal([item.id]) }
                    Button("复制路径", systemImage: "document.on.document") { copy([item.id]) }
                }
                HStack(spacing: 5) {
                    if familyCount > 1 {
                        Button("系列（\(familyCount)）", systemImage: "square.stack") { family(item) }
                            .accessibilityLabel("查看产品系列，\(familyCount) 个文件")
                    }
                    Button("编辑分类", systemImage: "tag") { edit(item) }
                }
            }.buttonStyle(ShelfButtonStyle(.outlined, compact: true))
        }
    }

    private var multiple: some View {
        let ids = Set(selected.map(\.id))
        let protected = selected.filter { m.locked($0.id) }.count
        return VStack(alignment: .leading, spacing: 10) {
            Text("已选 \(selected.count) 个插件").shelfType(.prominentTitle).foregroundStyle(colors.ink)
            if protected > 0 {
                ShelfBadge(title: "\(protected) 项受保护", fill: colors.secondaryContainer, ink: colors.onSecondaryContainer)
            }
            Button("在 Finder 中显示", systemImage: "folder") { m.reveal(Array(ids)) }
            Button("复制路径", systemImage: "document.on.document") { copy(ids) }
            Button(ids.isSubset(of: m.favorites) ? "取消收藏" : "批量收藏", systemImage: "star") { m.toggleFavorites(ids) }
            Button("归到同一产品系列…", systemImage: "square.stack") { group(ids) }
        }.buttonStyle(ShelfButtonStyle(.outlined, compact: true))
    }

    private func attribute(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label).foregroundStyle(colors.muted)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 0)
            Text(value).foregroundStyle(colors.ink).multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }.shelfType(.label)
    }

}
