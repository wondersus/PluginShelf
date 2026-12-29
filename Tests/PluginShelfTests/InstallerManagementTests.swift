import AppKit
import Foundation
import InstallerShelfCore
import InstallerShelfWorkflow
import SwiftUI
import Testing
@testable import PluginShelf

@MainActor @Test func installerPageUsesExistingBatchesAndRestoresAfterAConflict() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let downloads = root.appendingPathComponent("Downloads")
    let locations = ShelfLocations(downloads: downloads, stateDirectory: root.appendingPathComponent("State"))
    let store = ShelfStore(locations: locations)
    try fm.createDirectory(at: downloads, withIntermediateDirectories: true)

    func write(_ name: String, _ text: String) throws {
        let file = downloads.appendingPathComponent(name)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }
    try write("Copper Tools.pkg", "earlier copy")
    try write("Harbor Strings.dmg", "keep")
    let existing = try await store.snapshot()
    let previous = try #require(existing.downloads.first { $0.name == "Copper Tools.pkg" })
    let retained = try #require(existing.downloads.first { $0.name == "Harbor Strings.dmg" })
    let previousBatch = try #require(try await store.archive([previous]).batchID)
    try await store.setRetained(true, item: retained)
    try write("Copper Tools.pkg", "current copy")
    try write("Orbit Keys.dmg", "keys")
    try write("Orbit Studio/Setup.pkg", "setup")
    try write("Orbit Studio/Guide.txt", "guide")
    try write("Field Recorder.app/Contents/Info.plist", "app fixture")
    try write("Wave Editor.mpkg", "package")
    try write("Paper Recorder.dmg.part", "downloading")
    try write("Reference.iso", "review")
    let zipSource = root.appendingPathComponent("ZIP")
    try fm.createDirectory(at: zipSource, withIntermediateDirectories: true)
    for (archive, entry) in [("Desk Effects.zip", "Desk Effects.pkg"), ("Studio Samples.zip", "Loop.wav")] {
        if entry.hasSuffix(".pkg") {
            let payload = root.appendingPathComponent("Payload")
            let component = payload.appendingPathComponent("Library/Audio/Plug-Ins/VST3/Desk Delay.vst3/Contents/MacOS")
            try fm.createDirectory(at: component, withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: component.appendingPathComponent("Desk Delay"))
            let pkg = Process()
            pkg.executableURL = URL(fileURLWithPath: "/usr/bin/pkgbuild")
            pkg.arguments = ["--root", payload.path, "--identifier", "test.pluginshelf.deskdelay", "--version", "1",
                             "--install-location", "/", zipSource.appendingPathComponent(entry).path]
            pkg.standardOutput = FileHandle.nullDevice
            try pkg.run()
            pkg.waitUntilExit()
            try #require(pkg.terminationStatus == 0)
        } else {
            try Data(entry.utf8).write(to: zipSource.appendingPathComponent(entry))
        }
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = zipSource
        zip.arguments = ["-q", downloads.appendingPathComponent(archive).path, entry]
        try zip.run()
        zip.waitUntilExit()
        try #require(zip.terminationStatus == 0)
    }

    let installers = ShelfModel(store: ShelfStore(locations: locations))
    #expect(installers.snapshot == nil)
    let suite = "test.PluginShelf.nativeInstallers." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let plugins = Model(defaults: defaults)
    plugins.receiptReady = true
    plugins.inventoryReady = true
    #expect(plugins.page == .library)
    plugins.query = "saved plugin search"
    plugins.page = .installers
    let previews = ProcessInfo.processInfo.environment["PLUGIN_SHELF_PREVIEW_DIRECTORY"].map { URL(fileURLWithPath: $0) }
    func capture(_ file: String, dark: Bool = false, compact: Bool = false) async throws {
        if let previews {
            try await render(MainView().environment(plugins), defaults: defaults,
                             in: previews.appendingPathComponent(file + ".png"), dark: dark,
                             width: compact ? 890 : 1280, height: compact ? 560 : 740, installers: installers)
        }
    }

    installers.start()
    try await settleInstallers(installers)
    #expect(installers.count(in: .ready) == 6 && installers.count(in: .review) == 2 && installers.count(in: .kept) == 1)
    #expect(installers.snapshot?.pendingDownloads == 1)
    let effects = try #require(installers.visibleItems.first { $0.name == "Desk Effects.zip" })
    installers.selectedItemID = effects.id
    await installers.checkAudio(effects, on: .inbox)
    #expect(installers.audioResult(effects, on: .inbox).formats == ["VST3"])
    try await capture("installers")
    try await capture("installers-dark", dark: true)
    try await capture("installers-compact", compact: true)
    if let previews {
        try await render(MainView().environment(plugins), defaults: defaults,
                         in: previews.appendingPathComponent("installers-1000.png"), dark: true,
                         width: 1000, height: 640, installers: installers)
    }
    installers.chooseCategory(.iso)
    #expect(installers.visibleFileIDs == ["Reference.iso"] && installers.checkedItems.isEmpty)
    let iso = try #require(installers.visibleItems.first)
    installers.selectedItemID = iso.id
    await installers.checkAudio(iso, on: .inbox)
    #expect(installers.audioResult(iso, on: .inbox) == AudioPluginInspection.initial(for: iso))
    try await capture("installers-iso", compact: true)
    installers.format = .zip
    #expect(installers.checkedItems.map(\.name) == ["Desk Effects.zip"])
    installers.scope = .review
    #expect(installers.format == .zip && installers.checkedItems.isEmpty)
    let manual = try #require(installers.visibleItems.first)
    #expect(manual.name == "Studio Samples.zip")
    installers.selectedItemID = manual.id
    await installers.checkAudio(manual, on: .inbox)
    #expect(installers.audioResult(manual, on: .inbox).verdict == .notFound)
    try await capture("installers-review", compact: true)
    installers.setChecked(true, for: manual)
    #expect(installers.checkedItems.map(\.name) == [manual.name])
    installers.toggleRetained(manual)
    try await settleInstallers(installers)
    installers.scope = .kept
    #expect(installers.visibleItems.map(\.name) == [manual.name])
    let kept = try #require(installers.visibleItems.first)
    #expect(!installers.isChecked(kept))
    installers.toggleRetained(kept)
    try await settleInstallers(installers)
    installers.scope = .ready
    installers.format = .all
    installers.query = "Copper"
    installers.archiveChecked()
    try await settleInstallers(installers)
    let copperBatch = try #require(installers.notice?.batchID)
    let second = try #require(installers.snapshot?.archived.first { $0.origin?.batchID == copperBatch })
    #expect(second.name == "Copper Tools (2).pkg" && second.origin?.originalName == previous.name)
    installers.page = .archive
    installers.selectedItemID = second.id
    try await capture("installers-archive")
    installers.query = "Copper Tools.pkg"
    #expect(installers.visibleItems.count == 2)
    let origin = try #require(second.origin)
    installers.restore(batchID: origin.batchID, entryID: origin.entryID)
    try await settleInstallers(installers)
    #expect(try Data(contentsOf: downloads.appendingPathComponent(previous.name)) == Data("current copy".utf8))
    #expect(installers.snapshot?.archived.first?.origin?.batchID == previousBatch)

    installers.page = .inbox
    installers.query = "Orbit"
    #expect(installers.checkedItems.count == 2)
    installers.archiveChecked()
    try await settleInstallers(installers)
    let orbitBatch = try #require(installers.notice?.batchID)
    try write("Orbit Keys.dmg", "different file")
    installers.page = .history
    installers.selectedBatchID = orbitBatch
    installers.restore(batchID: orbitBatch)
    try await settleInstallers(installers)
    let partial = try #require(installers.notice)
    #expect(partial.issues.map(\.item) == ["Orbit Keys.dmg"])
    #expect(installers.snapshot?.history.first { $0.id == orbitBatch }?.entries.filter(\.isRestored).count == 1)
    #expect(try Data(contentsOf: downloads.appendingPathComponent("Orbit Studio/Guide.txt")) == Data("guide".utf8))
    #expect(try Data(contentsOf: downloads.appendingPathComponent("Orbit Keys.dmg")) == Data("different file".utf8))
    try await capture("installers-history", dark: true)
    try fm.moveItem(at: downloads.appendingPathComponent("Orbit Keys.dmg"), to: root.appendingPathComponent("shelved.dmg"))
    installers.restore(batchID: orbitBatch)
    try await settleInstallers(installers)
    #expect(installers.notice?.issues.isEmpty == true)
    #expect(try await store.snapshot().history.first { $0.id == orbitBatch }?.entries.allSatisfy(\.isRestored) == true)
    if let previews {
        try write("FabFilter Pro-Q 4.pkg", "opaque package")
        try write("Moss Echo.clap/Contents/MacOS/Moss Echo", "fixture")
        installers.startPluginRecognition()
        try await settleInstallers(installers)
        let report = try #require(installers.recognitionReport)
        #expect(report.groups[.confirmed]?.count == 2 && report.groups[.possible]?.count == 1)
        let desk = try #require(report.groups[.confirmed]?.first { $0.item.name == effects.name })
        installers.setPluginSelected(true, for: desk.item)
        try await render(PluginRecognitionSheet(report: report), defaults: defaults,
                         in: previews.appendingPathComponent("plugin-recognition.png"),
                         width: 650, height: 465, installers: installers)
        installers.recognitionReport = nil
        installers.page = .inbox
        installers.chooseCategory(.audioPlugins)
        installers.dismissNotice()
        installers.selectedItemID = desk.item.id
        try await capture("audio-selection", compact: true)
        let custom = root.appendingPathComponent("音频制作/插件安装包", isDirectory: true)
        try fm.createDirectory(at: custom, withIntermediateDirectories: true)
        try fm.copyItem(at: downloads.appendingPathComponent(effects.name), to: custom.appendingPathComponent(effects.name))
        installers.chooseFolder(custom)
        try await settleInstallers(installers)
        installers.selectedItemID = effects.id
        try await capture("managed-folder", compact: true)
        installers.restoreDefaultFolder()
        try await settleInstallers(installers)
    }
    installers.focusSearch()
    #expect(installers.page == .inbox && installers.searchRequest != nil)
    plugins.page = .library
    #expect(plugins.query == "saved plugin search")
}

@MainActor private func settleInstallers(_ model: ShelfModel) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while model.busy != nil && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(15)) }
    try #require(model.busy == nil && model.snapshot != nil && model.loadError == nil)
    #expect(model.snapshot?.journalWarning == nil)
}
