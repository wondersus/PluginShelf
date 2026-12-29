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

    fileprivate func allowsBulkCheck(_ item: InstallerItem) -> Bool {
        self == .review ? Self.review.matches(item) : Self.ready.matches(item)
    }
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

private struct FileListOrder: Equatable {
    let page: ShelfPage
    let format: ShelfFormat
    let excludesAudioPlugins: Bool
    let sort: KeyPathComparator<InstallerFileRow>

    var usesAudioResults: Bool { format == .audioPlugins || excludesAudioPlugins }
}

private struct VisibleFiles {
    let order: FileListOrder
    let scope: ShelfScope
    let query: String
    let rows: [InstallerFileRow]
    let ids: [String]
    let checkedCount: Int
    let eligibleCount: Int
    let hasUncheckedBulkItems: Bool
    let counts: [ShelfScope: Int]

    init(order: FileListOrder, scope: ShelfScope, query: String, ordered: [InstallerFileRow]) {
        self.order = order
        self.scope = scope
        self.query = query
        let matches = query.isEmpty ? ordered : ordered.filter { row in
            row.item.name.localizedStandardContains(query)
                || row.item.origin?.originalName.localizedStandardContains(query) == true
        }
        if order.page == .inbox && order.format != .audioPlugins {
            // Count after the other filters. Reuse the sorted array when the entire list is visible.
            var kept = 0
            var review = 0
            for row in matches {
                if row.item.isRetained { kept += 1 }
                else if row.item.needsReview { review += 1 }
            }
            let pending = matches.count - kept
            counts = [.pending: pending, .ready: pending - review, .review: review, .kept: kept]
            rows = counts[scope] == matches.count ? matches : matches.filter { scope.matches($0.item) }
        } else {
            counts = [:]
            rows = matches
        }
        var ids: [String] = []
        ids.reserveCapacity(rows.count)
        var checked = 0
        var eligible = 0
        var canSelectMore = false
        for row in rows {
            ids.append(row.id)
            if row.isChecked { checked += 1 }
            guard !row.item.isRetained else { continue }
            eligible += 1
            if !row.isChecked && (order.format == .audioPlugins || scope.allowsBulkCheck(row.item)) {
                canSelectMore = true
            }
        }
        self.ids = ids
        checkedCount = checked
        eligibleCount = eligible
        hasUncheckedBulkItems = order.page == .inbox && canSelectMore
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
            if order == .checked && page != .inbox { order = .name }
        }
    }
    @Published public var scope: ShelfScope = .pending {
        didSet { if scope == .kept && order == .checked { order = .name } }
    }
    @Published public var format: ShelfFormat = .all {
        didSet {
            if format == .audioPlugins && excludesAudioPlugins { excludesAudioPlugins = false }
        }
    }
    @Published public private(set) var excludesAudioPlugins = false
    @Published public var fileSort = ShelfOrder.name.comparator
    public var order: ShelfOrder {
        get { ShelfOrder.allCases.first { $0.comparator.keyPath == fileSort.keyPath } ?? .name }
        set { fileSort = newValue.comparator }
    }
    @Published public var query = ""
    @Published public var selectedItemID: String?
    @Published public var selectedBatchID: UUID?
    @Published public var historySort = [KeyPathComparator(\ArchiveBatch.date, order: .reverse)]
    @Published public var searchRequest: UUID?
    @Published public var presentedIssues: ShelfNotice?
    @Published public var trashRequest: InstallerTrashRequest?
    @Published public private(set) var notice: ShelfNotice?
    @Published public private(set) var busy: String?
    @Published public private(set) var snapshot: ShelfSnapshot? {
        didSet { invalidateFileList(); indexSnapshot() }
    }
    @Published public private(set) var loadError: String?
    @Published private var checks: [String: Check] = [:] {
        didSet { updateCheckmarks(forAudioPlugins: false) }
    }

    @Published public private(set) var audioGeneration = 0
    @Published private var pluginSelection: [String: FileRevision] = [:] {
        didSet { updateCheckmarks(forAudioPlugins: true) }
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
            for page in ShelfPage.allCases where orderedFiles[page]?.order.usesAudioResults == true {
                invalidateFileList(on: page)
            }
        }
    }
    private struct NameClue: Hashable {
        let name: String
        let kind: InstallerKind
        let format: String
    }
    private var nameClues: [NameClue: AudioPluginInspection] = [:]
    @Published private var audioWork: [AudioKey: Task<AudioPluginInspection, Never>] = [:]
    @Published public var recognitionReport: PluginRecognitionReport? {
        didSet {
            if let recognitionReport, recognitionReport === activeRecognition { showedActiveRecognition = true }
        }
    }
    @Published public private(set) var hiddenRecognitionReport: PluginRecognitionReport?
    private var orderedFiles: [ShelfPage: (order: FileListOrder, rows: [InstallerFileRow])] = [:]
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

    private var visibleFiles: VisibleFiles {
        let order = FileListOrder(page: page, format: format,
                                  excludesAudioPlugins: excludesAudioPlugins, sort: fileSort)
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cached = filteredFiles[page], cached.order == order, cached.scope == scope,
           cached.query == search { return cached }
        let filtered = VisibleFiles(order: order, scope: scope, query: search, ordered: fileRows(for: order))
        filteredFiles[page] = filtered
        return filtered
    }

    private func fileRows(for order: FileListOrder) -> [InstallerFileRow] {
        if let cached = orderedFiles[order.page], cached.order == order { return cached.rows }
        let items = (order.page == .archive ? snapshot?.archived : snapshot?.downloads) ?? []
        let usesSize = order.sort.keyPath == \InstallerFileRow.item.bytes
        let results = audioResults
        var rows = Array(items.lazy.filter { item in
            if order.format == .audioPlugins { return results[AudioKey(item, on: order.page)]?.inspection.verdict == .confirmed }
            guard order.format.matches(item) else { return false }
            return !order.excludesAudioPlugins || results[AudioKey(item, on: order.page)]?.inspection.verdict != .confirmed
        }.map { [self] in InstallerFileRow(item: $0, isChecked: order.page == .inbox && isChecked($0)) })
        rows.sort { lhs, rhs in
            if usesSize, (lhs.item.bytes == nil) != (rhs.item.bytes == nil) {
                return lhs.item.bytes != nil
            }
            let result = order.sort.compare(lhs, rhs)
            if result != .orderedSame { return result == .orderedAscending }
            let names = lhs.item.name.localizedStandardCompare(rhs.item.name)
            return names == .orderedSame ? lhs.id < rhs.id : names == .orderedAscending
        }
        orderedFiles[order.page] = (order, rows)
        return rows
    }

    public var checkedItems: [InstallerItem] {
        guard page == .inbox else { return [] }
        let files = visibleFiles
        var items: [InstallerItem] = []
        items.reserveCapacity(files.checkedCount)
        for row in files.rows where row.isChecked { items.append(row.item) }
        return items
    }

    private func updateCheckmarks(forAudioPlugins audio: Bool) {
        guard let cached = orderedFiles[.inbox], (cached.order.format == .audioPlugins) == audio else { return }
        guard cached.order.format == format, cached.order.sort.keyPath != \InstallerFileRow.checkRank else {
            invalidateFileList(on: .inbox)
            return
        }
        // The file order is still valid for every column except the checkbox column.
        let current = checks
        orderedFiles[.inbox] = (cached.order, cached.rows.map { row in
            let checked = audio ? isPluginSelected(row.item) : Self.isChecked(row.item, in: current)
            return InstallerFileRow(item: row.item, isChecked: checked)
        })
        filteredFiles[.inbox] = nil
    }

    private func invalidateFileList() {
        orderedFiles.removeAll()
        filteredFiles.removeAll()
    }

    private func invalidateFileList(on page: ShelfPage) {
        orderedFiles[page] = nil
        filteredFiles[page] = nil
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
        if let check = checks[item.id], check.matches(item) { return check.value }
        return !item.needsReview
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
        let scope = scope
        var updated = checks
        let checked = items.contains { scope.allowsBulkCheck($0) && !Self.isChecked($0, in: updated) }
        if !checked { updated.reserveCapacity(items.count) }
        for item in items where !item.isRetained && (!checked || scope.allowsBulkCheck(item)) {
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
        guard !item.isRetained, let selected = pluginSelection[item.id] else { return false }
        return selected.matches(item)
    }

    public func setPluginSelected(_ selected: Bool, for item: InstallerItem) {
        guard !item.isRetained else { return }
        pluginSelection[item.id] = selected ? FileRevision(item) : nil
    }

    public func togglePluginSelection(_ items: [InstallerItem]) {
        let select = items.contains { !$0.isRetained && !isPluginSelected($0) }
        var updated = pluginSelection
        for item in items where !item.isRetained { updated[item.id] = select ? FileRevision(item) : nil }
        pluginSelection = updated
    }

    public func selectedPlugins(in report: PluginRecognitionReport) -> [InstallerItem] {
        [AudioPluginVerdict.confirmed, .possible].flatMap { verdict in
            (report.groups[verdict] ?? []).filter { $0.canSelect && isPluginSelected($0.item) }.map(\.item)
        }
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

    private static func sameRevision(_ lhs: InstallerItem, _ rhs: InstallerItem) -> Bool {
        FileRevision(lhs).matches(rhs)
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
            return Self.sameRevision(current[index], item)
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
        let key = NameClue(name: item.name, kind: item.kind, format: item.format)
        if let cached = nameClues[key] { return cached }
        let result = AudioPluginInspection.initial(for: item)
        // Only filename clues are retained here. Contents always use the checked file revision.
        if nameClues.count == 2_048 { nameClues.removeAll(keepingCapacity: true) }
        nameClues[key] = result
        return result
    }

    public func isCheckingAudio(_ item: InstallerItem, on page: ShelfPage) -> Bool {
        audioWork[AudioKey(item, on: page)] != nil
    }

    public func checkAudio(_ item: InstallerItem, on page: ShelfPage, includingDiskImage: Bool = false) async {
        guard recognitionTask == nil, !Task.isCancelled, !item.isDiskImage || includingDiskImage else { return }
        guard let snapshot else { return }
        let index = page == .archive ? archiveRows[item.id] : downloadRows[item.id]
        let items = page == .archive ? snapshot.archived : snapshot.downloads
        guard let index, items[index].matchesAudioRevision(item) else { return }
        let key = AudioKey(item, on: page)
        if let running = audioWork[key] {
            _ = await running.value
            return
        }
        guard audioResults[key] == nil || includingDiskImage else { return }
        let url = itemURL(item, on: page)
        let generation = audioGeneration
        let inspector = audioInspector
        let task = Task { await inspector.inspect(item, at: url, includingDiskImage: includingDiskImage) }
        audioWork[key] = task
        let result = await task.value
        guard generation == audioGeneration else { return }
        audioResults[key] = CachedAudioInspection(inspection: result, includesDiskImage: includingDiskImage)
        audioWork[key] = nil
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
                            inspection = await audioInspector.inspect(item, at: url, includingDiskImage: true)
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
                for item in current {
                    let key = AudioKey(item, on: page)
                    guard let result = results[key], let index = positions[item.id],
                          item.matchesAudioRevision(old[index]) else { continue }
                    if keepingAudio == .completeRegularFiles {
                        guard item.bytes != nil, !item.isDiskImage, !result.inspection.hasEmbeddedDiskImage,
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
                downloadRows[key].map { check.matches(updated.downloads[$0]) } == true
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

    private struct Check {
        let revision: FileRevision
        let value: Bool

        init?(_ item: InstallerItem, value: Bool) {
            // Ready files are checked by default. Never transfer that consent to a review item.
            if value && !item.needsReview { return nil }
            revision = FileRevision(item)
            self.value = value
        }

        func matches(_ item: InstallerItem) -> Bool {
            guard !item.isRetained else { return false }
            return value ? revision.matches(item) : revision.identity == item.identity
        }
    }

    private struct CachedAudioInspection {
        let inspection: AudioPluginInspection
        let includesDiskImage: Bool
    }

    private struct FileRevision {
        let identity: FileIdentity
        let bytes: Int64?
        let modified: Date

        init(_ item: InstallerItem) {
            identity = item.identity
            bytes = item.bytes
            modified = item.modified
        }

        func matches(_ item: InstallerItem) -> Bool {
            identity == item.identity && bytes == item.bytes && modified == item.modified
        }
    }
}
