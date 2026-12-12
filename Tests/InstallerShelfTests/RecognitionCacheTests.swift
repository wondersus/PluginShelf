import Foundation
import InstallerShelfCore
import InstallerShelfWorkflow
import Testing

@MainActor @Test func rowCacheKeepsSameNamedFilesSeparateAcrossRefreshAndMove() async throws {
    let fixture = try ShelfFixture()
    let name = "合成 #1 %25.zip"
    try fixture.zip(name, entries: ["Echo.clap/Contents/MacOS/Echo": "fixture"])
    let initial = try #require(try await fixture.store.snapshot().downloads.first)
    try #require(try await fixture.store.archive([initial]).count == 1)
    try fixture.zip(name, entries: ["Samples/Loop.wav": "loop"])
    try fixture.file("Suite/Setup.pkg")

    let model = ShelfModel(store: fixture.store)
    try #require(await model.readSnapshot())
    let inbox = try #require(model.snapshot?.downloads.first { $0.name == name })
    let archive = try #require(model.snapshot?.archived.first)
    let folder = try #require(model.snapshot?.downloads.first { $0.kind == .folder })
    #expect(model.itemURL(folder, on: .inbox).hasDirectoryPath)
    #expect(!model.itemURL(inbox, on: .inbox).hasDirectoryPath)
    #expect(model.itemURL(archive, on: .archive).lastPathComponent == name)
    await model.checkAudio(inbox, on: .inbox)
    await model.checkAudio(archive, on: .archive)
    model.setChecked(true, for: inbox)
    try #require(await model.readSnapshot(preservingAudio: true))
    #expect(model.audioResult(inbox, on: .inbox).verdict == .notFound)
    #expect(model.audioResult(archive, on: .archive).formats == ["CLAP"])
    #expect(model.isChecked(inbox))
    try #require(try await fixture.store.archive([inbox]).count == 1)
    try #require(await model.readSnapshot(preservingAudio: true))
    let moved = try #require(model.snapshot?.archived.first { $0.identity == inbox.identity })
    #expect(moved.name != name && moved.origin?.originalName == name)
    #expect(model.audioResult(moved, on: .archive) == AudioPluginInspection.initial(for: moved))
    #expect(model.audioResult(archive, on: .archive).formats == ["CLAP"])
    #expect(!model.isChecked(inbox))
}

@MainActor @Test func recognitionReusesOnlyCompleteUnchangedRegularFiles() async throws {
    let fixture = try ShelfFixture()
    let url = try fixture.zip("Stable.zip", entries: ["Tone.clap/Contents/MacOS/Tone": "fixture"])
    let ordinary = try fixture.zip("Ordinary.zip", entries: ["Film.docs/Contents/Items/Clip": "fixture"])
    let opaque = try fixture.file("Opaque.pkg", contents: "unreadable installer")
    let date = Date(timeIntervalSince1970: 1_733_068_800)
    let files = FileManager.default
    try files.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    let contents = try Data(contentsOf: ordinary)
    let originalContents = try Data(contentsOf: url)
    try #require(contents.count == originalContents.count)
    try files.removeItem(at: ordinary)
    let model = ShelfModel(store: fixture.store)

    func scan() async throws -> PluginRecognitionReport {
        model.startPluginRecognition()
        let report = try #require(model.recognitionReport)
        let deadline = ContinuousClock.now + .seconds(5)
        while report.isRunning && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try #require(report.phase == .complete)
        return report
    }

    let original = try await scan()
    let entry = try #require(original.groups[.confirmed]?.first)
    #expect(entry.inspection.isComplete)
    #expect(original.groups[.unknown]?.first?.inspection.isComplete == false)

    let repeated = try await scan()
    #expect(repeated.groups[.confirmed]?.first?.inspection == entry.inspection)
    // Only the opaque item should need to be checked again.
    #expect(repeated.currentName == opaque.lastPathComponent)

    let writer = try FileHandle(forWritingTo: url)
    try writer.write(contentsOf: contents)
    try writer.close()
    try files.setAttributes([.modificationDate: date], ofItemAtPath: url.path)

    let updated = try await scan()
    let replacement = try #require(updated.groups[.notFound]?.first?.item)
    #expect(replacement.identity == entry.item.identity && replacement.modified == entry.item.modified)
    #expect(replacement.bytes == entry.item.bytes && !replacement.matchesAudioRevision(entry.item))
    #expect(updated.groups[.confirmed] == nil)
}
