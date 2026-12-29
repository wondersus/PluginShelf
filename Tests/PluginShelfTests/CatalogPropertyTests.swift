import Darwin
import Foundation
import Testing
@testable import PluginShelf
@testable import RackCore

@MainActor @Test func catalogBatchMovesKeepSequentialSemanticsAndPersistOnlyFinalValues() throws {
    let suite = "test.PluginShelf.catalog." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = Model(defaults: defaults)
    func move(_ from: String, _ to: String?, _ state: Entry.State) -> Entry {
        Entry(id: UUID(), original: from, role: .plugin, receipt: nil, identity: Identity(stat()), state: state,
              note: "", organizedPath: to)
    }
    let first = CatalogOverride(vendor: "My Studio", kind: .effect)
    let other = CatalogOverride(family: "Other")
    model.overrides = ["A": first, "B": other, "D": other]
    model.favorites = ["A", "D", "E"]
    let revision = model.catalogRevision
    model.transferCatalogSettings([move("A", "B", .organized), move("B", "C", .organized),
                                   move("D", "F", .failed), move("E", nil, .organized)])
    #expect(model.catalogRevision == revision + 2)
    #expect(model.favorites == ["C", "D", "E"])
    #expect(model.overrides == ["C": first, "D": other])
    let unchanged = model.catalogRevision
    model.transferCatalogSettings((0..<100).map { move("Missing \($0)", "New \($0)", .organized) })
    #expect(model.catalogRevision == unchanged)

    let selected = move("A", "C", .restored)
    let failed = move("F", "D", .failed)
    model.transferCatalogSettings([selected, failed, move("G", "E", .restored)], restoring: [selected.id, failed.id])
    let reloaded = Model(defaults: defaults)
    #expect(reloaded.overrides == ["A": first, "D": other])
    #expect(reloaded.favorites == ["A", "D", "E"])
}

@Test func catalogPreparedFieldsMatchIndependentUnicodeFolding() {
    let accents = ["Résumé", "Ｒｅｓｕｍｅ́", "Echo", "İSTANBUL", "混响", "🎹", "Ω", "Cafe\u{301}", "A\u{1f}B"]
    let makers = ["Mäag Audio", "NI", "Studio", "三体科技", "Unknown Lab"]
    func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }
    var seed: UInt64 = 0x5EED
    func pick<T>(_ values: [T]) -> T {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1
        return values[Int(seed >> 32) % values.count]
    }
    let fixtures = (0..<24).flatMap { index -> [Plugin] in
        let name = pick(accents) + " \(index)"
        let vendor = pick(makers)
        return Format.allCases.map { format in
            var metadata = CatalogMetadata(name: name, format: format, info: ["CFBundleVendor": vendor],
                                           module: [:], fileCreated: nil)
            metadata.kind = pick([.effect, .midi, .mixed, .instrument])
            metadata.tags = [pick(accents)]
            return Plugin(path: "/Fixture/\(name).\(format.suffix)", name: name, format: format, scope: "全机",
                          version: "2.\(index)", bundleID: "test.ID.\(index)", modified: .distantPast,
                          link: false, metadata: metadata)
        }
    }
    let prepared = CatalogData(fixtures, receiptDates: [:], overrides: [:], favorites: []).items
    #expect(prepared == fixtures.map { CatalogItem($0) })
    var reclassified = fixtures
    reclassified[0].metadata?.tags = ["Changed"]
    #expect(Snapshot(reclassified).changeEntries(from: Snapshot(fixtures)).isEmpty)
    for query in accents + ["resume", "Ω", "ＥＣＨＯ", "A\u{1f}B", "ＶＳＴ", "ID", "midi", "test", "2.1"] {
        let needle = normalize(query)
        let expected = prepared.filter { row in
            let plugin = row.plugin
            let fields = [plugin.name, plugin.bundleID, plugin.path, plugin.version, plugin.format.rawValue,
                          row.vendor, row.family, row.kind.rawValue] + row.kind.synonyms + (plugin.metadata?.tags ?? [])
            return fields.contains { normalize($0).contains(needle) }
        }
        let search = CatalogQuery("\"\(query)\"")
        #expect(prepared.filter(search.matches).map(\.id) == expected.map(\.id))
        let byID = CatalogQuery("id:\"\(query)\"")
        #expect(prepared.filter(byID.matches).map(\.id) ==
                prepared.filter { normalize($0.plugin.bundleID).contains(needle) }.map(\.id))
    }
}

@Test func catalogTypeEvidenceKeepsVendorAndProductBoundaries() {
    func sample(_ name: String, _ vendor: String, _ format: Format, _ kind: PluginKind) -> Plugin {
        var metadata = CatalogMetadata(name: name, format: format, info: ["CFBundleVendor": vendor],
                                       module: [:], fileCreated: nil)
        metadata.kind = kind
        return Plugin(path: "/Fixture/" + name, name: name, format: format, scope: "全机", version: "1",
                      bundleID: "", modified: .distantPast, link: false, metadata: metadata)
    }
    let source = sample("mix\u{1f}keys", "Studio", .au, .instrument)
    let different = sample("keys", "Studio\u{1f}mix", .vst3, .unknown)
    let data = CatalogData([source, different], receiptDates: [:], overrides: [:], favorites: [])
    #expect(data.items[1].kind == .unknown)
}

@MainActor @Test func catalogSparseFavoritesKeepHiddenAndDuplicateRowsConsistent() throws {
    let suite = "test.PluginShelf.catalog." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = Model(defaults: defaults)
    let plugins = (0..<80).reversed().map { n in
        Plugin(path: "/Fixture/\(n)", name: (n.isMultiple(of: 2) ? "Shown " : "Hidden ") + String(n),
               format: .au, scope: "全机", version: "1", bundleID: "", modified: .distantPast, link: false)
    }
    model.inventory.plugins = plugins
    let before = model.catalogResults
    _ = before.positions
    model.favorites = [plugins[1].id, plugins[3].id]
    #expect(before.allSatisfy { !$0.favorite })
    #expect(model.catalog.filter(\.favorite).map(\.id) == [plugins[1].id, plugins[3].id])
    model.query = "Shown"
    _ = model.catalogResults.positions
    model.favorites = [plugins[0].id]
    #expect(model.catalog.filter(\.favorite).map(\.id) == [plugins[0].id])
    model.query = ""
    model.inventory.plugins.append(plugins[1])
    _ = model.catalogResults.positions
    model.favorites = [plugins[1].id]
    #expect(model.catalog.filter(\.favorite).map(\.id) == [plugins[1].id, plugins[1].id])
}

private func physicalTestDirectory() throws -> URL {
    let physical = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
    defer { free(physical) }
    return URL(fileURLWithPath: String(cString: physical)).appendingPathComponent(UUID().uuidString)
}

@Test func catalogScanPreservesWarningOrderAcrossIndependentRoots() throws {
    let base = try physicalTestDirectory()
    let layout = Layout(user: base.appendingPathComponent("User"), system: base.appendingPathComponent("System"))
    defer { try? FileManager.default.removeItem(at: base) }
    var blocked: [String] = []
    for user in [true, false] {
        for format in Format.allCases {
            let root = layout.root(format, user: user)
            try FileManager.default.createDirectory(at: root.deletingLastPathComponent(), withIntermediateDirectories: true)
            if format == .vst3 || format == .au {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
                for name in ["Echo 10", "Echo 2", "混响", "Écho"] {
                    try Data([1]).write(to: root.appendingPathComponent(name + "." + format.suffix))
                }
            } else {
                try Data([1]).write(to: root)
                blocked.append(root.path)
            }
        }
    }
    let scanned = scan(layout)
    #expect(scanned.plugins.count == 16)
    let data = CatalogData(scanned.plugins, receiptDates: [:], overrides: [:], favorites: [])
    let names = Array(scanned.plugins.indices)
    #expect(data.indices(sortedBy: CatalogOrder.name.comparator) == names)
    for column in [CatalogOrder.newest, .oldest, .format, .vendor] {
        let order = column.comparator
        #expect(data.indices(sortedBy: order, nameOrder: names) == data.indices(sortedBy: order))
    }
    #expect(scanned.warnings.count == blocked.count)
    for (warning, root) in zip(scanned.warnings, blocked) { #expect(warning.hasPrefix(root + " · ")) }
}

@Test func catalogGroupingPreservesTheSystemOrderOfEquivalentSpellings() {
    let spellings = ["é", "e\u{301}", "Å", "A\u{30a}", "한", "\u{1112}\u{1161}\u{11ab}", "鼓", "Drum 2", "Drum 10"]
    let plugins = (0..<90).map { index in
        Plugin(path: "/Fixture/Item\(index).vst3", name: "Item \(index)", format: .vst3, scope: "当前用户",
               version: spellings[index % spellings.count], bundleID: "test.\(index)", modified: .distantPast, link: false)
    }
    let overrides = Dictionary(uniqueKeysWithValues: plugins.map {
        ($0.id, CatalogOverride(vendor: $0.version, family: $0.version))
    })
    let data = CatalogData(plugins, receiptDates: [:], overrides: overrides, favorites: [])
    let names = data.indices(sortedBy: CatalogOrder.name.comparator)
    for column in [CatalogOrder.vendor, .family, .version, .format, .type] {
        var sort = column.comparator
        for direction in [SortOrder.forward, .reverse] {
            sort.order = direction
            let expected = names.sorted { sort.compare(data.items[$0], data.items[$1]) == .orderedAscending }
            #expect(data.indices(sortedBy: sort, nameOrder: names) == expected)
        }
    }
}

@MainActor @Test func catalogRefreshKeepsNaturalTieBreaksForEveryStartingColumn() async throws {
    let fm = FileManager.default
    let root = try physicalTestDirectory()
    let layout = Layout(user: root.appendingPathComponent("User"), system: root.appendingPathComponent("System"),
                        applications: root.appendingPathComponent("Apps"), store: root.appendingPathComponent("State"))
    let suite = "test.PluginShelf.coldSort." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { try? fm.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    for format in [Format.au, .vst3] {
        let base = layout.root(format, user: true)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        for name in ["Echo 10", "Echo 2", "混响"] {
            try Data([1]).write(to: base.appendingPathComponent(name + "." + format.suffix))
        }
    }
    let model = Model(layout: layout, defaults: defaults)
    let names = CatalogOrder.name.comparator
    for first in CatalogOrder.allCases {
        model.catalogOrder = first
        await model.reloadInventory()
        try #require(model.inventory.warnings.isEmpty)
        try #require(model.inventory.plugins.count == 6)
        let data = model.catalogIndex.data
        #expect(model.catalogIndex.preparedOrder(for: names) == data.indices(sortedBy: names))
        for column in CatalogOrder.allCases {
            model.catalogOrder = column
            let expected = data.indices(sortedBy: model.catalogSort).map { data.items[$0].id }
            #expect(model.catalogResults.map(\.id) == expected)
        }
    }
    model.inventory.plugins.reverse()
    model.catalogOrder = .vendor
    let unsorted = model.catalogIndex.data
    let expected = unsorted.indices(sortedBy: model.catalogSort).map { unsorted.items[$0].id }
    #expect(model.catalogResults.map(\.id) == expected)
    #expect(model.catalogIndex.preparedOrder(for: names) == unsorted.indices(sortedBy: names))
}
