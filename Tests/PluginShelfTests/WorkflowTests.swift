import AppKit
import InstallerShelfWorkflow
import Foundation
import SwiftUI
import Testing
@testable import RackCore
@testable import PluginShelf

@Test func prefersInstalledSmartisanFaces() {
    let names: Set<String> = ["SmartisanCompactCNS-Regular", "SmartisanCompactCNS-Medium", "SmartisanCompactCNS-Bold",
                              "PingFangSC-Regular", "PingFangSC-Medium", "PingFangSC-Semibold"]
    #expect(ShelfTypeface.postScriptName(for: .regular, in: names) == "SmartisanCompactCNS-Regular")
    #expect(ShelfTypeface.postScriptName(for: .medium, in: names) == "SmartisanCompactCNS-Medium")
    #expect(ShelfTypeface.postScriptName(for: .bold, in: names) == "SmartisanCompactCNS-Bold")
    #expect(ShelfTypeface.postScriptName(for: .bold, in: ["SmartisanCompact-Regular", "PingFangSC-Semibold"]) == "SmartisanCompact-Regular")
    #expect(ShelfTypeface.postScriptName(for: .bold, in: ["PingFangSC-Semibold"]) == "PingFangSC-Semibold")
    #expect(ShelfTypeface.postScriptName(for: .regular, in: []) == nil)
    if ProcessInfo.processInfo.environment["PLUGIN_SHELF_EXPECT_SMARTISAN"] == "1" {
        #expect(ShelfTypeface.postScriptName(for: .regular) == "SmartisanCompactCNS-Regular")
        #expect(ShelfTypeface.postScriptName(for: .medium) == "SmartisanCompactCNS-Medium")
        #expect(ShelfTypeface.postScriptName(for: .bold) == "SmartisanCompactCNS-Bold")
    }
}

@MainActor
private func settle(_ model: Model) async throws {
    let deadline = Date().addingTimeInterval(15)
    while model.busy != nil && Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
    #expect(model.busy == nil)
    #expect(model.message == nil)
}

@MainActor @Test func libraryPreviewStageRestoreThroughModel() async throws {
    let physical = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
    defer { free(physical) }
    let dir = URL(fileURLWithPath: String(cString: physical)).appendingPathComponent(UUID().uuidString)
    let layout = RackCore.Layout(user: dir.appendingPathComponent("User Library"), system: dir.appendingPathComponent("Library"),
        applications: dir.appendingPathComponent("Applications"), store: dir.appendingPathComponent("State"))
    let suite = "test.PluginShelf." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { try? FileManager.default.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) }
    let model = Model(layout: layout, defaults: defaults)
    for (name, format) in [("Amber Plate", Format.au), ("Copper Delay", .vst3), ("Copper Delay", .au), ("Felt Keys", .clap),
                           ("Glass Chorus", .vst3), ("Harbor EQ", .aax), ("Night Echo", .au), ("Room Tone", .vst2)] {
        let bundle = layout.root(format, user: true).appendingPathComponent(name + "." + format.suffix).appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let vendor = name == "Copper Delay" ? "Desk Audio" : "Harbor DSP"
        var info: [String: Any] = ["CFBundleIdentifier": "example." + name.replacingOccurrences(of: " ", with: ""),
            "CFBundleShortVersionString": "1.2.0", "CFBundleVendor": vendor]
        if format == .au {
            info["AudioComponents"] = [["name": vendor + ": " + name, "type": name == "Night Echo" ? "aumu" : "aufx"]]
        }
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: bundle.appendingPathComponent("Info.plist"))
    }
    model.start(); try await settle(model)
    #expect(model.visible.count == 8)
    model.query = "vendor:\"Desk Audio\" type:fx"
    #expect(model.visible.count == 2)
    model.saveSearch("延迟效果")
    model.clearSearch()
    model.loadSearch(try #require(model.savedSearches.first))
    #expect(model.visible.count == 2)
    model.clearSearch()
    model.page = .snapshots
    model.focusLibrarySearch()
    #expect(model.page == .library && model.librarySearchRequest != nil)
    model.librarySearchRequest = nil
    let environment = ProcessInfo.processInfo.environment
    let previews = environment["PLUGIN_SHELF_PREVIEW_DIRECTORY"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    if previews != nil || environment["PLUGIN_SHELF_SCREENSHOT"] != nil {
        try await renderLibraryPreviews(from: model, defaults: defaults, directory: previews, legacyPath: environment["PLUGIN_SHELF_SCREENSHOT"])
    }
    model.record(); model.query = "Copper"; model.format = .vst3
    let plugin = try #require(model.visible.first)
    model.selected = [plugin.path]
    model.protect([plugin.path], add: true); model.previewLibrary()
    #expect(model.plan == nil)
    model.protect([plugin.path], add: false)
    model.format = nil
    let protected = try #require(model.visible.first { $0.format == .au })
    model.protect([protected.path], add: true)
    model.previewLibrary(ids: [plugin.path, protected.path]); try await settle(model)
    let plan = try #require(model.plan)
    #expect(plan.items.map(\.path) == [plugin.path])
    #expect(plan.preview.retained.count == 1 && plan.preview.retained.first?.contains("受保护") == true)
    model.format = .vst3
    if let previews {
        try await render(DeactivationSheet(plan: plan, finder: false).environment(model), defaults: defaults,
                         in: previews.appendingPathComponent("deactivate.png"), width: 670, height: 508)
    }
    model.vaultSelectedBatch = UUID()
    model.vaultSelectedEntries = [UUID()]
    model.stage(plan, finder: false); try await settle(model)
    let batch = try #require(model.history.first)
    #expect(model.vaultSelectedBatch == batch.id && model.vaultSelectedEntries.isEmpty)
    #expect(model.page == .vault && model.differences.count == 1)
    if let previews {
        try await render(MainView().environment(model), defaults: defaults, in: previews.appendingPathComponent("vault.png"))
        model.page = .snapshots
        try await render(MainView().environment(model), defaults: defaults, in: previews.appendingPathComponent("snapshots.png"))
        model.page = .vault
    }
    model.finish(batch, ids: Set(batch.entries.map(\.id)), trash: false, finder: false)
    try await settle(model)
    #expect(model.visible.count == 1 && model.differences.isEmpty)
}

@MainActor
private func renderLibraryPreviews(from model: Model, defaults: UserDefaults, directory: URL?, legacyPath: String?) async throws {
    let preview = Model(layout: model.layout, defaults: defaults)
    preview.inventory = model.inventory
    preview.inventoryReady = true
    preview.receiptReady = true
    defaults.set(true, forKey: "shelfInspector")
    let delays = preview.catalog.filter { $0.plugin.name == "Copper Delay" }
    let selected = try #require(delays.first { $0.plugin.format == .vst3 })
    preview.selected = [selected.id]
    preview.favorites.insert(selected.id)

    if let legacyPath {
        try await render(MainView().environment(preview), defaults: defaults, in: URL(fileURLWithPath: legacyPath))
    }
    if let directory {
        preview.selected = []
        try await render(MainView().environment(preview), defaults: defaults, in: directory.appendingPathComponent("first-use.png"),
                         width: 890, height: 560)
        preview.selected = [selected.id]
        try await render(MainView().environment(preview), defaults: defaults, in: directory.appendingPathComponent("library.png"))
        try await render(MainView().environment(preview), defaults: defaults, in: directory.appendingPathComponent("dark.png"), dark: true)
        try await render(MainView().environment(preview), defaults: defaults, in: directory.appendingPathComponent("compact.png"),
                         width: 890, height: 560)

        preview.format = .vst3
        try await render(MainView().environment(preview), defaults: defaults, in: directory.appendingPathComponent("compact-filtered.png"),
                         dark: true, width: 890, height: 560)
        preview.format = nil
        try await render(MainView().environment(preview), defaults: defaults, in: directory.appendingPathComponent("library-1000.png"),
                         dark: true, width: 1000, height: 640)
        try await render(MainView().environment(preview), defaults: defaults, in: directory.appendingPathComponent("library-contrast.png"),
                         width: 1000, height: 640, increasedContrast: true)
        preview.query = "Missing pattern"
        try await render(MainView().environment(preview), defaults: defaults, in: directory.appendingPathComponent("library-empty.png"),
                         width: 890, height: 560)
        preview.query = ""

        let date = Date()
        let desk = Receipt(id: "example.deskaudio.delay", version: "1.2.0", date: date, base: "/", plugins: delays.map(\.id))
        let harbor = Receipt(id: "example.harbordsp.effects", version: "1.2.0", date: date, base: "/",
                             plugins: preview.catalog.filter { $0.vendor == "Harbor DSP" }.map(\.id))
        preview.receipts = [desk, harbor]
        preview.selectedPackage = desk.id
        preview.details.candidates = try delays.map { try Candidate($0.id) }
        preview.packageSelection = Set(delays.map(\.id))
        preview.page = .receipts
        try await render(MainView().environment(preview), defaults: defaults, in: directory.appendingPathComponent("receipts.png"))
    }
}

@MainActor
func render<Content: View>(_ content: Content, defaults: UserDefaults, in location: URL, dark: Bool = false,
                                  width: CGFloat = 1280, height: CGFloat = 740, installers: ShelfModel? = nil, increasedContrast: Bool = false) async throws {
    _ = NSApplication.shared
    let host = NSHostingView(rootView: content.environmentObject(installers ?? ShelfModel()).defaultAppStorage(defaults)
        .environment(\.controlActiveState, .key)
        .environment(\.locale, Locale(identifier: "zh_CN")))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    let appearance: NSAppearance.Name = dark
        ? (increasedContrast ? .accessibilityHighContrastDarkAqua : .darkAqua)
        : (increasedContrast ? .accessibilityHighContrastAqua : .aqua)
    window.appearance = NSAppearance(named: appearance)
    window.isReleasedWhenClosed = false
    window.title = "PluginShelf"
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.close() }
    try await Task.sleep(nanoseconds: 650_000_000)
    host.layoutSubtreeIfNeeded()
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    let data = try #require(bitmap.representation(using: .png, properties: [:]))
    try data.write(to: location)
}
