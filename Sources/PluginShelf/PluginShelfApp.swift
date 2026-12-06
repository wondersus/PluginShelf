import InstallerShelfWorkflow
import RackCore
import SwiftUI

@main
enum Launcher {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--check") {
            let catalog = scan(Layout())
            print("PluginShelf · " + ProcessInfo.processInfo.operatingSystemVersionString)
            print("Plugins: \(catalog.plugins.count), scan warnings: \(catalog.warnings.count)")
            print("Vendor metadata: \(catalog.plugins.filter { $0.metadata?.vendor != nil }.count)")
            let vendorsFromFolders = catalog.plugins.count {
                if case .folder? = $0.metadata?.vendorSource { return true }
                return false
            }
            let vendorsFromBundleIDs = catalog.plugins.count { $0.metadata?.vendorSource == .bundleIdentifier }
            print("Vendor sources: \(vendorsFromFolders) from folders, \(vendorsFromBundleIDs) from bundle identifiers")
            print("Type metadata: \(catalog.plugins.filter { ($0.metadata?.kind ?? .unknown) != .unknown }.count)")
            for warning in catalog.warnings { print(warning) }
        } else {
            PluginShelfApp.main()
        }
    }
}

struct PluginShelfApp: App {
    @StateObject private var model = Model()
    @StateObject private var installers = ShelfModel()
    @AppStorage(ShelfAppearance.storageKey) private var appearance: ShelfAppearance = .system

    var body: some Scene {
        Window("PluginShelf", id: "main") {
            MainView(appearance: $appearance).environmentObject(model).environmentObject(installers)
                .frame(minWidth: 890, minHeight: 560)
                .shelfAppearance(appearance)
                .task { if !model.inventoryReady { model.start() } }
        }
        .defaultSize(width: 1280, height: 760)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(after: .sidebar) {
                Menu("外观") { ShelfAppearancePicker(selection: $appearance) }
            }
            CommandMenu("插件") {
                if model.page == .installers {
                    Button("搜索安装包") { installers.focusSearch() }.keyboardShortcut("f")
                    Button("刷新管理目录") { installers.refresh() }.keyboardShortcut("r").disabled(installers.busy != nil)
                    Button("归档已勾选项目") { installers.archiveChecked() }
                        .keyboardShortcut("a", modifiers: [.command, .shift])
                        .disabled(!installers.canArchive || installers.checkedItems.isEmpty)
                } else {
                    Button("搜索插件库") { model.focusLibrarySearch() }.keyboardShortcut("f")
                    Button("刷新插件库") { model.refresh() }.keyboardShortcut("r").disabled(model.busy != nil)
                }
                Button("安装本地插件…") { model.install() }.keyboardShortcut("o").disabled(model.busy != nil)
                Button("导出插件清单…") { model.export() }.keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(!model.canExportSnapshot)
            }
        }
    }
}

struct MainView: View {
    @EnvironmentObject private var m: Model
    @EnvironmentObject private var installers: ShelfModel
    @Environment(\.shelfColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var finder = false
    @State private var warnings = false
    @State private var rules = false
    @Binding private var appearance: ShelfAppearance

    init(appearance: Binding<ShelfAppearance> = .constant(.system)) {
        _appearance = appearance
    }

    var body: some View {
        NavigationSplitView {
            Group {
                if #available(macOS 26, *) { sidebar }
                else { sidebar.background(colors.container) }
            }
            .navigationSplitViewColumnWidth(min: 164, ideal: 198, max: 246)
        } detail: {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    ShelfHeading(title: m.page.rawValue, subtitle: subtitle)
                    if m.page == .library { HostVisibilityControls().disabled(m.busy != nil || !m.inventoryReady) }
                }
                Group {
                    switch m.page {
                    case .library: LibraryView()
                    case .receipts: ReceiptView()
                    case .vault: HistoryView(finder: finder)
                    case .snapshots: SnapshotView()
                    case .installers: InstallerManagementView()
                    }
                }
                .frame(maxHeight: .infinity)
                .disabled(m.page != .installers && m.busy != nil)
                .transition(.opacity)
                if m.page != .installers && !m.warnings.isEmpty {
                    Button("查看 \(m.warnings.count) 条扫描提示", systemImage: "exclamationmark.triangle") {
                        warnings = true
                    }.buttonStyle(ShelfButtonStyle(.quiet, compact: true))
                }
            }
            .padding(.horizontal, ShelfMetrics.margin)
            .padding(.top, 16)
            .padding(.bottom, 16)
            .background(colors.surface)
            .animation(reduceMotion ? nil : ShelfMotion.effects, value: m.page)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("搜索", systemImage: "magnifyingglass") {
                    if m.page == .installers { installers.focusSearch() } else { m.focusLibrarySearch() }
                }
                .help(m.page == .installers ? "搜索安装包（⌘F）" : "搜索插件库（⌘F）")
                Button("刷新", systemImage: "arrow.clockwise") {
                    if m.page == .installers { installers.refresh() } else { m.refresh() }
                }
                .help(m.page == .installers ? "刷新管理目录（⌘R）" : "刷新插件库（⌘R）")
                .disabled(m.page == .installers ? installers.busy != nil : m.busy != nil)
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    ShelfAppearancePicker(selection: $appearance)
                } label: {
                    Label("外观", systemImage: appearance.symbol)
                }
                .labelStyle(.iconOnly)
                .help("外观 · " + appearance.title)
                .accessibilityLabel("外观")
                .accessibilityValue(appearance.title)
            }
        }
        .shelfType(.body)
        .tint(colors.primary)
        .onChange(of: m.page) { _, page in if page == .receipts { m.loadReceipts() } }
        .sheet(isPresented: $m.hostPanel) { HostVisibilitySheet().environmentObject(m) }
        .sheet(item: $m.plan) { plan in DeactivationSheet(plan: plan, finder: finder).environmentObject(m) }
        .sheet(item: $m.organizePlan) { plan in OrganizationSheet(plan: plan).environmentObject(m) }
        .sheet(isPresented: $rules) { RulesView().environmentObject(m) }
        .sheet(isPresented: $warnings) { TextReport(title: "扫描提示", lines: m.warnings) }
        .alert("操作提示", isPresented: Binding(get: { m.message != nil }, set: { if !$0 { m.message = nil } })) {
            Button("好") { m.message = nil }
        } message: { Text(m.message ?? "") }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ShelfMark()
                Text("PluginShelf")
                    .shelfType(.prominentTitle)
                    .foregroundStyle(colors.ink).lineLimit(1).minimumScaleFactor(0.76)
            }
            .padding(.horizontal, 17)
            .padding(.top, 18)

            if #available(macOS 26, *) { destinations }
            else { destinations.scrollContentBackground(.hidden) }

            if let busy = m.page == .installers ? installers.busy : m.busy {
                HStack(alignment: .top, spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text(busy).shelfType(.supporting).foregroundStyle(colors.muted)
                }
                .padding(.horizontal, 16)
                .accessibilityElement(children: .combine)
                if busy.hasPrefix("正在核对或移动") || busy.hasPrefix("正在批量授权移动") {
                    Button("停止后续项目") { m.cancelWork() }
                        .buttonStyle(ShelfButtonStyle(.tonal, compact: true)).padding(.horizontal, 10)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                if m.page == .installers {
                    InstallerFolderButtons()
                } else {
                    Button("保护与忽略规则", systemImage: "lock.shield") { rules = true }
                        .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
                    Toggle("批量授权移动", isOn: $finder)
                        .toggleStyle(.checkbox).controlSize(.small)
                        .shelfType(.label).foregroundStyle(colors.muted)
                        .padding(.horizontal, 11)
                        .help("停用或恢复时，遇到权限不足的文件，整批只申请一次管理员授权。")
                }
            }
            .padding(.horizontal, 9)
            .padding(.bottom, 14)
        }
    }

    private var destinations: some View {
        List(selection: $m.page) {
            Section("资源库") {
                ForEach([Page.library, .receipts, .installers], id: \.self, content: destination)
            }
            Section("维护") {
                ForEach([Page.vault, .snapshots], id: \.self, content: destination)
            }
        }
        .listStyle(.sidebar)
    }

    private func destination(_ page: Page) -> some View {
        Label(page.rawValue, systemImage: page.symbol)
            .shelfType(.control, weight: .medium)
            .padding(.vertical, 6)
            .modifier(ShelfRowSelection(selected: m.page == page, sidebar: true))
            .tag(page)
    }

    private var subtitle: String {
        switch m.page {
        case .library:
            if !m.inventoryReady { return "正在读取插件目录" }
            return "\(m.inventory.plugins.count) 个插件文件 · \(Set(m.inventory.plugins.map(\.format)).count) 种格式"
        case .receipts: return "按安装包检查插件、独立程序与关联文件"
        case .vault: return "恢复停用项、撤销目录整理或处理暂存文件"
        case .snapshots: return "查看安装前后新增、移除和变更的插件"
        case .installers:
            switch installers.page {
            case .inbox: return "将勾选的安装包移到「\(installers.folderName)」里的「安装包归档」。"
            case .archive: return "\(installers.folderName) / 安装包归档"
            case .history: return "按批次查看归档记录，或恢复到「\(installers.folderName)」。"
            }
        }
    }
}
