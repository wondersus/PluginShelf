import Darwin
import Foundation
import os
import Testing
@testable import RackCore

final class Fixture {
    let fm = FileManager.default
    let root: URL
    let layout: Layout
    init() throws {
        let physical = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(physical) }
        root = URL(fileURLWithPath: String(cString: physical)).appendingPathComponent("shelf-" + UUID().uuidString)
        layout = Layout(user: root.appendingPathComponent("UserLibrary"), system: root.appendingPathComponent("Library"),
            applications: root.appendingPathComponent("Applications"), store: root.appendingPathComponent("State"))
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }
    deinit { try? fm.removeItem(at: root) }
    func plugin(_ name: String = "Echo.vst3", at parent: URL? = nil) throws -> URL {
        let url = (parent ?? layout.root(.vst3, user: true)).appendingPathComponent(name)
        let contents = url.appendingPathComponent("Contents")
        try fm.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "test.echo", "CFBundleExecutable": "Echo", "CFBundleShortVersionString": "1.2"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        let exe = contents.appendingPathComponent("MacOS/Echo")
        try Data("fixture".utf8).write(to: exe)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        return url
    }
}

@Test func sixFormatsScopesNestedFoldersAndBundleBoundaries() throws {
    let f = try Fixture()
    for format in Format.allCases {
        for user in [true, false] {
            let base = f.layout.root(format, user: user).appendingPathComponent("Maker")
            let bundle = try f.plugin("Delay." + format.suffix, at: base)
            _ = try f.plugin("Inner." + format.suffix, at: bundle)
        }
    }
    let actual = scan(f.layout)
    #expect(actual.warnings.isEmpty)
    #expect(actual.plugins.count == 12)
    #expect(actual.plugins.allSatisfy { $0.name == "Delay" && $0.version == "1.2" })
}

@Test func scanFindsTheFirstNonemptyVersionString() throws {
    let f = try Fixture()
    let fixtures: [(name: String, format: Format, short: Any, build: Any, module: String?, expected: String)] = [
        ("Release", .vst3, "2.4.1", "913", "3.7.7", "2.4.1"),
        ("Build", .au, 22, "128", nil, "128"),
        ("Blank Short", .vst3, " \n", "402", "3.7.7", "402"),
        ("Module", .vst3, " ", false, " 3.2.1 ", "3.2.1"),
        ("Unknown", .vst3, " ", 99, "\n", "—"),
    ]
    for fixture in fixtures {
        let bundle = try f.plugin(fixture.name + "." + fixture.format.suffix, at: f.layout.root(fixture.format, user: true))
        let contents = bundle.appendingPathComponent("Contents")
        let info = ["CFBundleShortVersionString": fixture.short, "CFBundleVersion": fixture.build]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        if let version = fixture.module {
            try JSONSerialization.data(withJSONObject: ["Version": version])
                .write(to: contents.appendingPathComponent("moduleinfo.json"))
        }
    }

    let rows = scan(f.layout).plugins
    let versions = Dictionary(uniqueKeysWithValues: rows.map { ($0.name, $0.version) })
    #expect(versions == Dictionary(uniqueKeysWithValues: fixtures.map { ($0.name, $0.expected) }))
    #expect(rows.filter { CatalogItem($0).matches("version:128") }.map(\.name) == ["Build"])
}

@Test func scanUsesOnlyRegularMetadataWithinTheSizeLimit() throws {
    let f = try Fixture()
    let limit = 4 * 1024 * 1024
    let accepted = try f.plugin("At Limit.vst3").appendingPathComponent("Contents/Info.plist")
    var info = try Data(contentsOf: accepted)
    info.append(Data(repeating: 0x20, count: limit - info.count))
    try info.write(to: accepted)

    let oversized = try f.plugin("Over Limit.vst3").appendingPathComponent("Contents")
    info.append(0x20)
    try info.write(to: oversized.appendingPathComponent("Info.plist"))
    let fallback = try JSONSerialization.data(withJSONObject: ["Version": "2.5"])
    try fallback.write(to: oversized.appendingPathComponent("moduleinfo.json"))

    let linkedFile = try f.plugin("Linked File.vst3").appendingPathComponent("Contents/Info.plist")
    try f.fm.removeItem(at: linkedFile)
    try f.fm.createSymbolicLink(at: linkedFile, withDestinationURL: accepted)
    let linkedDirectory = try f.plugin("Linked Directory.vst3").appendingPathComponent("Contents")
    try f.fm.removeItem(at: linkedDirectory)
    try f.fm.createSymbolicLink(at: linkedDirectory, withDestinationURL: accepted.deletingLastPathComponent())

    let inventory = scan(f.layout)
    let versions = Dictionary(uniqueKeysWithValues: inventory.plugins.map { ($0.name, $0.version) })
    #expect(inventory.warnings.isEmpty)
    #expect(versions == ["At Limit": "1.2", "Over Limit": "2.5", "Linked File": "—", "Linked Directory": "—"])
}

@Test func reversibleBatchAndReinstallCollision() throws {
    let f = try Fixture(), p = try f.plugin(), vault = Vault(f.layout)
    let batch = try vault.stage([Candidate(p.path)])
    let ids = Set(batch.entries.map(\.id))
    #expect(batch.entries[0].state == .stored)
    #expect(scan(f.layout).plugins.isEmpty)
    _ = try f.plugin()
    let executable = p.appendingPathComponent("Contents/MacOS/Echo")
    let reinstalled = Data("reinstalled fixture".utf8)
    try reinstalled.write(to: executable)
    let conflict = try vault.finish(batch.id, entries: ids, trash: false)
    #expect(conflict.entries[0].state == .stored)
    #expect(conflict.entries[0].note == "原位置已有同名项目。移开该项目后，可再次恢复。")
    #expect(try Data(contentsOf: executable) == reinstalled)
    let movedAside = f.root.appendingPathComponent("Reinstalled.vst3")
    try f.fm.moveItem(at: p, to: movedAside)

    let originalFolder = p.deletingLastPathComponent()
    let parkedFolder = f.root.appendingPathComponent("Parked Plugin Folder")
    let folderNote = "原位置的文件夹不可用。恢复以下文件夹后再试。\n" + originalFolder.path
    try f.fm.moveItem(at: originalFolder, to: parkedFolder)
    let missingFolder = try vault.finish(batch.id, entries: ids, trash: false)
    #expect(missingFolder.entries[0].state == .stored && missingFolder.entries[0].note == folderNote)
    #expect(!f.fm.fileExists(atPath: originalFolder.path))

    let occupied = Data("fixture occupying the original folder".utf8)
    try occupied.write(to: originalFolder)
    let occupiedFolder = try vault.finish(batch.id, entries: ids, trash: false)
    #expect(occupiedFolder.entries[0].state == .stored && occupiedFolder.entries[0].note == folderNote)
    #expect(try Data(contentsOf: originalFolder) == occupied)
    let vaultExecutable = vault.payload(batch.id, batch.entries[0]).appendingPathComponent("Contents/MacOS/Echo")
    #expect(try Data(contentsOf: vaultExecutable) == Data("fixture".utf8))
    try f.fm.removeItem(at: originalFolder)
    try f.fm.moveItem(at: parkedFolder, to: originalFolder)

    let restored = try vault.finish(batch.id, entries: ids, trash: false)
    #expect(restored.entries[0].state == .restored && restored.entries[0].note.isEmpty)
    #expect(try Data(contentsOf: executable) == Data("fixture".utf8))
    #expect(try Data(contentsOf: movedAside.appendingPathComponent("Contents/MacOS/Echo")) == reinstalled)
    #expect(scan(f.layout).plugins.count == 1)
    #expect(try vault.history().first?.entries.first?.state == .restored)
}

@Test func stoppingStagingLeavesTheRemainingItemsInPlace() async throws {
    let f = try Fixture(), vault = Vault(f.layout)
    let paths = try (1...64).map { try f.plugin("Batch \($0).vst3").path }
    let candidates = try paths.map { try Candidate($0) }
    let nextPath = paths[1]
    let (batch, progress) = try await Task.detached {
        var progress: [String] = []
        let batch = try vault.stage(candidates, progress: { path in
            progress.append(path)
            if path == nextPath { withUnsafeCurrentTask { $0?.cancel() } }
        })
        return (batch, progress)
    }.value

    #expect(progress.count == 2)
    #expect(progress.prefix(2).elementsEqual(paths.prefix(2)))
    let first = try #require(batch.entries.first)
    #expect(first.state == .stored)
    #expect(batch.entries.dropFirst().allSatisfy { $0.state == .failed && !$0.note.isEmpty })
    #expect(try vault.history().first?.entries.map(\.state) == batch.entries.map(\.state))
    #expect(Set(scan(f.layout).plugins.map(\.path)) == Set(paths.dropFirst()))

    let restored = try vault.finish(batch.id, entries: [first.id], trash: false)
    #expect(restored.entries.first?.state == .restored)
    #expect(Set(scan(f.layout).plugins.map(\.path)) == Set(paths))
}

@Test func crashBetweenMoveAndJournalUpdate() throws {
    let f = try Fixture(), p = try f.plugin(), v = Vault(f.layout)
    var batch = try v.stage([Candidate(p.path)])
    batch.entries[0].state = .planned
    let manifest = f.layout.store.appendingPathComponent("Batches/" + batch.id.uuidString + "/manifest.json")
    try JSONEncoder().encode(batch).write(to: manifest, options: .atomic)
    #expect(try v.history()[0].entries[0].state == .stored)
    _ = try v.finish(batch.id, entries: [batch.entries[0].id], trash: false)
    #expect(f.fm.fileExists(atPath: p.path))
}

@Test func sharedDescendantRejectsWholeBundleAndOtherItemsProceed() throws {
    let f = try Fixture(), shared = try f.plugin(), ok = try f.plugin("Solo.vst3")
    let batch = try Vault(f.layout).stage([Candidate(shared.path, receipt: "demo.pkg"), Candidate(ok.path, receipt: "demo.pkg")], owners: { path in
        if path == shared.appendingPathComponent("Contents/MacOS/Echo").path { return ["demo.pkg", "other.pkg"] }
        return ["demo.pkg"]
    })
    #expect(batch.entries.map(\.state) == [.failed, .stored])
    #expect(f.fm.fileExists(atPath: shared.path))
}

@Test func unknownOwnershipAndReplacedSourceStayPut() throws {
    let f = try Fixture(), p = try f.plugin(), v = Vault(f.layout)
    let unknown = try v.stage([Candidate(p.path, receipt: "audio.pkg")], owners: { _ in [] })
    #expect(unknown.entries[0].state == .failed)
    let old = try Candidate(p.path)
    try f.fm.moveItem(at: p, to: f.root.appendingPathComponent("old"))
    _ = try f.plugin()
    #expect(try v.stage([old]).entries[0].state == .failed)
    #expect(f.fm.fileExists(atPath: p.path))
}

@Test func symlinksAreMovedAsLinksAndSymlinkAncestorsBlocked() throws {
    let f = try Fixture(), target = try f.plugin("Outside.vst3", at: f.root)
    let dir = f.layout.root(.vst3, user: true)
    try f.fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let link = dir.appendingPathComponent("Linked.vst3")
    try f.fm.createSymbolicLink(at: link, withDestinationURL: target)
    #expect(scan(f.layout).plugins.first?.link == true)
    let v = Vault(f.layout), b = try v.stage([Candidate(link.path)])
    #expect(b.entries[0].state == .stored)
    #expect(f.fm.fileExists(atPath: target.path))
    let indirect = dir.appendingPathComponent("Alias")
    try f.fm.createSymbolicLink(at: indirect, withDestinationURL: f.root)
    #expect(try v.stage([Candidate(indirect.appendingPathComponent("Outside.vst3").path)]).entries[0].state == .failed)
}

@Test func installPublishesOneCompleteBundleAndSnapshotTracksRemoval() throws {
    let f = try Fixture(), p = try f.plugin(at: f.root)
    let before = Snapshot(scan(f.layout).plugins)
    let copy = try installLocal(p, layout: f.layout)
    #expect(f.fm.fileExists(atPath: p.path))
    try Data("replacement".utf8).write(to: p.appendingPathComponent("Contents/MacOS/Echo"))
    let root = copy.deletingLastPathComponent()
    let directory = open(root.path, O_EVTONLY | O_CLOEXEC)
    try #require(directory >= 0)
    defer { close(directory) }
    let events = kqueue()
    try #require(events >= 0)
    defer { close(events) }
    var watch = kevent(ident: UInt(directory), filter: Int16(EVFILT_VNODE), flags: UInt16(EV_ADD | EV_CLEAR),
                       fflags: UInt32(NOTE_WRITE), data: 0, udata: nil)
    try #require(kevent(events, &watch, 1, nil, 0, nil) == 0)
    do {
        _ = try installLocal(p, layout: f.layout)
        Issue.record("An existing plug-in must block a second installation")
    } catch {
        #expect(error.localizedDescription == "安装位置已有同名插件。\n" + copy.path)
    }
    var change = kevent()
    var immediate = timespec()
    #expect(kevent(events, nil, 0, &change, 1, &immediate) == 0)
    #expect(try Data(contentsOf: copy.appendingPathComponent("Contents/MacOS/Echo")) == Data("fixture".utf8))
    let after = Snapshot(scan(f.layout).plugins)
    #expect(after.changes(from: before) == ["＋ 新增  " + copy.path])
    #expect(before.changes(from: after) == ["− 移除  " + copy.path])
    #expect(after.changes(from: after).isEmpty)

    let linkSource = try f.plugin("Link.vst3", at: f.root)
    let link = root.appendingPathComponent(linkSource.lastPathComponent)
    try f.fm.createSymbolicLink(at: link, withDestinationURL: f.root.appendingPathComponent("Missing.vst3"))
    do {
        _ = try installLocal(linkSource, layout: f.layout)
        Issue.record("A dangling symbolic link must block installation")
    } catch {
        #expect(error.localizedDescription == "安装位置已有同名插件。\n" + link.path)
    }
    #expect(try Identity.read(link.path).isLink)
}

@Test func receiptRelativePathsAndOutsideRoots() throws {
    #expect(try Receipts.paths(Data("My Plug.vst3\n".utf8), base: "/Library/Audio/Plug-Ins/VST3") == ["/Library/Audio/Plug-Ins/VST3/My Plug.vst3"])
    #expect(throws: (any Error).self) { try Receipts.paths(Data("../elsewhere".utf8), base: "/Library") }
    let f = try Fixture(), outsider = try f.plugin(at: f.root)
    #expect(throws: (any Error).self) { try Vault(f.layout).stage([Candidate(outsider.path)]) }
    #expect(f.fm.fileExists(atPath: outsider.path))
}

@Test func receiptSearchMatchesPackageIDsAndRecordedPluginNames() {
    let receipt = Receipt(id: "test.fixture.edition", version: "1", date: nil, base: "/",
                          plugins: ["/fixture/Legacy Folder/Écho Room.vst3", "/fixture/空间效果.component"])
    #expect(receipt.matchesSearch(""))
    #expect(receipt.matchesSearch("EDITION"))
    #expect(receipt.matchesSearch("echo room"))
    #expect(receipt.matchesSearch("空间效果"))
    #expect(!receipt.matchesSearch("Legacy Folder"))
}

@Test func snapshotIdentifiesChangedFieldsAndHandlesRepeatedPaths() throws {
    let f = try Fixture()
    let bundle = try f.plugin()
    let original = try #require(scan(f.layout).plugins.first)
    let duplicateBaseline = Snapshot([original, original])
    let loaded = try JSONDecoder().decode(Snapshot.self, from: JSONEncoder().encode(duplicateBaseline))
    #expect(Snapshot([original]).changeEntries(from: loaded).isEmpty)

    try f.fm.setAttributes([.modificationDate: original.modified.addingTimeInterval(60)], ofItemAtPath: bundle.path)
    let modified = try #require(scan(f.layout).plugins.first)
    let timeChanges = Snapshot([modified, original]).changeEntries(from: loaded)
    #expect(timeChanges.count == 1)
    let timeChange = try #require(timeChanges.first)
    #expect(timeChange.path == bundle.path && timeChange.fields == [.modified])
    guard case .modified(let from, let to) = timeChange.kind else {
        Issue.record("Expected a modified plug-in")
        return
    }
    #expect(from == original.version && to == original.version)

    let newVersion = Plugin(path: modified.path, name: modified.name, format: modified.format, scope: modified.scope,
                            version: "2.0", bundleID: "test.echo.new", modified: modified.modified, link: modified.link)
    let versionChange = try #require(Snapshot([newVersion]).changeEntries(from: Snapshot([modified])).first)
    #expect(versionChange.fields == [.version, .bundleID])

    let added = try f.plugin("Air.vst3")
    let removed = try f.plugin("Zebra.vst3")
    let plugins = scan(f.layout).plugins
    let current = Snapshot([newVersion, try #require(plugins.first { $0.path == added.path })])
    let previous = Snapshot([try #require(plugins.first { $0.path == removed.path }), modified])
    #expect(current.changes(from: previous) == [
        "＋ 新增  " + added.path,
        "≈ 变更  " + bundle.path + "  (" + modified.version + " → 2.0)",
        "− 移除  " + removed.path
    ])
}

@Test func receiptDiscoveryLimitsProgressUpdatesAndKeepsTheResult() throws {
    let f = try Fixture()
    let plugin = try f.plugin()
    let ids = (1...120).map { "example.receipt.\($0)" }
    let packageList = try PropertyListSerialization.data(fromPropertyList: ids, format: .xml, options: 0)
    let metadata = try PropertyListSerialization.data(fromPropertyList: ["volume": "/", "install-location": f.root.path],
                                                       format: .xml, options: 0)
    let relative = plugin.path.dropFirst(f.root.path.count + 1)
    let pluginFiles = Data((relative + "/Contents/Info.plist\n").utf8)
    let progress = OSAllocatedUnfairLock(initialState: [Int]())
    let receipts = Receipts(query: { arguments in
        switch arguments.first {
        case "--pkgs-plist": return packageList
        case "--pkg-info-plist": return metadata
        case "--files": return arguments.last == "example.receipt.120" ? pluginFiles : Data("README.txt\n".utf8)
        default: throw ShelfError("Unexpected receipt command")
        }
    })
    let (rows, warnings) = try receipts.discover(f.layout) { done, total in
        #expect(total == ids.count)
        progress.withLock { $0.append(done) }
    }
    let updates = progress.withLock { $0 }
    #expect(updates == Array(stride(from: 0, through: 120, by: 6)))
    #expect(warnings.isEmpty)
    #expect(rows.map(\.id) == ["example.receipt.120"])
    #expect(rows.first?.plugins == [plugin.path])
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_LIVE_READ"] == "1"))
func readRealCatalogAndReceipts() throws {
    let layout = Layout(), r = Receipts(), inv = scan(layout)
    let (receipts, warnings) = try r.discover(layout) { _, _ in }
    var checked = false
    for receipt in receipts {
        let details = try r.details(receipt, layout: layout)
        guard let c = details.candidates.first(where: { $0.role == .plugin }) else { continue }
        checked = try r.ownership(of: c.path).contains(receipt.id)
        if checked { break }
    }
    print("Live read: \(inv.plugins.count) plug-ins; \(receipts.count) audio receipts; \(inv.warnings.count + warnings.count) scan warnings; receipt ownership match: \(checked)")
    #expect(receipts.isEmpty || checked)
}

@Test func previewSizesAndSeparatesSharedItems() throws {
    let f = try Fixture(), keep = try f.plugin(), move = try f.plugin("Move.vst3")
    let result = try preview([Candidate(keep.path, receipt: "one"), Candidate(move.path)], owners: { _ in ["one", "two"] })
    #expect(result.ready.map(\.path) == [move.path])
    #expect(result.retained.count == 1)
    #expect(result.bytes > 0 && !result.partialSize)
    #expect(f.fm.fileExists(atPath: keep.path) && f.fm.fileExists(atPath: move.path))
}

@Test func emptyFolderAndExactPreferencesHaveNarrowBoundaries() throws {
    let f = try Fixture(), v = Vault(f.layout)
    let dir = f.layout.libraries[0].appendingPathComponent("Application Support/Fixture")
    let pref = f.layout.libraries[0].appendingPathComponent("Preferences/test.echo.plist")
    try f.fm.createDirectory(at: dir, withIntermediateDirectories: true)
    try f.fm.createDirectory(at: pref.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("pref".utf8).write(to: pref)
    let b = try v.stage([Candidate(dir.path, role: .emptyDirectory, receipt: "demo"), Candidate(pref.path, role: .preference, receipt: "demo")],
        owners: { $0 == pref.path ? [] : ["demo"] })
    #expect(b.entries.allSatisfy { $0.state == .stored })
    _ = try v.finish(b.id, entries: Set(b.entries.map(\.id)), trash: false)
    #expect(f.fm.fileExists(atPath: dir.path) && f.fm.fileExists(atPath: pref.path))
    #expect(!Receipts.validPreferenceID("com.apple.finder"))
    #expect(!Receipts.validPreferenceID("../test"))
    #expect(Receipts.insideForeignBundle("/Library/Application Support/Vendor/Manager.app/Contents/MacOS/app"))
}

@Test func inspectInstalledPackageAndGateReceiptRemoval() throws {
    let f = try Fixture(), p = try f.plugin(), id = "org.example.Echo"
    let base = f.layout.libraries[0]
    let pref = base.appendingPathComponent("Preferences/test.echo.plist")
    let support = base.appendingPathComponent("Application Support/Echo/factory.bin")
    for leaf in [pref, support] {
        try f.fm.createDirectory(at: leaf.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("content".utf8).write(to: leaf)
    }
    let receipts = Receipts(query: { args in
        let plist: Any
        switch args.first {
        case "--pkgs-plist": plist = [id, "com.apple.Example"]
        case "--pkg-info-plist": plist = ["volume": "/", "install-location": base.path, "pkg-version": "1.0"]
        case "--files": return Data("Audio/Plug-Ins/VST3/Echo.vst3/Contents/Info.plist\nApplication Support/Echo/factory.bin".utf8)
        case "--file-info-plist": plist = ["path": args[1], "path-info": [["pkgid": id]]]
        default: throw ShelfError("unexpected query")
        }
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    })
    let package = try #require(receipts.discover(f.layout) { _, _ in }.0.first)
    let details = try receipts.details(package, layout: f.layout)
    #expect(Set(details.candidates.map(\.path)) == [p.path, pref.path, support.path])
    #expect(throws: (any Error).self) { try receipts.checkForget(package, layout: f.layout) }
    let batch = try Vault(f.layout).stage([Candidate(p.path, receipt: id)], owners: { _ in [id] })
    #expect(throws: (any Error).self) { try receipts.checkForget(package, layout: f.layout) }
    _ = try Vault(f.layout).finish(batch.id, entries: [batch.entries[0].id], trash: false)
    try f.fm.removeItem(at: p)
    #expect(throws: (any Error).self) { try receipts.checkForget(package, layout: f.layout) }
    try f.fm.removeItem(at: support)
    try receipts.checkForget(package, layout: f.layout)
}

@Test func aChildProcessDoesNotKeepTheVaultLocked() throws {
    let f = try Fixture(), plugin = try f.plugin(), vault = Vault(f.layout)
    var child: pid_t = 0
    defer {
        if child > 0 {
            _ = kill(child, SIGKILL)
            _ = waitpid(child, nil, 0)
        }
    }
    var spawnResult: Int32 = -1
    let batch = try vault.stage([Candidate(plugin.path)], progress: { _ in
        let executable = "/bin/sleep"
        let command = strdup(executable)
        let seconds = strdup("15")
        defer { free(command); free(seconds) }
        var arguments = [command, seconds, nil]
        var environment: [UnsafeMutablePointer<CChar>?] = [nil]
        spawnResult = posix_spawn(&child, executable, nil, nil, &arguments, &environment)
    })
    try #require(spawnResult == 0 && child > 0 && kill(child, 0) == 0)
    let restored = try vault.finish(batch.id, entries: [batch.entries[0].id], trash: false)
    #expect(restored.entries[0].state == .restored)
    #expect(f.fm.fileExists(atPath: plugin.path))
}

@Test func damagedManifestDoesNotHideHealthyHistory() throws {
    let f = try Fixture(), p = try f.plugin(), v = Vault(f.layout)
    let batch = try v.stage([Candidate(p.path)])
    let invalid = f.layout.store.appendingPathComponent("Batches/" + UUID().uuidString)
    try f.fm.createDirectory(at: invalid, withIntermediateDirectories: false)
    let (history, issues) = try v.readHistory()
    #expect(history.map(\.id) == [batch.id])
    #expect(issues.count == 1)
    #expect(throws: (any Error).self) { try v.history() }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_TEST_TRASH"] == "1"))
func systemTrashReceivesOnlyTheStagedFixture() throws {
    let f = try Fixture(), p = try f.plugin(UUID().uuidString + ".vst3"), v = Vault(f.layout)
    let identity = try Identity.read(p.path)
    let batch = try v.stage([Candidate(p.path)])
    let result = try v.finish(batch.id, entries: [batch.entries[0].id], trash: true)
    #expect(result.entries[0].state == .trashed)
    let dest = try #require(result.entries[0].trashPath)
    let moved = try Identity.read(dest)
    #expect(moved.sameObject(identity))
    if moved.sameObject(identity) { try f.fm.removeItem(atPath: dest) }
}

@Test func catalogReadsAUAndVSTMetadataAndGroupsAcquaVariants() throws {
    let f = try Fixture()
    let au = try f.plugin("SAND4ZL.component", at: f.layout.root(.au, user: true))
    let auInfo: [String: Any] = [
        "CFBundleIdentifier": "com.acustica-audio.sand4zl",
        "CFBundleExecutable": "Echo",
        "AudioComponents": [["name": "Acustica Audio: SAND4 ZL", "type": "aufx"]]
    ]
    try PropertyListSerialization.data(fromPropertyList: auInfo, format: .xml, options: 0)
        .write(to: au.appendingPathComponent("Contents/Info.plist"))
    let vst = try f.plugin("SAND 3 Comp.vst3")
    let resources = vst.appendingPathComponent("Contents/Resources")
    try f.fm.createDirectory(at: resources, withIntermediateDirectories: true)
    try Data("""
    {
      // VST3 uses JSON5.
      'Factory Info': {'Vendor': 'ACUSTICA AUDIO'},
      'Classes': [{'Category': 'Audio Module Class', 'Sub Categories': ['Fx|Dynamics']}],
    }
    """.utf8).write(to: resources.appendingPathComponent("moduleinfo.json"))

    let rows = scan(f.layout).plugins
    let standard = try #require(rows.first { $0.path == au.path }).metadata
    let compressor = try #require(rows.first { $0.path == vst.path }).metadata
    #expect(standard?.kind == .effect && standard?.family == "SAND")
    #expect(standard?.variant == "版本 4 · ZL")
    #expect(compressor?.vendor == "Acustica Audio" && compressor?.kind == .effect)
    #expect(compressor?.tags == ["Dynamics"])
    #expect(compressor?.family == "SAND" && compressor?.variant == "版本 3 · COMP")
    let item = CatalogItem(try #require(rows.first { $0.path == vst.path }))
    #expect(item.matches(#"vendor:"acustica audio" type:fx format:vst3 -version:ZL"#))
    #expect(!item.matches(#"family:sand -version:COMP"#))
    #expect(item.dateSource == "文件创建时间")
    let receipt = CatalogItem(item.plugin, receiptDate: Date(timeIntervalSince1970: 100))
    #expect(receipt.date == Date(timeIntervalSince1970: 100) && receipt.dateSource == "安装收据")
    #expect(receipt.matches("before:2000-01-01"))
    #expect(!receipt.matches("after:2000-01-01"))
    #expect(!receipt.matches("after:2000-02-30"))
}

@Test func catalogSearchAcceptsTypographicPhrasesAndExclusions() {
    let hall = "Wide “Room” Hall"
    let demo = "Demo Pack"
    let items = [hall, demo].map { name in
        let folder = name == demo ? "/fixture/label:demo/" : "/fixture/"
        let plugin = Plugin(path: folder + name + ".vst3", name: name, format: .vst3, scope: "当前用户", version: "1.0",
            bundleID: "test.studio", modified: Date(), link: false)
        return CatalogItem(plugin, override: CatalogOverride(vendor: "Desk Audio", kind: .effect))
    }
    let cases: [(query: String, names: [String])] = [
        ("vendor:“Desk Audio” type:fx", [hall, demo]),
        ("厂商:「Desk Audio」 -「Demo Pack」", [hall]),
        ("厂商：「Desk Audio」 类型：fx -格式：au -「Demo Pack」", [hall]),
        ("格式：vst3 「Wide “Room” Hall」 -label:demo", [hall]),
        ("format:vst3 label:demo 「Demo Pack」", [demo]),
        (#"path："/fixture/Wide “Room” Hall.vst3""#, [hall]),
        ("「格式：VST3」", []),
        ("「Wide “Room” Hall」", [hall]),
        (#""Wide “Room” Hall""#, [hall]),
        (#""Wide “Room” Hall"#, [hall]),
        ("“Wide Hall”", []),
    ]
    for sample in cases {
        #expect(items.filter(CatalogQuery(sample.query).matches).map(\.plugin.name) == sample.names)
    }
}

@Test func catalogDateQueriesUseLocalDayBoundaries() throws {
    let gregorian = Calendar(identifier: .gregorian)
    let day = try #require(gregorian.date(from: DateComponents(year: 2024, month: 2, day: 29)))
    let bounds = try #require(Calendar.current.dateInterval(of: .day, for: day))
    let plugin = Plugin(path: "/fixture/Echo.vst3", name: "Echo", format: .vst3, scope: "当前用户", version: "1.0",
        bundleID: "test.echo", modified: day, link: false)
    let dates: [Date?] = [bounds.start.addingTimeInterval(-1), bounds.start, bounds.end.addingTimeInterval(-1), bounds.end, nil]
    let items = dates.map { CatalogItem(plugin, receiptDate: $0) }
    let cases: [(text: String, matches: [Bool])] = [
        ("date:2024-02-29", [false, true, true, false, false]),
        ("日期：2024-02-29", [false, true, true, false, false]),
        ("日期：2024/2/29", [false, true, true, false, false]),
        ("date:2024-2-29", [false, true, true, false, false]),
        ("date:2024/3/1", [false, false, false, true, false]),
        ("晚于:2024-02-29", [false, false, false, true, false]),
        ("after:2024/2/29", [false, false, false, true, false]),
        ("before:2024-02-29", [true, false, false, false, false]),
        ("before:2024/2/29", [true, false, false, false, false]),
        ("-日期:2024-02-29", [true, false, false, true, true]),
        ("-日期:2024/2/29", [true, false, false, true, true]),
        ("date:2023-02-29", [false, false, false, false, false]),
        ("date:2023/2/29", [false, false, false, false, false]),
        ("date:2024-2/29", [false, false, false, false, false]),
    ]
    for sample in cases {
        #expect(items.map(CatalogQuery(sample.text).matches) == sample.matches)
    }
}

@Test func catalogRecognizesMixedClassesAndReadsOldSnapshots() throws {
    let metadata = CatalogMetadata(name: "Looper", format: .vst3, info: [:], module: [
        "Classes": [["Category": "Audio Module Class", "Sub Categories": ["Fx|Instrument|Sampler"]]]
    ], fileCreated: nil)
    #expect(metadata.kind == .mixed && metadata.tags == ["Sampler"])
    let f = try Fixture()
    _ = try f.plugin()
    let current = Snapshot(scan(f.layout).plugins)
    let encoded = try JSONEncoder().encode(current)
    var old = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    let plugins = try #require(old["plugins"] as? [[String: Any]])
    old["plugins"] = plugins.map { $0.filter { $0.key != "metadata" } }
    let decoded = try JSONDecoder().decode(Snapshot.self, from: JSONSerialization.data(withJSONObject: old))
    #expect(decoded.plugins.first?.metadata == nil)
    #expect(current.changes(from: decoded).isEmpty)
}

@Test func scanUsesNearestRecognizedFolderWithinEachFormatRoot() throws {
    let f = try Fixture()
    let vst3 = f.layout.root(.vst3, user: true)
    let aax = f.layout.root(.aax, user: false)
    let effect = try f.plugin("Compressor.vst3", at: vst3.appendingPathComponent("Plugin Alliance/bx/Dynamics"))
    let instrument = try f.plugin("Synth.vst3", at: vst3.appendingPathComponent("ＡＡＳ Plug-Ins (64-bit)/Synths"))
    let equalizer = try f.plugin("Chime.aaxplugin", at: aax.appendingPathComponent("Maag_Audio GmbH"))
    let acqua = try f.plugin("SAND4ZL.vst3", at: vst3.appendingPathComponent("Acqua/Channel strips"))
    let unrelated = try f.plugin("FabFilter Echo.aaxplugin", at: aax.appendingPathComponent("SSL training/Output"))

    let rows = Dictionary(uniqueKeysWithValues: scan(f.layout).plugins.map { ($0.path, CatalogItem($0)) })
    let compressor = try #require(rows[effect.path])
    #expect(compressor.vendor == "Brainworx" && compressor.vendorSource == .folder("bx"))
    #expect(compressor.matches("vendor:bx -vendor:PA"))
    #expect(rows[instrument.path]?.vendor == "Applied Acoustics Systems")
    #expect(rows[instrument.path]?.vendorSource == .folder("ＡＡＳ Plug-Ins (64-bit)"))
    #expect(rows[equalizer.path]?.vendor == "Mäag Audio")
    #expect(rows[equalizer.path]?.matches(#"vendor:"maag audio""#) == true)
    #expect(rows[acqua.path]?.vendor == "Acustica Audio")
    #expect(rows[acqua.path]?.family == "SAND" && rows[acqua.path]?.variant == "版本 4 · ZL")
    #expect(rows[unrelated.path]?.vendor == "未识别" && rows[unrelated.path]?.vendorSource == nil)

    let edited = CatalogItem(compressor.plugin, override: CatalogOverride(vendor: "My Studio"))
    #expect(edited.vendor == "My Studio" && edited.vendorSource == .manual)
    #expect(!edited.matches("vendor:bx"))
}

@Test func vendorEvidencePrecedenceAndOlderMetadata() throws {
    let folders = ["T.D.R."][...]
    let module: [String: Any] = [
        "Factory Info": ["Vendor": "Unknown"],
        "Classes": [
            ["Category": "Audio Module Class", "Vendor": "N/A"],
            ["Category": "Audio Module Class", "Vendor": "NoiseAsh, Inc."]
        ]
    ]
    let declared = CatalogMetadata(name: "Echo", format: .vst3, info: ["CFBundleIdentifier": "com.uaudio.echo"],
                                   module: module, fileCreated: nil, parentFolders: folders)
    #expect(declared.vendor == "NoiseAsh" && declared.vendorSource == .metadata)

    let bundleID = CatalogMetadata(name: "Echo", format: .vst3,
                                   info: ["CFBundleIdentifier": "JP.CO.KORG.Echo", "Manufacturer": "Unknown"],
                                   module: [:], fileCreated: nil, parentFolders: folders)
    #expect(bundleID.vendor == "KORG" && bundleID.vendorSource == .bundleIdentifier)

    let folder = CatalogMetadata(name: "Echo", format: .vst3,
                                 info: ["CFBundleIdentifier": "com.example.arturia.echo", "Manufacturer": "N/A"],
                                 module: [:], fileCreated: nil, parentFolders: folders)
    #expect(folder.vendor == "Tokyo Dawn Labs" && folder.vendorSource == .folder("T.D.R."))
    #expect(VendorCatalog.canonicalName("UADx") == "Universal Audio")
    #expect(VendorCatalog.canonicalName("SSL Native") == "Solid State Logic")
    #expect(VendorCatalog.canonicalName("Acoustica, Inc.") == "Acoustica")

    let data = try JSONEncoder().encode(folder)
    #expect(try JSONDecoder().decode(CatalogMetadata.self, from: data) == folder)
    var older = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    older.removeValue(forKey: "vendorSource")
    let decoded = try JSONDecoder().decode(CatalogMetadata.self, from: JSONSerialization.data(withJSONObject: older))
    #expect(decoded.vendor == "Tokyo Dawn Labs" && decoded.vendorSource == nil)
}

@Test func organizedFilesStayScannableCannotBeTrashedFromJournalAndCanBeRestored() throws {
    let f = try Fixture(), plugin = try f.plugin(), vault = Vault(f.layout)
    let item = CatalogItem(try #require(scan(f.layout).plugins.first),
                           override: CatalogOverride(vendor: "Desk Audio", kind: .effect))
    let plan = try Organizer(f.layout).plan([item], rule: .vendorAndKind, owners: { _ in [] })
    let move = try #require(plan.moves.first)
    #expect(move.destination.hasSuffix("/VST3/PluginShelf/Desk Audio/效果器/Echo.vst3"))
    var batch = try vault.organize(plan, owners: { _ in [] })
    #expect(batch.entries.first?.state == .organized)
    #expect(scan(f.layout).plugins.map(\.path) == [move.destination])
    batch.entries[0].state = .planned
    let manifest = f.layout.store.appendingPathComponent("Batches/" + batch.id.uuidString + "/manifest.json")
    try JSONEncoder().encode(batch).write(to: manifest, options: .atomic)
    #expect(try vault.history().first?.entries.first?.state == .organized)
    let ids = Set(batch.entries.map(\.id))
    #expect(try vault.finish(batch.id, entries: ids, trash: true).entries[0].state == .organized)
    _ = try f.plugin()
    #expect(try vault.finish(batch.id, entries: ids, trash: false).entries[0].state == .organized)
    try f.fm.removeItem(at: plugin)
    #expect(try vault.finish(batch.id, entries: ids, trash: false).entries[0].state == .restored)
    #expect(scan(f.layout).plugins.map(\.path) == [plugin.path])
}

@Test func organizerRetainsAcusticaAndReceiptManagedOrCompanionFiles() throws {
    let f = try Fixture()
    let zipped = try f.plugin("Copper.vst3")
    _ = try f.plugin("Managed.vst3")
    let acqua = try f.plugin("SAND4.vst3")
    let metadata = ["CFBundleIdentifier": "com.acusticaaudio.SAND4", "CFBundleExecutable": "Echo", "Manufacturer": "Studio Audio"]
    try PropertyListSerialization.data(fromPropertyList: metadata, format: .xml, options: 0)
        .write(to: acqua.appendingPathComponent("Contents/Info.plist"))
    try Data("asset".utf8).write(to: zipped.deletingLastPathComponent().appendingPathComponent("Copper.N2V"))
    let rows = scan(f.layout).plugins.map { CatalogItem($0, override: CatalogOverride(vendor: "Example")) }
    let plan = try Organizer(f.layout).plan(rows, rule: .vendor, owners: { path in
        path.contains("Managed.vst3") ? ["test.installer"] : []
    })
    #expect(plan.moves.isEmpty && plan.skipped.count == 3)
    #expect(plan.skipped.contains { $0.contains("配套文件") })
    #expect(plan.skipped.contains { $0.contains("厂商管理") })
    #expect(plan.skipped.contains { $0.contains("安装器登记") })
}
