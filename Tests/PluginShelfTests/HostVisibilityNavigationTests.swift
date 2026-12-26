import AppKit
import InstallerShelfWorkflow
import SwiftUI
import Testing
@testable import PluginShelf
@testable import RackCore

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func hostVisibilityFromFilteredLibraryAndRestoreAfterRelaunch() async throws {
    _ = NSApplication.shared
    let physical = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
    defer { free(physical) }
    let root = URL(fileURLWithPath: String(cString: physical)).appendingPathComponent(UUID().uuidString)
    let layout = RackCore.Layout(user: root.appendingPathComponent("User"), system: root.appendingPathComponent("Machine"),
        applications: root.appendingPathComponent("Applications"), store: root.appendingPathComponent("State"))
    let suite = "test.PluginShelf.visibility." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    let fm = FileManager.default
    defer { try? fm.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
    let custom = root.appendingPathComponent("Custom")
    let files = [layout.root(.au, user: true).appendingPathComponent("Chorus.component"),
                 layout.root(.vst3, user: false).appendingPathComponent("Chorus.vst3"), custom.appendingPathComponent("Bass.clap")]
    for file in files {
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(file.lastPathComponent.utf8).write(to: file)
    }
    func settle(_ condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(12)
        while !condition() && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(30)) }
        try #require(condition())
        try await Task.sleep(for: .milliseconds(350))
    }
    func open(_ model: Model) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MainView().environment(model).environmentObject(ShelfModel())
            .defaultAppStorage(defaults).environment(\.locale, Locale(identifier: "zh_CN")))
        window.makeKeyAndOrderFront(nil)
        return window
    }
    let model = Model(layout: layout, defaults: defaults)
    model.start()
    try await settle { model.inventoryReady && model.busy == nil }
    model.query = "empty selection"
    model.selected = []
    let window = open(model)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(350))
    try await pressFixtureButton("对宿主隐藏全部插件", in: window)
    try await settle { window.attachedSheet != nil && model.hostPlan?.count == 2 && model.busy == nil }
    model.configureHostRoots([custom.path])
    try await settle { model.hostPlan?.count == 3 && model.busy == nil }
    let sheet = try #require(window.attachedSheet)
    if let folder = ProcessInfo.processInfo.environment["PLUGIN_SHELF_PREVIEW_DIRECTORY"],
       let content = sheet.contentView, let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let dir = URL(fileURLWithPath: folder)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try bitmap.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("host-visibility.png"))
    }
    try await pressFixtureButton("隐藏3项", in: sheet)
    try await settle { model.hostResult != nil && model.busy == nil }
    #expect(model.hostBatch?.hostRecoveryCount == 3)
    #expect(files.allSatisfy { !fm.fileExists(atPath: $0.path) })
    try await pressFixtureButton("完成", in: sheet)
    try await settle { window.attachedSheet == nil }
    window.orderOut(nil)

    let reopened = Model(layout: layout, defaults: defaults)
    reopened.start()
    try await settle { reopened.hostBatch != nil && reopened.busy == nil }
    #expect(reopened.inventory.plugins.isEmpty && reopened.hostRoots == [custom.path])
    let second = open(reopened)
    defer { second.close() }
    try await Task.sleep(for: .milliseconds(300))
    try await pressFixtureButton("恢复宿主可见", in: second)
    try await settle { reopened.hostResult != nil && reopened.busy == nil }
    #expect(reopened.hostBatch == nil && reopened.hostResult?.details.isEmpty == true)
    for file in files { #expect(try Data(contentsOf: file) == Data(file.lastPathComponent.utf8)) }
}
