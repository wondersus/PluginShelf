import Combine
import InstallerShelfCore
import InstallerShelfWorkflow
import RackCore
import SwiftUI

enum PluginShelfIdentity {
    static let displayName = "PluginShelf"
    static let bundleIdentifier = "org.pluginshelf.independent.desktop"

    static let layout = Layout(store: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support", isDirectory: true)
        .appendingPathComponent(Layout.independentStoreName, isDirectory: true))

    static var installerLocations: ShelfLocations {
        ShelfLocations(downloads: ShelfLocations.standard.downloads,
                       stateDirectory: layout.store.appendingPathComponent("Installers", isDirectory: true),
                       archiveNamespace: .independent)
    }

    static let defaults: UserDefaults = {
        // A packaged launch already has the fork's preference domain.
        if Bundle.main.bundleIdentifier == bundleIdentifier { return .standard }
        return UserDefaults(suiteName: bundleIdentifier) ?? .standard
    }()
}

@main
enum Launcher {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--check") {
            let catalog = scan(PluginShelfIdentity.layout)
            print(PluginShelfIdentity.displayName + " · " + ProcessInfo.processInfo.operatingSystemVersionString)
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
    @State private var model = Model(layout: PluginShelfIdentity.layout, defaults: PluginShelfIdentity.defaults)
    @StateObject private var installers = ShelfModel(store: ShelfStore(locations: PluginShelfIdentity.installerLocations),
                                                    defaults: PluginShelfIdentity.defaults)
    @AppStorage(ShelfAppearance.storageKey, store: PluginShelfIdentity.defaults) private var appearance: ShelfAppearance = .system
    @AppStorage(ShelfPreference.reduceMotion, store: PluginShelfIdentity.defaults) private var reduceMotion = false

    var body: some Scene {
        Window(PluginShelfIdentity.displayName, id: "main") {
            ShelfWindow(installers: installers, appearance: $appearance)
                .equatable()
                .environment(model).environmentObject(installers)
                .defaultAppStorage(PluginShelfIdentity.defaults)
                .environment(\.shelfMotionOverride, reduceMotion ? true : nil)
                .frame(minWidth: 890, minHeight: 560)
                .shelfAppearance(appearance)
                .task { if !model.inventoryReady { model.start() } }
        }
        .defaultSize(width: 1280, height: 760)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            ShelfWindowCommands(model: model, installers: installers)
            CommandGroup(after: .sidebar) {
                Menu("外观") { ShelfAppearancePicker(selection: $appearance) }
            }
        }

        Settings {
            ShelfSettings(appearance: $appearance)
                .defaultAppStorage(PluginShelfIdentity.defaults)
                .shelfAppearance(appearance)
        }
    }
}

@MainActor
private struct ShelfPageActions {
    let model: Model
    let installers: ShelfModel

    var searchTitle: String {
        switch model.page {
        case .installers: "搜索安装包"
        case .receipts: "搜索安装收据"
        default: "搜索插件库"
        }
    }

    var canUseInstallerCommands: Bool {
        model.page == .installers && installers.recognitionReport == nil &&
            installers.presentedIssues == nil && installers.trashRequest == nil
    }

    var canArchiveInstallers: Bool {
        canUseInstallerCommands && installers.canArchive && installers.visibleCheckedCount > 0
    }

    var canSearch: Bool {
        switch model.page {
        case .installers: canUseInstallerCommands && installers.loadError == nil
        case .receipts: !model.scanningReceipts && !model.receipts.isEmpty
        default: true
        }
    }

    func navigateInstallers(to page: ShelfPage) {
        if canUseInstallerCommands { installers.page = page }
    }

    func archiveInstallers() {
        if canArchiveInstallers { installers.archiveChecked() }
    }

    func search() {
        guard canSearch else { return }
        switch model.page {
        case .installers: installers.focusSearch()
        case .receipts: model.receiptSearchRequest = UUID()
        default: model.focusLibrarySearch()
        }
    }

    var refreshTitle: String {
        switch model.page {
        case .installers: "刷新管理目录"
        case .receipts: "刷新插件和安装收据"
        default: "刷新插件库"
        }
    }

    func canRefresh(installerBusy: String?) -> Bool {
        model.page == .installers ? canUseInstallerCommands && installerBusy == nil : model.busy == nil
    }

    func refresh() {
        guard canRefresh(installerBusy: installers.busy) else { return }
        if model.page == .installers { installers.refresh() } else { model.refresh() }
    }
}

private struct ShelfWindowCommands: Commands {
    let model: Model
    @ObservedObject var installers: ShelfModel
    @FocusedValue(\.shelfSidebarToggle) private var sidebarToggle

    var body: some Commands {
        let actions = ShelfPageActions(model: model, installers: installers)
        // Only the main scene publishes this token, including while editing a search field.
        let mainFocused = sidebarToggle != nil
        CommandGroup(replacing: .sidebar) {
            Button("切换侧边栏") { sidebarToggle?.toggle() }
                .keyboardShortcut("s", modifiers: [.control, .command])
                .disabled(!mainFocused)
        }
        CommandMenu("前往") {
            ForEach(ShelfSidebarNavigation.order.indices, id: \.self) { index in
                let page = ShelfSidebarNavigation.order[index]
                Button(page.rawValue) { model.page = page }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                    .disabled(!mainFocused)
            }
            if model.page == .installers {
                Divider()
                ForEach(Array(ShelfPage.allCases.enumerated()), id: \.element) { index, page in
                    Button(page.rawValue) { actions.navigateInstallers(to: page) }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [.command, .option])
                        .disabled(!mainFocused || !actions.canUseInstallerCommands)
                }
            }
        }
        CommandMenu("插件") {
            Button(actions.searchTitle, action: actions.search)
                .keyboardShortcut("f")
                .disabled(!mainFocused || !actions.canSearch)
            Button(actions.refreshTitle, action: actions.refresh)
                .keyboardShortcut("r")
                .disabled(!mainFocused || !actions.canRefresh(installerBusy: installers.busy))
            if model.page == .installers {
                Button("归档已勾选项目", action: actions.archiveInstallers)
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                    .disabled(!mainFocused || !actions.canArchiveInstallers)
            }
            Button("安装本地插件…") { model.install() }
                .keyboardShortcut("o").disabled(!mainFocused || model.busy != nil)
            Button("导出插件清单…") { model.export() }
                .keyboardShortcut("e", modifiers: [.command, .shift]).disabled(!mainFocused)
        }
    }
}

private struct ShelfSidebarToggleKey: FocusedValueKey {
    typealias Value = ShelfSidebarToggle
}

private extension FocusedValues {
    var shelfSidebarToggle: ShelfSidebarToggle? {
        get { self[ShelfSidebarToggleKey.self] }
        set { self[ShelfSidebarToggleKey.self] = newValue }
    }
}

struct MainView: View {
    @EnvironmentObject private var installers: ShelfModel
    @Binding private var appearance: ShelfAppearance

    init(appearance: Binding<ShelfAppearance> = .constant(.system)) {
        _appearance = appearance
    }

    var body: some View {
        ShelfWindow(installers: installers, appearance: $appearance)
            .equatable()
    }
}

private struct ShelfWindow: View, Equatable {
    @Environment(Model.self) private var m
    @Environment(\.shelfColors) private var colors
    let installers: ShelfModel
    private let appearanceValue: ShelfAppearance
    @State private var finder = false
    @State private var warnings = false
    @State private var rules = false
    @State private var installerPage: ShelfPage
    @State private var installerBusy: String?
    @State private var sidebarToggle = ShelfSidebarToggle()
    @Binding private var appearance: ShelfAppearance

    init(installers: ShelfModel, appearance: Binding<ShelfAppearance>) {
        self.installers = installers
        _installerPage = State(initialValue: installers.page)
        _installerBusy = State(initialValue: installers.busy)
        _appearance = appearance
        appearanceValue = appearance.wrappedValue
    }

    // Installer file-level changes are observed by the installer page. The
    // window chrome only needs to react to the destination and busy status.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.installers === rhs.installers && lhs.appearanceValue == rhs.appearanceValue
    }

    var body: some View {
        @Bindable var m = m
        let actions = ShelfPageActions(model: m, installers: installers)
        NavigationSplitView {
            sidebar
                .environment(\.shelfSharesSurface, true)
                .foregroundStyle(colors.ink)
                .background(colors.sidebarSurface, ignoresSafeAreaEdges: .vertical)
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(min: 164, ideal: 198, max: 246)
        } detail: {
            ShelfPageViewport(page: m.page, installerPage: m.page == .installers ? installerPage : nil,
                              model: m, installers: installers, sidebarToggle: sidebarToggle,
                              finder: finder, warnings: $warnings)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .focusedSceneValue(\.shelfSidebarToggle, sidebarToggle)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button("切换侧边栏", systemImage: "sidebar.leading", action: sidebarToggle.toggle)
                    .help("切换侧边栏（⌃⌘S）")
            }
            #if canImport(SwiftUI, _version: 7.0)
            if #available(macOS 26, *) {
                ToolbarSpacer(.flexible, placement: .primaryAction)
            }
            #endif
            ToolbarItemGroup(placement: .primaryAction) {
                Button("搜索", systemImage: "magnifyingglass", action: actions.search)
                    .help(actions.searchTitle + "（⌘F）")
                    .disabled(!actions.canSearch)
                Button("刷新", systemImage: "arrow.clockwise", action: actions.refresh)
                    .help(actions.refreshTitle + "（⌘R）")
                    .disabled(!actions.canRefresh(installerBusy: installerBusy))
            }
            #if canImport(SwiftUI, _version: 7.0)
            if #available(macOS 26, *) {
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
            #endif
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    ShelfAppearancePicker(selection: $appearance)
                } label: {
                    Label("外观", systemImage: appearance.symbol)
                }
                .menuIndicator(.hidden)
                .help("外观 · " + appearance.title)
                .accessibilityLabel("外观")
                .accessibilityValue(appearance.title)
            }
        }
        .toolbarBackground(colors.toolbarSurface, for: .windowToolbar)
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        .shelfType(.body)
        .tint(colors.primary)
        .onReceive(installers.$page.removeDuplicates()) { installerPage = $0 }
        .onReceive(installers.$busy.removeDuplicates()) { installerBusy = $0 }
        .onChange(of: m.page) { _, page in if page == .receipts { m.loadReceipts() } }
        .sheet(isPresented: $m.hostPanel) { HostVisibilitySheet().environment(m) }
        .sheet(item: $m.plan) { plan in DeactivationSheet(plan: plan, finder: finder).environment(m) }
        .sheet(item: $m.organizePlan) { plan in OrganizationSheet(plan: plan).environment(m) }
        .sheet(isPresented: $rules) { RulesView().environment(m) }
        .sheet(isPresented: $warnings) { TextReport(title: "扫描提示", lines: m.warnings) }
        .alert("操作提示", isPresented: Binding(get: { m.message != nil }, set: { if !$0 { m.message = nil } })) {
            Button("好") { m.message = nil }
        } message: { Text(m.message ?? "") }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ShelfMark()
                Text(PluginShelfIdentity.displayName)
                    .font(.system(size: 16, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.86)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            ShelfSidebarNavigation(selected: m.page) { m.page = $0 }

            if let busy = m.page == .installers ? installerBusy : m.busy {
                HStack(alignment: .top, spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text(busy).shelfType(.supporting).foregroundStyle(colors.muted)
                }
                .padding(.horizontal, 16)
                .accessibilityElement(children: .combine)
                if busy.hasPrefix("正在核对或移动") || busy.hasPrefix("正在批量授权移动") || busy == "正在移至废纸篓" {
                    Button("停止后续项目") { m.cancelWork() }
                        .buttonStyle(ShelfButtonStyle(.tonal, compact: true)).padding(.horizontal, 10)
                }
            }

            Divider()
                .padding(.horizontal, 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if m.page == .installers {
                    InstallerFolderButtons()
                } else {
                    Button("保护与忽略规则", systemImage: "lock.shield") { rules = true }
                    Toggle(isOn: $finder) {
                        Text("批量授权移动").padding(.leading, 4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.checkbox).controlSize(.small)
                    .shelfType(.label).foregroundStyle(colors.muted)
                    .padding(.horizontal, 11)
                    .frame(minHeight: ShelfMetrics.compactHeight)
                    .help("移入恢复区或恢复原位时，按需申请一次管理员授权。移至废纸篓由系统单独处理。")
                }
            }
            .labelStyle(SidebarFooterLabelStyle())
            .buttonStyle(ShelfButtonStyle(.quiet, compact: true))
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
    }

}

private struct SidebarFooterLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.frame(width: 14)
            configuration.title
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
