import AppKit
import Combine
import Darwin
import InstallerShelfCore
import InstallerShelfWorkflow
import SwiftUI
import Testing
@testable import PluginShelf
@testable import RackCore

private enum PerformanceProbe {
    static let enabled = ProcessInfo.processInfo.environment["PLUGIN_SHELF_PERFORMANCE"] == "1"
    static let includeWindow = ProcessInfo.processInfo.environment["PLUGIN_SHELF_PERF_UI"] == "1"

    static func sample(_ metric: String, count: Int = 21, warmup: Int = 3,
                       operation: (Int) throws -> Int) rethrows {
        var samples: [UInt64] = []
        var checksum = 0
        for step in 0..<(warmup + count) {
            let start = DispatchTime.now().uptimeNanoseconds
            let value = try operation(step)
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            if step >= warmup { samples.append(elapsed); checksum += value }
        }
        emit(metric, samples, checksum: checksum)
    }

    static func emit(_ metric: String, _ samples: [UInt64], checksum: Int) {
        let row = samples.map(String.init).joined(separator: ",")
        print("SHELF_PERF\t\(metric)\t\(checksum)\t\(row)")
    }

    @MainActor
    static func sampleWindow(_ metric: String, in window: NSWindow, operation: (Int) -> Void) async throws {
        let host = try #require(window.contentView)
        var values: [UInt64] = [], largestLateTick: UInt64 = 0
        for index in 0..<19 {
            let start = DispatchTime.now().uptimeNanoseconds
            operation(index)
            // Turn over the main queue before asking AppKit to lay out and draw.
            await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            if index >= 3 { values.append(elapsed) }
            try await Task.sleep(for: .milliseconds(35))
            largestLateTick = max(largestLateTick, DispatchTime.now().uptimeNanoseconds - start - elapsed)
        }
        emit(metric, values, checksum: values.count)
        print("SHELF_PERF_NOTE\t\(metric)\tmaxScheduled35msPauseNs=\(largestLateTick)")
    }
}

private final class PerformanceFixture {
    let directory: URL
    let layout: RackCore.Layout
    let defaults: UserDefaults
    let downloads: URL
    let store: ShelfStore
    private let suite = "test.PluginShelf.performance." + UUID().uuidString

    init() throws {
        let physical = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(physical) }
        let dir = URL(fileURLWithPath: String(cString: physical)).appendingPathComponent("plugin-shelf-perf-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        directory = dir
        layout = Layout(user: dir.appendingPathComponent("UserLibrary"), system: dir.appendingPathComponent("MachineLibrary"),
                        applications: dir.appendingPathComponent("Apps"), store: dir.appendingPathComponent("State"))
        downloads = dir.appendingPathComponent("Downloads")
        store = ShelfStore(locations: ShelfLocations(downloads: downloads, stateDirectory: dir.appendingPathComponent("Installers")))
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }

    static func plugins(_ count: Int) -> [Plugin] {
        let makers = ["Acustica Audio", "Valhalla DSP", "Mäag Audio", "Soundtoys", "Native Instruments", "Solid State Logic"]
        let products = ["Echo", "Reverb", "Chorus", "Tape", "Piano", "Keys", "SAND4ZL"]
        let formats = Format.allCases
        return (0..<count).map { index in
            let format = formats[index % formats.count]
            let group = index / formats.count
            let vendor = makers[group % makers.count]
            let name = products[group % products.count] + " \(group)"
            let file = name + "." + format.suffix
            let kind = group % 5 == 0 ? "aumu" : "aufx"
            let info: [String: Any] = ["CFBundleVendor": vendor,
                "AudioComponents": [["type": kind, "name": vendor + ": " + name]]]
            let module: [String: Any] = ["Classes": [["Category": "Audio Module Class",
                "Sub Categories": [kind == "aumu" ? "Instrument" : "Fx|Delay"]]]]
            let date = Date(timeIntervalSince1970: 1_795_824_000 - Double(group) * 3600)
            let metadata = CatalogMetadata(name: name, format: format, info: info, module: module,
                                           fileCreated: group % 9 == 0 ? nil : date)
            return Plugin(path: "/Performance/\(vendor)/\(file)", name: name, format: format,
                          scope: group % 2 == 0 ? "当前用户" : "全机", version: "\(index % 9).\(group % 24)",
                          bundleID: "test.audio.plugin.\(index)", modified: date, link: false, metadata: metadata)
        }
    }

    func createPlugins(_ count: Int) throws -> [URL] {
        let fm = FileManager.default
        return try (0..<count).map { index in
            let isAU = index.isMultiple(of: 3)
            let format: Format = isAU ? .au : .vst3
            let filename = "Quartz \(index)." + format.suffix
            let base = layout.root(format, user: index.isMultiple(of: 2)).appendingPathComponent("Vendor \(index % 37)")
            let plugin = base.appendingPathComponent(filename)
            let contents = plugin.appendingPathComponent("Contents")
            try fm.createDirectory(at: contents, withIntermediateDirectories: true)
            let info: [String: Any] = ["CFBundleIdentifier": "test.audio.quartz.\(index)", "CFBundleShortVersionString": "2.10",
                "CFBundleVendor": index.isMultiple(of: 2) ? "Acustica Audio" : "Valhalla DSP",
                "AudioComponents": [["type": "aufx", "name": filename]]]
            try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
            if !isAU && index.isMultiple(of: 7) {
                let resources = contents.appendingPathComponent("Resources")
                try fm.createDirectory(at: resources, withIntermediateDirectories: false)
                try Data(#"{"Version":"2.10","Classes":[{"Category":"Audio Module Class","Sub Categories":["Fx|Reverb"]}]}"#.utf8)
                    .write(to: resources.appendingPathComponent("moduleinfo.json"))
            }
            return plugin
        }
    }

    func createInstallers(_ count: Int) throws {
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let products = ["FabFilter Pro-Q 4", "Serum 2 VST3", "Ordinary Utility", "Native Access",
                        "Serum presets", "Soothe2", "音频插件工具", "Logic Template Collection", "Mäag EQ", "Plugin Lab"]
        for index in 0..<count {
            let title = products[index % products.count] + " \(index)"
            let suffix = index.isMultiple(of: 3) ? "dmg" : "pkg"
            try Data(repeating: 42, count: 1 + index % 127).write(to: downloads.appendingPathComponent(title + "." + suffix))
        }
    }
}

@MainActor @Test(.enabled(if: PerformanceProbe.enabled))
func performanceCatalog() throws {
    let f = try PerformanceFixture()
    let model = Model(layout: f.layout, defaults: f.defaults)
    let fixture = PerformanceFixture.plugins(3_600)
    model.inventory.plugins = fixture
    let rows = model.catalog
    let queries = ["Echo", "vendor:\"Solid State Logic\" format:vst3 -version:1", "Mäag", "before:2026-11-25",
                   "type:fx -family:Keys", "ID:test.audio.plugin.32", "ＳＡＮＤ", "vendor:NI date:2026-11-27", ""]
    PerformanceProbe.sample("catalog.query-terms.3600") { round in
        let query = CatalogQuery(queries[round % queries.count])
        return rows.filter(query.matches).count
    }
    PerformanceProbe.sample("catalog.selection-refresh.3600") { round in
        model.selected = [rows[(round * 37) % rows.count].id]
        return model.catalog.count
    }
    PerformanceProbe.sample("catalog.typing.3600") { round in
        model.query = queries[round % queries.count]
        return model.visibleCatalog.count
    }
    model.query = ""
    PerformanceProbe.sample("catalog.header-sort.3600") { round in
        model.catalogOrder = [CatalogOrder.vendor, .newest, .name, .version, .format][round % 5]
        return model.visibleCatalog.count
    }
    PerformanceProbe.sample("catalog.favorite-refresh.3600", count: 11) { round in
        let id = rows[round * 13].id
        model.favorites = [id]
        return model.catalogResults.selected([id]).filter(\.favorite).count
    }
    model.favorites = []
    model.inventory.plugins = Array(model.inventory.plugins.prefix(300))
    PerformanceProbe.sample("catalog.typing.300") { round in
        model.query = queries[round % queries.count]
        return model.visibleCatalog.count
    }
    PerformanceProbe.sample("catalog.index-rebuild.3600", count: 11) { _ in
        model.inventory.plugins = fixture
        return model.catalog.count
    }

    let name = "Repeated Product"
    var known = CatalogMetadata(name: name, format: .au, info: ["CFBundleVendor": "Fixture Audio"],
                                module: [:], fileCreated: nil)
    known.kind = .effect
    let unknown = CatalogMetadata(name: name, format: .vst3, info: ["CFBundleVendor": "Fixture Audio"],
                                  module: [:], fileCreated: nil)
    let repeated = (0..<3_600).map { index in
        let isKnown = index.isMultiple(of: 3)
        return Plugin(path: "/Repeated/\(index)", name: name, format: isKnown ? .au : .vst3,
                      scope: "当前用户", version: "1.0", bundleID: "test.repeated.\(index)",
                      modified: .distantPast, link: false, metadata: isKnown ? known : unknown)
    }
    PerformanceProbe.sample("catalog.repeated-product.3600", count: 5, warmup: 1) { _ in
        CatalogData(repeated, receiptDates: [:], overrides: [:], favorites: []).items.filter { $0.kind == .effect }.count
    }
}

@Test(.enabled(if: PerformanceProbe.enabled))
func performanceSnapshotComparison() throws {
    let older = PerformanceFixture.plugins(12_000)
    let recent = Array(older.dropFirst(120)) + PerformanceFixture.plugins(120).map { plugin in
        Plugin(path: "/New" + plugin.path, name: plugin.name, format: plugin.format, scope: plugin.scope,
               version: plugin.version, bundleID: plugin.bundleID, modified: plugin.modified, link: false)
    }
    let baseline = Snapshot(older)
    let current = Snapshot(recent)
    let expected = try #require(current.changeEntries(from: baseline).first)
    #expect(expected.path < "/Performance")
    PerformanceProbe.sample("snapshots.compare.12000") { _ in current.changeEntries(from: baseline).count }
}

@Test(.enabled(if: PerformanceProbe.enabled))
func performanceDisk() throws {
    let f = try PerformanceFixture()
    let paths = try f.createPlugins(720)
    PerformanceProbe.sample("disk.plugin-scan.720", count: 11) { _ in scan(f.layout).plugins.count }
    let vault = Vault(f.layout)
    try PerformanceProbe.sample("disk.host-preview.720", count: 11) { _ in try vault.hostPreview(customRoots: [], protected: []).count }

    var stage: [UInt64] = [], restore: [UInt64] = []
    var checksum = 0
    for repeatIndex in 0..<9 {
        let items = try paths.prefix(180).map { try Candidate($0.path) }
        let start = DispatchTime.now().uptimeNanoseconds
        let batch = try vault.stage(items)
        let staged = DispatchTime.now().uptimeNanoseconds
        let restored = try vault.finish(batch.id, entries: Set(batch.entries.map(\.id)), trash: false)
        let finished = DispatchTime.now().uptimeNanoseconds
        let count = restored.entries.filter { $0.state == .restored }.count
        try #require(count == 180)
        if repeatIndex > 0 { stage.append(staged - start); restore.append(finished - staged) }
        checksum += count
    }
    PerformanceProbe.emit("disk.stage.180", stage, checksum: checksum)
    PerformanceProbe.emit("disk.restore.180", restore, checksum: checksum)
}

@MainActor @Test(.enabled(if: PerformanceProbe.enabled))
func performanceInstallers() async throws {
    let f = try PerformanceFixture()
    try f.createInstallers(1_500)
    let model = ShelfModel(store: f.store)
    try #require(await model.readSnapshot())
    let items = model.visibleItems
    try #require(items.count == 1_500)

    PerformanceProbe.sample("installers.name-evidence.1500", count: 11) { _ in
        items.filter { AudioPluginInspection.initial(for: $0).verdict == .possible }.count
    }
    PerformanceProbe.sample("installers.row-inspections.1500", count: 11) { _ in
        items.reduce(into: 0) { count, item in
            let result = model.audioResult(item, on: .inbox)
            if !model.isCheckingAudio(item, on: .inbox), result.verdict == .possible { count += 1 }
        }
    }
    PerformanceProbe.sample("installers.selection-refresh.1500") { round in
        model.selectedItemID = items[round % items.count].id
        return model.visibleRows.count + model.checkedItems.count
    }
    PerformanceProbe.sample("installers.typing.1500") { round in
        model.query = ["Pro", "FabFilter", "Serum 2", "SERum", "Ｍａａｇ", "not there", ""][round % 7]
        return model.visibleRows.count
    }
    model.query = ""
    PerformanceProbe.sample("installers.toggle-all.1500") { _ in
        model.toggleAll(items)
        return model.checkedItems.count
    }
}

@MainActor @Test(.enabled(if: PerformanceProbe.enabled))
func performanceRecognition() async throws {
    let f = try PerformanceFixture()
    try FileManager.default.createDirectory(at: f.downloads, withIntermediateDirectories: false)
    for index in 0..<72 {
        let stem = index.isMultiple(of: 2) ? "FabFilter Pro-Q" : "Keyboard Maps"
        try Data("Synthetic non-installable fixture".utf8)
            .write(to: f.downloads.appendingPathComponent("\(stem) \(index).pkg"))
    }
    var samples: [UInt64] = [], publications: [Int] = [], groups: [Int] = [], checksum = 0
    for step in 0..<6 {
        let model = ShelfModel(store: f.store)
        let start = DispatchTime.now().uptimeNanoseconds
        model.startPluginRecognition()
        let report = try #require(model.recognitionReport)
        var updates = 0, groupUpdates = 0
        let observer = report.objectWillChange.sink { updates += 1 }
        let groupsObserver = report.$groups.dropFirst().sink { _ in groupUpdates += 1 }
        let deadline = ContinuousClock.now + .seconds(20)
        while report.isRunning && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        observer.cancel()
        groupsObserver.cancel()
        try #require(report.phase == .complete && report.completed == 72)
        if step > 0 {
            samples.append(DispatchTime.now().uptimeNanoseconds - start)
            publications.append(updates)
            groups.append(groupUpdates)
            checksum += report.completed + (report.groups[.possible]?.count ?? 0)
        }
    }
    PerformanceProbe.emit("recognition.file-batch.72", samples, checksum: checksum)
    print("SHELF_PERF_NOTE\trecognition.file-batch.72\treportPublications=\(publications)\tgroupPublications=\(groups)")
}

@MainActor @Test(.enabled(if: PerformanceProbe.enabled && PerformanceProbe.includeWindow))
func performanceWindow() async throws {
    _ = NSApplication.shared
    let f = try PerformanceFixture()
    let model = Model(layout: f.layout, defaults: f.defaults)
    model.inventory.plugins = PerformanceFixture.plugins(3_600)
    model.inventoryReady = true
    model.receiptReady = true
    f.defaults.set(true, forKey: "shelfInspector")
    let installers = ShelfModel(store: f.store)
    let host = NSHostingView(rootView: MainView().environment(model).environmentObject(installers)
        .defaultAppStorage(f.defaults).environment(\.locale, Locale(identifier: "zh_CN")))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 720),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(650))

    await Task.yield()
    let rows = model.visibleCatalog
    try await PerformanceProbe.sampleWindow("window.selection.3600", in: window) { step in model.selected = [rows[(step * 5) % rows.count].id] }
    try await PerformanceProbe.sampleWindow("window.typing.3600", in: window) { step in model.query = ["R", "Re", "Rev", "Reverb", ""][step % 5] }
    model.query = ""
    try await Task.sleep(for: .milliseconds(300))
    let table = try #require(largeTable(in: host))
    try await PerformanceProbe.sampleWindow("window.scroll.3600", in: window) { step in table.scrollRowToVisible((step * 51) % table.numberOfRows) }
    try #require(table.numberOfRows == 3_600)
    try await PerformanceProbe.sampleWindow("window.receipt-progress.3600", in: window) { step in model.receiptProgress = "fixture \(step)" }
    try await PerformanceProbe.sampleWindow("window.inactive-installer-update.3600", in: window) { step in
        installers.selectedItemID = "fixture \(step)"
    }
}

@MainActor @Test(.enabled(if: PerformanceProbe.enabled && PerformanceProbe.includeWindow))
func performanceWindowInstallers() async throws {
    _ = NSApplication.shared
    let f = try PerformanceFixture()
    try FileManager.default.createDirectory(at: f.downloads, withIntermediateDirectories: true)
    for i in 0..<1_500 {
        try Data("probe".utf8).write(to: f.downloads.appendingPathComponent("Kit \(i).dmg"))
    }
    let installers = ShelfModel(store: f.store)
    try #require(await installers.readSnapshot())
    let model = Model(layout: f.layout, defaults: f.defaults)
    model.inventoryReady = true
    model.receiptReady = true
    model.page = .installers
    let host = NSHostingView(rootView: MainView().environment(model).environmentObject(installers)
        .defaultAppStorage(f.defaults).environment(\.locale, Locale(identifier: "zh_CN")))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 720),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.appearance = NSAppearance(named: .darkAqua)
    window.makeKeyAndOrderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(600))
    let table = try #require(largeTable(in: host))
    let rows = installers.visibleRows
    try #require(table.numberOfRows == 1_500 && rows.count == 1_500)
    try await PerformanceProbe.sampleWindow("window.installers-selection.1500", in: window) { step in
        installers.selectedItemID = rows[step % 8].id
    }
    try await PerformanceProbe.sampleWindow("window.installers-scroll.1500", in: window) { step in
        table.scrollRowToVisible((step * 47) % table.numberOfRows)
    }
    try #require(installers.selectedItemID == rows[18 % 8].id && table.numberOfRows == 1_500)
}

@MainActor
private func largeTable(in view: NSView) -> NSTableView? {
    guard !view.isHidden else { return nil }
    if let table = view as? NSTableView, table.numberOfRows > 100 { return table }
    return view.subviews.lazy.compactMap(largeTable).first
}
