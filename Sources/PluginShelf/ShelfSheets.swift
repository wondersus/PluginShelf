import RackCore
import SwiftUI

struct DeactivationSheet: View {
    @Environment(Model.self) private var m
    @Environment(\.shelfColors) private var colors
    @Environment(\.dismiss) private var dismiss
    let plan: Plan
    @State private var authorizeMoves: Bool
    @State private var trashAfter = false

    init(plan: Plan, finder: Bool) {
        self.plan = plan
        _authorizeMoves = State(initialValue: finder)
    }

    var body: some View {
        ShelfSheet(title: plan.receipt ? "停用或删除安装文件" : "停用或删除插件", subtitle: summary) {
            ShelfChoices(selection: $trashAfter, label: "处理方式",
                         choices: [("停用并保留", false), ("移至废纸篓", true)])
            Label(trashAfter ? "文件将移至废纸篓，无法从恢复区还原。清空废纸篓后才会释放空间。"
                             : "文件将移入恢复区，仍占用磁盘空间。以后可以恢复原位或移至废纸篓。",
                  systemImage: trashAfter ? "exclamationmark.triangle" : "archivebox")
                .shelfType(.body)
                .foregroundStyle(trashAfter ? colors.onErrorContainer : colors.onPrimaryContainer)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(11)
                .background(trashAfter ? colors.errorContainer : colors.primaryContainer,
                            in: RoundedRectangle(cornerRadius: ShelfMetrics.insetRadius))
            Text(plan.receipt ? "请先退出音频宿主。共享或归属不明的文件会保留。"
                              : "请先退出音频宿主。只处理下列文件，同名插件的其他格式不会自动移除。")
                .shelfType(.body).foregroundStyle(colors.muted)
            List {
                Section("将处理 · \(plan.items.count) 项") {
                    ForEach(plan.items) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            let file = URL(fileURLWithPath: item.path)
                            HStack {
                                Text(file.lastPathComponent).shelfType(.label).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(m.layout.format(at: item.path)?.rawValue ?? item.role.rawValue)
                                    .shelfType(.label).foregroundStyle(colors.primary)
                            }
                            Text(m.displayPath(file.deletingLastPathComponent().path))
                                .shelfType(.data).foregroundStyle(colors.muted)
                                .lineLimit(1).truncationMode(.middle).help(item.path)
                        }.padding(.vertical, 5).textSelection(.enabled)
                    }
                }
                if !plan.preview.retained.isEmpty {
                    Section("将保留 · \(plan.preview.retained.count) 项") {
                        ForEach(plan.preview.retained, id: \.self) {
                            Text($0).shelfType(.supporting).foregroundStyle(colors.muted).textSelection(.enabled)
                        }
                    }
                }
            }
            .shelfList()
            .frame(minHeight: 120)
            HStack {
                if plan.items.contains(where: { !$0.path.hasPrefix(m.layout.libraries[0].path + "/") }) {
                    Toggle("暂存时按需申请管理员授权", isOn: $authorizeMoves)
                        .toggleStyle(.checkbox).shelfType(.label)
                        .help("仅对本次操作生效。全机插件可能需要授权才能移入恢复区，删除前也会先暂存。")
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(ShelfButtonStyle(.quiet))
                Button(trashAfter ? "将 \(plan.items.count) 项移至废纸篓" : "停用 \(plan.items.count) 项",
                       systemImage: trashAfter ? "trash" : "archivebox") {
                    m.stage(plan, finder: authorizeMoves, trashAfter: trashAfter)
                }
                .buttonStyle(ShelfButtonStyle(trashAfter ? .destructive : .filled))
                .disabled(plan.items.isEmpty)
            }
        }.frame(width: 670, height: 508)
    }

    private var summary: String {
        let bytes = ByteCountFormatter.string(fromByteCount: plan.preview.bytes, countStyle: .file)
        return "\(plan.items.count) 项 · " + (plan.preview.partialSize ? "至少 " : "") + bytes
    }
}

struct OrganizationSheet: View {
    @Environment(Model.self) private var m
    @Environment(\.shelfColors) private var colors
    @Environment(\.dismiss) private var dismiss
    let plan: OrganizationPlan

    var body: some View {
        ShelfSheet(title: "整理主机插件目录",
                   subtitle: "请先退出音频宿主。移动完成后重扫插件并检查旧工程，必要时可在恢复区撤销。") {
            List {
                Section("可移动 · \(plan.moves.count)") {
                    ForEach(plan.moves) { move in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(m.displayPath(move.original)).help(move.original)
                            Text("→ " + m.displayPath(move.destination)).foregroundStyle(colors.muted).help(move.destination)
                        }
                        .shelfType(.data)
                        .padding(.vertical, 5).textSelection(.enabled)
                    }
                }
                if !plan.skipped.isEmpty {
                    Section("保留原位 · \(plan.skipped.count)") {
                        ForEach(plan.skipped, id: \.self) { Text($0).shelfType(.body).textSelection(.enabled) }
                    }
                }
            }.shelfList()
            HStack {
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(ShelfButtonStyle(.quiet))
                Button("确认移动 \(plan.moves.count) 项", systemImage: "folder") { m.organize(plan) }
                    .buttonStyle(ShelfButtonStyle(.filled)).disabled(plan.moves.isEmpty)
            }
        }.frame(width: 770, height: 490)
    }
}

struct ClassificationSheet: View {
    @Environment(Model.self) private var m
    @Environment(\.shelfColors) private var colors
    @Environment(\.dismiss) private var dismiss
    let item: CatalogItem
    @State private var vendor = ""
    @State private var type: PluginKind?
    @State private var family = ""

    var body: some View {
        ShelfSheet(title: "编辑分类", subtitle: item.plugin.name) {
            VStack(alignment: .leading, spacing: 13) {
                ShelfFormField(title: "厂商", prompt: item.plugin.metadata?.detectedVendor ?? "未识别", text: $vendor)
                HStack {
                    let automatic = "自动（\(item.plugin.metadata?.detectedKind.rawValue ?? "未识别")）"
                    Text("类型").shelfType(.label).foregroundStyle(colors.ink)
                    Spacer()
                    ShelfMenu(title: type?.rawValue ?? automatic, symbol: "square.grid.2x2") {
                        ShelfMenuItem.choices([(automatic, nil as PluginKind?)] + PluginKind.allCases
                            .map { ($0.rawValue, Optional($0)) }, selection: $type)
                    }
                    .accessibilityLabel("类型").accessibilityValue(type?.rawValue ?? automatic)
                }
                ShelfFormField(title: "产品系列", prompt: item.plugin.metadata?.family ?? item.plugin.name, text: $family)
            }
            .padding(15)
            .modifier(ShelfCard())
            HStack {
                Button("恢复自动分类") { m.applyOverride(CatalogOverride(), path: item.id); dismiss() }
                    .buttonStyle(ShelfButtonStyle(.quiet))
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(ShelfButtonStyle(.quiet))
                Button("保存") {
                    m.applyOverride(CatalogOverride(vendor: vendor, kind: type, family: family), path: item.id)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(ShelfButtonStyle(.filled))
            }
        }
        .frame(width: 498)
        .onAppear {
            let value = m.overrides[item.id]
            vendor = value?.vendor ?? ""
            type = value?.kind
            family = value?.family ?? ""
        }
    }
}

struct FamilySheet: View {
    @Environment(Model.self) private var m
    @Environment(\.shelfColors) private var colors
    @Environment(\.dismiss) private var dismiss
    let item: CatalogItem
    let rows: [CatalogItem]

    var body: some View {
        ShelfSheet(title: item.family, subtitle: item.vendor + " · \(rows.count) 个文件") {
            List(rows.sorted { $0.plugin.name.localizedStandardCompare($1.plugin.name) == .orderedAscending }) { row in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.plugin.name).shelfType(.body, weight: .medium)
                        Text([row.plugin.format.rawValue, row.plugin.version, row.variant, row.plugin.scope]
                            .compactMap { $0 }.joined(separator: " · "))
                            .shelfType(.label).foregroundStyle(colors.muted)
                        Text(m.displayPath(row.id)).shelfType(.data).foregroundStyle(colors.muted)
                            .lineLimit(1).truncationMode(.middle).help(row.id).textSelection(.enabled)
                    }
                    Spacer()
                    Button("Finder", systemImage: "folder") { m.reveal([row.id]) }
                        .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
                }.padding(.vertical, 5)
            }.shelfList()
            HStack {
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(ShelfButtonStyle(.quiet))
                Spacer()
                Button("只看这个系列") { focusFamily(selectAll: false) }
                    .buttonStyle(ShelfButtonStyle(.tonal))
                Button("选择整组") { focusFamily(selectAll: true) }
                    .buttonStyle(ShelfButtonStyle(.filled))
            }
        }.frame(width: 685, height: 444)
    }

    private func focusFamily(selectAll: Bool) {
        m.clearSearch()
        m.focusedFamily = item.familyKey
        if selectAll { m.selected = Set(rows.map(\.id)) }
        dismiss()
    }
}

struct NameEntrySheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let field: String
    var description: String? = nil
    let save: (String) -> Void
    @State private var value = ""

    var body: some View {
        ShelfSheet(title: title, subtitle: description) {
            ShelfFormField(title: field, prompt: field, text: $value, initiallyFocused: true)
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(ShelfButtonStyle(.quiet))
                Button("保存") { save(value); dismiss() }
                    .buttonStyle(ShelfButtonStyle(.filled))
                    .keyboardShortcut(.defaultAction)
                    .disabled(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.frame(width: 454)
    }
}

struct TextReport: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.shelfColors) private var colors
    let title: String
    let lines: [String]
    @State private var query = ""

    var body: some View {
        let filtered = lines.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        ShelfSheet(title: title) {
            ShelfSearchField(text: $query, prompt: "过滤路径或说明", label: "过滤明细")
            if filtered.isEmpty {
                ShelfEmptyState(title: "没有匹配的条目", symbol: "magnifyingglass")
                    .modifier(ShelfCard())
            } else {
                List(filtered.indices, id: \.self) { index in
                    Text(filtered[index]).shelfType(.data)
                        .textSelection(.enabled).padding(.vertical, 3)
                }.shelfList()
            }
            HStack {
                Text("\(filtered.count) 项").shelfType(.label).foregroundStyle(colors.muted)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(ShelfButtonStyle(.filled))
            }
        }.frame(width: 704, height: 474)
    }
}

struct RulesView: View {
    @Environment(Model.self) private var m
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ShelfSheet(title: "保护与忽略规则",
                   subtitle: "受保护的路径及其内容会在停用或删除前自动排除。也可以在这里隐藏安装收据。") {
            List {
                Section("保护路径 · \(m.filters.count)") {
                    ForEach(m.filters.sorted(), id: \.self) { path in
                        HStack {
                            Text(path).shelfType(.body).textSelection(.enabled)
                            Spacer()
                            Button("取消保护") { m.protect([path], add: false) }
                                .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
                        }.padding(.vertical, 3)
                    }
                }
                Section("忽略收据 · \(m.ignored.count)") {
                    ForEach(m.ignored.sorted(), id: \.self) { id in
                        HStack {
                            Text(id).shelfType(.body).textSelection(.enabled)
                            Spacer()
                            Button("重新显示") { m.ignore(id, value: false) }
                                .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
                        }.padding(.vertical, 3)
                    }
                }
            }.shelfList()
            HStack {
                Button("添加保护路径…", systemImage: "folder.badge.plus") { m.chooseProtection() }
                    .buttonStyle(ShelfButtonStyle(.tonal))
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(ShelfButtonStyle(.filled))
            }
        }.frame(width: 660, height: 414)
    }
}

private struct ShelfFormField: View {
    @Environment(\.shelfColors) private var colors
    @FocusState private var focused: Bool
    let title: String
    let prompt: String
    @Binding var text: String
    var initiallyFocused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).shelfType(.label).foregroundStyle(colors.ink)
            TextField(title, text: $text, prompt: Text(prompt).foregroundStyle(colors.muted))
                .shelfType(.body).textFieldStyle(.plain).foregroundStyle(colors.ink)
                .focused($focused).accessibilityLabel(title)
                .padding(.horizontal, 12).frame(height: ShelfMetrics.actionHeight)
                .background {
                    let shape = RoundedRectangle(cornerRadius: ShelfMetrics.insetRadius)
                    shape.fill(colors.container)
                    shape.strokeBorder(focused ? colors.primary : colors.controlOutline,
                                       lineWidth: focused ? ShelfMetrics.focusedBorderWidth : colors.controlBorderWidth)
                }
        }
        .onAppear { if initiallyFocused { focused = true } }
    }
}
