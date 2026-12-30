import Foundation
import RackCore

enum CatalogPeriod: String, CaseIterable, Codable {
    case all = "任意日期", week = "最近 7 天", month = "最近 30 天", quarter = "最近 90 天", unknown = "无日期"
    func predicate(now: Date = Date()) -> (Date?) -> Bool {
        switch self {
        case .all: return { _ in true }
        case .unknown: return { $0 == nil }
        case .week, .month, .quarter:
            let days = self == .week ? 7 : self == .month ? 30 : 90
            guard let start = Calendar.current.date(byAdding: .day, value: -days, to: now) else { return { _ in false } }
            return { date in date.map { $0 >= start && $0 <= now } ?? false }
        }
    }
}

enum CatalogOrder: String, CaseIterable, Codable {
    case name = "名称", vendor = "厂商", type = "类型", newest = "日期（最新）", oldest = "日期（最早）",
         family = "产品系列", version = "版本", format = "格式"

    // Reuse the Foundation comparators when rebuilding columns and switching an existing sort.
    private static let comparators = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.makeComparator()) })

    var comparator: KeyPathComparator<CatalogItem> { Self.comparators[self] ?? makeComparator() }

    private func makeComparator() -> KeyPathComparator<CatalogItem> {
        switch self {
        case .name: return KeyPathComparator(\.plugin.name, comparator: .localizedStandard)
        case .vendor: return KeyPathComparator(\.vendor, comparator: .localizedStandard)
        case .type: return KeyPathComparator(\.kind.rawValue, comparator: .localizedStandard)
        case .format: return KeyPathComparator(\.plugin.format.rawValue, comparator: .localizedStandard)
        case .family: return KeyPathComparator(\.family, comparator: .localizedStandard)
        case .version: return KeyPathComparator(\.plugin.version, comparator: .localizedStandard, order: .reverse)
        case .newest, .oldest: return KeyPathComparator(\.date, order: self == .newest ? .reverse : .forward)
        }
    }

    init(_ sort: KeyPathComparator<CatalogItem>) {
        if sort.keyPath == \CatalogItem.date {
            self = sort.order == .reverse ? .newest : .oldest
        } else {
            self = Self.allCases.first { $0.comparator.keyPath == sort.keyPath } ?? .name
        }
    }
}

struct CatalogFilter: Equatable, Codable {
    var vendor: String?
    var kind: PluginKind?
    var period = CatalogPeriod.all
    var receiptOnly = false
    var favoritesOnly = false
    var familiesOnly = false
}

struct SavedSearch: Identifiable, Codable, Equatable {
    var id = UUID()
    let name: String
    let query: String
    let format: Format?
    let scope: String
    let filter: CatalogFilter
    let order: CatalogOrder
    var descending: Bool?
}

extension Model {
    var catalogOrder: CatalogOrder {
        get { CatalogOrder(catalogSort) }
        set { catalogSort = newValue.comparator }
    }

    var catalogIndex: CatalogIndex {
        _ = catalogRevision
        if let cachedCatalog { return cachedCatalog }
        let data = CatalogData(inventory.plugins, receiptDates: receiptDates, overrides: overrides, favorites: favorites)
        let index = CatalogIndex(data)
        cachedCatalog = index
        return index
    }

    var catalog: [CatalogItem] { catalogIndex.items }

    var visibleCatalog: CatalogResults { catalogResults }

    var catalogResults: CatalogResults {
        let request = CatalogRequest(query: query, format: format, scope: scope, filter: catalogFilter,
                                     family: focusedFamily, sort: catalogSort)
        return catalogIndex.visible(for: request)
    }

    var selectedCatalog: [CatalogItem] {
        let ids = selected
        guard !ids.isEmpty else { return [] }
        return catalogResults.selected(ids).materialized
    }

    var hasCatalogFilters: Bool {
        !query.isEmpty || format != nil || scope != "全部位置" || catalogFilter != CatalogFilter() || focusedFamily != nil
    }

    func focusLibrarySearch() {
        page = .library
        librarySearchRequest = UUID()
    }

    func clearSearch() {
        query = ""; format = nil; scope = "全部位置"; catalogFilter = CatalogFilter(); focusedFamily = nil
    }

    func toggleFavorites(_ ids: Set<String>) {
        if ids.isSubset(of: favorites) { favorites.subtract(ids) } else { favorites.formUnion(ids) }
        saveFavorites()
    }

    func saveFavorites() {
        defaults.set(favorites.sorted(), forKey: "catalogFavorites")
    }

    func applyOverride(_ override: CatalogOverride, path: String) {
        if override.isEmpty { overrides.removeValue(forKey: path) } else { overrides[path] = override }
        saveOverrides()
    }

    func assignFamily(_ name: String, to paths: Set<String>) {
        var updated = overrides
        for path in paths {
            let previous = updated[path]
            let value = CatalogOverride(vendor: previous?.vendor, kind: previous?.kind, family: name)
            if value.isEmpty { updated.removeValue(forKey: path) } else { updated[path] = value }
        }
        overrides = updated
        saveOverrides()
    }

    func saveOverrides() {
        defaults.set(try? JSONEncoder().encode(overrides), forKey: "catalogOverrides")
    }

    func saveSearch(_ name: String) {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { return }
        let preset = SavedSearch(name: label, query: query, format: format, scope: scope, filter: catalogFilter, order: catalogOrder,
                                 descending: catalogSort.order == .reverse)
        savedSearches.removeAll { $0.name.localizedCaseInsensitiveCompare(label) == .orderedSame }
        savedSearches.append(preset)
        defaults.set(try? JSONEncoder().encode(savedSearches), forKey: "catalogSavedSearches")
    }

    func removeSearch(_ id: UUID) {
        savedSearches.removeAll { $0.id == id }
        defaults.set(try? JSONEncoder().encode(savedSearches), forKey: "catalogSavedSearches")
    }

    func loadSearch(_ preset: SavedSearch) {
        query = preset.query; format = preset.format; scope = preset.scope
        catalogFilter = preset.filter
        var sort = preset.order.comparator
        if let descending = preset.descending { sort.order = descending ? .reverse : .forward }
        catalogSort = sort
        focusedFamily = nil
    }
}


private struct CatalogRequest: Equatable {
    let query: String
    let format: Format?
    let scope: String
    let filter: CatalogFilter
    let family: String?
    let sort: KeyPathComparator<CatalogItem>

    var hasDetailFilters: Bool {
        scope != "全部位置" || filter != CatalogFilter() || family != nil
    }
}

// Keep the inventory immutable for the lifetime of a displayed result, even during a refresh.
final class CatalogResults: RandomAccessCollection, Equatable {
    private let items: [CatalogItem]
    struct RowOrder: Equatable {
        fileprivate let inventory: UUID
        fileprivate let indices: [Int]
    }
    let rowOrder: RowOrder
    private var order: [Int] { rowOrder.indices }
    private var cachedPositions: [String: Int]?
    var positions: [String: Int] {
        if let cachedPositions { return cachedPositions }
        let mapping = Dictionary(order.enumerated().lazy.map { (self.items[$0.element].id, $0.offset) },
                                 uniquingKeysWith: { first, _ in first })
        cachedPositions = mapping
        return mapping
    }

    fileprivate init(items: [CatalogItem], rowOrder: RowOrder) {
        self.items = items
        self.rowOrder = rowOrder
    }

    fileprivate func replacingFavorites(in items: [CatalogItem]) -> CatalogResults {
        let result = CatalogResults(items: items, rowOrder: rowOrder)
        result.cachedPositions = cachedPositions
        return result
    }

    var startIndex: Int { order.startIndex }
    var endIndex: Int { order.endIndex }
    subscript(position: Int) -> CatalogItem { items[order[position]] }

    static func == (lhs: CatalogResults, rhs: CatalogResults) -> Bool {
        if lhs === rhs { return true }
        guard lhs.count == rhs.count else { return false }
        // A small selection must not compare the hidden inventory on a metadata change.
        if lhs.count == lhs.items.count && lhs.order == rhs.order && lhs.items == rhs.items { return true }
        return lhs.elementsEqual(rhs)
    }

    fileprivate func changedFavoriteRows(from old: Set<String>, to new: Set<String>) -> [Int]? {
        // Use the table's existing positions only when they index the complete, unique inventory.
        guard count == items.count, old.count + new.count < count / 4,
              let cachedPositions, cachedPositions.count == count else { return nil }
        return old.symmetricDifference(new).compactMap { id in cachedPositions[id].map { order[$0] } }
    }

    // A selection is a view of this exact snapshot, in display order, including duplicate rows.
    func selected(_ ids: Set<String>) -> CatalogResults {
        var chosen: [Int]
        if ids.isEmpty {
            chosen = []
        } else if ids.count < count / 4, positions.count == count {
            let lookup = positions
            chosen = ids.compactMap { lookup[$0] }.sorted().map { order[$0] }
        } else {
            // Keep the original indices on select-all. A stale ID can replace a real one
            // without changing the count, so verify membership and never scan a row twice.
            guard let gap = order.firstIndex(where: { !ids.contains(items[$0].id) }) else { return self }
            chosen = Array(order[..<gap])
            chosen.reserveCapacity(Swift.min(ids.count, count))
            for index in order[(gap + 1)...] where ids.contains(items[index].id) { chosen.append(index) }
        }
        return CatalogResults(items: chosen.isEmpty ? [] : items,
                              rowOrder: .init(inventory: rowOrder.inventory, indices: chosen))
    }

    var ids: Set<String> { Set(order.lazy.map { self.items[$0].id }) }

    fileprivate var materialized: [CatalogItem] {
        if order.elementsEqual(items.indices) { return items }
        return order.map { items[$0] }
    }
}

final class CatalogIndex {
    let data: CatalogData
    var items: [CatalogItem] { data.items }
    var vendors: [String] { data.vendors }

    func familyCount(_ key: String) -> Int { data.familyIndices[key]?.count ?? 0 }
    func firstInFamily(_ key: String) -> CatalogItem? { data.familyIndices[key].map { data.items[$0.first] } }

    func membersOfFamily(_ key: String) -> [CatalogItem] {
        guard let family = data.familyIndices[key] else { return [] }
        var members: [CatalogItem] = []
        members.reserveCapacity(family.count)
        members.append(data.items[family.first])
        members.append(contentsOf: family.additional.lazy.map { self.data.items[$0] })
        return members
    }

    private var orderedIndices: [KeyPathComparator<CatalogItem>: [Int]] = [:]
    private var previous: (request: CatalogRequest, results: CatalogResults)?

    func updatingFavorites(_ favorites: Set<String>, replacing old: Set<String>) -> CatalogIndex {
        var updated = data
        if let changed = previous?.results.changedFavoriteRows(from: old, to: favorites) {
            updated.updateFavorites(favorites, at: changed)
        } else {
            updated.updateFavorites(favorites, at: data.items.indices)
        }
        let index = CatalogIndex(updated)
        index.orderedIndices = orderedIndices
        if let previous, !previous.request.filter.favoritesOnly {
            index.previous = (previous.request, previous.results.replacingFavorites(in: updated.items))
        }
        return index
    }

    func preparedOrder(for sort: KeyPathComparator<CatalogItem>) -> [Int]? { orderedIndices[sort] }

    fileprivate func visible(for request: CatalogRequest) -> CatalogResults {
        let period = request.filter.period
        let usesRelativeDate = period != .all && period != .unknown
        if !usesRelativeDate, let previous, previous.request == request { return previous.results }
        previous = nil
        let ordered = order(for: request.sort)
        let filtered = matching(ordered, request)
        let results = CatalogResults(items: data.items, rowOrder: .init(inventory: data.inventoryID, indices: filtered))
        if !usesRelativeDate { previous = (request, results) }
        return results
    }

    private func matching(_ ordered: [Int], _ request: CatalogRequest) -> [Int] {
        if !request.hasDetailFilters {
            if request.query.isEmpty {
                guard let format = request.format else { return ordered }
                return ordered.filter { data.items[$0].plugin.format == format }
            }
            let search = CatalogQuery(request.query)
            guard let format = request.format else {
                return ordered.filter { search.matches(data.items[$0]) }
            }
            return ordered.filter { index in
                let item = data.items[index]
                return item.plugin.format == format && search.matches(item)
            }
        }
        let search = CatalogQuery(request.query)
        let vendor = request.filter.vendor.map(VendorCatalog.canonicalName)
        let dateMatches = request.filter.period.predicate()
        return ordered.filter { index in
            let item = data.items[index]
            return (request.format == nil || request.format == item.plugin.format) &&
            (request.scope == "全部位置" || item.plugin.scope == request.scope) &&
            (vendor == nil || vendor == item.canonicalVendor) &&
            (request.filter.kind == nil || request.filter.kind == item.kind ||
                (item.kind == .mixed && [.effect, .instrument].contains(request.filter.kind))) &&
            (!request.filter.receiptOnly || item.receiptDate != nil) &&
            (!request.filter.favoritesOnly || item.favorite) &&
            (!request.filter.familiesOnly || self.familyCount(item.familyKey) > 1) &&
            (request.family == nil || request.family == item.familyKey) &&
            dateMatches(item.date) && (request.query.isEmpty || search.matches(item))
        }
    }

    private func order(for sort: KeyPathComparator<CatalogItem>) -> [Int] {
        if let cached = orderedIndices[sort] { return cached }
        let name = CatalogOrder.name.comparator
        // A manually supplied inventory may be unsorted. Prepare a natural order once before grouping.
        if orderedIndices[name] == nil, sort.keyPath != name.keyPath, sort.keyPath != \CatalogItem.date {
            orderedIndices[name] = data.indices(sortedBy: name)
        }
        let indices = data.indices(sortedBy: sort, nameOrder: orderedIndices[name])
        orderedIndices[sort] = indices
        return indices
    }

    init(_ data: CatalogData, preparedOrder: (KeyPathComparator<CatalogItem>, [Int])? = nil, nameOrder: [Int]? = nil) {
        self.data = data
        if let nameOrder { orderedIndices[CatalogOrder.name.comparator] = nameOrder }
        if let (comparator, indices) = preparedOrder { orderedIndices[comparator] = indices }
    }
}

struct CatalogData: Sendable {
    // Favorites and receipt dates change values, while the same indices still identify the same files.
    fileprivate let inventoryID = UUID()
    private(set) var items: [CatalogItem]
    let familyIndices: [String: FamilyMembers]
    let vendors: [String]

    struct FamilyMembers: Sendable {
        let first: Int
        private(set) var additional: [Int] = []
        var count: Int { 1 + additional.count }

        mutating func include(_ index: Int) {
            if index != first { additional.append(index) }
        }
    }

    mutating func updateFavorites(_ favorites: Set<String>, at indices: some Sequence<Int>) {
        for index in indices {
            let favorite = favorites.contains(items[index].id)
            if items[index].favorite != favorite { items[index].favorite = favorite }
        }
    }

    mutating func updateReceiptDates(_ dates: [String: Date]) {
        for index in items.indices {
            let date = dates[items[index].id]
            if items[index].receiptDate != date { items[index].receiptDate = date }
        }
    }

    func indices(sortedBy sort: KeyPathComparator<CatalogItem>, nameOrder: [Int]? = nil) -> [Int] {
        if sort == CatalogOrder.name.comparator {
            return nameOrder ?? items.indices.sorted(by: precedesByName)
        }
        if sort.keyPath == \CatalogItem.date {
            let ascending = sort.order == .forward
            var indices = nameOrder ?? Array(items.indices)
            indices.sort { left, right in
                switch (items[left].date, items[right].date) {
                case let (a?, b?) where a != b: return ascending ? a < b : a > b
                case (_?, nil): return true
                case (nil, _?): return false
                default: return nameOrder == nil && precedesByName(left, right)
                }
            }
            return indices
        }
        if let nameOrder {
            // Swift's stable sort keeps the existing natural name and path tie-breaks.
            if let grouped = groupedOrder(sort, nameOrder: nameOrder) { return grouped }
            return nameOrder.sorted { sort.compare(items[$0], items[$1]) == .orderedAscending }
        }
        return items.indices.sorted { left, right in
            let result = sort.compare(items[left], items[right])
            if result != .orderedSame { return result == .orderedAscending }
            return precedesByName(left, right)
        }
    }

    private func precedesByName(_ left: Int, _ right: Int) -> Bool {
        items[left].plugin.precedesByName(items[right].plugin)
    }

    // Swift String equality merges canonically equivalent spellings. The system sort can distinguish them.
    private struct SortLabel: Hashable {
        let text: String
        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.text.utf8.elementsEqual(rhs.text.utf8)
        }
        func hash(into hasher: inout Hasher) {
            var text = text
            text.withUTF8 { hasher.combine(bytes: UnsafeRawBufferPointer($0)) }
        }
    }

    private func groupedOrder(_ sort: KeyPathComparator<CatalogItem>, nameOrder: [Int]) -> [Int]? {
        let key: (CatalogItem) -> String
        switch sort.keyPath {
        case \CatalogItem.vendor: key = { $0.vendor }
        case \CatalogItem.plugin.format.rawValue: key = { $0.plugin.format.rawValue }
        case \CatalogItem.kind.rawValue: key = { $0.kind.rawValue }
        case \CatalogItem.plugin.version: key = { $0.plugin.version }
        case \CatalogItem.family: key = { $0.family }
        default: return nil
        }
        // Compare repeated labels once. Avoid a dictionary of tiny arrays for mostly unique labels.
        var groups: [SortLabel: [Int]] = [:]
        let limit = max(16, nameOrder.count / 4)
        for index in nameOrder {
            groups[SortLabel(text: key(items[index])), default: []].append(index)
            if groups.count > limit { return nil }
        }
        let ordered = groups.values.sorted { sort.compare(items[$0[0]], items[$1[0]]) == .orderedAscending }
        for (a, b) in zip(ordered, ordered.dropFirst()) {
            if sort.compare(items[a[0]], items[b[0]]) == .orderedSame { return nil }
        }
        var result: [Int] = []
        result.reserveCapacity(nameOrder.count)
        for group in ordered { result.append(contentsOf: group) }
        return result
    }

    init(_ plugins: [Plugin], receiptDates: [String: Date], overrides: [String: CatalogOverride], favorites: Set<String>) {
        let needsEvidence = Set(plugins.lazy.filter { plugin in
            overrides[plugin.id]?.kind == nil && (plugin.metadata?.kind ?? .unknown) == .unknown
        }.map(ProductKey.init))
        var knownKinds: [ProductKey: [PluginKind: FormatEvidence]] = [:]
        if !needsEvidence.isEmpty {
            for plugin in plugins {
                guard let metadata = plugin.metadata, metadata.vendor != nil, metadata.kind != .unknown else { continue }
                let key = ProductKey(plugin)
                guard needsEvidence.contains(key) else { continue }
                knownKinds[key, default: [:]][metadata.kind, default: FormatEvidence(first: plugin.format)]
                    .include(plugin.format)
            }
        }
        var preparation = CatalogItem.Preparation()
        items = plugins.map { plugin in
            let override = overrides[plugin.id]
            let inheritsKind = override?.kind == nil && (plugin.metadata?.kind ?? .unknown) == .unknown
            let relatedKind = inheritsKind && !knownKinds.isEmpty
                ? Self.kind(from: knownKinds[ProductKey(plugin)], excluding: plugin.format) : nil
            return CatalogItem(plugin, receiptDate: receiptDates[plugin.id], override: override,
                               favorite: favorites.contains(plugin.id), relatedKind: relatedKind, preparation: &preparation)
        }
        var families: [String: FamilyMembers] = [:]
        var vendorNames = Set<String>()
        for index in items.indices {
            families[items[index].familyKey, default: FamilyMembers(first: index)].include(index)
            vendorNames.insert(items[index].vendor)
        }
        familyIndices = families
        vendors = vendorNames.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    // Keep one format and whether any other format supports this kind. This is
    // sufficient to answer whether the kind has evidence outside a given format.
    private struct FormatEvidence {
        let first: Format
        private(set) var spansFormats = false

        mutating func include(_ format: Format) {
            if format != first { spansFormats = true }
        }
    }

    private static func kind(from evidence: [PluginKind: FormatEvidence]?, excluding format: Format) -> PluginKind? {
        guard let evidence else { return nil }
        var match: PluginKind?
        for (kind, formats) in evidence where formats.spansFormats || formats.first != format {
            if match != nil { return nil }
            match = kind
        }
        return match
    }

    private struct ProductKey: Hashable {
        let vendor: String
        let name: String

        init(_ plugin: Plugin) {
            vendor = plugin.metadata?.vendor ?? ""
            name = plugin.name.lowercased()
        }
    }
}
