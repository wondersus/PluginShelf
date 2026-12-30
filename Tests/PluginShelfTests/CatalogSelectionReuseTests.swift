import Foundation
import Testing
@testable import PluginShelf
@testable import RackCore

@MainActor @Test func catalogSelectionPreservesVisibleOrderWithHiddenAndRepeatedIDs() throws {
    let suite = "test.PluginShelf.catalog." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = Model(defaults: defaults)
    let plugins = (0..<48).reversed().map { n in
        Plugin(path: "/Fixture/\(n)", name: "Echo \(n % 7)", format: n.isMultiple(of: 2) ? .au : .vst3,
               scope: "全机", version: "\(n % 3)", bundleID: String(n), modified: .distantPast, link: false)
    }
    model.favorites = [plugins[2].id, plugins[4].id]
    for inventory in [plugins, plugins + [plugins[0], plugins[2]]] {
        model.inventory.plugins = inventory
        for column in CatalogOrder.allCases {
            let original = column.comparator
            let defaultDirection = original.order
            for direction in [SortOrder.forward, .reverse] {
                model.catalogSort = original
                model.catalogSort.order = direction
                #expect(column.comparator.order == defaultDirection)
                for format in [nil, Format.vst3] {
                    model.format = format
                    let rows = model.catalogResults
                    let all = rows.ids
                    var stale = all
                    stale.remove(plugins[0].id)
                    stale.insert("/Fixture/missing")
                    let sparse: Set<String> = [plugins[0].id, plugins[1].id, plugins[2].id]
                    for ids in [[], sparse, model.favorites, stale, all, Set(plugins.map(\.id))] {
                        model.selected = ids
                        let expected = rows.filter { ids.contains($0.id) }
                        let selected = rows.selected(ids)
                        #expect(selected.elementsEqual(expected))
                        #expect(selected.ids == Set(expected.map(\.id)))
                        #expect(selected.allSatisfy(\.favorite) == selected.ids.isSubset(of: model.favorites))
                        #expect(model.selectedCatalog == expected)
                    }
                }
            }
        }
    }
    let snapshot = model.catalogResults.selected([plugins[0].id])
    model.favorites = [plugins[0].id]
    let changed = model.catalogResults.selected(model.favorites)
    model.inventory.plugins = []
    #expect(snapshot.count == 2 && !snapshot.contains(where: \.favorite))
    #expect(changed.count == 2 && changed.allSatisfy(\.favorite))
    #expect(model.selectedCatalog.isEmpty)
}
