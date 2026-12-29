import Darwin
import Foundation
import Testing
@testable import PluginShelf
@testable import RackCore

@Test func catalogFamilyBoundariesSurviveEmbeddedSeparatorsAndUnicode() {
    let plugin = Plugin(path: "/Fixture/Test.vst3", name: "Test", format: .vst3, scope: "当前用户",
                        version: "1", bundleID: "example.test", modified: .distantPast, link: false)
    func key(_ vendor: String, _ family: String) -> String {
        CatalogItem(plugin, override: CatalogOverride(vendor: vendor, family: family)).familyKey
    }
    let fields = ["Studio", "Studio\u{1f}Mix", "Mix\u{1f}Keys", "Keys", "2:Studio", "调制"]
    let pairs = fields.flatMap { vendor in fields.map { key(vendor, $0) } }
    #expect(Set(pairs).count == fields.count * fields.count)
    #expect(key("CAFÉ", "Ｋｅｙｓ") == key("Cafe\u{301}", "Keys"))
}

@MainActor @Test func receiptFilteringHidesActionsAndRestoresThePreviousSelection() throws {
    let suite = "test.PluginShelf.visibleReceipt." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = Model(defaults: defaults)
    model.receipts = ["org.demo.echo", "org.demo.plate"].map {
        Receipt(id: $0, version: "1", date: nil, base: "/", plugins: [])
    }
    model.selectedPackage = model.receipts[0].id
    for term in ["", "Echo", "Plate", "absent", "org.demo", ""] {
        model.receiptQuery = term
        let matches = model.visibleReceipts.first { $0.id == model.selectedPackage }
        #expect(model.visibleSelectedReceipt == matches)
        if matches == nil {
            model.previewPackage()
            #expect(model.plan == nil)
            #expect(model.busy == nil)
        }
    }
    #expect(model.visibleSelectedReceipt?.id == "org.demo.echo")
    model.ignore("org.demo.echo", value: true)
    #expect(model.visibleSelectedReceipt == nil)
}

@MainActor @Test func scannedFileIdentitySurvivesFavoritesButRejectsSamePathReplacement() async throws {
    let fm = FileManager.default
    let physical = try #require(realpath(fm.temporaryDirectory.path, nil))
    defer { free(physical) }
    let root = URL(fileURLWithPath: String(cString: physical)).appendingPathComponent(UUID().uuidString)
    let layout = Layout(user: root.appendingPathComponent("User"), system: root.appendingPathComponent("System"),
                        applications: root.appendingPathComponent("Apps"), store: root.appendingPathComponent("Store"))
    let suite = "test.PluginShelf.replacement." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { try? fm.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    let folder = layout.root(.vst3, user: true)
    let plugin = folder.appendingPathComponent("Echo.vst3")
    func makePlugin() throws {
        let contents = plugin.appendingPathComponent("Contents")
        let binary = contents.appendingPathComponent("MacOS/Echo")
        try fm.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: binary)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        let info = try PropertyListSerialization.data(fromPropertyList: ["CFBundleExecutable": "Echo"], format: .binary, options: 0)
        try info.write(to: contents.appendingPathComponent("Info.plist"))
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: plugin.path)
    }
    try makePlugin()
    let model = Model(layout: layout, defaults: defaults)
    model.overrides = [plugin.path: CatalogOverride(kind: .effect)]
    await model.reloadInventory()
    let item = try #require(model.visibleCatalog.first)
    model.selected = [item.id]
    let before = model.visibleCatalog
    model.toggleFavorites(model.selected)
    #expect(model.visibleCatalog.rowOrder == before.rowOrder)
    #expect(!item.favorite && model.visibleCatalog.first?.favorite == true)
    let organizer = Organizer(layout, inventory: model.inventory)
    let allowed = try organizer.plan([item], rule: .kind, owners: { _ in [] })
    try #require(allowed.moves.count == 1, "合成插件应可整理，跳过原因 \(allowed.skipped)")
    let prior = model.inventory
    await model.reloadInventory()
    #expect(model.selected == [item.id])
    #expect(model.visibleCatalog.rowOrder != before.rowOrder)
    try fm.moveItem(at: plugin, to: root.appendingPathComponent("Original"))
    try makePlugin()
    let result = try preview([prior.candidate(at: item.id)])
    #expect(result.ready.isEmpty && result.retained.count == 1)
    let rejected = try organizer.plan([item], rule: .kind, owners: { _ in [] })
    #expect(rejected.moves.isEmpty && rejected.skipped.first?.contains("项目已变化") == true)
    await model.reloadInventory()
    #expect(model.selected.isEmpty)
    #expect(try preview([model.inventory.candidate(at: item.id)]).ready.count == 1)
}

@Test func everyAncestorIsCheckedAcrossMissingPathsAndLinkReplacement() throws {
    let fm = FileManager.default
    let physical = try #require(realpath(fm.temporaryDirectory.path, nil))
    defer { free(physical) }
    let root = URL(fileURLWithPath: String(cString: physical)).appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let components = ["厂商 🎧", "Echo %2F", "e\u{301}té", "子目录.vst3", "中文"]
    let target = root.appendingPathComponent("原目录")
    try fm.createDirectory(at: target, withIntermediateDirectories: true)
    var parent = root
    for (i, name) in components.enumerated() {
        let current = parent.appendingPathComponent(name, isDirectory: true)
        let file = components.dropFirst(i + 1).reduce(current) {
            $0.appendingPathComponent($1, isDirectory: true)
        }.appendingPathComponent("Reverb.vst3", isDirectory: true)
        try plainAncestors(file)
        try fm.createSymbolicLink(at: current, withDestinationURL: target)
        #expect(throws: ShelfError.self) { try plainAncestors(file) }
        try fm.removeItem(at: current)
        try fm.createDirectory(at: current, withIntermediateDirectories: false)
        try plainAncestors(file)
        parent = current
    }
}
