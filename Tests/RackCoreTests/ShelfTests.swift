import Foundation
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

@Test func reversibleBatchAndReinstallCollision() throws {
    let f = try Fixture(), p = try f.plugin(), vault = Vault(f.layout)
    let batch = try vault.stage([Candidate(p.path)])
    let ids = Set(batch.entries.map(\.id))
    #expect(batch.entries[0].state == .stored)
    #expect(scan(f.layout).plugins.isEmpty)
    _ = try f.plugin()
    let conflict = try vault.finish(batch.id, entries: ids, trash: false)
    #expect(conflict.entries[0].state == .stored)
    #expect(!conflict.entries[0].note.isEmpty)
    try f.fm.removeItem(at: p)
    let restored = try vault.finish(batch.id, entries: ids, trash: false)
    #expect(restored.entries[0].state == .restored)
    #expect(scan(f.layout).plugins.count == 1)
    #expect(try vault.history().first?.entries.first?.state == .restored)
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
    #expect(throws: (any Error).self) { try installLocal(p, layout: f.layout) }
    let after = Snapshot(scan(f.layout).plugins)
    #expect(after.changes(from: before) == ["＋ 新增  " + copy.path])
    #expect(before.changes(from: after) == ["− 移除  " + copy.path])
    #expect(after.changes(from: after).isEmpty)
}

@Test func snapshotComparisonKeepsTheLastEntryForARepeatedPath() {
    func item(_ path: String, version: String) -> Plugin {
        Plugin(path: path, name: path, format: .vst3, scope: "当前用户", version: version,
               bundleID: "com.fixture.vst3", modified: Date(timeIntervalSince1970: 1), link: false)
    }
    let baseline = Snapshot([item("/Keep.vst3", version: "1"), item("/Remove.vst3", version: "1"),
                             item("/Keep.vst3", version: "2"), item("/Remove.vst3", version: "2"),
                             item("/Same.vst3", version: "1")])
    let current = Snapshot([item("/Keep.vst3", version: "3"), item("/Add.vst3", version: "1"),
                            item("/Same.vst3", version: "0"), item("/Keep.vst3", version: "4"),
                            item("/Add.vst3", version: "2"), item("/Same.vst3", version: "1")])
    #expect(current.changes(from: baseline) == ["＋ 新增  /Add.vst3", "≈ 变更  /Keep.vst3  (2 → 4)", "− 移除  /Remove.vst3"])
}

@Test func receiptRelativePathsAndOutsideRoots() throws {
    #expect(try Receipts.paths(Data("My Plug.vst3\n".utf8), base: "/Library/Audio/Plug-Ins/VST3") == ["/Library/Audio/Plug-Ins/VST3/My Plug.vst3"])
    #expect(throws: (any Error).self) { try Receipts.paths(Data("../elsewhere".utf8), base: "/Library") }
    let f = try Fixture(), outsider = try f.plugin(at: f.root)
    #expect(throws: (any Error).self) { try Vault(f.layout).stage([Candidate(outsider.path)]) }
    #expect(f.fm.fileExists(atPath: outsider.path))
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_LIVE_READ"] == "1"))
func readRealCatalogAndReceipts() async throws {
    let layout = Layout(), r = Receipts(), inv = scan(layout)
    let (receipts, warnings) = try await r.discover(layout) { _, _ in }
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

@Test func inspectInstalledPackageAndGateReceiptRemoval() async throws {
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
    let (installed, _) = try await receipts.discover(f.layout) { _, _ in }
    let package = try #require(installed.first)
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

@Test(arguments: [false, true])
func deniedPluginTrashMovesOnlyItsPrivateFolderAndPreservesTheJournal(assisted: Bool) throws {
    let f = try Fixture()
    let plugin = try f.plugin("Kontakt 5.vst", at: f.layout.root(.vst2, user: false))
    let other = try f.plugin("Keep.vst3")
    let batch = try Vault(f.layout).stage([Candidate(plugin.path), Candidate(other.path)])
    let entry = batch.entries[0]
    let source = Vault(f.layout).payload(batch.id, entry)
    let destination = f.root.appendingPathComponent("Simulated Trash")
    let vault = Vault(f.layout, recycle: { url in
        if url.path == source.path { throw CocoaError(.fileWriteNoPermission) }
        #expect(url.path == source.deletingLastPathComponent().path)
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }, authorize: { _ in Issue.record("移至废纸篓不应触发提权"); return [:] })
    let replacement = try f.plugin("Kontakt 5.vst", at: f.layout.root(.vst2, user: false))
    let result = try vault.finish(batch.id, entries: [entry.id], trash: true, finder: assisted)
    #expect(result.entries.map(\.state) == [.trashed, .stored])
    let record = try vault.history()[0].entries[0]
    #expect(record.state == .trashed && record.note.isEmpty)
    let path = try #require(record.trashPath)
    #expect(path == destination.appendingPathComponent("Kontakt 5.vst").path)
    #expect(try Identity.read(path) == entry.identity)
    #expect(try Identity.read(replacement.path) != entry.identity)
    #expect(try Identity.read(vault.payload(batch.id, batch.entries[1]).path) == batch.entries[1].identity)
}

@Test func trashFallbackRefusesExtraFilesReplacementsAndOtherErrors() throws {
    let f = try Fixture()
    let files = try ["Extra", "Replaced", "Cancelled", "Full", "Blocked"].map { try f.plugin($0 + ".vst3") }
    let batch = try Vault(f.layout).stage(files.map { try Candidate($0.path) })
    let paths = batch.entries.map { Vault(f.layout).payload(batch.id, $0) }
    let hidden = paths[0].deletingLastPathComponent().appendingPathComponent(".keep")
    try Data([1]).write(to: hidden)
    let original = f.root.appendingPathComponent("Original")
    let vault = Vault(f.layout, recycle: { url in
        let fm = FileManager.default
        switch url.lastPathComponent {
        case "Extra.vst3": throw POSIXError(.EACCES)
        case "Replaced.vst3":
            try fm.moveItem(at: url, to: original)
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
            throw POSIXError(.EPERM)
        case "Cancelled.vst3": throw CocoaError(.userCancelled)
        case "Full.vst3": throw POSIXError(.ENOSPC)
        case "Blocked.vst3": throw CocoaError(.fileReadNoPermission)
        default:
            #expect(url.path == paths[4].deletingLastPathComponent().path)
            throw POSIXError(.EPERM)
        }
    }, authorize: { _ in Issue.record("不应提权"); return [:] })
    let result = try vault.finish(batch.id, entries: Set(batch.entries.map(\.id)), trash: true)
    #expect(result.entries.allSatisfy { $0.state == .stored && !$0.note.isEmpty && $0.trashPath == nil })
    #expect(result.entries[4].note.contains("查看暂存文件"))
    #expect(try Data(contentsOf: hidden) == Data([1]))
    #expect(try Identity.read(original.path) == batch.entries[1].identity)
    #expect(try vault.history()[0].entries.map(\.state) == [.stored, .missing, .stored, .stored, .stored])
    #expect(try vault.finish(batch.id, entries: [batch.entries[4].id], trash: false).entries[4].state == .restored)
}

@Test func trashCancellationStopsBeforeFallbackAndLeavesRemainingFilesRestorable() async throws {
    let f = try Fixture()
    let batch = try Vault(f.layout).stage(["First.vst3", "Second.vst3", "Last.vst3"].map { try Candidate(f.plugin($0).path) })
    let moved = f.root.appendingPathComponent("First.vst3")
    let vault = Vault(f.layout, recycle: { url in
        if url.lastPathComponent == "First.vst3" {
            try FileManager.default.moveItem(at: url, to: moved)
            return moved
        }
        #expect(url.lastPathComponent == "Second.vst3")
        withUnsafeCurrentTask { $0?.cancel() }
        throw POSIXError(.EACCES)
    }, authorize: { _ in Issue.record("不应提权"); return [:] })
    let ids = Set(batch.entries.map(\.id))
    let result = try await Task.detached { try vault.finish(batch.id, entries: ids, trash: true) }.value
    #expect(result.entries.map(\.state) == [.trashed, .stored, .stored])
    #expect(try vault.history()[0].entries[0].trashPath == moved.path)
    let restored = try vault.finish(batch.id, entries: ids, trash: false)
    #expect(restored.entries.map(\.state) == [.trashed, .restored, .restored])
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
    var folderLookups = 0
    func folders() -> ArraySlice<String> {
        folderLookups += 1
        return ["T.D.R."][...]
    }
    let module: [String: Any] = [
        "Factory Info": ["Vendor": "Unknown"],
        "Classes": [
            ["Category": "Audio Module Class", "Vendor": "N/A"],
            ["Category": "Audio Module Class", "Vendor": "NoiseAsh, Inc."]
        ]
    ]
    let declared = CatalogMetadata(name: "Echo", format: .vst3, info: ["CFBundleIdentifier": "com.uaudio.echo"],
                                   module: module, fileCreated: nil, parentFolders: folders())
    #expect(declared.vendor == "NoiseAsh" && declared.vendorSource == .metadata)

    let bundleID = CatalogMetadata(name: "Echo", format: .vst3,
                                   info: ["CFBundleIdentifier": "JP.CO.KORG.Echo", "Manufacturer": "Unknown"],
                                   module: [:], fileCreated: nil, parentFolders: folders())
    #expect(bundleID.vendor == "KORG" && bundleID.vendorSource == .bundleIdentifier)
    #expect(folderLookups == 0)

    let folder = CatalogMetadata(name: "Echo", format: .vst3,
                                 info: ["CFBundleIdentifier": "com.example.arturia.echo", "Manufacturer": "N/A"],
                                 module: [:], fileCreated: nil, parentFolders: folders())
    #expect(folderLookups == 1)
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

@Test func organizerIndexesSiblingNamesAndRechecksThemBeforeMoving() throws {
    let f = try Fixture()
    let root = f.layout.root(.vst3, user: true)
    let exact = try f.plugin("Çopper.vst3")
    let longPrefix = try f.plugin("Quartz Reverb.vst3")
    let shortPrefix = try f.plugin("RubyDelay.vst3")
    let unrelated = try f.plugin("Clean.vst3")
    for filename in ["COPPER.txt", "Quartz-room.xml", "Ruby.assets", "NotClean.txt"] {
        try Data("fixture".utf8).write(to: root.appendingPathComponent(filename))
    }
    let rows = scan(f.layout).plugins.map { CatalogItem($0, override: CatalogOverride(vendor: "Desk Audio")) }
    let plan = try Organizer(f.layout).plan(rows, rule: .vendor, owners: { _ in [] })
    #expect(plan.moves.map(\.original) == [unrelated.path])
    #expect(plan.skipped.count == 3)
    for file in [exact, longPrefix, shortPrefix] {
        #expect(plan.skipped.contains { $0.hasPrefix(file.path) && $0.contains("配套文件") })
    }

    try Data("fixture".utf8).write(to: root.appendingPathComponent("Clean.xml"))
    let batch = try Vault(f.layout).organize(plan, owners: { _ in [] })
    #expect(batch.entries.map(\.state) == [.failed])
    #expect(f.fm.fileExists(atPath: unrelated.path))
}

@Test func receiptCandidatesAndCustomHostRootsLeaveBothProjectsDataInPlace() throws {
    let f = try Fixture()
    let library = f.layout.libraries[0]
    let support = library.appendingPathComponent("Application Support")
    let stores = ["PluginShelf", "InstallerShelf", "PluginShelf Independent", "Custom Shelf"]
        .map { support.appendingPathComponent($0) }
    let layout = Layout(user: library, system: f.layout.libraries[1], applications: f.layout.applications, store: stores[3])
    let safe = support.appendingPathComponent("Audio Suite").appendingPathComponent("Preset.txt")
    let unrelated = support.appendingPathComponent("PluginShelf Samples").appendingPathComponent("Preset.txt")
    let data = stores.map { $0.appendingPathComponent("State.json") } + [safe, unrelated]
    for file in data {
        try f.fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: file)
    }
    let paths = data.map { String($0.path.dropFirst(library.path.count + 1)) }.joined(separator: "\n")
    let receipt = Receipt(id: "org.example.audio", version: "1", date: nil, base: library.path, plugins: [])
    let reader = Receipts(query: { _ in Data(paths.utf8) })
    let details = try reader.details(receipt, layout: layout)
    #expect(Set(details.candidates.map(\.path)) == [safe.path, unrelated.path])
    #expect(details.retained.count == stores.count)
    for directory in [support] + stores {
        #expect(throws: ShelfError.self) { try layout.validateHostFolder(directory.path) }
    }
    #expect(layout.containsManagedData(stores[2].path.uppercased()))
    try layout.validateHostFolder(unrelated.deletingLastPathComponent().path)
}

@Test func catalogMetadataKeepsBundleBoundariesWhenReadingInfo() throws {
    let f = try Fixture()
    let target = try f.plugin("Private.vst3", at: f.root.appendingPathComponent("Outside"))
    let candidate = try f.plugin("Linked metadata.vst3")
    let contents = candidate.appendingPathComponent("Contents")
    try f.fm.moveItem(at: contents, to: f.root.appendingPathComponent("Original"))
    try f.fm.createSymbolicLink(at: contents, withDestinationURL: target.appendingPathComponent("Contents"))
    let result = try #require(scan(f.layout).plugins.first)
    #expect(result.path == candidate.path && result.bundleID.isEmpty && result.version == "—")
}

@Test func recoveryReconcilesMixedFilesAfterAnInterruptedCheckpoint() throws {
    let f = try Fixture(), v = Vault(f.layout)
    let first = try f.plugin("First.vst3"), second = try f.plugin("Second.vst3")
    let batch = try v.stage([Candidate(first.path), Candidate(second.path)])
    let originalRecord = try JSONEncoder().encode(batch)
    let manifest = f.layout.store.appendingPathComponent("Batches/\(batch.id.uuidString)/manifest.json")
    _ = try v.finish(batch.id, entries: [batch.entries[0].id], trash: false)
    // Model a process exiting after a rename and before persisting its new checkpoint.
    try originalRecord.write(to: manifest, options: .atomic)
    let recovered = try #require(v.history().first)
    #expect(recovered.entries.map(\.state) == [.restored, .stored])
    let done = try v.finish(batch.id, entries: Set(recovered.entries.map(\.id)), trash: false)
    #expect(done.entries.map(\.state) == [.restored, .restored])
    #expect(try Identity.read(first.path) == batch.entries[0].identity)
    #expect(try Identity.read(second.path) == batch.entries[1].identity)
}

@Test func catalogDateTermsPreserveInclusiveDayAndExclusiveAfterBoundary() throws {
    let f = try Fixture()
    _ = try f.plugin()
    let row = try #require(scan(f.layout).plugins.first)
    let day = try #require(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2024, month: 2, day: 29)))
    let range = try #require(Calendar.current.dateInterval(of: .day, for: day))
    #expect(CatalogItem(row, receiptDate: range.end.addingTimeInterval(-1)).matches("date:2024-02-29"))
    #expect(!CatalogItem(row, receiptDate: range.end).matches("date:2024-02-29"))
    #expect(CatalogItem(row, receiptDate: range.end).matches("晚于:2024-02-29"))
    #expect(CatalogItem(row, receiptDate: range.start.addingTimeInterval(-1)).matches("before:2024-02-29"))
    #expect(!CatalogItem(row, receiptDate: day).matches("date:2023-02-29"))
    #expect(CatalogItem(row, receiptDate: day).matches("-date:2023-02-29"))
}

@Test func catalogTextMatchesIndividualSearchValuesAndPreservesUnicodeFolding() throws {
    let f = try Fixture()
    let file = try f.plugin("Résumé Delay.vst3")
    let match = try #require(scan(f.layout).plugins.first { $0.path == file.path })
    let row = CatalogItem(match)
    #expect(row.matches(#""ＲＥＳＵＭＥ Delay""#))
    #expect(row.matches("idécho") == false)
    #expect(row.matches("id:test.echo"))
    #expect(!row.matches("\"Résumé Delay\u{1f}test.echo\""))
}
