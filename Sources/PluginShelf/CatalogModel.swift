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

    var comparator: KeyPathComparator<CatalogItem> {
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

    var visibleCatalog: [CatalogItem] { catalogResults.rows }

    var catalogResults: CatalogResults {
        let request = CatalogRequest(query: query, format: format, scope: scope, filter: catalogFilter,
                                     family: focusedFamily, sort: catalogSort)
        return catalogIndex.visible(for: request)
    }

    var selectedCatalog: [CatalogItem] {
        let ids = selected
        guard !ids.isEmpty else { return [] }
        return catalogResults.selected(ids)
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
        defaults.set(favorites.sorted(), forKey: "catalogFavorites")
    }

    func applyOverride(_ override: CatalogOverride, path: String) {
        if override.isEmpty { overrides.removeValue(forKey: path) } else { overrides[path] = override }
        defaults.set(try? JSONEncoder().encode(overrides), forKey: "catalogOverrides")
    }

    func assignFamily(_ name: String, to paths: Set<String>) {
        var updated = overrides
        for path in paths {
            let previous = updated[path]
            let value = CatalogOverride(vendor: previous?.vendor, kind: previous?.kind, family: name)
            if value.isEmpty { updated.removeValue(forKey: path) } else { updated[path] = value }
        }
        overrides = updated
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
}

final class CatalogResults {
    let rows: [CatalogItem]
    private(set) lazy var positions = Dictionary(rows.enumerated().lazy.map { ($0.element.id, $0.offset) },
                                                uniquingKeysWith: { first, _ in first })

    init(_ rows: [CatalogItem]) { self.rows = rows }

    func selected(_ ids: Set<String>) -> [CatalogItem] {
        guard !ids.isEmpty else { return [] }
        if ids.count < rows.count / 4, positions.count == rows.count {
            return ids.compactMap { positions[$0] }.sorted().map { rows[$0] }
        }
        return rows.filter { ids.contains($0.id) }
    }
}

final class CatalogIndex {
    private let data: CatalogData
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

    fileprivate func visible(for request: CatalogRequest) -> CatalogResults {
        let period = request.filter.period
        let usesRelativeDate = period != .all && period != .unknown
        if !usesRelativeDate, let previous, previous.request == request { return previous.results }
        previous = nil
        let search = CatalogQuery(request.query)
        let vendor = request.filter.vendor.map(VendorCatalog.canonicalName)
        let dateMatches = period.predicate()
        let filtered = order(for: request.sort).lazy.map { self.items[$0] }.filter { item in
            (request.format == nil || request.format == item.plugin.format) &&
            (request.scope == "全部位置" || item.plugin.scope == request.scope) &&
            (vendor == nil || vendor == item.canonicalVendor) &&
            (request.filter.kind == nil || request.filter.kind == item.kind ||
                (item.kind == .mixed && [.effect, .instrument].contains(request.filter.kind))) &&
            (!request.filter.receiptOnly || item.receiptDate != nil) &&
            (!request.filter.favoritesOnly || item.favorite) &&
            (!request.filter.familiesOnly || self.familyCount(item.familyKey) > 1) &&
            (request.family == nil || request.family == item.familyKey) &&
            dateMatches(item.date) && search.matches(item)
        }
        let results = CatalogResults(Array(filtered))
        if !usesRelativeDate { previous = (request, results) }
        return results
    }

    private func order(for sort: KeyPathComparator<CatalogItem>) -> [Int] {
        if let cached = orderedIndices[sort] { return cached }
        let indices = data.indices(sortedBy: sort)
        orderedIndices[sort] = indices
        return indices
    }

    init(_ data: CatalogData, preparedOrder: (KeyPathComparator<CatalogItem>, [Int])? = nil) {
        self.data = data
        if let (comparator, indices) = preparedOrder { orderedIndices[comparator] = indices }
    }
}

struct CatalogData: Sendable {
    let items: [CatalogItem]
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

    func indices(sortedBy sort: KeyPathComparator<CatalogItem>) -> [Int] {
        let usesDate = sort.keyPath == \CatalogItem.date
        return items.indices.sorted { left, right in
            let a = items[left], b = items[right]
            if usesDate, (a.date == nil) != (b.date == nil) { return a.date != nil }
            let result = sort.compare(a, b)
            if result != .orderedSame { return result == .orderedAscending }
            let names = a.plugin.name.localizedStandardCompare(b.plugin.name)
            return names == .orderedSame ? a.id < b.id : names == .orderedAscending
        }
    }

    init(_ plugins: [Plugin], receiptDates: [String: Date], overrides: [String: CatalogOverride], favorites: Set<String>) {
        let needsEvidence = Set(plugins.lazy.filter { plugin in
            overrides[plugin.id]?.kind == nil && (plugin.metadata?.kind ?? .unknown) == .unknown
        }.map(Self.productKey))
        var knownKinds: [String: [PluginKind: FormatEvidence]] = [:]
        if !needsEvidence.isEmpty {
            for plugin in plugins {
                guard let metadata = plugin.metadata, metadata.vendor != nil, metadata.kind != .unknown else { continue }
                let key = Self.productKey(plugin)
                guard needsEvidence.contains(key) else { continue }
                knownKinds[key, default: [:]][metadata.kind, default: FormatEvidence(first: plugin.format)]
                    .include(plugin.format)
            }
        }
        items = plugins.map { plugin in
            let override = overrides[plugin.id]
            let inheritsKind = override?.kind == nil && (plugin.metadata?.kind ?? .unknown) == .unknown
            let relatedKind = inheritsKind ? Self.kind(from: knownKinds[Self.productKey(plugin)], excluding: plugin.format) : nil
            return CatalogItem(plugin, receiptDate: receiptDates[plugin.id], override: override,
                               favorite: favorites.contains(plugin.id), relatedKind: relatedKind)
        }
        var families: [String: FamilyMembers] = [:]
        for index in items.indices {
            families[items[index].familyKey, default: FamilyMembers(first: index)].include(index)
        }
        familyIndices = families
        vendors = Set(items.lazy.map(\.vendor)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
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

    private static func productKey(_ plugin: Plugin) -> String {
        (plugin.metadata?.vendor ?? "") + "\u{1f}" + plugin.name.lowercased()
    }
}
