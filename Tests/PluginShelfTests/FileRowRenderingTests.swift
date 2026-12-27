import AppKit
import Darwin
import InstallerShelfCore
import InstallerShelfWorkflow
import SwiftUI
import Testing
@testable import PluginShelf
@testable import RackCore

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func fileRowsKeepVisibleSelectionAndCenteredText() async throws {
    _ = NSApplication.shared
    let fm = FileManager.default
    let physical = try #require(realpath(NSTemporaryDirectory(), nil))
    defer { free(physical) }
    let tmp = URL(fileURLWithPath: String(cString: physical), isDirectory: true)
    let fixture = tmp.appendingPathComponent("PluginShelf-rows-" + UUID().uuidString, isDirectory: true)
    let downloads = fixture.appendingPathComponent("Downloads", isDirectory: true)
    try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: fixture) }
    let store = ShelfStore(locations: .init(downloads: downloads, stateDirectory: fixture.appendingPathComponent("Installers")))
    for name in ["Archive A.pkg", "Archive B.pkg"] {
        try Data(name.utf8).write(to: downloads.appendingPathComponent(name))
        let snapshot = try await store.snapshot()
        let item = try #require(snapshot.downloads.first { $0.name == name })
        try #require(try await store.archive([item]).batchID != nil)
    }
    let inboxCount = 48
    for index in 1...inboxCount {
        let name = "Inbox \(index).pkg"
        try Data(name.utf8).write(to: downloads.appendingPathComponent(name))
    }
    let installers = ShelfModel(store: store)
    _ = await installers.readSnapshot()
    let suite = "test.PluginShelf.row-paint." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let layout = Layout(user: fixture.appendingPathComponent("Library"),
                        system: fixture.appendingPathComponent("SystemLibrary"), store: fixture.appendingPathComponent("Vault"))
    let model = Model(layout: layout, defaults: defaults, receiptReader: Receipts(query: { _ in Data() }))
    let pluginRoot = layout.root(.vst3, user: true)
    try fm.createDirectory(at: pluginRoot, withIntermediateDirectories: true)
    for name in ["Channel Rack.vst3", "音色测试.vst3"] {
        let contents = pluginRoot.appendingPathComponent(name).appendingPathComponent("Contents")
        try fm.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "org.pluginshelf.fixture.plugin", "CFBundleShortVersionString": "1.3.6",
                    "CFBundleVendor": "Desk Audio"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
    }
    model.inventory = scan(layout)
    let rootManifest = Snapshot(model.inventory.plugins)
    let pluginPaths = model.inventory.plugins.map(\.path)
    try #require(pluginPaths.count == 2, "隔离目录应能扫描到两种语言的样本")
    let batch = try Vault(layout).stage(try pluginPaths.map { try Candidate($0) }, owners: { _ in [] })
    model.history = [batch]
    model.baseline = rootManifest
    model.receipts = [Receipt(id: "org.pluginshelf.fixture.a", version: "1.0", date: nil, base: "/", plugins: pluginPaths),
                      Receipt(id: "org.pluginshelf.fixture.b", version: "1.0", date: nil, base: "/", plugins: pluginPaths)]
    model.inventoryReady = true
    model.receiptReady = true
    let hosting = NSHostingView(rootView: MainView().environment(model).environmentObject(installers)
        .defaultAppStorage(defaults).environment(\.locale, Locale(identifier: "zh_CN")))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1260, height: 760),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.contentView = hosting
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    window.makeKeyAndOrderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(320))

    func tables(in view: NSView) -> [NSTableView] {
        guard !view.isHidden else { return [] }
        if let table = view as? NSTableView { return [table] }
        return view.subviews.flatMap(tables)
    }

    func table(header: String? = nil, count: Int = 2) throws -> NSTableView {
        let found = tables(in: hosting)
        return try #require(found.first { table in
            table.numberOfRows == count && (header.map { title in table.tableColumns.contains { $0.title == title } } ?? true)
        }, "列表 \(header ?? "无表头")，\(count) 行，实测 \(found.map { "\($0.numberOfRows): \($0.tableColumns.map(\.title))" })")
    }

    func snapshot(_ name: String) async throws -> NativeRowBitmap {
        let image = try await NativeRowBitmap(window: window)
        if let directory = ProcessInfo.processInfo.environment["PLUGIN_SHELF_PREVIEW_DIRECTORY"] {
            let file = URL(fileURLWithPath: directory).appendingPathComponent("row-\(name).png")
            try image.bitmap.representation(using: .png, properties: [:])?.write(to: file)
        }
        return image
    }

    func check(_ table: NSTableView, selected: Set<Int>, scenario: String, dark: Bool) async throws {
        let image = try await snapshot(scenario)
        let expected = NSColor(ShelfColors(dark: dark, contrast: false, showBorders: false).rowSelection)
        let matches = Set((0..<table.numberOfRows).filter { image.hasRowFill(expected, at: $0, in: table) })
        #expect(matches == selected, "\(scenario) 预期底色 \(selected.sorted())，截图实测 \(matches.sorted())")
    }

    let library = try table(header: "插件")
    let catalog = model.visibleCatalog
    for (index, item) in catalog.enumerated() {
        model.selected = [item.id]
        try await Task.sleep(for: .milliseconds(170))
        let libraryImage = try await snapshot(index == 0 ? "library-dark" : "library-cjk-dark")
        #expect(libraryImage.hasRowFill(NSColor(ShelfColors(dark: true, contrast: false, showBorders: false).rowSelection),
                                        at: index, in: library))
        for title in ["插件", "厂商", "类型", "格式", "版本", "日期"] {
            let column = try #require(library.tableColumns.firstIndex { $0.title == title })
            let label = try #require((library.view(atColumn: column, row: index, makeIfNecessary: false) as? NSTableCellView)?.textField)
            let drift = try #require(libraryImage.inkOffset(of: label, row: index, in: library))
            print("ROW_INK_OFFSET \(title) \(label.stringValue) \(drift)")
            #expect(abs(drift) <= 1.5, "\(title)「\(label.stringValue)」中心偏离 \(drift) pt")
        }
    }

    model.page = .installers
    try await Task.sleep(for: .milliseconds(260))
    for (page, name, header, count) in [(ShelfPage.inbox, "inbox", "名称", inboxCount),
                                       (.archive, "archive", "名称", 2), (.history, "history", "整理时间", 2)] {
        installers.page = page
        try await Task.sleep(for: .milliseconds(270))
        let list = try table(header: header, count: count)
        if page == .history {
            let sorted = try #require(installers.snapshot?.history.sorted { $0.date > $1.date })
            let deadline = ContinuousClock.now + .seconds(2)
            while (installers.selectedBatchID != sorted[0].id || list.selectedRow != 0) && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(installers.selectedBatchID == sorted[0].id && list.selectedRow == 0)
            installers.selectedBatchID = sorted[1].id
        } else {
            installers.selectedItemID = installers.visibleRows[1].id
        }
        try await Task.sleep(for: .milliseconds(180))
        #expect(list.selectedRow == 1, "\(name) 应选中第二行")
        try await check(list, selected: [1], scenario: name + "-dark", dark: true)
        window.appearance = NSAppearance(named: .aqua)
        try await Task.sleep(for: .milliseconds(180))
        try await check(list, selected: [1], scenario: name + "-light", dark: false)
        window.appearance = NSAppearance(named: .darkAqua)
    }

    installers.page = .inbox
    try await Task.sleep(for: .milliseconds(230))
    let firstID = try #require(installers.visibleRows.first?.id)
    installers.selectedItemID = firstID
    installers.fileSort.order = .reverse
    window.setContentSize(NSSize(width: 890, height: 560))
    try await Task.sleep(for: .milliseconds(230))
    let compact = try table(header: "名称", count: inboxCount)
    let checkColumn = try #require(compact.tableColumns.first { $0.title == "勾选" })
    #expect(checkColumn.width <= 32, "勾选列宽为 \(checkColumn.width) 点")
    let relocated = try #require(installers.visibleRows.firstIndex { $0.id == firstID })
    #expect(relocated == inboxCount - 1)
    compact.scrollRowToVisible(relocated)
    try await Task.sleep(for: .milliseconds(170))
    try await check(compact, selected: [relocated], scenario: "inbox-sorted-compact-dark", dark: true)
    compact.scrollRowToVisible(0)
    try await Task.sleep(for: .milliseconds(170))
    try await check(compact, selected: [], scenario: "inbox-reused-compact-dark", dark: true)
    compact.scrollRowToVisible(relocated)
    window.appearance = NSAppearance(named: .accessibilityHighContrastDarkAqua)
    try await Task.sleep(for: .milliseconds(200))
    try await check(compact, selected: [relocated], scenario: "inbox-contrast-dark", dark: true)
    window.appearance = NSAppearance(named: .darkAqua)
    if ProcessInfo.processInfo.environment["PLUGIN_SHELF_PREVIEW_DIRECTORY"] != nil {
        installers.order = .checked
        compact.scrollRowToVisible(0)
        try await Task.sleep(for: .milliseconds(200))
        _ = try await snapshot("inbox-checked-sort-compact-dark")
    }
    window.setContentSize(NSSize(width: 1260, height: 760))

    model.page = .receipts
    try await Task.sleep(for: .milliseconds(250))
    let receipts = try table()
    model.selectedPackage = model.receipts[0].id
    try await Task.sleep(for: .milliseconds(180))
    try await check(receipts, selected: [0], scenario: "receipt-first-dark", dark: true)
    model.selectedPackage = model.receipts[1].id
    try await Task.sleep(for: .milliseconds(180))
    try await check(receipts, selected: [1], scenario: "receipt-second-dark", dark: true)
    window.appearance = NSAppearance(named: .aqua)
    try await Task.sleep(for: .milliseconds(200))
    try await check(receipts, selected: [1], scenario: "receipt-second-light", dark: false)

    let vault = Vault(layout)
    let candidates = try batch.entries.map { try Candidate(vault.payload(batch.id, $0).path) }
    model.details.candidates = candidates
    model.packageSelection = [candidates[0].id]
    try await Task.sleep(for: .milliseconds(170))
    let detailRows = try #require(tables(in: hosting).first { $0 !== receipts && $0.numberOfRows == 2 })
    try await check(detailRows, selected: [0], scenario: "receipt-files-light", dark: false)
    model.packageSelection = [candidates[1].id]
    try await Task.sleep(for: .milliseconds(170))
    try await check(detailRows, selected: [1], scenario: "receipt-files-second-light", dark: false)

    model.page = .vault
    try await Task.sleep(for: .milliseconds(260))
    let recovery = try table()
    try await pressFixtureButton("全选可恢复项", in: window)
    try await Task.sleep(for: .milliseconds(180))
    try await check(recovery, selected: [0, 1], scenario: "vault-light", dark: false)
    window.appearance = NSAppearance(named: .darkAqua)
    try await Task.sleep(for: .milliseconds(180))
    try await check(recovery, selected: [0, 1], scenario: "vault-dark", dark: true)
    try await pressFixtureButton("取消全选", in: window)
    try await Task.sleep(for: .milliseconds(180))
    try await check(recovery, selected: [], scenario: "vault-clear-dark", dark: true)

    model.inventory = Inventory()
    model.page = .snapshots
    try await Task.sleep(for: .milliseconds(250))
    let changes = try table()
    changes.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
    try await Task.sleep(for: .milliseconds(220))
    try await check(changes, selected: [1], scenario: "snapshots-dark", dark: true)
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func fileTitleWithVariantKeepsBothLinesInsideTheRow() async throws {
    _ = NSApplication.shared
    struct Row: Identifiable, Equatable {
        var id: String { title }
        let title: String
    }
    let value = Row(title: "Channel Strip")
    let sort = KeyPathComparator(\Row.title)
    let colors = ShelfColors(dark: true, contrast: false, showBorders: false)
    let column = ShelfTableColumn(id: "name", title: "插件", minWidth: 150, width: 280, sort: sort) { row in
        ShelfTableCellContent(title: row.title, subtitle: "变体 2", style: .name)
    }
    let host = NSHostingView(rootView: ShelfNativeTable(rows: [value], selection: .constant([value.id]),
                                                       sort: .constant(sort), columns: [column], colors: colors,
                                                       protectedPaths: [], menuItems: { _, _ in [] }, open: { _ in })
        .background(colors.panel))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 140),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .darkAqua)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(220))
    func table(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap(table).first
    }
    let list = try #require(table(in: host))
    let image = try NativeRowBitmap(root: host)
    let cell = try #require(list.view(atColumn: 0, row: 0, makeIfNecessary: false))
    let fields = cell.subviews.compactMap { $0 as? NSTextField }
    let title = try #require(fields.first { $0.stringValue == value.title })
    let subtitle = try #require(fields.first { $0.stringValue == "变体 2" })
    let first = try #require(image.inkBand(of: title))
    let second = try #require(image.inkBand(of: subtitle))
    let row = list.convert(list.rect(ofRow: 0), to: host)
    let top = min(first.lowerBound, second.lowerBound)
    let bottom = max(first.upperBound, second.upperBound)
    #expect(host.isFlipped ? first.upperBound < second.lowerBound : second.upperBound < first.lowerBound)
    #expect(top > row.minY + 1 && bottom < row.maxY - 1)
    #expect(abs((top + bottom) / 2 - row.midY) <= 1.5, "双行文字整体应在行内居中")
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func libraryDividersStayAwayFromBothEdgesOfSelectedRows() async throws {
    _ = NSApplication.shared
    for dark in [false, true] {
        let colors = ShelfColors(dark: dark, contrast: false, showBorders: false)
        let host = NSHostingView(rootView: LibraryDividerFixture(colors: colors)
            .environment(\.shelfMotionOverride, true))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 280),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        func findTable(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            return view.subviews.lazy.compactMap(findTable).first
        }

        try await Task.sleep(for: .milliseconds(220))
        let table = try #require(findTable(in: host))
        let baseline = try NativeRowBitmap(root: host)
        let background = try #require(NSColor(colors.panel).usingColorSpace(.sRGB))
        let samples = baseline.dividerColors(after: 0, in: table)
        let divider = try #require(samples.max {
            NativeRowBitmap.colorDistance($0, background) < NativeRowBitmap.colorDistance($1, background)
        })
        try #require(NativeRowBitmap.colorDistance(divider, background) > 0.035, "普通行之间应有可见分割线")

        func check(_ selection: IndexSet, boundaries: Range<Int>, visible: Set<Int>) async throws {
            table.selectRowIndexes(selection, byExtendingSelection: false)
            try await Task.sleep(for: .milliseconds(120))
            let picture = try NativeRowBitmap(root: host)
            let dividers = Set(boundaries.filter { row in
                picture.dividerColors(after: row, in: table).contains {
                    NativeRowBitmap.colorDistance($0, divider) < 0.025
                }
            })
            #expect(dividers == visible, "深色 \(dark)，选中 \(Array(selection))，分割线实测 \(dividers.sorted())")
            for row in boundaries.lowerBound...boundaries.upperBound {
                #expect(picture.hasRowFill(NSColor(colors.rowSelection), at: row, in: table) == selection.contains(row))
            }
        }

        try await check(IndexSet(integer: 2), boundaries: 0..<5, visible: [0, 3, 4])
        try await check(IndexSet(integersIn: 2..<4), boundaries: 0..<5, visible: [0, 4])
        table.scrollRowToVisible(19)
        try await check(IndexSet(integer: 18), boundaries: 15..<19, visible: [15, 16])
    }
}

private struct LibraryDividerFixture: View {
    struct Row: Identifiable, Equatable {
        let id: String
    }

    let colors: ShelfColors
    @State private var selection: Set<String> = []

    var body: some View {
        let sort = KeyPathComparator(\Row.id)
        let column = ShelfTableColumn(id: "name", title: "插件", minWidth: 120, width: 440, sort: sort) { row in
            ShelfTableCellContent(title: row.id, style: .name)
        }
        ShelfNativeTable(rows: (0..<20).map { Row(id: "Plugin \($0)") }, selection: $selection, sort: .constant(sort),
                         columns: [column], colors: colors, protectedPaths: [], menuItems: { _, _ in [] }, open: { _ in })
            .background(colors.panel)
    }
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func filteredLibraryRefreshesTheVariantWhenAnotherFormatJoinsItsFamily() async throws {
    _ = NSApplication.shared
    let fixture = FileManager.default.temporaryDirectory.appendingPathComponent("PluginShelf-family-" + UUID().uuidString)
    let suite = "test.PluginShelf.family." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let layout = Layout(user: fixture.appendingPathComponent("UserLibrary"),
                        system: fixture.appendingPathComponent("SystemLibrary"), store: fixture.appendingPathComponent("Vault"))
    let model = Model(layout: layout, defaults: defaults)
    model.inventoryReady = true
    model.receiptReady = true
    model.format = .vst3

    func plugin(_ format: Format) -> Plugin {
        let name = "Fixture Channel"
        var metadata = CatalogMetadata(name: name, format: format, info: ["CFBundleVendor": "Fixture Audio"],
                                       module: [:], fileCreated: nil)
        metadata.variant = "Fixture Variant"
        return Plugin(path: fixture.appendingPathComponent(name + "." + format.suffix).path, name: name,
                      format: format, scope: "当前用户", version: "1.0", bundleID: "test.fixture.channel",
                      modified: .distantPast, link: false, metadata: metadata)
    }
    let visible = plugin(.vst3)
    model.inventory.plugins = [visible]
    model.selected = [visible.id]
    let installers = ShelfModel(store: ShelfStore(locations: .init(downloads: fixture,
                                                                   stateDirectory: fixture.appendingPathComponent("Installers"))))
    let host = NSHostingView(rootView: MainView().environment(model).environmentObject(installers)
        .defaultAppStorage(defaults).environment(\.shelfMotionOverride, true))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 720),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.close() }

    func table(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap(table).first
    }
    func titles(in list: NSTableView?) -> [String] {
        list?.view(atColumn: 0, row: 0, makeIfNecessary: false)?.subviews.compactMap { view in
            guard let label = view as? NSTextField, !label.isHidden else { return nil }
            return label.stringValue
        } ?? []
    }
    func settle(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while !condition() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(15)) }
        try #require(condition())
    }

    try await settle { titles(in: table(in: host)) == [visible.name] }
    let list = try #require(table(in: host))
    let prior = model.visibleCatalog
    model.inventory.plugins.append(plugin(.au))
    #expect(model.visibleCatalog == prior)
    try await settle { titles(in: list).contains("Fixture Variant") }
    #expect(list.numberOfRows == 1 && list.selectedRowIndexes == IndexSet(integer: 0))
    #expect(model.selected == [visible.id])

    model.inventory.plugins = [visible]
    try await settle { titles(in: list) == [visible.name] }
}

@MainActor
struct NativeRowBitmap {
    let root: NSView
    let bitmap: NSBitmapImageRep
    private let scaleX: CGFloat
    private let scaleY: CGFloat

    init(root: NSView) throws {
        root.layoutSubtreeIfNeeded()
        let image = try #require(root.bitmapImageRepForCachingDisplay(in: root.bounds))
        root.cacheDisplay(in: root.bounds, to: image)
        self.init(root: root, bitmap: image)
    }

    init(window: NSWindow) async throws {
        let root = try #require(window.contentView)
        let capture = try await fixtureWindowImage(window)
        self.init(root: root, bitmap: NSBitmapImageRep(cgImage: capture))
    }

    private init(root: NSView, bitmap: NSBitmapImageRep) {
        self.root = root
        self.bitmap = bitmap
        scaleX = CGFloat(bitmap.pixelsWide) / root.bounds.width
        scaleY = CGFloat(bitmap.pixelsHigh) / root.bounds.height
    }

    func hasRowFill(_ color: NSColor, at row: Int, in table: NSTableView) -> Bool {
        let rect = table.convert(table.rect(ofRow: row).intersection(table.visibleRect), to: root)
            .insetBy(dx: 13, dy: 4)
        guard !rect.isEmpty, let target = color.usingColorSpace(.sRGB) else { return false }
        var matches = 0
        for x in [0.08, 0.33, 0.58, 0.86, 0.98] {
            for y in [0.12, 0.5, 0.88] {
                let p = CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
                if let pixel = pixel(at: p),
                   max(abs(pixel.redComponent - target.redComponent), abs(pixel.greenComponent - target.greenComponent),
                       abs(pixel.blueComponent - target.blueComponent)) < 0.075 {
                    matches += 1
                }
            }
        }
        return matches >= 9
    }

    func dividerColors(after row: Int, in table: NSTableView) -> [NSColor] {
        guard row + 1 < table.numberOfRows else { return [] }
        let upper = table.rect(ofRow: row)
        let lower = table.rect(ofRow: row + 1)
        let y = table.isFlipped ? (upper.maxY + lower.minY) / 2 : (upper.minY + lower.maxY) / 2
        let visible = table.visibleRect
        let rows = Int((2 * scaleY).rounded(.up))
        return (-rows...rows).compactMap { offset in
            let samples = [0.35, 0.55, 0.75].compactMap { fraction -> NSColor? in
                let point = CGPoint(x: visible.minX + visible.width * fraction, y: y)
                guard visible.contains(point) else { return nil }
                var converted = table.convert(point, to: root)
                converted.y += CGFloat(offset) / scaleY
                return pixel(at: converted)
            }
            guard let first = samples.first, samples.count == 3,
                  samples.dropFirst().allSatisfy({ Self.colorDistance($0, first) < 0.025 }) else { return nil }
            return first
        }
    }

    static func colorDistance(_ a: NSColor, _ b: NSColor) -> CGFloat {
        max(abs(a.redComponent - b.redComponent), abs(a.greenComponent - b.greenComponent),
            abs(a.blueComponent - b.blueComponent))
    }

    func inkOffset(of label: NSTextField, row: Int, in table: NSTableView) -> CGFloat? {
        let rowRect = table.convert(table.rect(ofRow: row), to: root)
        guard let band = inkBand(of: label) else { return nil }
        return (band.lowerBound + band.upperBound) / 2 - rowRect.midY
    }

    func inkBand(of label: NSTextField) -> ClosedRange<CGFloat>? {
        let rect = label.convert(label.bounds, to: root)
        let lower = Int((rect.minY * scaleY).rounded(.up))
        let upper = Int((rect.maxY * scaleY).rounded(.down))
        let start = Int((rect.minX * scaleX).rounded(.up))
        let end = Int((rect.maxX * scaleX).rounded(.down))
        guard lower < upper, start < end else { return nil }
        var ink: [Int] = []
        for y in lower..<upper {
            let lit = (start..<end).count { x in
                guard let color = pixel(at: NSPoint(x: CGFloat(x) / scaleX, y: CGFloat(y) / scaleY))
                else { return false }
                return min(color.redComponent, color.greenComponent, color.blueComponent) > 0.59
            }
            if lit > 2 { ink.append(y) }
        }
        guard let first = ink.first, let last = ink.last else { return nil }
        return (CGFloat(first) / scaleY)...(CGFloat(last) / scaleY)
    }

    private func pixel(at p: NSPoint) -> NSColor? {
        let x = Int(((p.x - root.bounds.minX) * scaleX).rounded())
        let top = root.isFlipped ? p.y - root.bounds.minY : root.bounds.maxY - p.y
        let y = Int((top * scaleY).rounded())
        guard (0..<bitmap.pixelsWide).contains(x), (0..<bitmap.pixelsHigh).contains(y) else { return nil }
        return bitmap.sRGBColorAt(x: x, y: y)
    }
}

extension NSBitmapImageRep {
    func sRGBColorAt(x: Int, y: Int) -> NSColor? {
        guard let sample = colorAt(x: x, y: y) else { return nil }
        // AppKit's sampled color can be tagged as calibrated RGB even when the bitmap has a display profile.
        guard sample.colorSpace.colorSpaceModel == .rgb, let profile = colorSpace.cgColorSpace, profile.model == .rgb,
              let pixel = CGColor(colorSpace: profile, components: [sample.redComponent, sample.greenComponent,
                                                                    sample.blueComponent, sample.alphaComponent]) else {
            return sample.usingColorSpace(.sRGB)
        }
        return NSColor(cgColor: pixel)?.usingColorSpace(.sRGB)
    }
}
