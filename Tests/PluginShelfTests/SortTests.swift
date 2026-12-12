import Foundation
import Testing
@testable import PluginShelf
@testable import RackCore

@MainActor @Test func cachedSortAndFavoriteChangesPreserveVisibleRowsAndOldSnapshots() throws {
    let suite = "test.PluginShelf.catalog." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = Model(defaults: defaults)
    let names = ["Echo 10", "Echo 2", "回声", "Écho", "Echo 2", "Delay"]
    let vendors = ["厂商", "Studio 2", "Studio 10", "Véndor", "Ve\u{301}ndor"]
    model.inventory.plugins = (0..<48).reversed().map { index in
        let name = names[index % names.count]
        let format = Format.allCases[index % Format.allCases.count]
        var metadata = CatalogMetadata(name: name, format: format,
            info: ["CFBundleVendor": vendors[index % vendors.count]], module: [:], fileCreated: nil)
        metadata.kind = PluginKind.allCases[index % PluginKind.allCases.count]
        return Plugin(path: "/Fixture/\(index)", name: name, format: format, scope: "全机",
                      version: ["1", "2.10", "2.2"][index % 3], bundleID: String(index),
                      modified: .distantPast, link: false, metadata: metadata)
    }
    model.receiptDates = ["/Fixture/1": .distantFuture, "/Fixture/9": .distantPast]
    let original = model.visibleCatalog
    for column in CatalogOrder.allCases {
        for direction in [SortOrder.forward, .reverse] {
            var comparator = column.comparator
            comparator.order = direction
            model.catalogSort = comparator
            let expected = model.catalog.sorted { a, b in
                if comparator.keyPath == \CatalogItem.date, (a.date == nil) != (b.date == nil) { return a.date != nil }
                let primary = comparator.compare(a, b)
                if primary != .orderedSame { return primary == .orderedAscending }
                let names = a.plugin.name.localizedStandardCompare(b.plugin.name)
                return names == .orderedSame ? a.id < b.id : names == .orderedAscending
            }
            #expect(model.visibleCatalog.map(\.id) == expected.map(\.id))
            for format in Format.allCases {
                model.format = format
                #expect(model.visibleCatalog.map(\.id) == expected.filter { $0.plugin.format == format }.map(\.id))
            }
            model.format = nil
        }
    }
    model.query = "Echo"
    let before = model.visibleCatalog
    try #require(before.count > 10)
    model.format = before[0].plugin.format
    #expect(model.visibleCatalog.map(\.id) == before.filter { $0.plugin.format == model.format }.map(\.id))
    model.format = nil
    let ids: Set<String> = [before[1].id, before[9].id]
    model.selected = ids
    #expect(model.selectedCatalog.count == 2)
    model.toggleFavorites(ids)
    #expect(model.selectedCatalog.filter(\.favorite).count == 2)
    #expect(!before.contains(where: \.favorite) && !original.contains(where: \.favorite))
    model.catalogFilter.favoritesOnly = true
    #expect(model.visibleCatalog.map(\.id) == [before[1].id, before[9].id])
    model.toggleFavorites([before[1].id])
    #expect(model.visibleCatalog.map(\.id) == [before[9].id])
    model.inventory.plugins = []
    #expect(model.visibleCatalog.isEmpty && !before.isEmpty)
}

@MainActor @Test func catalogSortIsNaturalAndSavedSearchesKeepTheirDirection() throws {
    let suite = "test.PluginShelf.sort." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = Model(defaults: defaults)
    for (index, version) in ["2.10", "2.2", "1.0"].enumerated() {
        let id = String(index)
        model.inventory.plugins.append(Plugin(path: id, name: "Plugin " + ["10", "2", "1"][index], format: .vst3,
            scope: "当前用户", version: version, bundleID: id, modified: Date(), link: false))
    }
    model.receiptDates = ["0": Date(timeIntervalSince1970: 20), "1": Date(timeIntervalSince1970: 10)]
    #expect(model.visibleCatalog.map(\.id) == ["2", "1", "0"])
    model.catalogOrder = .version
    #expect(model.visibleCatalog.map(\.id) == ["0", "1", "2"])
    model.catalogSort.order = .forward
    #expect(model.visibleCatalog.map(\.id) == ["2", "1", "0"])
    model.saveSearch("Versions")
    let preset = try #require(model.savedSearches.first)
    model.catalogOrder = .newest
    #expect(model.visibleCatalog.map(\.id) == ["0", "1", "2"])
    model.catalogSort.order = .forward
    #expect(model.catalogOrder == .oldest && model.visibleCatalog.map(\.id) == ["1", "0", "2"])
    model.loadSearch(preset)
    #expect(model.catalogOrder == .version && model.catalogSort.order == .forward)
    let data = try JSONEncoder().encode(preset)
    var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    old.removeValue(forKey: "descending")
    model.loadSearch(try JSONDecoder().decode(SavedSearch.self, from: JSONSerialization.data(withJSONObject: old)))
    #expect(model.catalogOrder == .version && model.catalogSort.order == .reverse)
}
