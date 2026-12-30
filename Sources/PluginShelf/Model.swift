import SwiftUI
import Observation
import AppKit
import UniformTypeIdentifiers
import RackCore
import os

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
@Observable
final class Model {
    let layout: RackCore.Layout
    var page = Page.library
    @ObservationIgnored var cachedCatalog: CatalogIndex?
    private(set) var catalogRevision = 0
    var inventory = Inventory() {
        didSet {
            invalidateCatalog()
            prepareSnapshotDifferences()
        }
    }
    var history: [Batch] = []
    var historyWarnings: [String] = []
    var vaultSelectedBatch: UUID?
    var vaultSelectedEntries = Set<UUID>()
    var warnings: [String] { inventory.warnings + historyWarnings + receiptWarnings }
    var receipts: [Receipt] = []
    var receiptQuery = ""
    var receiptSearchRequest: UUID?
    var receiptReady = false
    var forgetConfirm: Receipt?
    var selectedPackage: String?
    var details = PackageDetails()
    var packageSelection = Set<String>()
    var selected = Set<String>()
    var query = ""
    var librarySearchRequest: UUID?
    var format: Format?
    var scope = "全部位置"
    var catalogFilter = CatalogFilter()
    var catalogSort = CatalogOrder.name.comparator
    var focusedFamily: String?
    var overrides: [String: CatalogOverride] = [:] { didSet { invalidateCatalog() } }
    var favorites = Set<String>() {
        didSet {
            guard oldValue != favorites else { return }
            cachedCatalog = cachedCatalog?.updatingFavorites(favorites, replacing: oldValue)
            catalogRevision &+= 1
        }
    }
    var savedSearches: [SavedSearch] = []
    var receiptDates: [String: Date] = [:] { didSet { invalidateCatalog() } }
    var organizePlan: OrganizationPlan?
    var hostPanel = false
    var hostPlan: HostVisibilityPlan?
    var hostResult: HostVisibilityResult?
    var hostRoots: [String]
    var plan: Plan?
    var message: String?
    var busy: String?
    var scanningReceipts = false
    private var receiptStatus = ReceiptScanStatus()
    var receiptProgress: String {
        get { receiptStatus.text }
        set { receiptStatus.text = newValue }
    }
    var receiptWarnings: [String] = []
    var baseline: Snapshot? {
        didSet {
            if oldValue?.date != baseline?.date { snapshotSelectedPath = nil }
            prepareSnapshotDifferences()
        }
    }
    var snapshotSelectedPath: String?
    private(set) var preparedSnapshotDifferences: [Snapshot.Change]? = []
    var filters: Set<String> = [] { didSet { indexProtectedAncestors() } }
    var ignored = Set<String>()
    var inventoryReady = false
    @ObservationIgnored private let receiptReader: Receipts
    @ObservationIgnored private var receiptTask: Task<Void, Never>?
    @ObservationIgnored private var detailsTask: Task<Void, Never>?
    @ObservationIgnored private var snapshotTask: Task<Void, Never>?
    @ObservationIgnored private var operationID = UUID()
    @ObservationIgnored private var activeTask: Task<Void, Never>?
    @ObservationIgnored private var protectedAncestors = Set<String>()
    let defaults: UserDefaults
    init(layout: RackCore.Layout = Layout(), defaults: UserDefaults = .standard, receiptReader: Receipts = Receipts()) {
        self.layout = layout; self.defaults = defaults
        self.receiptReader = receiptReader
        page = Page.startupPage(for: defaults.string(forKey: ShelfPreference.startupPage))
        hostRoots = defaults.stringArray(forKey: "hostScanFolders") ?? []
        filters = Set(defaults.stringArray(forKey: "protectedPaths") ?? [])
        indexProtectedAncestors()
        ignored = Set(defaults.stringArray(forKey: "ignoredReceipts") ?? [])
        favorites = Set(defaults.stringArray(forKey: "catalogFavorites") ?? [])
        if let data = defaults.data(forKey: "catalogOverrides") {
            overrides = (try? JSONDecoder().decode([String: CatalogOverride].self, from: data)) ?? [:]
        }
        if let data = defaults.data(forKey: "catalogSavedSearches") {
            savedSearches = (try? JSONDecoder().decode([SavedSearch].self, from: data)) ?? []
        }
    }
    private func invalidateCatalog() {
        cachedCatalog = nil
        catalogRevision &+= 1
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
    var chosen: [Plugin] { selectedCatalog.map(\.plugin) }
    var differences: [Snapshot.Change] {
        preparedSnapshotDifferences ?? baseline.map { Snapshot(inventory.plugins).changeEntries(from: $0) } ?? []
    }

    private func prepareSnapshotDifferences() {
        snapshotTask?.cancel()
        guard let baseline else {
            snapshotTask = nil
            preparedSnapshotDifferences = []
            return
        }

        preparedSnapshotDifferences = nil
        let plugins = inventory.plugins
        snapshotTask = Task.detached(priority: .utility) { [weak self] in
            guard !Task.isCancelled else { return }
            let changes = Snapshot(plugins).changeEntries(from: baseline)
            await self?.publishSnapshotDifferences(changes)
        }
    }

    private func publishSnapshotDifferences(_ changes: [Snapshot.Change]) {
        guard !Task.isCancelled else { return }
        preparedSnapshotDifferences = changes
        snapshotTask = nil
    }
    func displayPath(_ path: String) -> String {
        let userLibrary = layout.libraries[0].path
        return path.hasPrefix(userLibrary + "/") ? "~/Library" + path.dropFirst(userLibrary.count) : path
    }
    func protect(_ paths: [String], add: Bool) {
        if add { filters.formUnion(paths) } else { filters.subtract(paths) }
        defaults.set(Array(filters).sorted(), forKey: "protectedPaths")
    }
    func locked(_ path: String) -> Bool {
        guard !filters.isEmpty else { return false }
        if filters.contains("/") || filters.contains(path) || protectedAncestors.contains(path) { return true }
        return path.indices.contains { path[$0] == "/" && filters.contains(String(path[..<$0])) }
    }

    private func indexProtectedAncestors() {
        protectedAncestors.removeAll(keepingCapacity: true)
        for path in filters {
            for separator in path.indices where path[separator] == "/" {
                protectedAncestors.insert(String(path[..<separator]))
            }
        }
    }
    func start() {
        refresh(readSavedBaseline: true)
    }

    func refresh() {
        refresh(readSavedBaseline: false)
    }

    private func refresh(readSavedBaseline: Bool) {
        guard busy == nil else { return }
        receiptTask?.cancel(); receiptTask = nil; scanningReceipts = false
        detailsTask?.cancel(); selectedPackage = nil; details = PackageDetails(); packageSelection = []
        receipts = []; receiptReady = false; receiptWarnings = []
        run("正在扫描插件目录") { [layout] in
            if readSavedBaseline {
                let url = layout.store.appendingPathComponent("baseline.json")
                do {
                    let saved = try await Task.detached(priority: .utility) { () throws -> Snapshot? in
                        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
                        return try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: url))
                    }.value
                    if let saved { self.baseline = saved }
                } catch {
                    self.message = "基准清单读取失败：" + error.localizedDescription
                }
            }
            await self.reloadInventory()
            (self.history, self.historyWarnings) = try await Task.detached { try Vault(layout).readHistory() }.value
            self.loadReceipts()
        }
    }
    func reloadInventory() async {
        let layout = self.layout
        let revision = catalogRevision
        let dates = receiptDates, overrides = self.overrides, favorites = self.favorites
        let sort = catalogSort
        let (scanned, data, nameOrder, indices) = await Task.detached {
            let scanned = scan(layout)
            let data = CatalogData(scanned.plugins, receiptDates: dates, overrides: overrides, favorites: favorites)
            // scan() already applies the same natural name and path tie-breaks as the catalog.
            let nameOrder = Array(scanned.plugins.indices)
            return (scanned, data, nameOrder, data.indices(sortedBy: sort, nameOrder: nameOrder))
        }.value
        let inputsMatch = revision == catalogRevision
        if !selected.isEmpty { selected = scanned.retainedSelection(selected, after: inventory) }
        inventory = scanned
        if inputsMatch { cachedCatalog = CatalogIndex(data, preparedOrder: (sort, indices), nameOrder: nameOrder) }
        inventoryReady = true
    }

    func loadReceipts() {
        guard !receiptReady && !scanningReceipts else { return }
        let status = ReceiptScanStatus()
        status.text = "准备读取安装收据"
        receiptStatus = status
        scanningReceipts = true
        let layout = self.layout
        let reader = receiptReader
        receiptTask = Task {
            let progress = ProgressCadence()
            let worker = Task.detached {
                let (rows, warnings) = try await reader.discover(layout) { done, total in
                    guard done == total || progress.shouldPublish() else { return }
                    status.text = "已检查 \(done) / \(total) 张收据"
                }
                var dates: [String: Date] = [:]
                for row in rows {
                    guard let date = row.date else { continue }
                    for path in row.plugins { dates[path] = max(dates[path] ?? date, date) }
                }
                return (rows, warnings, dates)
            }
            do {
                let (rows, warnings, dates) = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                try await prepareCatalog(receiptDates: dates)
                receipts = rows; receiptWarnings = warnings; receiptReady = true
            } catch { if Task.isCancelled { return }; message = error.localizedDescription }
            scanningReceipts = false
        }
    }

    private func prepareCatalog(receiptDates dates: [String: Date]) async throws {
        while receiptDates != dates {
            let revision = catalogRevision
            let plugins = inventory.plugins
            let overrides = self.overrides, favorites = self.favorites, sort = catalogSort
            let existing = cachedCatalog?.data
            let nameOrder = cachedCatalog?.preparedOrder(for: CatalogOrder.name.comparator)
            let unchangedOrder = sort.keyPath == \CatalogItem.date ? nil : cachedCatalog?.preparedOrder(for: sort)
            let worker = Task.detached(priority: .utility) {
                if var data = existing {
                    data.updateReceiptDates(dates)
                    return (data, unchangedOrder ?? data.indices(sortedBy: sort, nameOrder: nameOrder))
                }
                let data = CatalogData(plugins, receiptDates: dates, overrides: overrides, favorites: favorites)
                return (data, data.indices(sortedBy: sort))
            }
            let (data, indices) = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            try Task.checkCancellation()
            // Keep concurrent edits and inventory refreshes in the rebuilt index.
            guard revision == catalogRevision else { continue }
            receiptDates = dates
            cachedCatalog = CatalogIndex(data, preparedOrder: (sort, indices), nameOrder: nameOrder)
        }
    }
    private func matchesReceipt(_ id: String) -> Bool {
        !ignored.contains(id) && (receiptQuery.isEmpty || id.localizedCaseInsensitiveContains(receiptQuery))
    }

    var visibleReceipts: [Receipt] {
        if ignored.isEmpty && receiptQuery.isEmpty { return receipts }
        return receipts.filter { matchesReceipt($0.id) }
    }

    var visibleSelectedReceipt: Receipt? {
        guard let id = selectedPackage, !scanningReceipts, matchesReceipt(id) else { return nil }
        return receipts.first { $0.id == id }
    }

    func showPackage(_ id: String?) {
        detailsTask?.cancel(); details = PackageDetails(); packageSelection = []
        guard let receipt = receipts.first(where: { $0.id == id }) else { return }
        let layout = self.layout
        let reader = receiptReader
        detailsTask = Task {
            let worker = Task.detached { try reader.details(receipt, layout: layout) }
            do {
                let detail = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                details = detail; packageSelection = Set(detail.candidates.filter { $0.role == .plugin && !locked($0.path) }.map(\.id))
            } catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
    }
    func previewLibrary(ids: Set<String>? = nil) {
        do {
            var protected: [String] = []
            var items: [Candidate] = []
            for row in catalogResults.selected(ids ?? selected) {
                if locked(row.id) { protected.append(row.id) }
                else { items.append(try inventory.candidate(at: row.id)) }
            }
            makePlan(items, receipt: false, protected: protected)
        } catch { message = "预览失败，请刷新插件库。\n" + error.localizedDescription }
    }
    func previewOrganization(_ rule: OrganizationRule) {
        let catalog = selectedCatalog
        let protected = filters
        run("正在检查插件目录") { [layout, inventory] in
            self.organizePlan = try await Task.detached {
                try Organizer(layout, inventory: inventory).plan(catalog, rule: rule, protected: protected)
            }.value
        }
    }
    func organize(_ plan: OrganizationPlan) {
        organizePlan = nil
        run("正在整理插件目录") { [layout] in
            let result = try await Task.detached { try Vault(layout).organize(plan) }.value
            self.transferCatalogSettings(result.entries)
            self.scanAfterOperation(result)
        }
    }
    func transferCatalogSettings(_ entries: [Entry], restoring ids: Set<UUID>? = nil) {
        guard !overrides.isEmpty || !favorites.isEmpty else { return }
        var edits = overrides
        var stars = favorites
        // Later moves can refer to earlier destinations. Preserve batch order but publish each setting once.
        for entry in entries {
            guard let destination = entry.organizedPath else { continue }
            let old: String, new: String
            if let ids {
                guard ids.contains(entry.id), entry.state == .restored else { continue }
                (old, new) = (destination, entry.original)
            } else {
                guard entry.state == .organized else { continue }
                (old, new) = (entry.original, destination)
            }
            if let value = edits.removeValue(forKey: old) { edits[new] = value.isEmpty ? nil : value }
            if stars.remove(old) != nil { stars.insert(new) }
        }
        if edits != overrides { overrides = edits; saveOverrides() }
        if stars != favorites { favorites = stars; saveFavorites() }
    }
    func prepareForget() {
        guard let receipt = visibleSelectedReceipt else { return }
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
        guard visibleSelectedReceipt != nil else { return }
        let items = details.candidates.filter { packageSelection.contains($0.path) && !locked($0.path) }
        makePlan(items, receipt: true)
    }
    private func makePlan(_ items: [Candidate], receipt: Bool, protected: [String] = []) {
        guard !items.isEmpty else { return }
        run("正在核对预览与大小") {
            let worker = Task.detached { try preview(items) }
            var result = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            result.retained += protected.map { self.displayPath($0) + " · 受保护" }
            self.plan = Plan(preview: result, receipt: receipt)
        }
    }
    func stage(_ plan: Plan, finder: Bool, trashAfter: Bool = false) {
        self.plan = nil
        let items = plan.items.filter { !locked($0.path) }
        run("正在暂存选中项目") { [layout] in
            let authorizationProgress = self.batchAuthorizationProgress()
            let id = self.operationID
            let cadence = ProgressCadence()
            let worker = Task.detached {
                try Vault(layout).stage(items, finder: finder, authorizationProgress: authorizationProgress, progress: { path in
                    guard cadence.shouldPublish() else { return }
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
                let disposal = Task.detached { try Vault(layout).finish(id, entries: staged, trash: true) }
                batch = try await withTaskCancellationHandler { try await disposal.value } onCancel: { disposal.cancel() }
            }
            self.scanAfterOperation(batch)
        }
    }
    func finish(_ batch: Batch, ids: Set<UUID>, trash: Bool, finder: Bool) {
        run(trash ? "正在移至废纸篓" : "正在恢复原始路径") { [layout] in
            let authorizationProgress = self.batchAuthorizationProgress()
            let worker = Task.detached {
                try Vault(layout).finish(batch.id, entries: ids, trash: trash, finder: finder, authorizationProgress: authorizationProgress)
            }
            let result = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            self.transferCatalogSettings(result.entries, restoring: ids)
            self.scanAfterOperation(result, affected: ids)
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

    private func scanAfterOperation(_ batch: Batch, affected: Set<UUID>? = nil) {
        let issues = batch.entries.filter { !$0.note.isEmpty && (affected?.contains($0.id) ?? true) }
        if let first = issues.first {
            if issues.allSatisfy({ $0.note == first.note }) {
                message = "\(issues.count) 项未完成。\n" + first.note
            } else {
                message = "有 \(issues.count) 项需要核查。\n" + issues.prefix(3).map {
                    URL(fileURLWithPath: $0.original).lastPathComponent + " · " + $0.note
                }.joined(separator: "\n")
            }
        }
        if let index = history.firstIndex(where: { $0.id == batch.id }) { history[index] = batch }
        else { history.insert(batch, at: 0) }
        vaultSelectedBatch = batch.id
        vaultSelectedEntries = Set(issues.filter { $0.state == .stored || $0.state == .organized }.map(\.id))
        page = .vault
        busy = nil; refresh()
    }
    func record() {
        guard inventoryReady else { return }
        let snap = Snapshot(inventory.plugins)
        do {
            try FileManager.default.createDirectory(at: layout.store, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(snap).write(to: layout.store.appendingPathComponent("baseline.json"), options: .atomic)
            baseline = snap
        } catch { message = error.localizedDescription }
    }
    func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]; panel.nameFieldStringValue = "PluginShelf-inventory.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(Snapshot(inventory.plugins)).write(to: url, options: .atomic)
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

// Each scan owns its latest value. A cancelled worker cannot publish into a
// later scan, and a scan with no visible reader never enqueues UI work.
@Observable private final class ReceiptScanStatus: Sendable {
    private let latest = OSAllocatedUnfairLock(initialState: "")

    var text: String {
        get {
            access(keyPath: \.text)
            return latest.withLock { $0 }
        }
        set {
            withMutation(keyPath: \.text) { latest.withLock { $0 = newValue } }
        }
    }
}

private struct ProgressCadence: Sendable {
    private let last = OSAllocatedUnfairLock(initialState: UInt64(0))

    func shouldPublish() -> Bool {
        last.withLock { last in
            let now = DispatchTime.now().uptimeNanoseconds
            guard last == 0 || now - last >= 80_000_000 else { return false }
            last = now
            return true
        }
    }
}
