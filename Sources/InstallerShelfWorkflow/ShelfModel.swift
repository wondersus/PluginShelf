import AppKit
import InstallerShelfCore
import SwiftUI

public enum ShelfPage: String, CaseIterable, Identifiable {
    case inbox = "待整理"
    case archive = "已归档"
    case history = "整理记录"

    public var id: Self { self }
    public var symbol: String {
        switch self {
        case .inbox: return "tray.and.arrow.down"
        case .archive: return "archivebox"
        case .history: return "clock.arrow.circlepath"
        }
    }
}

public enum ShelfScope: String, CaseIterable, Identifiable {
    case pending = "全部待整理"
    case ready = "可归档"
    case review = "待确认"
    case kept = "已保留"

    public var id: Self { self }
    public var symbol: String {
        switch self {
        case .pending: return "line.3.horizontal.decrease"
        case .ready: return "archivebox"
        case .review: return "questionmark.circle"
        case .kept: return "pin"
        }
    }

    fileprivate func matches(_ item: InstallerItem) -> Bool {
        switch self {
        case .pending: return !item.isRetained
        case .ready: return !item.isRetained && !item.needsReview
        case .review: return !item.isRetained && item.needsReview
        case .kept: return item.isRetained
        }
    }

    fileprivate var bulkAction: InstallerCheckAction { self == .review ? .selectReview : .selectReady }
}

public enum ShelfFormat: String, Hashable {
    case all = "全部格式"
    case audioPlugins = "音频插件"
    case disk = "DMG"
    case iso = "ISO"
    case package = "PKG"
    case compressed = "压缩包"
    case zip = "ZIP"
    case rar = "RAR"
    case sevenZip = "7z"
    case xip = "XIP"
    case folder = "文件夹"
    case other = "其他"

    public static let categories: [Self] = [.all, .audioPlugins, .disk, .iso, .package, .compressed, .folder, .other]
    public static let compressionFormats: [Self] = [.zip, .rar, .sevenZip, .xip]

    public var category: Self { Self.compressionFormats.contains(self) ? .compressed : self }

    func matches(_ item: InstallerItem) -> Bool {
        switch self {
        case .all, .audioPlugins: return true
        case .disk, .iso: return item.kind == .diskImage && item.format == rawValue
        case .package: return item.kind == .package
        case .compressed: return Self.compressionFormats.contains { $0.matches(item) }
        case .zip, .rar, .sevenZip, .xip: return item.kind == .compressed && item.format == rawValue
        case .folder: return item.kind == .folder
        case .other:
            return item.kind != .diskImage && item.kind != .package && item.kind != .folder
                && !Self.compressed.matches(item)
        }
    }
}

public struct InstallerFileRow: Identifiable, Sendable {
    public let item: InstallerItem
    public let isChecked: Bool
    public var id: String { item.id }
    var checkRank: Int { isChecked ? 1 : 0 }
}

public enum InstallerCheckAction: Equatable {
    case selectAll, selectReady, selectReview, clear

    fileprivate func includes(_ item: InstallerItem) -> Bool {
        switch self {
        case .selectReady: ShelfScope.ready.matches(item)
        case .selectReview: ShelfScope.review.matches(item)
        case .selectAll, .clear: !item.isRetained
        }
    }
}

public enum InstallerCheckCommand {
    case selectAll, toggle, includeReview
}

public enum ShelfOrder: String, CaseIterable {
    case name = "名称"
    case recent = "修改日期"
    case largest = "大小"
    case format = "格式"
    case checked = "勾选"

    public var comparator: KeyPathComparator<InstallerFileRow> {
        switch self {
        case .name: return KeyPathComparator(\.item.name, comparator: .localizedStandard)
        case .format: return KeyPathComparator(\.item.format, comparator: .localizedStandard)
        case .recent: return KeyPathComparator(\.item.modified, order: .reverse)
        case .largest: return KeyPathComparator(\.item.bytes, order: .reverse)
        case .checked: return KeyPathComparator(\.checkRank, order: .reverse)
        }
    }
}

public struct ShelfNotice: Identifiable {
    public let id = UUID()
    public let title: String
    public var batchID: UUID?
    public var issues: [OperationIssue] = []
}

public struct InstallerTrashRequest: Identifiable {
    public let id = UUID()
    public let items: [InstallerItem]
    public let source: InstallerTrashSource
    public let folderName: String
    fileprivate let store: ShelfStore
}

private struct FileListFilter: Equatable {
    let page: ShelfPage
    let format: ShelfFormat
    let scope: ShelfScope
    let query: String
    let excludesAudioPlugins: Bool
    let sort: KeyPathComparator<InstallerFileRow>

    var usesAudioResults: Bool { format == .audioPlugins || excludesAudioPlugins }
}

private struct VisibleFiles {
    let filter: FileListFilter
    let rows: [InstallerFileRow]
    let ids: [String]
    let checkedCount: Int
    let eligibleCount: Int
    let hasUncheckedBulkItems: Bool
    let checkAction: InstallerCheckAction?
    let canIncludeReview: Bool
    let counts: [ShelfScope: Int]

    init(filter: FileListFilter, ordered: [InstallerFileRow]) {
        self.filter = filter
        let scope = filter.scope
        let query = filter.query
        let matches = query.isEmpty ? ordered : ordered.filter { row in
            row.item.name.localizedStandardContains(query)
                || row.item.origin?.originalName.localizedStandardContains(query) == true
        }
        let scoped: [InstallerFileRow]
        if filter.page == .inbox && filter.format != .audioPlugins {
            // Count after the other filters. Reuse the sorted array when the entire list is visible.
            var kept = 0
            var review = 0
            for row in matches {
                if row.item.isRetained { kept += 1 }
                else if row.item.needsReview { review += 1 }
            }
            let pending = matches.count - kept
            counts = [.pending: pending, .ready: pending - review, .review: review, .kept: kept]
            scoped = counts[scope] == matches.count ? matches : matches.filter { scope.matches($0.item) }
        } else {
            counts = [:]
            scoped = matches
        }
        // Both check groups use ascending natural names, including when unchecked rows come first.
        if filter.sort.keyPath == \InstallerFileRow.checkRank, let status = scoped.first?.isChecked,
           scoped.contains(where: { $0.isChecked != status }) {
            let first = filter.sort.order == .reverse
            var grouped: [InstallerFileRow] = []
            grouped.reserveCapacity(scoped.count)
            for row in scoped where row.isChecked == first { grouped.append(row) }
            for row in scoped where row.isChecked != first { grouped.append(row) }
            rows = grouped
        } else {
            rows = scoped
        }
        var ids: [String] = []
        ids.reserveCapacity(rows.count)
        var checked = 0
        var eligible = 0
        var canSelectMore = false
        var uncheckedReview = false
        for row in rows {
            ids.append(row.id)
            if row.isChecked { checked += 1 }
            guard !row.item.isRetained else { continue }
            eligible += 1
            guard !row.isChecked else { continue }
            if !uncheckedReview && row.item.needsReview { uncheckedReview = true }
            if !canSelectMore && (filter.format == .audioPlugins || scope.bulkAction.includes(row.item)) {
                canSelectMore = true
            }
        }
        self.ids = ids
        checkedCount = checked
        eligibleCount = eligible
        hasUncheckedBulkItems = filter.page == .inbox && canSelectMore
        // Base the command on the actual results, including a search or a format
        // filter which leaves only review items in the default pending scope.
        let mixed = scope == .pending && counts[.ready, default: 0] > 0 && counts[.review, default: 0] > 0
        canIncludeReview = mixed && uncheckedReview
        if filter.page != .inbox || eligible == 0 {
            checkAction = nil
        } else if mixed {
            checkAction = canSelectMore ? .selectReady : .clear
        } else if checked == eligible {
            checkAction = .clear
        } else {
            checkAction = filter.format != .audioPlugins && uncheckedReview ? .selectReview : .selectAll
        }
    }
}

@MainActor
public final class ShelfModel: ObservableObject {
    @Published public var page: ShelfPage = .inbox {
        didSet {
            guard page != oldValue else { return }
            query = ""
            if format != .audioPlugins || page == .history || oldValue == .history { format = .all }
            selectedItemID = nil
            resetHiddenSort()
        }
    }
    @Published public var scope: ShelfScope = .pending {
        didSet { resetHiddenSort() }
    }
    @Published public var format: ShelfFormat = .all {
        didSet {
            if format == .audioPlugins && excludesAudioPlugins { excludesAudioPlugins = false }
            resetHiddenSort()
        }
    }
    @Published public private(set) var excludesAudioPlugins = false
    @Published public var fileSort = ShelfOrder.name.comparator
    public var order: ShelfOrder {
        get { ShelfOrder.allCases.first { $0.comparator.keyPath == fileSort.keyPath } ?? .name }
        set { fileSort = newValue.comparator }
    }
    private func resetHiddenSort() {
        if (page != .inbox || (scope == .kept && format != .audioPlugins)),
           fileSort.keyPath == \InstallerFileRow.checkRank { order = .name }
    }
    @Published public var query = ""
    // Moving the cursor changes the file list and inspector only. The window,
    // app commands and recognition UI do not depend on the highlighted row.
    @Observable fileprivate final class FileSelection {
        var id: String?
    }
    private let selection = FileSelection()
    public var selectedItemID: String? {
        get { selection.id }
        set { selection.id = newValue }
    }
    @Published public var selectedBatchID: UUID?
    @Published public var historySort = [KeyPathComparator(\ArchiveBatch.date, order: .reverse)]
    @Published public var searchRequest: UUID?
    @Published public var presentedIssues: ShelfNotice?
    @Published public var trashRequest: InstallerTrashRequest?
    @Published public private(set) var notice: ShelfNotice?
    @Published public private(set) var busy: String?
    public private(set) var fileContentRevision: UInt = 0
    @Published public private(set) var snapshot: ShelfSnapshot? {
        didSet { fileContentRevision &+= 1; invalidateFileList(); indexSnapshot() }
    }
    @Published public private(set) var loadError: String?
    @Published private var checks: [String: Check] = [:] {
        didSet {
            fileContentRevision &+= 1
            if orderedFiles[.inbox]?.format != .audioPlugins { orderedFiles[.inbox] = nil }
            if filteredFiles[.inbox]?.filter.format != .audioPlugins { filteredFiles[.inbox] = nil }
        }
    }

    @Published public private(set) var audioGeneration = 0
    @Published private var pluginSelection: [String: InstallerItem.Revision] = [:] {
        didSet {
            fileContentRevision &+= 1
            if orderedFiles[.inbox]?.format == .audioPlugins { orderedFiles[.inbox] = nil }
            if filteredFiles[.inbox]?.filter.format == .audioPlugins { filteredFiles[.inbox] = nil }
        }
    }
    @Published public private(set) var activeRecognition: PluginRecognitionReport?
    // A snapshot has one file per name and location. Row rendering must not probe the filesystem.
    private struct AudioKey: Hashable {
        let archived: Bool
        let name: String

        init(_ item: InstallerItem, on page: ShelfPage) {
            archived = page == .archive
            name = item.name
        }
    }
    @Published private var audioResults: [AudioKey: CachedAudioInspection] = [:] {
        didSet {
            fileContentRevision &+= 1
            for page in ShelfPage.allCases {
                rowIndices[page]?[.audioPlugins] = nil
                if orderedFiles[page]?.format == .audioPlugins { orderedFiles[page] = nil }
                if filteredFiles[page]?.filter.usesAudioResults == true { filteredFiles[page] = nil }
            }
        }
    }
    private var nameClues: [String: (kind: InstallerKind, result: AudioPluginInspection)] = [:]
    private var audioWork: [AudioKey: Task<Void, Never>] = [:]
    @Published public var recognitionReport: PluginRecognitionReport? {
        didSet {
            if let recognitionReport, recognitionReport === activeRecognition { showedActiveRecognition = true }
        }
    }
    @Published public private(set) var hiddenRecognitionReport: PluginRecognitionReport?
    private typealias FileSort = KeyPathComparator<InstallerFileRow>
    private var rowIndices: [ShelfPage: [ShelfFormat: [FileSort: [Int]]]] = [:]
    private var orderedFiles: [ShelfPage: (format: ShelfFormat, sort: FileSort, rows: [InstallerFileRow])] = [:]
    private var filteredFiles: [ShelfPage: VisibleFiles] = [:]
    private var downloadRows: [String: Int] = [:]
    private var archiveRows: [String: Int] = [:]
    private var recognitionTask: Task<Void, Never>?
    private var showedActiveRecognition = false
    private let audioInspector = AudioPluginInspector()
    @Published private var store: ShelfStore
    private let defaultLocations: ShelfLocations
    private let defaults: UserDefaults?
    private static let folderKey = "installerManagedFolder.v1"
    public var locations: ShelfLocations { store.locations }
    public var archiveDirectory: URL { snapshot?.archiveDirectory ?? locations.archive }
    public var isDefaultFolder: Bool { locations.stateDirectory == defaultLocations.stateDirectory }
    public var folderName: String { isDefaultFolder ? "下载" : locations.downloads.lastPathComponent }
    public var retainAction: String { isDefaultFolder ? "留在下载" : "留在原处" }
    public var restoreAction: String { isDefaultFolder ? "恢复到下载" : "恢复到原目录" }

    public convenience init() { self.init(store: ShelfStore(), defaults: .standard) }

    public init(store: ShelfStore, defaults: UserDefaults? = nil) {
        self.defaults = defaults
        defaultLocations = store.locations
        if let data = defaults?.data(forKey: Self.folderKey),
           let folder = try? PropertyListDecoder().decode(ManagedInstallerFolder.self, from: data),
           let locations = folder.locations(relativeTo: store.locations) {
            self.store = ShelfStore(locations: locations)
        } else {
            self.store = store
        }
    }

    public func chooseFolder(_ url: URL) {
        guard busy == nil else { return }
        if url.standardizedFileURL.resolvingSymlinksInPath().path == defaultLocations.downloads.standardizedFileURL.resolvingSymlinksInPath().path {
            restoreDefaultFolder()
            return
        }
        busy = "正在读取所选文件夹"
        Task {
            defer { busy = nil }
            do {
                let folder = try await Task.detached { try ManagedInstallerFolder(url) }.value
                guard let locations = folder.locations(relativeTo: defaultLocations) else { throw CocoaError(.fileReadCorruptFile) }
                let next = ShelfStore(locations: locations)
                let snapshot = try await next.snapshot()
                let data = try PropertyListEncoder().encode(folder)
                defaults?.set(data, forKey: Self.folderKey)
                switchStore(to: next)
                apply(snapshot)
            } catch {
                showIssues("无法使用所选文件夹", message: url.path + "\n" + error.localizedDescription)
            }
        }
    }

    public func restoreDefaultFolder() {
        guard busy == nil else { return }
        defaults?.removeObject(forKey: Self.folderKey)
        switchStore(to: ShelfStore(locations: defaultLocations))
        refresh()
    }

    private func switchStore(to next: ShelfStore) {
        invalidateAudioResults()
        checks.removeAll()
        pluginSelection.removeAll()
        snapshot = nil
        selectedItemID = nil
        selectedBatchID = nil
        notice = nil
        loadError = nil
        presentedIssues = nil
        trashRequest = nil
        recognitionReport = nil
        hiddenRecognitionReport = nil
        page = .inbox
        clearFilters()
        store = next
        invalidateFileList()
    }

    public var visibleItems: [InstallerItem] { visibleRows.map(\.item) }
    public var visibleRows: [InstallerFileRow] { visibleFiles.rows }
    public var visibleFileIDs: [String] { visibleFiles.ids }
    public var visibleCheckedCount: Int { visibleFiles.checkedCount }
    public var visibleEligibleCount: Int { visibleFiles.eligibleCount }
    public var hasUncheckedBulkItems: Bool { visibleFiles.hasUncheckedBulkItems }
    public var visibleCheckAction: InstallerCheckAction? { visibleFiles.checkAction }
    public var canIncludeReview: Bool { visibleFiles.canIncludeReview }
    public var checksLocked: Bool { busy != nil && (format != .audioPlugins || activeRecognition == nil) }

    private var visibleFiles: VisibleFiles {
        let filter = FileListFilter(page: page, format: format, scope: scope,
                                    query: query.isEmpty ? "" : query.trimmingCharacters(in: .whitespacesAndNewlines),
                                    excludesAudioPlugins: excludesAudioPlugins, sort: fileSort)
        if let cached = filteredFiles[page], cached.filter == filter { return cached }
        let filtered = VisibleFiles(filter: filter, ordered: fileRows(for: filter))
        filteredFiles[page] = filtered
        return filtered
    }

    private func fileRows(for filter: FileListFilter) -> [InstallerFileRow] {
        let page = filter.page, format = filter.format
        let sort = filter.sort.keyPath == \InstallerFileRow.checkRank ? ShelfOrder.name.comparator : filter.sort
        let audio = format == .audioPlugins
        if audio && audioResults.isEmpty { return [] }
        let results = audioResults
        func confirmed(_ item: InstallerItem) -> Bool {
            results[AudioKey(item, on: page)]?.inspection.verdict == .confirmed
        }
        let rows: [InstallerFileRow]
        let cached = orderedFiles[page]
        if let cached, cached.sort == sort, cached.format == format {
            rows = cached.rows
        } else if !audio, let cached, cached.sort == sort, cached.format == .all {
            return cached.rows.filter { format.matches($0.item) && (!filter.excludesAudioPlugins || !confirmed($0.item)) }
        } else {
            let items = (page == .archive ? snapshot?.archived : snapshot?.downloads) ?? []
            let current = checks, selection = pluginSelection
            rows = indices(for: items, on: page, format: format, sort: sort).map { index in
                let item = items[index]
                let checked = page == .inbox &&
                    (audio ? Self.isPluginSelected(item, in: selection) : Self.isChecked(item, in: current))
                return InstallerFileRow(item: item, isChecked: checked)
            }
            orderedFiles[page] = (format, sort, rows)
        }
        return filter.excludesAudioPlugins ? rows.filter { !confirmed($0.item) } : rows
    }

    private func indices(for items: [InstallerItem], on page: ShelfPage, format: ShelfFormat, sort: FileSort) -> [Int] {
        if let cached = rowIndices[page]?[format]?[sort] { return cached }
        let names = ShelfOrder.name.comparator
        let indices: [Int]
        func filtered(_ order: some Sequence<Int>) -> [Int] {
            if format == .all { return Array(order) }
            if format == .audioPlugins {
                let results = audioResults
                return order.filter { results[AudioKey(items[$0], on: page)]?.inspection.verdict == .confirmed }
            }
            return order.filter { format.matches(items[$0]) }
        }
        if let all = rowIndices[page]?[.all]?[sort] {
            indices = filtered(all)
        } else if sort == names {
            var candidates = filtered(items.indices)
            // A dominant category would otherwise pay nearly the same sort twice on return to All.
            if format != .all, candidates.count > items.count / 2 {
                return filtered(self.indices(for: items, on: page, format: .all, sort: sort))
            }
            candidates.sort { a, b in
                let result = items[a].name.localizedStandardCompare(items[b].name)
                return result == .orderedSame ? items[a].id < items[b].id : result == .orderedAscending
            }
            indices = candidates
        } else {
            // Stable sorting keeps the same ascending name tie-breaker for every column and direction.
            let byName = self.indices(for: items, on: page, format: format, sort: names)
            let forward = sort.order == .forward
            func standard(_ column: ShelfOrder) -> Bool {
                var comparator = column.comparator
                comparator.order = sort.order
                return sort == comparator
            }
            if standard(.largest) {
                indices = byName.sorted { a, b in
                    guard let left = items[a].bytes else { return false }
                    guard let right = items[b].bytes else { return true }
                    return forward ? left < right : left > right
                }
            } else if standard(.recent) {
                indices = byName.sorted { a, b in
                    forward ? items[a].modified < items[b].modified : items[a].modified > items[b].modified
                }
            } else if standard(.format) {
                let direction: ComparisonResult = forward ? .orderedAscending : .orderedDescending
                indices = byName.sorted { a, b in
                    let left = items[a].format, right = items[b].format
                    return left != right && left.localizedStandardCompare(right) == direction
                }
            } else {
                let usesSize = sort.keyPath == \InstallerFileRow.item.bytes
                indices = byName.sorted { a, b in
                    if usesSize, (items[a].bytes == nil) != (items[b].bytes == nil) { return items[a].bytes != nil }
                    return sort.compare(InstallerFileRow(item: items[a], isChecked: false),
                                        InstallerFileRow(item: items[b], isChecked: false)) == .orderedAscending
                }
                // Keep arbitrary caller-supplied comparators out of the per-format index.
                if !standard(.name) { return indices }
            }
        }
        rowIndices[page, default: [:]][format, default: [:]][sort] = indices
        return indices
    }

    public var checkedItems: [InstallerItem] {
        guard page == .inbox else { return [] }
        let files = visibleFiles
        var items: [InstallerItem] = []
        items.reserveCapacity(files.checkedCount)
        for row in files.rows where row.isChecked { items.append(row.item) }
        return items
    }

    private func invalidateFileList() {
        rowIndices.removeAll()
        orderedFiles.removeAll()
        filteredFiles.removeAll()
    }

    private func indexSnapshot() {
        let downloads = snapshot?.downloads ?? []
        let archived = snapshot?.archived ?? []
        downloadRows = Dictionary(uniqueKeysWithValues: downloads.enumerated().lazy.map { ($0.element.id, $0.offset) })
        archiveRows = Dictionary(uniqueKeysWithValues: archived.enumerated().lazy.map { ($0.element.id, $0.offset) })
    }

    public var canArchive: Bool {
        guard busy == nil, loadError == nil, let snapshot, snapshot.journalWarning == nil else { return false }
        if case .unavailable = snapshot.availability { return false }
        return true
    }

    public var archiveExists: Bool {
        if case .available? = snapshot?.availability { return true }
        return false
    }

    public func count(in scope: ShelfScope) -> Int {
        visibleFiles.counts[scope, default: 0]
    }

    public func isChecked(_ item: InstallerItem) -> Bool {
        if format == .audioPlugins { return isPluginSelected(item) }
        return Self.isChecked(item, in: checks)
    }

    private static func isChecked(_ item: InstallerItem, in checks: [String: Check]) -> Bool {
        guard !item.isRetained else { return false }
        return checks[item.id]?.value(for: item) ?? !item.needsReview
    }

    public func setChecked(_ checked: Bool, for item: InstallerItem) {
        guard !item.isRetained else { return }
        if format == .audioPlugins {
            setPluginSelected(checked, for: item)
        } else {
            checks[item.id] = Check(item, value: checked)
        }
    }

    public func toggleAll(_ items: [InstallerItem]) {
        if format == .audioPlugins {
            togglePluginSelection(items)
            return
        }
        let target = scope.bulkAction, current = checks
        let checked = (target == .selectReview || !current.isEmpty) && items.contains {
            target.includes($0) && !Self.isChecked($0, in: current)
        }
        updateChecks(items, action: checked ? target : .clear)
    }

    // Resolve at dispatch time. Only the toggle button can clear, and only the
    // explicit include-review button can add unchecked review files to a mixed list.
    public func checkVisible(_ command: InstallerCheckCommand) {
        guard !checksLocked, recognitionReport == nil, presentedIssues == nil, trashRequest == nil else { return }
        let files = visibleFiles
        guard var action = files.checkAction else { return }
        switch command {
        case .selectAll:
            guard action != .clear else { return }
        case .includeReview:
            guard files.canIncludeReview else { return }
            action = .selectAll
        case .toggle: break
        }
        let items = files.rows.lazy.map(\.item)
        if format == .audioPlugins {
            updatePluginSelection(items, selected: action != .clear)
        } else {
            updateChecks(items, action: action)
        }
    }

    private func updateChecks(_ items: some RandomAccessCollection<InstallerItem>, action: InstallerCheckAction) {
        var updated = checks
        let checked = action != .clear
        if !checked { updated.reserveCapacity(items.count) }
        for item in items where action.includes(item) {
            updated[item.id] = Check(item, value: checked)
        }
        checks = updated
    }

    public func clearFilters() {
        if page == .inbox { scope = .pending }
        query = ""
        format = .all
        excludesAudioPlugins = false
    }

    public func chooseCategory(_ category: ShelfFormat) {
        format = category
        scanAudioFilterIfNeeded()
    }

    public func toggleAudioPluginExclusion() {
        if excludesAudioPlugins {
            excludesAudioPlugins = false
            return
        }
        if format == .audioPlugins { format = .all }
        excludesAudioPlugins = true
        scanAudioFilterIfNeeded()
    }

    private func scanAudioFilterIfNeeded() {
        guard format == .audioPlugins || excludesAudioPlugins else { return }
        if let activeRecognition {
            if excludesAudioPlugins && !showedActiveRecognition && recognitionReport == nil && hiddenRecognitionReport == nil {
                hiddenRecognitionReport = activeRecognition
            }
            return
        }
        guard busy == nil, let snapshot else { return }
        let total = snapshot.downloads.count + snapshot.archived.count
        guard audioResults.count < total || audioResults.values.lazy.filter(\.includesDiskImage).count < total else { return }
        startPluginRecognition(presentReport: false)
    }

    public func isPluginSelected(_ item: InstallerItem) -> Bool {
        Self.isPluginSelected(item, in: pluginSelection)
    }

    private static func isPluginSelected(_ item: InstallerItem, in selection: [String: InstallerItem.Revision]) -> Bool {
        !item.isRetained && selection[item.id]?.matches(item) == true
    }

    public func setPluginSelected(_ selected: Bool, for item: InstallerItem) {
        guard !item.isRetained else { return }
        pluginSelection[item.id] = selected ? item.revision : nil
    }

    public func togglePluginSelection(_ items: [InstallerItem]) {
        let current = pluginSelection
        let select = items.contains { !$0.isRetained && !Self.isPluginSelected($0, in: current) }
        updatePluginSelection(items, selected: select)
    }

    private func updatePluginSelection(_ items: some RandomAccessCollection<InstallerItem>, selected: Bool) {
        var updated = pluginSelection
        for item in items where !item.isRetained { updated[item.id] = selected ? item.revision : nil }
        pluginSelection = updated
    }

    public func selectedPlugins(in report: PluginRecognitionReport) -> [InstallerItem] {
        let selection = pluginSelection
        guard !selection.isEmpty else { return [] }
        var items: [InstallerItem] = []
        items.reserveCapacity(selection.count)
        for verdict in [AudioPluginVerdict.confirmed, .possible] {
            for entry in report.groups[verdict] ?? [] where entry.canSelect && Self.isPluginSelected(entry.item, in: selection) {
                items.append(entry.item)
            }
        }
        return items
    }

    public func archivePlugins(in report: PluginRecognitionReport) {
        guard recognitionReport === report, !report.isRunning, canArchive else { return }
        let items = selectedPlugins(in: report)
        guard !items.isEmpty else { return }
        recognitionReport = nil
        page = .inbox
        query = ""
        format = .audioPlugins
        archive(items)
    }

    public func focusSearch() {
        if page == .history { page = .inbox }
        searchRequest = UUID()
    }

    public func start() {
        guard snapshot == nil, busy == nil else { return }
        refresh()
    }

    public func refresh() {
        guard busy == nil else { return }
        if excludesAudioPlugins {
            startPluginRecognition(presentReport: false, keepingAudio: .completeRegularFiles)
            return
        }
        busy = "正在扫描「\(folderName)」"
        Task {
            await readSnapshot()
            busy = nil
            scanAudioFilterIfNeeded()
        }
    }

    public func archiveChecked() {
        archive(checkedItems)
    }

    private func archive(_ items: [InstallerItem]) {
        guard canArchive, !items.isEmpty else { return }
        perform("正在归档") {
            let report = try await $0.archive(items)
            return ShelfNotice(title: report.count > 0 ? "已归档 \(report.count) 项" : "本次未归档项目",
                               batchID: report.batchID, issues: report.issues)
        }
    }

    public func restore(batchID: UUID, entryID: UUID? = nil) {
        perform("正在恢复") {
            let report = try await $0.restore(batchID: batchID, entries: entryID.map { [$0] })
            return ShelfNotice(title: report.count > 0 ? "已恢复 \(report.count) 项" : "本次未恢复项目",
                               issues: report.issues)
        }
    }

    public func canTrash(from source: InstallerTrashSource) -> Bool {
        guard busy == nil, loadError == nil, let snapshot, snapshot.journalWarning == nil else { return false }
        return source == .downloads || archiveExists
    }

    public func requestTrash(_ items: [InstallerItem], from source: InstallerTrashSource) {
        guard trashRequest == nil, !items.isEmpty, canTrash(from: source), let snapshot else { return }
        let current = source == .archive ? snapshot.archived : snapshot.downloads
        let indices = source == .archive ? archiveRows : downloadRows
        guard items.allSatisfy({ item in
            guard let index = indices[item.id], !current[index].isRetained else { return false }
            return item.revision.matches(current[index])
        }) else { return }
        trashRequest = InstallerTrashRequest(items: items, source: source, folderName: folderName, store: store)
    }

    public func confirmTrash(_ request: InstallerTrashRequest) {
        guard trashRequest?.id == request.id else { return }
        trashRequest = nil
        guard request.store === store, canTrash(from: request.source) else { return }
        perform("正在移到废纸篓") {
            let report = try await $0.trash(request.items, source: request.source)
            return ShelfNotice(title: report.count > 0 ? "已将 \(report.count) 项移到废纸篓" : "本次未移动项目",
                               issues: report.issues)
        }
    }

    public func toggleRetained(_ item: InstallerItem) {
        let retainedTitle = isDefaultFolder ? "已设为留在下载" : "已设为留在原处"
        perform("正在更新保留项目") {
            try await $0.setRetained(!item.isRetained, item: item)
            return ShelfNotice(title: item.isRetained ? "已重新纳入待整理" : retainedTitle)
        }
    }

    public func showIssues(_ title: String, message: String) {
        presentedIssues = ShelfNotice(title: title, issues: [OperationIssue(item: "", message: message)])
    }

    public func itemURL(_ item: InstallerItem, on page: ShelfPage) -> URL {
        (page == .archive ? archiveDirectory : locations.downloads).appendingPathComponent(item.name, isDirectory: item.bytes == nil)
    }

    public func audioResult(_ item: InstallerItem, on page: ShelfPage) -> AudioPluginInspection {
        if let cached = audioResults[AudioKey(item, on: page)] { return cached.inspection }
        if let cached = nameClues[item.name], cached.kind == item.kind { return cached.result }
        let result = AudioPluginInspection.initial(for: item)
        // Only filename clues are retained here. Contents always use the checked file revision.
        if nameClues.count == 2_048 { nameClues.removeAll(keepingCapacity: true) }
        nameClues[item.name] = (item.kind, result)
        return result
    }

    public func isCheckingAudio(_ item: InstallerItem, on page: ShelfPage) -> Bool {
        audioWork[AudioKey(item, on: page)] != nil
    }

    package func inspectVisibleRow(_ item: InstallerItem, on page: ShelfPage) -> Task<Void, Never>? {
        guard !item.isDiskImage, recognitionTask == nil else { return nil }
        let key = AudioKey(item, on: page)
        guard audioResults[key] == nil, audioWork[key] == nil else { return nil }
        return Task { await checkAudio(item, on: page) }
    }

    public func checkAudio(_ item: InstallerItem, on page: ShelfPage, includingDiskImage: Bool = false) async {
        guard recognitionTask == nil, !Task.isCancelled, !item.isDiskImage || includingDiskImage else { return }
        guard let snapshot else { return }
        let index = page == .archive ? archiveRows[item.id] : downloadRows[item.id]
        let items = page == .archive ? snapshot.archived : snapshot.downloads
        guard let index, items[index].matchesAudioRevision(item) else { return }
        let key = AudioKey(item, on: page)
        if let running = audioWork[key] {
            await running.value
            if includingDiskImage, audioResults[key]?.includesDiskImage == false {
                await checkAudio(item, on: page, includingDiskImage: true)
            }
            return
        }
        guard audioResults[key] == nil || includingDiskImage else { return }
        let url = itemURL(item, on: page)
        let generation = audioGeneration
        let task = Task { [weak self, audioInspector] in
            guard !Task.isCancelled else { return }
            let result = await audioInspector.inspect(item, at: url, includingDiskImage: includingDiskImage)
            guard let self, generation == self.audioGeneration else { return }
            self.audioWork[key] = nil
            self.audioResults[key] = CachedAudioInspection(inspection: result, includesDiskImage: includingDiskImage)
        }
        // Only the inspector displays pending work. Finish and publish once for all consumers of a row.
        if self.page == page, selectedItemID == item.id { objectWillChange.send() }
        audioWork[key] = task
        await task.value
    }

    public func showPluginRecognition() {
        if let hiddenRecognitionReport {
            presentPluginRecognition(hiddenRecognitionReport)
        } else {
            startPluginRecognition()
        }
    }

    public func dismissPluginRecognition(_ report: PluginRecognitionReport, keepReport: Bool = true) {
        guard recognitionReport === report else { return }
        hiddenRecognitionReport = keepReport ? report : nil
        recognitionReport = nil
    }

    private func presentPluginRecognition(_ report: PluginRecognitionReport) {
        if hiddenRecognitionReport != nil { hiddenRecognitionReport = nil }
        recognitionReport = report
    }

    public func startPluginRecognition(presentReport: Bool = true) {
        startPluginRecognition(presentReport: presentReport,
                               keepingAudio: presentReport ? .completeRegularFiles : .matchingSnapshot)
    }

    private func startPluginRecognition(presentReport: Bool, keepingAudio: AudioRetention) {
        if let activeRecognition {
            if presentReport { presentPluginRecognition(activeRecognition) }
            return
        }
        guard busy == nil else { return }
        if hiddenRecognitionReport != nil { hiddenRecognitionReport = nil }
        let report = PluginRecognitionReport()
        showedActiveRecognition = false
        activeRecognition = report
        if presentReport { recognitionReport = report }
        else if excludesAudioPlugins { hiddenRecognitionReport = report }
        busy = "正在识别插件安装包"
        cancelRowInspections()
        recognitionTask = Task {
            var pending: [PluginRecognitionReport.Entry] = []
            var nextPublication = ContinuousClock.now
            @MainActor func publishProgress() {
                guard !pending.isEmpty else { return }
                var results = audioResults
                var changed = false
                for entry in pending {
                    let key = AudioKey(entry.item, on: entry.page)
                    guard results[key]?.includesDiskImage != true else { continue }
                    results[key] = CachedAudioInspection(inspection: entry.inspection, includesDiskImage: true)
                    changed = true
                }
                if changed { audioResults = results }
                report.append(pending)
                pending.removeAll(keepingCapacity: true)
                nextPublication = .now + .milliseconds(100)
            }
            defer {
                publishProgress()
                activeRecognition = nil
                recognitionTask = nil
                busy = nil
                audioGeneration += 1
            }
            do {
                try Task.checkCancellation()
                let updated = try await store.snapshot()
                try Task.checkCancellation()
                apply(updated, keepingAudio: keepingAudio)
                if case let .unavailable(reason) = updated.availability {
                    report.archiveWarning = "无法检查归档文件夹。" + reason
                }
                report.pendingDownloads = updated.pendingDownloads
                report.total = updated.downloads.count + updated.archived.count
                report.phase = .scanning
                var batch = AudioPluginInspector.Batch()
                for (page, items) in [(ShelfPage.inbox, updated.downloads), (.archive, updated.archived)] {
                    for item in items.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
                        try Task.checkCancellation()
                        let url = itemURL(item, on: page)
                        let inspection: AudioPluginInspection
                        if let cached = audioResults[AudioKey(item, on: page)], cached.includesDiskImage {
                            inspection = cached.inspection
                        } else {
                            report.currentName = item.name
                            try Task.checkCancellation()
                            inspection = await audioInspector.inspect(item, at: url, includingDiskImage: true, batch: &batch)
                            try Task.checkCancellation()
                        }
                        pending.append(.init(url: url, item: item, page: page, inspection: inspection))
                        if pending.count == 128 || ContinuousClock.now >= nextPublication { publishProgress() }
                    }
                }
                publishProgress()
                report.phase = .complete
            } catch is CancellationError {
                publishProgress()
                report.phase = .stopped
            } catch {
                let message = scanMessage(error)
                report.phase = .failed(message)
                loadError = message
                snapshot = nil
                invalidateAudioResults()
            }
        }
    }

    public func stopPluginRecognition() {
        guard let recognitionTask else { return }
        activeRecognition?.phase = .stopping
        recognitionTask.cancel()
    }

    public func reveal(_ item: InstallerItem, on page: ShelfPage) {
        NSWorkspace.shared.activateFileViewerSelecting([itemURL(item, on: page)])
    }

    public func copyPath(_ item: InstallerItem, on page: ShelfPage) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(itemURL(item, on: page).path, forType: .string)
    }

    public func dismissNotice() { notice = nil }

    @discardableResult
    public func readSnapshot(preservingAudio: Bool = false) async -> Bool {
        if let recognitionTask {
            await recognitionTask.value
        }
        let source = store
        do {
            let updated = try await source.snapshot()
            guard source === store, !Task.isCancelled else { return false }
            apply(updated, keepingAudio: preservingAudio ? .matchingSnapshot : .none)
            return true
        } catch {
            guard source === store, !Task.isCancelled else { return false }
            invalidateAudioResults()
            snapshot = nil
            loadError = scanMessage(error)
            return false
        }
    }

    private enum AudioRetention {
        case none, matchingSnapshot, completeRegularFiles
    }

    private func apply(_ updated: ShelfSnapshot, keepingAudio: AudioRetention = .none) {
        cancelRowInspections()
        var reusableAudio: [AudioKey: CachedAudioInspection] = [:]
        if keepingAudio != .none, let before = snapshot, !audioResults.isEmpty {
            let results = audioResults
            let pairs = [(ShelfPage.inbox, before.downloads, updated.downloads, downloadRows),
                         (.archive, before.archived, updated.archived, archiveRows)]
            for (page, old, current, positions) in pairs {
                if page == .archive && before.archiveDirectory != updated.archiveDirectory { continue }
                // Changes below a folder need not touch its own dates or the first installer found inside it.
                for item in current where item.bytes != nil {
                    let key = AudioKey(item, on: page)
                    guard let result = results[key], let index = positions[item.id],
                          item.matchesAudioRevision(old[index]) else { continue }
                    if keepingAudio == .completeRegularFiles {
                        guard !item.isDiskImage, !result.inspection.hasEmbeddedDiskImage,
                              result.inspection.isComplete else { continue }
                        reusableAudio[key] = CachedAudioInspection(inspection: result.inspection, includesDiskImage: true)
                    } else {
                        reusableAudio[key] = result
                    }
                }
            }
        }
        audioResults = reusableAudio
        snapshot = updated
        if !pluginSelection.isEmpty {
            pluginSelection = pluginSelection.filter { key, selected in
                guard let index = downloadRows[key] else { return false }
                let item = updated.downloads[index]
                return !item.isRetained && selected.matches(item)
            }
        }
        if !checks.isEmpty {
            checks = checks.filter { key, check in
                guard let index = downloadRows[key] else { return false }
                return check.value(for: updated.downloads[index]) != nil
            }
        }
        loadError = nil
    }

    private func invalidateAudioResults() {
        cancelRowInspections()
        audioResults.removeAll()
    }

    private func cancelRowInspections() {
        for task in audioWork.values { task.cancel() }
        audioWork.removeAll()
        audioGeneration += 1
    }

    private func perform(_ status: String, action: @escaping (ShelfStore) async throws -> ShelfNotice) {
        guard busy == nil, snapshot?.journalWarning == nil else { return }
        busy = status
        Task {
            do {
                notice = try await action(store)
            } catch {
                notice = ShelfNotice(title: "操作未完成", issues: [OperationIssue(item: "", message: error.localizedDescription)])
            }
            await readSnapshot(preservingAudio: true)
            busy = nil
            scanAudioFilterIfNeeded()
        }
    }

    private func scanMessage(_ error: Error) -> String {
        guard let diskError = error as? POSIXError else { return error.localizedDescription }
        switch diskError.code {
        case .EPERM, .EACCES: return "请在「系统设置 → 隐私与安全性 → 文件与文件夹」允许访问「\(folderName)」，或重新选择管理目录。"
        case .ENOENT, .ENOTDIR: return "找不到管理目录「\(locations.downloads.path)」。请确认文件夹或外置磁盘可用，或重新选择目录。"
        default: return error.localizedDescription
        }
    }

    private enum Check {
        case unchecked(FileIdentity)
        // Only manual approvals need the larger revision. Keep bulk exclusions compact.
        indirect case approved(InstallerItem.Revision)

        init?(_ item: InstallerItem, value: Bool) {
            if !value { self = .unchecked(item.identity) }
            else if item.needsReview { self = .approved(item.revision) }
            else { return nil }
        }

        func value(for item: InstallerItem) -> Bool? {
            guard !item.isRetained else { return nil }
            switch self {
            case .unchecked(let identity): return identity == item.identity ? false : nil
            case .approved(let revision): return revision.matches(item) ? true : nil
            }
        }
    }

    private struct CachedAudioInspection {
        let inspection: AudioPluginInspection
        let includesDiskImage: Bool
    }
}
