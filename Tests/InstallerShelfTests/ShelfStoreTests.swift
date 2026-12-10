import Foundation
@testable import InstallerShelfCore
import Testing

@Test func discoversInstallersAndIntactFoldersConservatively() async throws {
    let fixture = try ShelfFixture()
    try fixture.file("Color Tools.DMG")
    try fixture.file("Studio.pkg")
    try fixture.file("Bundle.mpkg/Contents/PkgInfo")
    try fixture.file("Portable.app/Contents/Info.plist")
    try fixture.file("Release/Setup.pkg")
    try fixture.file("Release/说明.txt")
    try fixture.file("Mixed/Versions/macOS/Echo.dmg")
    try fixture.file("Mixed/notes.pdf")
    try fixture.file("Sample Library.zip")
    try fixture.file("Invoice.pdf")
    try fixture.file("Browser.dmg.crdownload")
    try fixture.file("Browser.dmg")
    try fixture.file("Mirror.dmg.abc123.part")
    try fixture.file("Mirror.dmg")
    try fixture.file("Unwritten.pkg", contents: "")
    try fixture.file("Partial/Install.pkg")
    try fixture.file("Partial/Assets/Data.part")
    try fixture.file(".Hidden.pkg")
    try fixture.file("Example.xcodeproj/Keep.dmg")
    try fixture.file("Plain Photos/Readme.txt")
    try fixture.archiveFile("Already Filed.dmg")
    try FileManager.default.createSymbolicLink(at: fixture.downloads.appendingPathComponent("Shortcut.dmg"),
                                              withDestinationURL: fixture.downloads.appendingPathComponent("Color Tools.DMG"))
    try FileManager.default.createSymbolicLink(at: fixture.downloads.appendingPathComponent("Shortcut to Release"),
                                              withDestinationURL: fixture.downloads.appendingPathComponent("Release"))

    let snapshot = try await fixture.store.snapshot()
    let ready = snapshot.downloads.filter { !$0.needsReview }.map(\.name)
    #expect(Set(ready) == ["Color Tools.DMG", "Studio.pkg", "Bundle.mpkg", "Portable.app", "Release"])
    #expect(Set(snapshot.downloads.filter(\.needsReview).map(\.name)) == ["Mixed", "Sample Library.zip"])
    #expect(snapshot.downloads.first { $0.name == "Release" }?.reason == .containsInstaller("Setup.pkg", needsReview: false))
    #expect(snapshot.downloads.first { $0.name == "Mixed" }?.reason
            == .containsInstaller("Versions/macOS/Echo.dmg", needsReview: true))
    #expect(snapshot.pendingDownloads == 4)
    #expect(snapshot.archived.map(\.name) == ["Already Filed.dmg"])
    #expect(!FileManager.default.fileExists(atPath: fixture.stateDirectory.path))
}

@Test func archivesWholeFoldersAndKeepsBothVersionsOfSameName() async throws {
    let fixture = try ShelfFixture()
    try fixture.file("Echo.pkg", contents: "new")
    try fixture.archiveFile("Echo.pkg", contents: "original")
    try fixture.archiveFile("Echo (2).pkg", contents: "another")
    try fixture.file("Echo release 1.0/Echo.pkg")
    try fixture.file("Echo release 1.0/说明.txt", contents: "instructions")
    try fixture.directory(ShelfLocations.archiveName + "/Echo release 1.0")

    let initial = try await fixture.store.snapshot()
    let filed = try await fixture.store.archive(initial.downloads)
    #expect(filed.count == 2 && filed.issues.isEmpty)
    let queue = try await fixture.store.snapshot()
    let instance = ShelfStore(locations: fixture.locations)
    #expect(queue.downloads.isEmpty)
    #expect(try fixture.contents("Echo.pkg", archived: true) == "original")
    #expect(try fixture.contents("Echo (3).pkg", archived: true) == "new")
    #expect(try fixture.contents("Echo release 1.0 (2)/说明.txt", archived: true) == "instructions")
    #expect(queue.archived.first { $0.name == "Echo (3).pkg" }?.origin?.originalName == "Echo.pkg")

    let batchID = try #require(filed.batchID)
    let restored = try await instance.restore(batchID: batchID)
    #expect(restored.count == 2 && restored.issues.isEmpty)
    #expect(try fixture.contents("Echo.pkg") == "new")
    #expect(try fixture.contents("Echo release 1.0/说明.txt") == "instructions")
    let after = try await instance.snapshot()
    #expect(after.history.first?.entries.allSatisfy(\.isRestored) == true)
    #expect(after.downloads.first { $0.name == "Echo.pkg" }?.identity
            == initial.downloads.first { $0.name == "Echo.pkg" }?.identity)
}

@Test func undoConflictLeavesBothItemsAndCanBeRetried() async throws {
    let fixture = try ShelfFixture()
    try fixture.file("Synth.dmg", contents: "version 1")
    try fixture.file("Mapper.pkg")
    let initial = try await fixture.store.snapshot()
    let archived = try await fixture.store.archive(initial.downloads)
    let batchID = try #require(archived.batchID)
    try fixture.file("Synth.dmg", contents: "version 2")

    let restored = try await fixture.store.restore(batchID: batchID)
    #expect(restored.count == 1)
    #expect(restored.issues.map(\.item) == ["Synth.dmg"])
    #expect(try fixture.contents("Synth.dmg") == "version 2")
    #expect(try fixture.contents("Synth.dmg", archived: true) == "version 1")
    #expect(try fixture.contents("Mapper.pkg") == "installer")
    let remaining = try await fixture.store.snapshot()
    let entry = try #require(remaining.history.first?.entries.first { $0.originalName == "Synth.dmg" })
    #expect(remaining.canRestore(entry))

    try FileManager.default.removeItem(at: fixture.downloads.appendingPathComponent("Synth.dmg"))
    let retry = try await fixture.store.restore(batchID: batchID, entries: [entry.id])
    #expect(retry.count == 1 && retry.issues.isEmpty)
    #expect(try fixture.contents("Synth.dmg") == "version 1")
}

@Test func keepPersistsAndArchivingRejectsStaleOrStillWritingItems() async throws {
    let fixture = try ShelfFixture()
    try fixture.file("Keep.pkg")
    try fixture.file("Changing.dmg")
    try fixture.file("New Download.dmg")
    try fixture.file("Choose me.zip")
    let initial = try await fixture.store.snapshot()
    let retained = try #require(initial.downloads.first { $0.name == "Keep.pkg" })
    try await fixture.store.setRetained(true, item: retained)
    try fixture.file("Changing.dmg", contents: "replacement")
    try fixture.file("New Download.dmg.part")

    let reopened = ShelfStore(locations: fixture.locations)
    let report = try await reopened.archive(initial.downloads)
    #expect(report.count == 1)
    #expect(Set(report.issues.map(\.item)) == ["Keep.pkg", "Changing.dmg", "New Download.dmg"])
    #expect(try fixture.contents("Choose me.zip", archived: true) == "installer")
    let current = try await reopened.snapshot()
    #expect(current.downloads.first { $0.name == "Keep.pkg" }?.isRetained == true)
    try await reopened.setRetained(false, item: retained)
    let final = try await reopened.snapshot()
    #expect(final.downloads.first { $0.name == "Keep.pkg" }?.isRetained == false)
}

@Test func archiveRefusesSymlinksAndUnreadableJournals() async throws {
    let fixture = try ShelfFixture()
    try fixture.file("Clip.pkg")
    let clean = try await fixture.store.snapshot()
    #expect(!FileManager.default.fileExists(atPath: fixture.locations.archive.path))
    let target = fixture.base.appendingPathComponent("Elsewhere", isDirectory: true)
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: fixture.locations.archive, withDestinationURL: target)

    await #expect(throws: (any Error).self) { try await fixture.store.archive(clean.downloads) }
    #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).isEmpty)
    #expect(try fixture.contents("Clip.pkg") == "installer")
    try FileManager.default.removeItem(at: fixture.locations.archive)

    try fixture.writeJournal(Data("broken".utf8))
    let damaged = try await fixture.store.snapshot()
    #expect(damaged.journalWarning != nil)
    await #expect(throws: (any Error).self) { try await fixture.store.archive(clean.downloads) }
    #expect(!FileManager.default.fileExists(atPath: fixture.locations.archive.path))
}

@Test func journalRecoversMovesAndRestoresInterruptedBeforeFinalWrite() async throws {
    let fixture = try ShelfFixture()
    try fixture.file("Desktop Tools.pkg")
    let initial = try await fixture.store.snapshot()
    let filed = try await fixture.store.archive(initial.downloads)
    let batchID = try #require(filed.batchID)
    try fixture.changeFirstJournalStatus(to: "filing")

    let reopened = ShelfStore(locations: fixture.locations)
    let queued = try await reopened.snapshot()
    #expect(queued.archived.first?.origin?.batchID == batchID)
    let restored = try await reopened.restore(batchID: batchID)
    #expect(restored.count == 1)
    try fixture.changeFirstJournalStatus(to: "restoring")
    let reconciled = try await reopened.snapshot()
    #expect(reconciled.history.first?.entries.first?.isRestored == true)
    #expect(try fixture.contents("Desktop Tools.pkg") == "installer")
}

@Test func twoInstancesCannotArchiveTheSameSourceTwice() async throws {
    let fixture = try ShelfFixture()
    try fixture.file("Preset Studio.pkg")
    let files = try await fixture.store.snapshot().downloads
    let other = ShelfStore(locations: fixture.locations)
    async let first = fixture.store.archive(files)
    async let second = other.archive(files)
    let (firstResult, secondResult) = try await (first, second)
    #expect(firstResult.count + secondResult.count == 1)
    let snapshot = try await fixture.store.snapshot()
    #expect(snapshot.archived.count == 1 && snapshot.history.count == 1)
}

@Test func separateArchiveNamespacesKeepBothJournalsAndDownloadsConsistent() async throws {
    let fixture = try ShelfFixture()
    let forkLocations = ShelfLocations(downloads: fixture.downloads,
                                       stateDirectory: fixture.base.appendingPathComponent("Fork State"),
                                       archiveNamespace: .independent)
    let fork = ShelfStore(locations: forkLocations)
    #expect(forkLocations.archive.lastPathComponent == ".安装包归档（PluginShelf）")
    let managed = try ManagedInstallerFolder(fixture.downloads)
    let managedLocations = try #require(managed.locations(relativeTo: forkLocations))
    #expect(managedLocations.archive.lastPathComponent == forkLocations.archive.lastPathComponent)

    try fixture.file("Original.pkg")
    let originalDownloads = try await fixture.store.snapshot().downloads
    let originalReport = try await fixture.store.archive(originalDownloads)
    let originalBatchID = try #require(originalReport.batchID)
    let firstForkSnapshot = try await fork.snapshot()
    #expect(firstForkSnapshot.downloads.isEmpty && firstForkSnapshot.archived.isEmpty && firstForkSnapshot.history.isEmpty)

    try fixture.file("Fork.pkg")
    let forkDownloads = try await fork.snapshot().downloads
    let forkReport = try await fork.archive(forkDownloads)
    let forkBatchID = try #require(forkReport.batchID)
    let originalSnapshot = try await fixture.store.snapshot()
    let forkSnapshot = try await fork.snapshot()
    #expect(originalSnapshot.downloads.isEmpty && originalSnapshot.archived.map(\.name) == ["Original.pkg"])
    #expect(forkSnapshot.downloads.isEmpty && forkSnapshot.archived.map(\.name) == ["Fork.pkg"])
    #expect(originalSnapshot.history.map(\.id) == [originalBatchID])
    #expect(forkSnapshot.history.map(\.id) == [forkBatchID])
    #expect(try await fork.restore(batchID: originalBatchID).count == 0)
    #expect(try await fixture.store.restore(batchID: forkBatchID).count == 0)
    #expect(try await fork.restore(batchID: forkBatchID).count == 1)
    #expect(try fixture.contents("Original.pkg", archived: true) == "installer")
}

@Test func recoveredIndependentArchiveUsesJournalIdentityAndLeavesUnrelatedFilesUntouched() async throws {
    let fixture = try ShelfFixture()
    let locations = ShelfLocations(downloads: fixture.downloads, stateDirectory: fixture.stateDirectory,
                                   archiveNamespace: .independent)
    let store = ShelfStore(locations: locations)
    let fileManager = FileManager.default
    try fixture.file("Studio.pkg")
    let filed = try await store.archive(store.snapshot().downloads)
    let batchID = try #require(filed.batchID)
    let previous = fixture.downloads.appendingPathComponent(".安装包归档（旧目录）", isDirectory: true)
    try fileManager.moveItem(at: locations.archive, to: previous)

    let unrelated = try fixture.file(".安装包归档（其他目录）/Studio.pkg", contents: "unrelated")
    let unrecorded = try fixture.file(".安装包归档（旧目录）/Manual.pkg", contents: "unrecorded")
    let link = fixture.downloads.appendingPathComponent(".安装包归档（链接）")
    try fileManager.createSymbolicLink(at: link, withDestinationURL: previous)
    try fixture.file("Next.pkg")
    let recovered = try await store.snapshot()
    let entry = try #require(recovered.history.first?.entries.first)
    #expect(recovered.canRestore(entry))
    #expect(recovered.archiveDirectory == previous)
    #expect(recovered.archived.map(\.name) == ["Studio.pkg"])
    #expect(!fileManager.fileExists(atPath: locations.archive.path))

    let archiveError = await #expect(throws: ShelfError.self) { try await store.archive(recovered.downloads) }
    guard case .mixedArchive = archiveError else {
        Issue.record("Archiving must leave unrecorded files in place")
        return
    }
    #expect(try await store.restore(batchID: batchID).count == 1)
    #expect(try fixture.contents("Studio.pkg") == "installer")
    #expect(try String(contentsOf: unrelated, encoding: .utf8) == "unrelated")
    #expect(try String(contentsOf: unrecorded, encoding: .utf8) == "unrecorded")
    #expect(!fileManager.fileExists(atPath: locations.archive.path))
}

@Test func recoveredIndependentArchiveRejectsAmbiguityAndPromotesOnExplicitArchive() async throws {
    let fixture = try ShelfFixture()
    let locations = ShelfLocations(downloads: fixture.downloads, stateDirectory: fixture.stateDirectory,
                                   archiveNamespace: .independent)
    let store = ShelfStore(locations: locations)
    let fileManager = FileManager.default
    try fixture.file("First.pkg")
    let filed = try await store.archive(store.snapshot().downloads)
    let batchID = try #require(filed.batchID)
    let previous = fixture.downloads.appendingPathComponent(".安装包归档（旧目录）", isDirectory: true)
    try fileManager.moveItem(at: locations.archive, to: previous)

    let duplicate = fixture.downloads.appendingPathComponent(".安装包归档（重复目录）", isDirectory: true)
    try fileManager.createDirectory(at: duplicate, withIntermediateDirectories: false)
    try fileManager.linkItem(at: previous.appendingPathComponent("First.pkg"),
                             to: duplicate.appendingPathComponent("First.pkg"))
    let ambiguous = try await store.snapshot()
    guard case .unavailable = ambiguous.availability else {
        Issue.record("Ambiguous archive must remain unavailable")
        return
    }
    #expect(ambiguous.archiveDirectory == nil)
    let restoreError = await #expect(throws: ShelfError.self) { try await store.restore(batchID: batchID) }
    guard case .ambiguousArchive = restoreError else {
        Issue.record("Restoring must reject duplicate archive identities")
        return
    }
    #expect(!fileManager.fileExists(atPath: locations.archive.path))

    try fileManager.removeItem(at: duplicate)
    try fixture.file("Second.pkg")
    let recovered = try await store.snapshot()
    let firstIdentity = try #require(recovered.archived.first?.identity)
    #expect(!fileManager.fileExists(atPath: locations.archive.path))
    #expect(try await store.archive(recovered.downloads).count == 1)
    let promoted = try await store.snapshot()
    #expect(promoted.archiveDirectory == locations.archive)
    #expect(Set(promoted.archived.map(\.name)) == ["First.pkg", "Second.pkg"])
    #expect(promoted.archived.first(where: { $0.name == "First.pkg" })?.identity == firstIdentity)
    #expect(try await store.restore(batchID: batchID).count == 1)
    #expect(!fileManager.fileExists(atPath: previous.path))
}

@Test func restoreEligibilityTracksFileIdentityInEachSnapshot() async throws {
    let fixture = try ShelfFixture()
    try fixture.file("Studio.pkg")
    let downloads = try await fixture.store.snapshot().downloads
    let report = try await fixture.store.archive(downloads)
    #expect(report.count == 1)
    let original = try await fixture.store.snapshot()
    let entry = try #require(original.history.first?.entries.first)
    #expect(original.canRestore(entry))

    try fixture.archiveFile("Studio.pkg", contents: "replacement")
    let replaced = try await fixture.store.snapshot()
    #expect(replaced.archived.map(\.name) == ["Studio.pkg"])
    #expect(replaced.archived.first?.origin == nil)
    #expect(!replaced.canRestore(entry))
    #expect(original.canRestore(entry))
}

@Test func cancelledScanOfAnEmptyDirectoryDoesNotPublishASnapshot() async throws {
    let fixture = try ShelfFixture()
    let scan = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await fixture.store.snapshot()
    }
    await #expect(throws: CancellationError.self) { try await scan.value }
    #expect(try await fixture.store.snapshot().downloads.isEmpty)
}

final class ShelfFixture: Sendable {
    let base: URL
    let locations: ShelfLocations
    let store: ShelfStore

    var downloads: URL { locations.downloads }
    var stateDirectory: URL { locations.stateDirectory }
    private var journal: URL { stateDirectory.appendingPathComponent("State.json") }

    init() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let downloads = base.appendingPathComponent("Downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        self.base = base
        locations = ShelfLocations(downloads: downloads, stateDirectory: base.appendingPathComponent("State", isDirectory: true))
        store = ShelfStore(locations: locations)
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    func directory(_ path: String) throws {
        try FileManager.default.createDirectory(at: downloads.appendingPathComponent(path, isDirectory: true),
                                                withIntermediateDirectories: true)
    }

    @discardableResult
    func file(_ path: String, contents: String = "installer") throws -> URL {
        let url = downloads.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url, options: .atomic)
        return url
    }

    func archiveFile(_ path: String, contents: String = "installer") throws {
        try file(ShelfLocations.archiveName + "/" + path, contents: contents)
    }

    func contents(_ path: String, archived: Bool = false) throws -> String {
        let root = archived ? locations.archive : downloads
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    func writeJournal(_ data: Data) throws {
        try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
        try data.write(to: journal, options: .atomic)
    }

    func changeFirstJournalStatus(to status: String) throws {
        var state = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: journal)) as? [String: Any])
        var batches = try #require(state["batches"] as? [[String: Any]])
        var entries = try #require(batches[0]["entries"] as? [[String: Any]])
        entries[0]["status"] = status
        batches[0]["entries"] = entries
        state["batches"] = batches
        try writeJournal(JSONSerialization.data(withJSONObject: state))
    }
}
