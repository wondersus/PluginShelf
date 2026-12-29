import Foundation
import Testing
@testable import InstallerShelfCore
@testable import InstallerShelfWorkflow

@Test func installerAsciiAndUnicodeNamesShareWordBoundaries() {
    func clues(_ name: String) -> [String] {
        let result = PluginNameCatalog.clues(for: name)
        let reasons = result.match?.reasons.map { $0.replacingOccurrences(of: "「\(name)」", with: "") } ?? []
        return [String(result.excluded)] + (result.match?.formats ?? []) + reasons
    }
    for title in ["ProQ4", "Serum2", "FXPlugIn", "AutoTuneArtist", "Kontakt7", "RX11Advanced", "NativeAccess"] {
        for suffix in ["VST3", "guide", "Soundbank", "AUv2", "Clap", "AAXPlugin", "RTAS"] {
            for separator in ["", " ", "-", "_", "."] {
                let stem = title + separator + suffix
                // The non-ASCII separator exercises the Unicode path without adding a word.
                #expect(clues(stem + ".pkg") == clues(stem + "·.pkg"))
            }
        }
    }
}

@MainActor @Test func installerSeededFiltersAndChecksMatchDirectEvaluation() async throws {
    let fixture = try ShelfFixture()
    let kinds: [(String, ShelfFormat)] = [
        ("dmg", .disk), ("iSo", .iso), ("mpkg", .package), ("ZIP", .zip), ("rar", .rar),
        ("7z", .sevenZip), ("xip", .xip), ("iso", .folder), ("clap", .other)
    ]
    var category: [String: ShelfFormat] = [:]
    for i in 0..<54 {
        let (suffix, kind) = kinds[i % kinds.count]
        let prefix = ["Kit", "Mäag", "鼓组", "Ｋｉｔ"][i % 4]
        let name = "\(prefix) \(i).\(suffix)"
        let path = kind == .folder ? "/Setup.pkg" : kind == .other ? "/Contents/MacOS/Drums" : ""
        try fixture.file(name + path, contents: String(repeating: "X", count: i % 5 + 1))
        category[name] = kind
    }
    let initial = try await fixture.store.snapshot()
    for item in initial.downloads where item.name.contains(" 1.") || item.name.contains(" 10.") {
        try await fixture.store.setRetained(true, item: item)
    }
    let model = ShelfModel(store: fixture.store)
    try #require(await model.readSnapshot())
    let items = try #require(model.snapshot).downloads
    try #require(Set(items.map(\.id)) == Set(category.keys))
    var checked = Set(items.filter { !$0.isRetained && !$0.needsReview }.map(\.id))
    var seed: UInt64 = 0x51E1F
    func choose<T>(_ values: [T]) -> T {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return values[Int(seed >> 32) % values.count]
    }
    let formats = [.all, .all, .compressed] + kinds.map(\.1)
    for step in 0..<300 {
        let format = choose(formats)
        let query = choose(["", "", "kit", "Maag", "鼓组", "1"])
        let scope = choose([ShelfScope.pending, .ready, .review, .pending, .kept])
        let order = choose(ShelfOrder.allCases.filter { $0 != .checked || scope != .kept })
        model.format = format
        model.scope = scope
        model.query = query
        model.order = order
        model.fileSort.order = choose([.forward, .reverse])
        let candidates = items.filter { item in
            let kind = category[item.name]
            let compressed = [.zip, .rar, .sevenZip, .xip].contains(kind)
            return (format == .all || format == kind || (format == .compressed && compressed)) &&
                (query.isEmpty || item.name.localizedStandardContains(query))
        }
        let visible = candidates.filter { item in
            if item.isRetained { return scope == .kept }
            return scope == .pending || scope == (item.needsReview ? .review : .ready)
        }
        if step.isMultiple(of: 3), !visible.isEmpty, scope != .kept {
            let item = choose(visible)
            let value = !checked.contains(item.id)
            model.setChecked(value, for: item)
            if value { checked.insert(item.id) } else { checked.remove(item.id) }
        } else if step.isMultiple(of: 2), scope != .kept {
            let eligible = Set(visible.filter { !$0.needsReview || scope == .review }.map(\.id))
            model.toggleAll(model.visibleItems)
            if eligible.isSubset(of: checked) { checked.subtract(visible.map(\.id)) }
            else { checked.formUnion(eligible) }
        }
        // Reference order is evaluated from the snapshot without any cached indices or row state.
        let comparator = model.fileSort
        let expected = visible.map { InstallerFileRow(item: $0, isChecked: checked.contains($0.id)) }.sorted { a, b in
            if order == .largest, (a.item.bytes == nil) != (b.item.bytes == nil) { return a.item.bytes != nil }
            let primary = comparator.compare(a, b)
            if primary != .orderedSame { return primary == .orderedAscending }
            let names = a.id.localizedStandardCompare(b.id)
            return names == .orderedSame ? a.id < b.id : names == .orderedAscending
        }
        try #require(model.visibleFileIDs == expected.map(\.id), "step \(step)")
        try #require(model.checkedItems.map(\.id) == expected.filter(\.isChecked).map(\.id), "step \(step)")
        try #require(model.count(in: scope) == visible.count, "step \(step)")
    }
}

@MainActor @Test func installerAudioAndOrdinaryChecksStayIndependentWhenSorted() async throws {
    let fixture = try ShelfFixture()
    try fixture.file("Echo.clap/Contents/MacOS/Echo")
    let model = ShelfModel(store: fixture.store)
    try #require(await model.readSnapshot())
    let item = try #require(model.visibleItems.first)
    model.order = .checked
    model.format = .audioPlugins
    #expect(model.visibleRows.isEmpty)
    let before = model.fileContentRevision
    await model.checkAudio(item, on: .inbox)
    #expect(model.fileContentRevision != before && model.visibleFileIDs == [item.id])
    model.setChecked(true, for: item)
    #expect(model.visibleCheckedCount == 1)
    model.format = .all
    #expect(model.visibleCheckedCount == 0 && model.order == .checked)
    model.scope = .kept
    model.format = .audioPlugins
    model.order = .checked
    #expect(model.visibleCheckedCount == 1)
    model.format = .all
    #expect(model.order == .name && model.visibleFileIDs.isEmpty)
}

@MainActor @Test func installerManualChecksDetectRewritesWithRestoredDates() async throws {
    let fixture = try ShelfFixture()
    let file = try fixture.file("Review.xip", contents: "first")
    let image = try fixture.file("Music.iso")
    let nested = try fixture.file("Group/Sub/One.pkg")
    let date = Date(timeIntervalSince1970: 1_733_068_800)
    try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    let model = ShelfModel(store: fixture.store)
    try #require(await model.readSnapshot())
    let original = try #require(model.visibleItems.first { $0.name == "Review.xip" })
    try #require(model.visibleFileIDs == ["Group", "Music.iso", "Review.xip"])
    for item in model.visibleItems { model.setChecked(true, for: item) }
    #expect(model.visibleCheckedCount == 3)
    model.setPluginSelected(true, for: original)
    let writer = try FileHandle(forWritingTo: file)
    try writer.write(contentsOf: Data("other".utf8))
    try writer.close()
    try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: image.path)
    try FileManager.default.moveItem(at: nested, to: nested.deletingLastPathComponent().appendingPathComponent("Two.pkg"))
    try #require(await model.readSnapshot())
    let updated = try #require(model.visibleItems.first { $0.name == original.name })
    #expect(updated.bytes == original.bytes && updated.modified == original.modified && updated.identity == original.identity)
    #expect(model.checkedItems.map(\.name) == ["Music.iso"] && !model.isPluginSelected(updated))
    model.requestTrash([original], from: .downloads)
    #expect(model.trashRequest == nil)
    let store = ShelfStore(locations: fixture.locations) { _ in Issue.record("Unexpected trash request") }
    let trash = try await store.trash([original], source: .downloads)
    let archive = try await store.archive([original])
    #expect(trash.count == 0 && archive.count == 0 && trash.issues.count == 1 && archive.issues.count == 1)
    #expect(try fixture.contents(original.name) == "other")
}

@Test(arguments: [InstallerTrashSource.downloads, .archive])
func installerBatchMovesHardLinksInRequestedOrder(source: InstallerTrashSource) async throws {
    let fixture = try ShelfFixture()
    let destination = try fixture.makeTrashFixture()
    let store = ShelfStore(locations: fixture.locations) { source in
        try FileManager.default.moveItem(at: source, to: destination.appendingPathComponent(source.lastPathComponent))
    }
    let file = try fixture.file("A.pkg")
    for name in ["B.pkg", "C.pkg"] {
        try FileManager.default.linkItem(at: file, to: fixture.downloads.appendingPathComponent(name))
    }
    let names = ["C.pkg", "B.pkg", "A.pkg"]
    let items = try await store.snapshot().downloads.sorted { $0.name > $1.name }
    try #require(items.map(\.name) == names && Set(items.map(\.identity)).count == 1)
    let archived = try await store.archive(items)
    try #require(archived.count == 3 && archived.issues.isEmpty)
    let batch = try #require(try await store.snapshot().history.first)
    #expect(batch.entries.map(\.originalName) == names)
    if source == .downloads {
        let restored = try await store.restore(batchID: batch.id)
        try #require(restored.count == 3 && restored.issues.isEmpty)
    }
    let reloaded = try await store.snapshot()
    let selected = source == .downloads ? reloaded.downloads : reloaded.archived
    let trashed = try await store.trash(selected.sorted { $0.name > $1.name }, source: source)
    #expect(trashed.count == 3 && trashed.issues.isEmpty)
    let final = try await store.snapshot()
    #expect(final.downloads.isEmpty && final.archived.isEmpty)
    #expect(final.history.first?.entries.map(\.originalName) == names)
    #expect(final.history.first?.entries.allSatisfy(\.isTrashed) == true)
    #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).sorted(by: >) == names)
}

@Test(arguments: ["A.pkg", "Between.pkg"])
func installerHardLinksRejectRewritesDuringOrAfterMove(changedAfter: String) async throws {
    let fixture = try ShelfFixture()
    let destination = try fixture.makeTrashFixture()
    let file = try fixture.file("A.pkg", contents: "first")
    let sibling = fixture.downloads.appendingPathComponent("C.pkg")
    try FileManager.default.linkItem(at: file, to: sibling)
    try fixture.file("Between.pkg")
    let date = Date(timeIntervalSince1970: 1_733_068_800)
    try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    let store = ShelfStore(locations: fixture.locations) { source in
        try FileManager.default.moveItem(at: source, to: destination.appendingPathComponent(source.lastPathComponent))
        if source.lastPathComponent == changedAfter {
            let writer = try FileHandle(forWritingTo: sibling)
            try writer.write(contentsOf: Data("other".utf8))
            try writer.close()
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: sibling.path)
        }
    }
    let items = try await store.snapshot().downloads.sorted { $0.name < $1.name }
    try #require(items.map(\.name) == ["A.pkg", "Between.pkg", "C.pkg"])
    let result = try await store.trash(items, source: .downloads)
    #expect(result.count == 2 && result.issues.map(\.item) == ["C.pkg"])
    let remaining = try #require(try await store.snapshot().downloads.first)
    #expect(remaining.identity == items[0].identity && remaining.modified == items[0].modified)
    #expect(remaining.bytes == items[0].bytes && !remaining.revision.matches(items[2]))
    #expect(try fixture.contents("C.pkg") == "other")
}

@MainActor @Test func installerDirectoryAudioEvidenceExpiresAcrossSnapshots() async throws {
    let fixture = try ShelfFixture()
    // The second folder keeps the same first installer, even when the audio evidence disappears.
    try fixture.file("Stable/Setup.pkg")
    for folder in ["Group", "Stable", "Filed"] {
        try fixture.file(folder + "/Sub/Tone.clap/Contents/MacOS/Tone")
    }
    let filed = try #require(try await fixture.store.snapshot().downloads.first { $0.name == "Filed" })
    try #require(try await fixture.store.archive([filed]).count == 1)
    let model = ShelfModel(store: fixture.store)
    try #require(await model.readSnapshot())
    let first = try #require(model.snapshot)
    let originals = first.downloads + first.archived
    try #require(originals.count == 3)
    for original in originals {
        let page: ShelfPage = original.origin == nil ? .inbox : .archive
        await model.checkAudio(original, on: page)
        try #require(model.audioResult(original, on: page).verdict == .confirmed)
        let prefix = (page == .inbox ? "" : ShelfLocations.archiveName + "/") + original.name + "/Sub/"
        try FileManager.default.removeItem(at: fixture.downloads.appendingPathComponent(prefix + "Tone.clap"))
        try fixture.file(prefix + "Setup.pkg")
    }
    try #require(await model.readSnapshot(preservingAudio: true))
    let second = try #require(model.snapshot)
    for original in originals {
        let page: ShelfPage = original.origin == nil ? .inbox : .archive
        let current = try #require((second.downloads + second.archived).first { $0.name == original.name })
        #expect(current.identity == original.identity && current.modified == original.modified)
        #expect((current.reason == original.reason) == (original.name != "Group"))
        if current.name == "Group" { #expect(!current.matchesAudioRevision(original)) }
        #expect(model.audioResult(current, on: page) == .initial(for: current))
        await model.checkAudio(current, on: page)
        #expect(model.audioResult(current, on: page).verdict != .confirmed)
    }
}

@MainActor @Test func installerSparseFormatOrderMatchesFullOrderBeforeAndAfterChecks() async throws {
    let fixture = try ShelfFixture()
    for number in [10, 2, 4, 23, 32, 8] {
        try fixture.file("Drum \(number).pkg")
    }
    for number in [10, 2] {
        try fixture.file("Kit \(number).ISO")
        try fixture.file("Echo \(number).clap/Contents/MacOS/Echo")
    }
    for column in ShelfOrder.allCases {
        let model = ShelfModel(store: fixture.store)
        try #require(await model.readSnapshot())
        model.order = column
        model.format = .iso
        let first = try #require(model.visibleItems.first)
        model.setChecked(true, for: first)
        for direction in [SortOrder.forward, .reverse] {
            model.fileSort.order = direction
            let sparse = model.visibleFileIDs
            #expect(model.checkedItems.map(\.id) == [first.id])
            model.format = .package
            #expect(model.visibleRows.count == 6)
            model.format = .all
            #expect(model.visibleRows.count == 10)
            #expect(model.visibleItems.filter { $0.format == "ISO" }.map(\.id) == sparse)
            model.format = .iso
            #expect(model.visibleFileIDs == sparse)
        }
        let plugins = try #require(model.snapshot).downloads.filter { $0.kind == .pluginBundle }
        model.format = .audioPlugins
        try #require(model.visibleRows.isEmpty)
        for (index, plugin) in plugins.enumerated() {
            await model.checkAudio(plugin, on: .inbox)
            #expect(model.visibleRows.count == index + 1)
        }
        try #require(plugins.count == 2)
        model.setChecked(true, for: plugins[0])
        #expect(model.checkedItems.map(\.id) == [plugins[0].id])
        model.format = .iso
        #expect(model.checkedItems.map(\.id) == [first.id])
    }
}
