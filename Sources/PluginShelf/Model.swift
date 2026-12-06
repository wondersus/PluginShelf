import SwiftUI
import AppKit
import UniformTypeIdentifiers
import RackCore

enum Page: String, CaseIterable {
    case library = "插件库", receipts = "安装收据", vault = "恢复区", snapshots = "清单对比"
    case installers = "安装包"
    var symbol: String {
        switch self { case .library: return "slider.vertical.3"; case .receipts: return "doc.text.magnifyingglass"
        case .vault: return "archivebox"; case .snapshots: return "square.stack.3d.up"
        case .installers: return "shippingbox" }
    }
}
struct Plan: Identifiable {
    let id = UUID()
    let preview: RackCore.Preview
    var items: [Candidate] { preview.ready }
    let receipt: Bool
}

@MainActor
final class Model: ObservableObject {
    let layout: RackCore.Layout
    @Published var page = Page.library
    @Published var inventory = Inventory()
    @Published var history: [Batch] = []
    @Published var historyWarnings: [String] = []
    var warnings: [String] { inventory.warnings + historyWarnings + receiptWarnings }
    @Published var receipts: [Receipt] = []
    @Published var receiptReady = false
    @Published var forgetConfirm: Receipt?
    @Published var selectedPackage: String?
    @Published var details = PackageDetails()
    @Published var packageSelection = Set<String>()
    @Published var selected = Set<String>()
    @Published var query = ""
    @Published var librarySearchRequest: UUID?
    @Published var format: Format?
    @Published var scope = "全部位置"
    @Published var catalogFilter = CatalogFilter()
    @Published var catalogSort = CatalogOrder.name.comparator
    @Published var focusedFamily: String?
    @Published var overrides: [String: CatalogOverride] = [:]
    @Published var favorites = Set<String>()
    @Published var savedSearches: [SavedSearch] = []
    @Published var receiptDates: [String: Date] = [:]
    @Published var organizePlan: OrganizationPlan?
    @Published var hostPanel = false
    @Published var hostPlan: HostVisibilityPlan?
    @Published var hostResult: HostVisibilityResult?
    @Published var hostRoots: [String]
    @Published var plan: Plan?
    @Published var message: String?
    @Published var busy: String?
    @Published var scanningReceipts = false
    @Published var receiptProgress = ""
    @Published var receiptWarnings: [String] = []
    @Published var baseline: Snapshot?
    @Published private(set) var baselineReadError: String?
    @Published var filters: Set<String> = []
    @Published var ignored = Set<String>()
    @Published var inventoryReady = false
    private var receiptTask: Task<Void, Never>?
    private var receiptScanID: UUID?
    private var detailsTask: Task<Void, Never>?
    private var operationID = UUID()
    private var activeTask: Task<Void, Never>?
    let defaults: UserDefaults
    init(layout: RackCore.Layout = Layout(), defaults: UserDefaults = .standard) {
        self.layout = layout; self.defaults = defaults
        hostRoots = defaults.stringArray(forKey: "hostScanFolders") ?? []
        filters = Set(defaults.stringArray(forKey: "protectedPaths") ?? [])
        ignored = Set(defaults.stringArray(forKey: "ignoredReceipts") ?? [])
        favorites = Set(defaults.stringArray(forKey: "catalogFavorites") ?? [])
        if let data = defaults.data(forKey: "catalogOverrides") {
            overrides = (try? JSONDecoder().decode([String: CatalogOverride].self, from: data)) ?? [:]
        }
        if let data = defaults.data(forKey: "catalogSavedSearches") {
            savedSearches = (try? JSONDecoder().decode([SavedSearch].self, from: data)) ?? []
        }
    }
    func ignore(_ id: String, value: Bool) {
        if value { ignored.insert(id); if selectedPackage == id { selectedPackage = nil } }
        else { ignored.remove(id) }
        defaults.set(Array(ignored).sorted(), forKey: "ignoredReceipts")
    }
    func chooseProtection() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = true; panel.allowsMultipleSelection = true
        panel.prompt = "保护所选路径"
        if panel.runModal() == .OK { protect(panel.urls.map(\.path), add: true) }
    }
    var visible: [Plugin] { visibleCatalog.map(\.plugin) }
    var chosen: [Plugin] { visible.filter { selected.contains($0.path) } }
    var canExportSnapshot: Bool { inventoryReady && busy == nil }
    var canRecordSnapshot: Bool { canExportSnapshot && inventory.warnings.isEmpty }
    private var baselineURL: URL { layout.store.appendingPathComponent("baseline.json") }
    var differences: [Snapshot.Change] {
        guard canRecordSnapshot, let baseline else { return [] }
        return Snapshot(inventory.plugins).changeEntries(from: baseline)
    }
    func displayPath(_ path: String) -> String {
        let userLibrary = layout.libraries[0].path
        return path.hasPrefix(userLibrary + "/") ? "~/Library" + path.dropFirst(userLibrary.count) : path
    }
    func protect(_ paths: [String], add: Bool) {
        if add {
            filters.formUnion(paths)
            let unprotected = packageSelection.filter { !locked($0) }
            if unprotected != packageSelection { packageSelection = unprotected }
        } else {
            filters.subtract(paths)
        }
        defaults.set(Array(filters).sorted(), forKey: "protectedPaths")
    }
    func locked(_ path: String) -> Bool {
        filters.contains { $0 == "/" || path == $0 || path.hasPrefix($0 + "/") || $0.hasPrefix(path + "/") }
    }
    func start() {
        baseline = nil
        baselineReadError = nil
        do {
            baseline = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: baselineURL))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // A new workspace has no saved baseline.
        } catch {
            let reason = error.localizedDescription
            baselineReadError = reason
            message = "基准清单读取失败。\n" + reason
        }
        refresh()
    }
    func refresh() {
        guard busy == nil else { return }
        receiptScanID = nil
        receiptTask?.cancel(); receiptTask = nil; scanningReceipts = false
        detailsTask?.cancel(); selectedPackage = nil; details = PackageDetails(); packageSelection = []
        receiptDates = [:]
        receipts = []; receiptReady = false; receiptWarnings = []
        run("正在扫描插件目录") { [layout] in
            let inventory = await Task.detached { scan(layout) }.value
            self.inventory = inventory; self.inventoryReady = true
            self.selected.formIntersection(inventory.plugins.map(\.id))
            (self.history, self.historyWarnings) = try await Task.detached { try Vault(layout).readHistory() }.value
            self.loadReceipts()
        }
    }
    func loadReceipts() {
        guard !receiptReady && !scanningReceipts else { return }
        let scanID = UUID()
        receiptScanID = scanID
        scanningReceipts = true; receiptProgress = "准备读取安装收据"
        let layout = self.layout
        receiptTask = Task {
            let worker = Task.detached {
                try Receipts().discover(layout) { done, total in
                    Task { @MainActor in
                        guard self.receiptScanID == scanID else { return }
                        self.receiptProgress = "已检查 \(done) / \(total) 张收据"
                    }
                }
            }
            do {
                let (rows, warnings) = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                var dates: [String: Date] = [:]
                for row in rows {
                    guard let date = row.date else { continue }
                    for path in row.plugins { dates[path] = max(dates[path] ?? date, date) }
                }
                receiptDates = dates
                receipts = rows; receiptWarnings = warnings; receiptReady = true
            } catch { if Task.isCancelled { return }; message = error.localizedDescription }
            receiptScanID = nil
            receiptTask = nil
            scanningReceipts = false
        }
    }
    func showPackage(_ id: String?) {
        detailsTask?.cancel(); details = PackageDetails(); packageSelection = []
        guard let receipt = receipts.first(where: { $0.id == id }) else { return }
        let layout = self.layout
        detailsTask = Task {
            do {
                let detail = try await Task.detached { try Receipts().details(receipt, layout: layout) }.value
                try Task.checkCancellation()
                details = detail; packageSelection = Set(detail.candidates.filter { $0.role == .plugin && !locked($0.path) }.map(\.id))
            } catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
    }
    func previewLibrary() {
        let paths = chosen.filter { !locked($0.path) }.map(\.path)
        guard !paths.isEmpty else { return }
        makePlan(receipt: false) {
            var items: [Candidate] = []
            var skipped: [String] = []
            for path in paths {
                try Task.checkCancellation()
                do {
                    items.append(try Candidate(path))
                } catch let error as POSIXError where error.code == .ENOENT {
                    skipped.append(path + " · 找不到插件，请刷新插件库")
                } catch {
                    skipped.append(path + " · " + error.localizedDescription)
                }
            }
            var result = try preview(items)
            result.retained.insert(contentsOf: skipped, at: 0)
            return result
        }
    }
    func previewOrganization(_ rule: OrganizationRule) {
        let catalog = visibleCatalog.filter { selected.contains($0.id) }
        let protected = filters
        run("正在检查插件目录") { [layout] in
            self.organizePlan = try await Task.detached {
                try Organizer(layout).plan(catalog, rule: rule, protected: protected)
            }.value
        }
    }
    func organize(_ plan: OrganizationPlan) {
        organizePlan = nil
        run("正在整理插件目录") { [layout] in
            let result = try await Task.detached { try Vault(layout).organize(plan) }.value
            self.transferCatalogSettings(result.entries.compactMap { entry in
                guard entry.state == .organized, let destination = entry.organizedPath else { return nil }
                return (entry.original, destination)
            })
            self.scanAfterOperation(result.entries)
        }
    }
    func prepareForget() {
        guard let receipt = receipts.first(where: { $0.id == selectedPackage }) else { return }
        run("正在核查剩余安装文件") { [layout] in
            try await Task.detached { try Receipts().checkForget(receipt, layout: layout) }.value
            self.forgetConfirm = receipt
        }
    }
    func forget(_ receipt: Receipt) {
        forgetConfirm = nil
        run("正在请求移除安装收据") { [layout] in
            try await Task.detached { try Receipts().forget(receipt, layout: layout) }.value
            self.busy = nil; self.refresh()
        }
    }
    func previewPackage() {
        let items = details.candidates.filter { packageSelection.contains($0.path) && !locked($0.path) }
        guard !items.isEmpty else { return }
        makePlan(receipt: true) { try preview(items) }
    }
    private func makePlan(receipt: Bool, build: @escaping @Sendable () throws -> RackCore.Preview) {
        run("正在核对预览与大小") {
            let worker = Task.detached { try build() }
            let result = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            self.plan = Plan(preview: result, receipt: receipt)
        }
    }
    func stage(_ plan: Plan, finder: Bool, trashAfter: Bool = false) {
        self.plan = nil
        let items = plan.items.filter { !locked($0.path) }
        run("正在暂存选中项目") { [layout] in
            let authorizationProgress = self.batchAuthorizationProgress()
            let id = self.operationID
            let worker = Task.detached {
                try Vault(layout).stage(items, finder: finder, authorizationProgress: authorizationProgress, progress: { path in
                    Task { @MainActor in
                        guard self.operationID == id, self.busy != nil else { return }
                        self.busy = "正在核对或移动  " + URL(fileURLWithPath: path).lastPathComponent
                    }
                })
            }
            var batch = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            let staged = Set(batch.entries.filter { $0.state == .stored }.map(\.id))
            if trashAfter && !Task.isCancelled && !staged.isEmpty {
                self.busy = "正在移至废纸篓"
                let id = batch.id
                batch = try await Task.detached { try Vault(layout).finish(id, entries: staged, trash: true) }.value
            }
            self.scanAfterOperation(batch.entries)
        }
    }
    func finish(_ batch: Batch, ids: Set<UUID>, trash: Bool, finder: Bool) {
        run(trash ? "正在移至废纸篓" : "正在恢复原始路径") { [layout] in
            let authorizationProgress = self.batchAuthorizationProgress()
            let worker = Task.detached {
                try Vault(layout).finish(batch.id, entries: ids, trash: trash, finder: finder, authorizationProgress: authorizationProgress)
            }
            let result = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            let selectedEntries = result.entries.filter { ids.contains($0.id) }
            self.transferCatalogSettings(selectedEntries.compactMap { entry in
                guard entry.state == .restored, let source = entry.organizedPath else { return nil }
                return (source, entry.original)
            })
            self.scanAfterOperation(selectedEntries)
        }
    }

    func batchAuthorizationProgress() -> @Sendable (Int) -> Void {
        let id = operationID
        return { count in
            Task { @MainActor in
                guard self.operationID == id, self.busy != nil else { return }
                self.busy = "正在批量授权移动 \(count) 项"
            }
        }
    }

    private func scanAfterOperation(_ entries: [Entry]) {
        let issues = entries.filter { !$0.note.isEmpty }
        if !issues.isEmpty { message = "有 \(issues.count) 项需要核查。\n" + issues.prefix(3).map { $0.original + "\n" + $0.note }.joined(separator: "\n\n") }
        page = .vault
        busy = nil; refresh()
    }
    func record(replacingUnreadable: Bool = false) {
        guard canRecordSnapshot, baselineReadError == nil || replacingUnreadable else { return }
        let snap = Snapshot(inventory.plugins)
        do {
            try FileManager.default.createDirectory(at: layout.store, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(snap).write(to: baselineURL, options: .atomic)
            baseline = snap
            baselineReadError = nil
        } catch { message = error.localizedDescription }
    }
    func export() {
        guard canExportSnapshot else { return }
        let snapshot = Snapshot(inventory.plugins)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]; panel.nameFieldStringValue = "PluginShelf-inventory.json"
        if !inventory.warnings.isEmpty { panel.message = "部分插件目录无法读取，文件只包含本次找到的插件。" }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(snapshot).write(to: url, options: .atomic)
        } catch { message = error.localizedDescription }
    }
    func reveal(_ paths: [String]) { NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) }) }
    func install() {
        let panel = NSOpenPanel()
        panel.title = "选择要复制到当前用户插件目录的插件"
        panel.treatsFilePackagesAsDirectories = false; panel.canChooseDirectories = true; panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        run("正在安装 " + url.lastPathComponent) { [layout] in
            _ = try await Task.detached { try installLocal(url, layout: layout) }.value
            self.busy = nil; self.refresh()
        }
    }
    func cancelWork() { activeTask?.cancel() }
    func run(_ title: String, _ work: @escaping () async throws -> Void) {
        guard busy == nil else { return }
        let id = UUID()
        operationID = id
        busy = title
        activeTask = Task {
            do { try await work() } catch { message = error.localizedDescription }
            if operationID == id { busy = nil }
        }
    }
}
